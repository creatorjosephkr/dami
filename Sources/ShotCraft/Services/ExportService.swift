import AppKit
import UniformTypeIdentifiers

enum ExportService {
    @MainActor
    static func copyToClipboard(document: CanvasDocument, settings: AppSettings) {
        let rendered = CanvasRenderer.renderDocument(
            document,
            watermark: settings.model.watermark,
            scale: 1.0,
            includeWatermark: true,
            backgroundColor: nil
        )
        let pb = NSPasteboard.general
        pb.clearContents()

        // Preserve transparency by writing PNG data explicitly
        if let pngData = CanvasRenderer.encodeImage(rendered, format: .png) {
            pb.setData(pngData, forType: .png)
        }
        if let tiffData = rendered.tiffRepresentation {
            pb.setData(tiffData, forType: .tiff)
        }
    }

    @MainActor
    static func copyImageToClipboard(_ image: NSImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let pngData = CanvasRenderer.encodeImage(image, format: .png) {
            pb.setData(pngData, forType: .png)
        }
        if let tiffData = image.tiffRepresentation {
            pb.setData(tiffData, forType: .tiff)
        }
    }

    @MainActor
    @discardableResult
    static func saveWithPanel(document: CanvasDocument, settings: AppSettings, preferredFormat: ExportImageFormat? = nil) -> Bool {
        let format = preferredFormat ?? settings.model.defaultExportFormat
        let panel = NSSavePanel()
        panel.title = "이미지 저장"
        panel.nameFieldStringValue = settings.generateFilename(ext: format.rawValue)
        panel.allowedContentTypes = [.png, .jpeg]

        // Format switcher accessory view
        let accessory = NSStackView()
        accessory.orientation = .horizontal
        accessory.spacing = 8
        let label = NSTextField(labelWithString: "형식:")
        let popup = NSPopUpButton()
        popup.addItems(withTitles: ["PNG (투명도 유지)", "JPG"])
        popup.selectItem(at: format == .png ? 0 : 1)
        accessory.addArrangedSubview(label)
        accessory.addArrangedSubview(popup)
        accessory.frame = NSRect(x: 0, y: 0, width: 220, height: 32)
        panel.accessoryView = accessory

        guard panel.runModal() == .OK, let targetURL = panel.url else { return false }

        let chosenFormat: ExportImageFormat = popup.indexOfSelectedItem == 0 ? .png : .jpg
        let bgColor: NSColor? = chosenFormat == .jpg ? settings.model.jpgBackgroundColor.nsColor : nil

        let rendered = CanvasRenderer.renderDocument(
            document,
            watermark: settings.model.watermark,
            scale: 1.0,
            includeWatermark: true,
            backgroundColor: bgColor
        )
        guard let data = CanvasRenderer.encodeImage(
            rendered,
            format: chosenFormat,
            jpgQuality: settings.model.jpgQuality
        ) else { return false }

        let finalURL = targetURL.deletingPathExtension().appendingPathExtension(chosenFormat.rawValue)
        do {
            try data.write(to: finalURL, options: .atomic)
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "이미지 저장 실패"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "확인")
            alert.runModal()
            return false
        }
    }

    @MainActor
    @discardableResult
    static func saveSelectedLayersAsPNG(
        layerIDs: Set<UUID>,
        document: CanvasDocument,
        settings: AppSettings
    ) -> Bool {
        let selectedLayers = document.layers.filter { layerIDs.contains($0.id) }
        guard !selectedLayers.isEmpty,
              let rendered = CanvasRenderer.renderSelectedLayers(layerIDs, in: document, scale: 1.0),
              let data = CanvasRenderer.encodeImage(rendered, format: .png) else {
            return false
        }

        let baseName = (settings.generateFilename(ext: "png") as NSString).deletingPathExtension
        let rawLabel = selectedLayers.count == 1 ? selectedLayers[0].displayName : "선택개체"
        let sanitizedLabel = rawLabel
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = sanitizedLabel.isEmpty ? "object" : sanitizedLabel

        let panel = NSSavePanel()
        panel.title = "선택한 개체 PNG로 저장"
        panel.nameFieldStringValue = "\(baseName)_\(suffix).png"
        panel.allowedContentTypes = [.png]

        guard panel.runModal() == .OK, let targetURL = panel.url else { return false }

        let finalURL = targetURL.deletingPathExtension().appendingPathExtension("png")
        do {
            try data.write(to: finalURL, options: .atomic)
            return true
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "이미지 저장 실패"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "확인")
            alert.runModal()
            return false
        }
    }

    @MainActor
    static func autoSaveIfEnabled(document: CanvasDocument, settings: AppSettings) {
        guard settings.model.autoSaveToFile else { return }
        let folderURL = URL(fileURLWithPath: settings.model.autoSaveFolder, isDirectory: true).standardizedFileURL
        try? FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)

        let format = settings.model.defaultExportFormat
        let bgColor: NSColor? = format == .jpg ? settings.model.jpgBackgroundColor.nsColor : nil
        let rendered = CanvasRenderer.renderDocument(
            document,
            watermark: settings.model.watermark,
            scale: 1.0,
            includeWatermark: true,
            backgroundColor: bgColor
        )
        guard let data = CanvasRenderer.encodeImage(
            rendered,
            format: format,
            jpgQuality: settings.model.jpgQuality
        ) else { return }

        let filename = settings.generateFilename(ext: format.rawValue)
        var targetURL = folderURL.appendingPathComponent(filename).standardizedFileURL
        guard targetURL.deletingLastPathComponent() == folderURL else { return }
        var counter = 1
        while FileManager.default.fileExists(atPath: targetURL.path) {
            let base = (filename as NSString).deletingPathExtension
            let nextURL = folderURL.appendingPathComponent("\(base)_\(counter).\(format.rawValue)").standardizedFileURL
            guard nextURL.deletingLastPathComponent() == folderURL else { return }
            targetURL = nextURL
            counter += 1
        }
        try? data.write(to: targetURL, options: .atomic)
    }

    @MainActor
    static func printDocument(document: CanvasDocument, settings: AppSettings) {
        let rendered = CanvasRenderer.renderDocument(
            document,
            watermark: settings.model.watermark,
            scale: 1.0,
            includeWatermark: true,
            backgroundColor: .white
        )
        let imageSize = rendered.size
        guard imageSize.width > 0, imageSize.height > 0 else { return }

        let imageView = NSImageView(frame: NSRect(origin: .zero, size: imageSize))
        imageView.image = rendered
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter

        let printInfo = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        printInfo.horizontalPagination = .fit
        printInfo.verticalPagination = .fit
        printInfo.isHorizontallyCentered = true
        printInfo.isVerticallyCentered = true
        if imageSize.width > imageSize.height {
            printInfo.orientation = .landscape
        } else {
            printInfo.orientation = .portrait
        }

        let printOperation = NSPrintOperation(view: imageView, printInfo: printInfo)
        printOperation.showsPrintPanel = true
        printOperation.showsProgressPanel = true
        printOperation.printPanel.options.formUnion([.showsOrientation, .showsPaperSize, .showsScaling])
        printOperation.jobTitle = settings.generateFilename(ext: "")
        printOperation.run()
    }
}
