import AppKit
import Foundation
import UniformTypeIdentifiers

final class CustomIconStore: ObservableObject {
    static let shared = CustomIconStore()

    @Published private(set) var items: [CustomIconItem] = []
    @Published var isCanvasDragHoveringDropZone: Bool = false

    private let fileManager = FileManager.default
    private let baseDirectory: URL
    private let indexURL: URL
    private var imageCache: [UUID: NSImage] = [:]
    private var dropZoneProviders: [String: () -> CGRect?] = [:]

    func registerDropZone(id: String, provider: @escaping () -> CGRect?) {
        dropZoneProviders[id] = provider
    }

    func unregisterDropZone(id: String) {
        dropZoneProviders.removeValue(forKey: id)
    }

    func isPointInDropZone(_ screenPoint: NSPoint) -> Bool {
        for provider in dropZoneProviders.values {
            if let rect = provider(), rect.contains(screenPoint) {
                return true
            }
        }
        return false
    }

    private init() {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.baseDirectory = appSupport
            .appendingPathComponent("ShotCraft", isDirectory: true)
            .appendingPathComponent("CustomIcons", isDirectory: true)
        self.indexURL = baseDirectory.appendingPathComponent("index.json")

        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        loadIndex()
    }

    private static let maxImportFileSize: Int64 = 20 * 1024 * 1024

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([CustomIconItem].self, from: data) else {
            items = []
            return
        }
        items = decoded.filter { item in
            guard let url = safeFileURL(for: item.fileName) else { return false }
            return fileManager.fileExists(atPath: url.path)
        }
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private func safeFileURL(for fileName: String) -> URL? {
        guard !fileName.isEmpty,
              !fileName.contains("/"),
              !fileName.contains("\\"),
              fileName != ".",
              fileName != ".." else {
            return nil
        }
        let candidate = baseDirectory.appendingPathComponent(fileName).standardizedFileURL
        let baseStd = baseDirectory.standardizedFileURL
        guard candidate.deletingLastPathComponent() == baseStd else {
            return nil
        }
        return candidate
    }

    func fileURL(for item: CustomIconItem) -> URL? {
        safeFileURL(for: item.fileName)
    }

    func image(for id: UUID) -> NSImage? {
        if let cached = imageCache[id] { return cached }
        guard let item = items.first(where: { $0.id == id }),
              let url = fileURL(for: item) else { return nil }
        guard let img = NSImage(contentsOf: url) else { return nil }
        imageCache[id] = img
        return img
    }

    func rawIconAsset(for id: UUID) -> (item: CustomIconItem, data: Data)? {
        guard let item = items.first(where: { $0.id == id }),
              let url = fileURL(for: item),
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return (item, data)
    }

    func restoreEmbeddedIcon(id: UUID, name: String, format: CustomIconFormat, data: Data) {
        if items.contains(where: { $0.id == id }), image(for: id) != nil {
            return
        }
        let fileName = "\(id.uuidString).\(format.rawValue)"
        guard let destinationURL = safeFileURL(for: fileName) else { return }
        do {
            try data.write(to: destinationURL, options: .atomic)
            guard let img = NSImage(contentsOf: destinationURL), img.size.width > 0, img.size.height > 0 else {
                try? fileManager.removeItem(at: destinationURL)
                return
            }
            if !items.contains(where: { $0.id == id }) {
                let item = CustomIconItem(id: id, name: name, fileName: fileName, format: format)
                items.append(item)
                saveIndex()
            }
            imageCache[id] = img
        } catch {
            try? fileManager.removeItem(at: destinationURL)
        }
    }

    @discardableResult
    func importIcon(from sourceURL: URL) throws -> CustomIconItem {
        let ext = sourceURL.pathExtension.lowercased()
        let format: CustomIconFormat
        if ext == "svg" {
            format = .svg
        } else if ext == "png" {
            format = .png
        } else {
            throw NSError(
                domain: "CustomIconStore",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "SVG 또는 PNG 파일만 등록할 수 있습니다."]
            )
        }

        let id = UUID()
        let fileName = "\(id.uuidString).\(format.rawValue)"
        let destinationURL = baseDirectory.appendingPathComponent(fileName)

        let didAccess = sourceURL.startAccessingSecurityScopedResource()
        defer { if didAccess { sourceURL.stopAccessingSecurityScopedResource() } }

        let attrs = try fileManager.attributesOfItem(atPath: sourceURL.path)
        if let fileSize = attrs[.size] as? NSNumber, fileSize.int64Value > Self.maxImportFileSize {
            throw NSError(
                domain: "CustomIconStore",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "아이콘 파일 크기는 20MB를 초과할 수 없습니다."]
            )
        }

        try fileManager.copyItem(at: sourceURL, to: destinationURL)

        guard let img = NSImage(contentsOf: destinationURL), img.size.width > 0, img.size.height > 0 else {
            try? fileManager.removeItem(at: destinationURL)
            throw NSError(
                domain: "CustomIconStore",
                code: 3,
                userInfo: [NSLocalizedDescriptionKey: "유효한 이미지 파일이 아닙니다."]
            )
        }

        let name = sourceURL.deletingPathExtension().lastPathComponent
        let item = CustomIconItem(id: id, name: name, fileName: fileName, format: format)
        items.append(item)
        saveIndex()
        imageCache[id] = img
        return item
    }

    @discardableResult
    func registerIcon(image: NSImage, name: String) -> CustomIconItem? {
        guard let pngData = CanvasRenderer.encodeImage(image, format: .png), !pngData.isEmpty else {
            return nil
        }
        let id = UUID()
        let fileName = "\(id.uuidString).png"
        guard let destinationURL = safeFileURL(for: fileName) else { return nil }
        do {
            try pngData.write(to: destinationURL, options: .atomic)
            guard let loaded = NSImage(contentsOf: destinationURL), loaded.size.width > 0, loaded.size.height > 0 else {
                try? fileManager.removeItem(at: destinationURL)
                return nil
            }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalName = trimmed.isEmpty ? "사용자 아이콘" : trimmed
            let item = CustomIconItem(id: id, name: finalName, fileName: fileName, format: .png)
            items.append(item)
            saveIndex()
            imageCache[id] = loaded
            return item
        } catch {
            try? fileManager.removeItem(at: destinationURL)
            return nil
        }
    }

    func renameIcon(id: UUID, newName: String) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        items[idx].name = trimmed
        saveIndex()
    }

    func deleteIcon(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: idx)
        if let url = fileURL(for: item) {
            try? fileManager.removeItem(at: url)
        }
        imageCache.removeValue(forKey: id)
        saveIndex()
    }

    @MainActor
    func presentImportPanel() -> [CustomIconItem] {
        let panel = NSOpenPanel()
        panel.title = "사용자 아이콘 등록 (SVG / PNG)"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        var types: [UTType] = [.png, .svg]
        if let svgType = UTType(filenameExtension: "svg"), !types.contains(svgType) {
            types.append(svgType)
        }
        panel.allowedContentTypes = types

        guard panel.runModal() == .OK else { return [] }
        var added: [CustomIconItem] = []
        for url in panel.urls {
            if let item = try? importIcon(from: url) {
                added.append(item)
            }
        }
        return added
    }
}
