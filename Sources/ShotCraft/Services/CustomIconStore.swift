import AppKit
import Foundation
import UniformTypeIdentifiers

final class CustomIconStore: ObservableObject {
    static let shared = CustomIconStore()

    @Published private(set) var items: [CustomIconItem] = []

    private let fileManager = FileManager.default
    private let baseDirectory: URL
    private let indexURL: URL
    private var imageCache: [UUID: NSImage] = [:]

    private init() {
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        self.baseDirectory = appSupport
            .appendingPathComponent("ShotCraft", isDirectory: true)
            .appendingPathComponent("CustomIcons", isDirectory: true)
        self.indexURL = baseDirectory.appendingPathComponent("index.json")

        try? fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        loadIndex()
    }

    private func loadIndex() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([CustomIconItem].self, from: data) else {
            items = []
            return
        }
        items = decoded.filter { item in
            let url = baseDirectory.appendingPathComponent(item.fileName)
            return fileManager.fileExists(atPath: url.path)
        }
    }

    private func saveIndex() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func fileURL(for item: CustomIconItem) -> URL {
        baseDirectory.appendingPathComponent(item.fileName)
    }

    func image(for id: UUID) -> NSImage? {
        if let cached = imageCache[id] { return cached }
        guard let item = items.first(where: { $0.id == id }) else { return nil }
        let url = fileURL(for: item)
        guard let img = NSImage(contentsOf: url) else { return nil }
        imageCache[id] = img
        return img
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

        try fileManager.copyItem(at: sourceURL, to: destinationURL)

        let name = sourceURL.deletingPathExtension().lastPathComponent
        let item = CustomIconItem(id: id, name: name, fileName: fileName, format: format)
        items.append(item)
        saveIndex()

        if let img = NSImage(contentsOf: destinationURL) {
            imageCache[id] = img
        }
        return item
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
        let url = fileURL(for: item)
        try? fileManager.removeItem(at: url)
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
