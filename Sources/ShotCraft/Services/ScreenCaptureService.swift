import AppKit
import CoreGraphics
import ScreenCaptureKit

enum CaptureError: LocalizedError {
    case permissionDenied
    case noDisplayFound
    case captureFailed(String)

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "화면 기록 권한이 필요합니다. 시스템 설정 > 개인정보 보호 및 보안 > 화면 기록에서 허용해 주세요."
        case .noDisplayFound:
            return "캡처할 디스플레이를 찾을 수 없습니다."
        case .captureFailed(let msg):
            return "캡처 실패: \(msg)"
        }
    }
}

struct CapturedWindowInfo: Identifiable {
    let id: CGWindowID
    let scWindow: SCWindow
    let title: String
    let appName: String
    let frame: CGRect
}

enum ScreenCaptureService {
    static func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestPermission() {
        CGRequestScreenCaptureAccess()
    }

    static func shareableContent() async throws -> SCShareableContent {
        guard hasPermission() else {
            requestPermission()
            throw CaptureError.permissionDenied
        }
        return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    static func listDisplays() async throws -> [SCDisplay] {
        let content = try await shareableContent()
        return content.displays
    }

    static func listWindows(excludingBundleID: String? = nil) async throws -> [CapturedWindowInfo] {
        let content = try await shareableContent()
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let maxCapturableLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))

        // Build front-to-back z-order & alpha metadata from WindowServer
        let cgList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var windowMeta: [CGWindowID: (zIndex: Int, alpha: Double)] = [:]
        windowMeta.reserveCapacity(cgList.count)
        for (index, info) in cgList.enumerated() {
            if let num = info[kCGWindowNumber as String] as? UInt32 {
                let alpha = info[kCGWindowAlpha as String] as? Double ?? 1.0
                windowMeta[num] = (zIndex: index, alpha: alpha)
            }
        }

        let filtered: [(zIndex: Int, info: CapturedWindowInfo)] = content.windows.compactMap { window in
            guard window.frame.width > 60, window.frame.height > 40 else { return nil }
            guard window.isOnScreen else { return nil }

            let isOwnFloatingWindow = window.owningApplication?.processID == currentPID
                && window.windowLayer == Int(CGWindowLevelForKey(.floatingWindow))
            guard isOwnFloatingWindow || (window.windowLayer >= 0 && window.windowLayer <= maxCapturableLayer) else {
                return nil
            }
            if let bid = excludingBundleID, window.owningApplication?.bundleIdentifier == bid {
                return nil
            }
            if let meta = windowMeta[window.windowID], meta.alpha <= 0.05 {
                return nil
            }

            let appName = window.owningApplication?.applicationName ?? ""
            let bundleID = window.owningApplication?.bundleIdentifier ?? ""
            let title = window.title ?? ""

            if appName == "Window Server" || appName == "WindowManager" {
                return nil
            }
            if bundleID == "com.apple.dock" && (title == "Dock" || title.isEmpty) {
                return nil
            }
            if bundleID == "com.apple.controlcenter" && window.frame.height <= 44 {
                return nil
            }
            if appName.isEmpty && title.isEmpty {
                return nil
            }
            if title == "Wallpaper" || title == "underbelly" || title.hasSuffix("Backstop") {
                return nil
            }

            let zIndex = windowMeta[window.windowID]?.zIndex ?? Int.max
            let displayTitle = title.isEmpty ? appName : title
            return (
                zIndex: zIndex,
                info: CapturedWindowInfo(
                    id: window.windowID,
                    scWindow: window,
                    title: displayTitle,
                    appName: appName,
                    frame: window.frame
                )
            )
        }

