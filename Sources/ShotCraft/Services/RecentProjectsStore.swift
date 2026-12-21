import AppKit
import Foundation

struct RecentProjectEntry: Codable, Identifiable, Equatable {
    let id: UUID
    var path: String
    var name: String
    var lastOpenedAt: Date
    var thumbnailFilename: String?
    var bookmarkData: Data?

    var url: URL {
        URL(fileURLWithPath: path)
    }

    var fileExists: Bool {
        FileManager.default.fileExists(atPath: path)
    }

    var formattedDate: String {
        let cal = Calendar.current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        if cal.isDateInToday(lastOpenedAt) {
            formatter.dateFormat = "오늘 HH:mm"
        } else if cal.isDateInYesterday(lastOpenedAt) {
            formatter.dateFormat = "어제 HH:mm"
        } else {
            formatter.dateFormat = "M월 d일"
        }
        return formatter.string(from: lastOpenedAt)
    }
}

@MainActor
final class RecentProjectsStore: ObservableObject {
    static let shared = RecentProjectsStore()
    static let maxCount = 5

    @Published private(set) var items: [RecentProjectEntry] = []

    private let defaults = UserDefaults.standard
    private let storageKey = "ShotCraft.RecentProjects.v1"
    private let thumbnailsDirectory: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        thumbnailsDirectory = appSupport
            .appendingPathComponent("ShotCraft", isDirectory: true)
            .appendingPathComponent("RecentThumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: thumbnailsDirectory, withIntermediateDirectories: true)
        load()
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([RecentProjectEntry].self, from: data) else {
            items = []
            return
        }
        items = Array(decoded.prefix(Self.maxCount))
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: storageKey)
        }
    }

    func record(url: URL, document: CanvasDocument, watermark: WatermarkConfig) {
        let standardizedPath = url.standardizedFileURL.path
        let existing = items.first { $0.path == standardizedPath }
        let id = existing?.id ?? UUID()

        var thumbnailFilename = existing?.thumbnailFilename
        if let thumbData = makeThumbnailPNG(document: document, watermark: watermark) {
            let filename = "\(id.uuidString).png"
            let thumbURL = thumbnailsDirectory.appendingPathComponent(filename)
            do {
                try thumbData.write(to: thumbURL, options: .atomic)
                thumbnailFilename = filename
            } catch {
                // Non-fatal: keep previous thumbnail if any
            }
        }

        let bookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )

        let entry = RecentProjectEntry(
            id: id,
            path: standardizedPath,
            name: url.deletingPathExtension().lastPathComponent,
            lastOpenedAt: Date(),
            thumbnailFilename: thumbnailFilename,
            bookmarkData: bookmark ?? existing?.bookmarkData
        )

        var updated = items.filter { $0.path != standardizedPath }
        updated.insert(entry, at: 0)

        if updated.count > Self.maxCount {
            let evicted = updated.suffix(from: Self.maxCount)
            for old in evicted {
                deleteThumbnail(named: old.thumbnailFilename)
            }
            updated = Array(updated.prefix(Self.maxCount))
        }

        items = updated
        save()
    }

    func remove(id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let removed = items.remove(at: idx)
        deleteThumbnail(named: removed.thumbnailFilename)
        save()
    }

    func resolveURL(for entry: RecentProjectEntry) -> URL {
        if let data = entry.bookmarkData {
            var isStale = false
            if let resolved = try? URL(
                resolvingBookmarkData: data,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                return resolved
            }
        }
        return entry.url
    }

    func thumbnail(for entry: RecentProjectEntry) -> NSImage? {
        if let filename = entry.thumbnailFilename {
            let url = thumbnailsDirectory.appendingPathComponent(filename)
            if let img = NSImage(contentsOf: url) {
                return img
            }
        }
        if entry.fileExists {
            return NSWorkspace.shared.icon(forFile: entry.path)
        }
        return nil
    }

    func menuThumbnail(for entry: RecentProjectEntry) -> NSImage? {
        guard let source = thumbnail(for: entry) else { return nil }
        let targetSize = NSSize(width: 18, height: 18)
        let img = NSImage(size: targetSize)
        img.lockFocus()
        let srcSize = source.size
        if srcSize.width > 0 && srcSize.height > 0 {
            let scale = min(targetSize.width / srcSize.width, targetSize.height / srcSize.height)
            let drawW = srcSize.width * scale
            let drawH = srcSize.height * scale
            let rect = NSRect(
                x: (targetSize.width - drawW) / 2,
                y: (targetSize.height - drawH) / 2,
                width: drawW,
                height: drawH
            )
            source.draw(in: rect)
        }
        img.unlockFocus()
        return img
    }

    private func deleteThumbnail(named filename: String?) {
        guard let filename else { return }
        let url = thumbnailsDirectory.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: url)
    }

    private func makeThumbnailPNG(document: CanvasDocument, watermark: WatermarkConfig) -> Data? {
        let canvasSize = document.canvasSize
        let maxSide = max(canvasSize.width, canvasSize.height)
        guard maxSide > 0 else { return nil }
        let scale = min(1.0, 320.0 / maxSide)
        let rendered = CanvasRenderer.renderDocument(
            document,
            watermark: watermark,
            scale: max(0.05, scale),
            includeWatermark: document.showWatermark,
            backgroundColor: nil
        )
        return CanvasRenderer.encodeImage(rendered, format: .png)
    }
}
