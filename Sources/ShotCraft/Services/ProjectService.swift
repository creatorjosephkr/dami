import AppKit
import Foundation
import UniformTypeIdentifiers

extension UTType {
    static let damiProject = UTType(filenameExtension: "dami") ?? .data
}

struct LoadedProject {
    let document: CanvasDocument
    let nextStampNumber: Int
}

private struct ProjectFilePayload: Codable {
    static let currentVersion = 1

    var version: Int = currentVersion
    var contentSize: CGSize
    var baseImage: SerializedImage?
    var baseBorder: BorderStyle
    var baseShadow: ShadowStyle
    var canvasExpansion: CanvasExpansion
    var showWatermark: Bool
    var nextStampNumber: Int
    var layers: [SerializedLayer]
    var embeddedCustomIcons: [EmbeddedCustomIcon]
}

private struct SerializedImage: Codable {
    var pngData: Data
    var logicalSize: CGSize
}

private struct EmbeddedCustomIcon: Codable {
    var id: UUID
    var name: String
    var format: CustomIconFormat
    var data: Data
}

private enum SerializedLayerContent: Codable {
    case image(image: SerializedImage, border: BorderStyle, shadow: ShadowStyle)
    case shape(ShapeProperties)
    case text(TextProperties)
    case stamp(StampProperties)
    case customIcon(CustomIconProperties)
    case mosaic(MosaicProperties)
}

private struct SerializedLayer: Codable {
    var id: UUID
    var groupID: UUID?
    var frame: CGRect
    var startPoint: CGPoint?
    var endPoint: CGPoint?
    var controlPoints: [CGPoint]?
    var handleOffsets: [BezierHandleOffset]?
    var rotation: Double
    var opacity: Double
    var content: SerializedLayerContent
}

enum ProjectServiceError: LocalizedError {
    case unsupportedVersion(Int)
    case imageEncodingFailed
    case imageDecodingFailed

    var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let v):
            return "지원하지 않는 프로젝트 버전입니다 (v\(v))."
        case .imageEncodingFailed:
            return "프로젝트 이미지를 인코딩하지 못했습니다."
        case .imageDecodingFailed:
            return "프로젝트 이미지를 복원하지 못했습니다."
        }
    }
}

enum ProjectService {
    static let fileExtension = "dami"
    /// Non-ASCII binary magic header + zlib payload so macOS QuickLook never
    /// sniffs `.dami` as UTF-8 text and always renders `ProjectIcon.icns` in Icon view.
    private static let binaryZlibHeader = Data([0x89, 0xD4, 0xA1, 0xB2, 0x00, 0x01, 0x0D, 0x0A])
    private static let legacyBinaryHeader = Data([0x44, 0x41, 0x4D, 0x49, 0x00, 0x01, 0xFF, 0xFE])

    private static func serializeImage(_ image: NSImage) throws -> SerializedImage {
        guard let pngData = CanvasRenderer.encodeImage(image, format: .png) else {
            throw ProjectServiceError.imageEncodingFailed
        }
        return SerializedImage(pngData: pngData, logicalSize: image.size)
    }

    private static func deserializeImage(_ serialized: SerializedImage) throws -> NSImage {
        guard let img = NSImage(data: serialized.pngData) else {
            throw ProjectServiceError.imageDecodingFailed
        }
        if serialized.logicalSize.width > 0, serialized.logicalSize.height > 0 {
            img.size = serialized.logicalSize
        }
        return img
    }

    @MainActor
    static func saveProject(
        document: CanvasDocument,
        nextStampNumber: Int,
        to url: URL
    ) throws {
        let serializedBase: SerializedImage? = try document.baseImage.map { try serializeImage($0) }

        var embeddedIcons: [EmbeddedCustomIcon] = []
        var embeddedIconIDs: Set<UUID> = []

        let serializedLayers: [SerializedLayer] = try document.layers.map { layer in
            let serializedContent: SerializedLayerContent
            switch layer.content {
            case .image(let img, let border, let shadow):
                serializedContent = .image(
                    image: try serializeImage(img),
                    border: border,
                    shadow: shadow
                )
            case .shape(let props):
                serializedContent = .shape(props)
            case .text(let props):
                serializedContent = .text(props)
            case .stamp(let props):
                serializedContent = .stamp(props)
            case .customIcon(let props):
                serializedContent = .customIcon(props)
                if !embeddedIconIDs.contains(props.iconID),
                   let asset = CustomIconStore.shared.rawIconAsset(for: props.iconID) {
                    embeddedIcons.append(
                        EmbeddedCustomIcon(
                            id: asset.item.id,
                            name: asset.item.name,
                            format: asset.item.format,
                            data: asset.data
                        )
                    )
                    embeddedIconIDs.insert(props.iconID)
                }
            case .mosaic(let props):
                serializedContent = .mosaic(props)
            }

            return SerializedLayer(
                id: layer.id,
                groupID: layer.groupID,
                frame: layer.frame,
                startPoint: layer.startPoint,
                endPoint: layer.endPoint,
                controlPoints: layer.controlPoints,
                handleOffsets: layer.handleOffsets,
                rotation: layer.rotation,
                opacity: layer.opacity,
                content: serializedContent
            )
        }

        let payload = ProjectFilePayload(
            version: ProjectFilePayload.currentVersion,
            contentSize: document.contentSize,
            baseImage: serializedBase,
            baseBorder: document.baseBorder,
            baseShadow: document.baseShadow,
            canvasExpansion: document.canvasExpansion,
            showWatermark: document.showWatermark,
            nextStampNumber: nextStampNumber,
            layers: serializedLayers,
            embeddedCustomIcons: embeddedIcons
        )

        let encoder = JSONEncoder()
        let jsonData = try encoder.encode(payload)
        let compressed = try (jsonData as NSData).compressed(using: .zlib) as Data
        var data = Data()
        data.reserveCapacity(binaryZlibHeader.count + compressed.count)
        data.append(binaryZlibHeader)
        data.append(compressed)
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        try data.write(to: url, options: .atomic)
    }