        return filtered
            .sorted { $0.zIndex < $1.zIndex }
            .map(\.info)
    }

    static func captureDisplay(_ display: SCDisplay, excludingCurrentApp: Bool = false) async throws -> NSImage {
        let content = try await shareableContent()
        let excludedApps: [SCRunningApplication] = excludingCurrentApp
            ? content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
            : []

        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])
        let config = SCStreamConfiguration()
        let pixelSize = displayPixelSize(for: display)
        config.width = pixelSize.width
        config.height = pixelSize.height
        config.showsCursor = false
        config.capturesAudio = false

        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    static func captureAllDisplaySnapshots() async throws -> [(display: SCDisplay, image: NSImage)] {
        let displays = try await listDisplays()
        guard !displays.isEmpty else { throw CaptureError.noDisplayFound }
        let sorted = displays.sorted { $0.frame.minX < $1.frame.minX }
        var captured: [(display: SCDisplay, image: NSImage)] = []
        for display in sorted {
            let img = try await captureDisplay(display)
            captured.append((display, img))
        }
        return captured
    }

    static func captureAllDisplays(mode: DualMonitorResolutionMode) async throws -> NSImage {
        let captured = try await captureAllDisplaySnapshots()
        if captured.count == 1 {
            return captured[0].image
        }
        return stitchDisplays(captured, mode: mode)
    }

    static func stitchDisplays(_ items: [(display: SCDisplay, image: NSImage)], mode: DualMonitorResolutionMode) -> NSImage {
        switch mode {
        case .keepOriginal:
            let totalWidth = items.reduce(CGFloat(0)) { $0 + $1.image.size.width }
            let maxHeight = items.map { $0.image.size.height }.max() ?? 0
            let canvasSize = NSSize(width: totalWidth, height: maxHeight)
            return composeTransparentCanvas(size: canvasSize) { _ in
                var currentX: CGFloat = 0
                for item in items {
                    let imgSize = item.image.size
                    let yOffset = maxHeight - imgSize.height
                    item.image.draw(
                        in: NSRect(x: currentX, y: yOffset, width: imgSize.width, height: imgSize.height),
                        from: .zero,
                        operation: .sourceOver,
                        fraction: 1.0
                    )
                    currentX += imgSize.width
                }
            }

        case .fitHeight:
            let targetHeight = items.map { $0.image.size.height }.max() ?? 1080
            let scaledSizes = items.map { item -> NSSize in
                let ratio = item.image.size.width / max(1, item.image.size.height)
                return NSSize(width: targetHeight * ratio, height: targetHeight)
            }
            let totalWidth = scaledSizes.reduce(CGFloat(0)) { $0 + $1.width }
            let canvasSize = NSSize(width: totalWidth, height: targetHeight)
            return composeTransparentCanvas(size: canvasSize) { _ in
                var currentX: CGFloat = 0
                for (index, item) in items.enumerated() {
                    let s = scaledSizes[index]
                    item.image.draw(
                        in: NSRect(x: currentX, y: 0, width: s.width, height: s.height),
                        from: .zero,
                        operation: .sourceOver,
                        fraction: 1.0
                    )
                    currentX += s.width
                }
            }
        }
    }

    private static func composeTransparentCanvas(size: NSSize, drawBlock: (CGContext) -> Void) -> NSImage {
        let pixelW = max(1, Int(ceil(size.width)))
        let pixelH = max(1, Int(ceil(size.height)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: size)
        }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.cgContext.clear(CGRect(origin: .zero, size: size))
            drawBlock(ctx.cgContext)
        }
        NSGraphicsContext.restoreGraphicsState()
        let img = NSImage(size: size)
        img.addRepresentation(rep)
        return img
    }

    static func captureWindow(_ info: CapturedWindowInfo) async throws -> NSImage {
        let filter = SCContentFilter(desktopIndependentWindow: info.scWindow)
        let config = SCStreamConfiguration()
        let scale = windowScaleFactor(for: info.frame)
        config.width = max(1, Int((info.frame.width * scale).rounded()))
        config.height = max(1, Int((info.frame.height * scale).rounded()))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = false

        let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    static func captureRegion(_ globalRect: CGRect, on display: SCDisplay) async throws -> NSImage {
        let fullImage = try await captureDisplay(display)
        return try cropRegion(globalRect, from: fullImage, on: display)
    }

    static func cropRegion(_ globalRect: CGRect, from fullImage: NSImage, on display: SCDisplay) throws -> NSImage {
        let displayBounds = display.frame
        let localRect = CGRect(
            x: globalRect.minX - displayBounds.minX,
            y: globalRect.minY - displayBounds.minY,
            width: globalRect.width,
            height: globalRect.height
        ).intersection(CGRect(origin: .zero, size: displayBounds.size))

        guard !localRect.isNull, localRect.width > 1, localRect.height > 1,
              let cgFull = fullImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw CaptureError.captureFailed("유효하지 않은 영역입니다.")
        }

        let scaleX = CGFloat(cgFull.width) / max(1, displayBounds.width)
        let scaleY = CGFloat(cgFull.height) / max(1, displayBounds.height)
        let cropRect = CGRect(
            x: (localRect.minX * scaleX).rounded(),
            y: (localRect.minY * scaleY).rounded(),
            width: max(1, (localRect.width * scaleX).rounded()),
            height: max(1, (localRect.height * scaleY).rounded())
        ).intersection(CGRect(x: 0, y: 0, width: cgFull.width, height: cgFull.height))

        guard let cropped = cgFull.cropping(to: cropRect) else {
            throw CaptureError.captureFailed("이미지 자르기에 실패했습니다.")
        }
        return NSImage(cgImage: cropped, size: NSSize(width: cropped.width, height: cropped.height))
    }

    static func displayPixelSize(for display: SCDisplay) -> (width: Int, height: Int) {
        if let mode = CGDisplayCopyDisplayMode(display.displayID),
           mode.pixelWidth > 0, mode.pixelHeight > 0 {
            return (mode.pixelWidth, mode.pixelHeight)
        }
        let scale = displayScaleFactor(for: display.displayID)
        return (
            max(1, Int((CGFloat(display.width) * scale).rounded())),
            max(1, Int((CGFloat(display.height) * scale).rounded()))
        )
    }

    static func displayScaleFactor(for displayID: CGDirectDisplayID) -> CGFloat {
        if let mode = CGDisplayCopyDisplayMode(displayID),
           mode.width > 0, mode.pixelWidth > 0 {
            return CGFloat(mode.pixelWidth) / CGFloat(mode.width)
        }
        for screen in NSScreen.screens {
            if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
               CGDirectDisplayID(screenNumber.uint32Value) == displayID {
                return screen.backingScaleFactor
            }
        }
        return NSScreen.main?.backingScaleFactor ?? 2.0
    }

    private static func windowScaleFactor(for cgRect: CGRect) -> CGFloat {
        let center = CGPoint(x: cgRect.midX, y: cgRect.midY)
        for screen in NSScreen.screens {
            if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                let displayID = CGDirectDisplayID(screenNumber.uint32Value)
                if CGDisplayBounds(displayID).contains(center) {
                    return displayScaleFactor(for: displayID)
                }
            }
        }
        return NSScreen.main?.backingScaleFactor ?? 2.0
    }
}