    @MainActor
    static func loadProject(from url: URL) throws -> LoadedProject {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }

        let rawData = try Data(contentsOf: url)
        let data: Data
        if rawData.starts(with: binaryZlibHeader) {
            let compressed = rawData.dropFirst(binaryZlibHeader.count)
            data = try (compressed as NSData).decompressed(using: .zlib) as Data
        } else if rawData.starts(with: legacyBinaryHeader) {
            data = rawData.dropFirst(legacyBinaryHeader.count)
        } else {
            data = rawData
        }
        let decoder = JSONDecoder()
        let payload = try decoder.decode(ProjectFilePayload.self, from: data)

        guard payload.version <= ProjectFilePayload.currentVersion else {
            throw ProjectServiceError.unsupportedVersion(payload.version)
        }

        for icon in payload.embeddedCustomIcons {
            CustomIconStore.shared.restoreEmbeddedIcon(
                id: icon.id,
                name: icon.name,
                format: icon.format,
                data: icon.data
            )
        }

        let baseImage: NSImage? = try payload.baseImage.map { try deserializeImage($0) }

        let layers: [CanvasLayer] = try payload.layers.map { item in
            let content: LayerContent
            switch item.content {
            case .image(let serializedImg, let border, let shadow):
                content = .image(try deserializeImage(serializedImg), border: border, shadow: shadow)
            case .shape(let props):
                content = .shape(props)
            case .text(let props):
                content = .text(props)
            case .stamp(let props):
                content = .stamp(props)
            case .customIcon(let props):
                content = .customIcon(props)
            case .mosaic(let props):
                content = .mosaic(props)
            }

            return CanvasLayer(
                id: item.id,
                groupID: item.groupID,
                frame: item.frame,
                startPoint: item.startPoint,
                endPoint: item.endPoint,
                controlPoints: item.controlPoints,
                handleOffsets: item.handleOffsets,
                rotation: item.rotation,
                opacity: item.opacity,
                content: content
            )
        }

        let document = CanvasDocument(
            contentSize: payload.contentSize,
            baseImage: baseImage,
            baseBorder: payload.baseBorder,
            baseShadow: payload.baseShadow,
            canvasExpansion: payload.canvasExpansion,
            showWatermark: payload.showWatermark,
            layers: layers
        )

        return LoadedProject(
            document: document,
            nextStampNumber: max(1, payload.nextStampNumber)
        )
    }

    private static func defaultProjectDirectoryURL(from settings: AppSettings) -> URL? {
        let path = settings.model.defaultProjectFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return nil }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return nil
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    @MainActor
    static func presentSavePanel(
        settings: AppSettings,
        suggestedURL: URL?
    ) -> URL? {
        let panel = NSSavePanel()
        panel.title = "프로젝트 저장"
        panel.allowedContentTypes = [.damiProject]
        panel.canCreateDirectories = true
        if let suggestedURL {
            panel.directoryURL = suggestedURL.deletingLastPathComponent()
            panel.nameFieldStringValue = suggestedURL.lastPathComponent
        } else {
            if let dirURL = defaultProjectDirectoryURL(from: settings) {
                panel.directoryURL = dirURL
            }
            panel.nameFieldStringValue = settings.generateFilename(ext: fileExtension)
        }

        guard panel.runModal() == .OK, let targetURL = panel.url else { return nil }
        if targetURL.pathExtension.lowercased() == fileExtension {
            return targetURL
        }
        return targetURL.deletingPathExtension().appendingPathExtension(fileExtension)
    }

    @MainActor
    static func presentOpenPanel(settings: AppSettings = .shared) -> URL? {
        let panel = NSOpenPanel()
        panel.title = "프로젝트 열기"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.damiProject]
        if let dirURL = defaultProjectDirectoryURL(from: settings) {
            panel.directoryURL = dirURL
        }
        guard panel.runModal() == .OK else { return nil }
        return panel.url
    }
}
