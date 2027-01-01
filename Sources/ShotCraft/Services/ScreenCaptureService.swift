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
    let scWindow: SCWindow?
    let ownerPID: pid_t?
    let windowLayer: Int
    let title: String
    let appName: String
    let frame: CGRect
    var isDetectedModal: Bool = false
    var cornerRadius: CGFloat = 0
}

enum ScreenCaptureService {
    private struct CGWindowMeta {
        let zIndex: Int
        let alpha: Double
        let layer: Int
        let ownerPID: pid_t?
        let ownerName: String
        let title: String
        let bounds: CGRect
    }

    static func hasPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    static func requestPermission() {
        CGRequestScreenCaptureAccess()
    }

    static func shareableContent(onScreenWindowsOnly: Bool = true) async throws -> SCShareableContent {
        guard hasPermission() else {
            requestPermission()
            throw CaptureError.permissionDenied
        }
        return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: onScreenWindowsOnly)
    }

    static func listDisplays() async throws -> [SCDisplay] {
        let content = try await shareableContent()
        return content.displays
    }

    private static func shouldIncludeWindow(
        windowID: CGWindowID,
        ownerPID: pid_t?,
        currentPID: pid_t,
        windowLayer: Int,
        maxCapturableLayer: Int,
        alpha: Double,
        appName: String,
        bundleID: String,
        title: String,
        frame: CGRect,
        displaySizes: [CGSize],
        excludingBundleID: String?
    ) -> Bool {
        guard frame.width > 60, frame.height > 40 else { return false }
        let isOwnFloatingWindow = ownerPID == currentPID
            && windowLayer == Int(CGWindowLevelForKey(.floatingWindow))
        guard isOwnFloatingWindow || (windowLayer >= 0 && windowLayer <= maxCapturableLayer) else {
            return false
        }
        if let bid = excludingBundleID, !bid.isEmpty, bundleID == bid {
            return false
        }
        if alpha <= 0.05 {
            return false
        }
        if appName == "Window Server" || appName == "WindowManager" {
            return false
        }
        if bundleID == "com.apple.dock" && (title == "Dock" || title.isEmpty) {
            return false
        }
        if bundleID == "com.apple.controlcenter" && frame.height <= 44 {
            return false
        }
        let isSystemNotificationOverlay =
            bundleID == "com.apple.notificationcenterui"
            || bundleID == "com.apple.usernotificationui"
            || bundleID == "com.apple.UserNotificationCenter"
            || appName == "Notification Center"
            || appName == "알림 센터"
        if isSystemNotificationOverlay {
            let isFullScreenOverlay = displaySizes.contains { size in
                frame.width >= size.width * 0.9 && frame.height >= size.height * 0.9
            }
            if isFullScreenOverlay {
                return false
            }
        }
        if appName.isEmpty && title.isEmpty {
            return false
        }
        if title == "Wallpaper" || title == "underbelly" || title.hasSuffix("Backstop") {
            return false
        }
        _ = windowID
        return true
    }

    static func listWindows(excludingBundleID: String? = nil) async throws -> [CapturedWindowInfo] {
        // Fetch all windows and intersect with WindowServer's on-screen list so Finder/DMG windows
        // that SCWindow.isOnScreen misreports on Intel macOS 14/15 remain selectable.
        let content = try await shareableContent(onScreenWindowsOnly: false)
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let maxCapturableLayer = Int(CGWindowLevelForKey(.popUpMenuWindow))
        let displaySizes = content.displays.map(\.frame.size)

        // Build front-to-back z-order, alpha, layer & bounds metadata from WindowServer
        let cgList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var windowMeta: [CGWindowID: CGWindowMeta] = [:]
        var cgOrderedIDs: [CGWindowID] = []
        windowMeta.reserveCapacity(cgList.count)
        cgOrderedIDs.reserveCapacity(cgList.count)

        for (index, info) in cgList.enumerated() {
            guard let num = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { continue }
            let alpha = (info[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1.0
            let layer = (info[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber).map { pid_t($0.int32Value) }
            let ownerName = info[kCGWindowOwnerName as String] as? String ?? ""
            let title = info[kCGWindowName as String] as? String ?? ""
            let bounds: CGRect
            if let boundsDict = info[kCGWindowBounds as String] as? [String: Any],
               let parsed = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) {
                bounds = parsed
            } else {
                bounds = .zero
            }
            windowMeta[num] = CGWindowMeta(
                zIndex: index,
                alpha: alpha,
                layer: layer,
                ownerPID: ownerPID,
                ownerName: ownerName,
                title: title,
                bounds: bounds
            )
            cgOrderedIDs.append(num)
        }

        var seenIDs = Set<CGWindowID>()
        var results: [(zIndex: Int, info: CapturedWindowInfo)] = content.windows.compactMap { window in
            let meta = windowMeta[window.windowID]
            if !cgList.isEmpty {
                // Require WindowServer confirmation that the window is on-screen in the current Space
                guard meta != nil else { return nil }
            } else {
                guard window.isOnScreen else { return nil }
            }

            let frame = (window.frame.width > 60 && window.frame.height > 40)
                ? window.frame
                : (meta?.bounds ?? window.frame)
            let appName = {
                let n = window.owningApplication?.applicationName ?? ""
                return n.isEmpty ? (meta?.ownerName ?? "") : n
            }()
            let ownerPID = window.owningApplication?.processID ?? meta?.ownerPID
            let bundleID = window.owningApplication?.bundleIdentifier
                ?? ownerPID.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
                ?? ""
            let title = {
                let t = window.title ?? ""
                return t.isEmpty ? (meta?.title ?? "") : t
            }()
            let alpha = meta?.alpha ?? 1.0

            guard shouldIncludeWindow(
                windowID: window.windowID,
                ownerPID: ownerPID,
                currentPID: currentPID,
                windowLayer: window.windowLayer,
                maxCapturableLayer: maxCapturableLayer,
                alpha: alpha,
                appName: appName,
                bundleID: bundleID,
                title: title,
                frame: frame,
                displaySizes: displaySizes,
                excludingBundleID: excludingBundleID
            ) else {
                return nil
            }

            seenIDs.insert(window.windowID)
            let zIndex = meta?.zIndex ?? Int.max
            let displayTitle = title.isEmpty ? appName : title
            return (
                zIndex: zIndex,
                info: CapturedWindowInfo(
                    id: window.windowID,
                    scWindow: window,
                    ownerPID: ownerPID,
                    windowLayer: window.windowLayer,
                    title: displayTitle,
                    appName: appName,
                    frame: frame
                )
            )
        }

        // Fallback: include on-screen WindowServer windows omitted by SCShareableContent
        // (e.g. Finder DMG / DiskImageMounter windows on some Intel macOS setups).
        for windowID in cgOrderedIDs where !seenIDs.contains(windowID) {
            guard let meta = windowMeta[windowID] else { continue }
            let bundleID = meta.ownerPID.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier } ?? ""
            guard shouldIncludeWindow(
                windowID: windowID,
                ownerPID: meta.ownerPID,
                currentPID: currentPID,
                windowLayer: meta.layer,
                maxCapturableLayer: maxCapturableLayer,
                alpha: meta.alpha,
                appName: meta.ownerName,
                bundleID: bundleID,
                title: meta.title,
                frame: meta.bounds,
                displaySizes: displaySizes,
                excludingBundleID: excludingBundleID
            ) else {
                continue
            }

            let displayTitle = meta.title.isEmpty ? meta.ownerName : meta.title
            results.append((
                zIndex: meta.zIndex,
                info: CapturedWindowInfo(
                    id: windowID,
                    scWindow: nil,
                    ownerPID: meta.ownerPID,
                    windowLayer: meta.layer,
                    title: displayTitle,
                    appName: meta.ownerName,
                    frame: meta.bounds
                )
            ))
        }

        return results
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
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.scalesToFit = true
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

    static func bestMatchingDisplay(for rect: CGRect, in displays: [SCDisplay]) -> SCDisplay? {
        var best: SCDisplay?
        var bestArea: CGFloat = 0
        for display in displays {
            let overlap = display.frame.intersection(rect)
            guard !overlap.isNull, overlap.width > 0, overlap.height > 0 else { continue }
            let area = overlap.width * overlap.height
            if area > bestArea {
                bestArea = area
                best = display
            }
        }
        return best ?? displays.first
    }

    private static func hasVisiblePixels(_ image: CGImage) -> Bool {
        guard image.width > 0, image.height > 0 else { return false }
        let sampleSize = 32
        var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return true
        }
        ctx.interpolationQuality = .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))
        var i = 3
        while i < pixels.count {
            if pixels[i] > 0 {
                return true
            }
            i += 4
        }
        return false
    }

    static func captureWindow(_ info: CapturedWindowInfo, displays: [SCDisplay] = []) async throws -> NSImage {
        guard let scWindow = info.scWindow else {
            throw CaptureError.captureFailed("창 스트림 필터를 생성할 수 없습니다.")
        }

        let fallbackScale = windowScaleFactor(for: info.frame)
        var lastError: Error?

        // Attempt 1 & 2: desktop-independent window capture (first without shadow, then with shadow
        // in case ignoreShadowsSingleWindow causes failures or blank buffers on Intel macOS 14/15).
        for ignoreShadows in [true, false] {
            let filter = SCContentFilter(desktopIndependentWindow: scWindow)
            let filterScale = CGFloat(filter.pointPixelScale)
            let scale = filterScale > 0 ? filterScale : fallbackScale
            let config = SCStreamConfiguration()
            config.width = max(1, Int((info.frame.width * scale).rounded()))
            config.height = max(1, Int((info.frame.height * scale).rounded()))
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.scalesToFit = true
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = ignoreShadows
            config.capturesAudio = false

            do {
                let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                if hasVisiblePixels(cgImage) {
                    return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                }
            } catch {
                lastError = error
            }
        }

        // Attempt 3: display-composited window filter using sourceRect (avoids desktopIndependentWindow
        // compositor issues with Finder/DMG windows on some Intel GPUs).
        let candidateDisplays: [SCDisplay]
        if !displays.isEmpty {
            candidateDisplays = displays
        } else {
            candidateDisplays = (try? await listDisplays()) ?? []
        }

        if let display = bestMatchingDisplay(for: info.frame, in: candidateDisplays) {
            let localRect = CGRect(
                x: info.frame.minX - display.frame.minX,
                y: info.frame.minY - display.frame.minY,
                width: info.frame.width,
                height: info.frame.height
            ).intersection(CGRect(origin: .zero, size: display.frame.size))

            if !localRect.isNull, localRect.width > 1, localRect.height > 1 {
                let filter = SCContentFilter(display: display, including: [scWindow])
                let scale = displayScaleFactor(for: display.displayID)
                let config = SCStreamConfiguration()
                config.sourceRect = localRect
                config.width = max(1, Int((localRect.width * scale).rounded()))
                config.height = max(1, Int((localRect.height * scale).rounded()))
                config.pixelFormat = kCVPixelFormatType_32BGRA
                config.scalesToFit = true
                config.showsCursor = false
                config.capturesAudio = false

                do {
                    let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    if hasVisiblePixels(cgImage) {
                        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
                    }
                } catch {
                    lastError = error
                }
            }
        }

        if let lastError {
            throw lastError
        }
        throw CaptureError.captureFailed("창 이미지를 가져올 수 없습니다.")
    }

    private static func captureWindowIsolatedMask(_ scWindow: SCWindow, frame: CGRect) async -> CGImage? {
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let filterScale = CGFloat(filter.pointPixelScale)
        let scale = filterScale > 0 ? filterScale : windowScaleFactor(for: frame)
        let config = SCStreamConfiguration()
        config.width = max(1, Int((frame.width * scale).rounded()))
        config.height = max(1, Int((frame.height * scale).rounded()))
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.scalesToFit = true
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.capturesAudio = false

        guard let cgImage = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config),
              hasVisiblePixels(cgImage) else {
            return nil
        }
        return cgImage
    }

    private static func applyAlphaMask(from maskImage: CGImage, to colorImage: CGImage) -> CGImage? {
        let width = colorImage.width
        let height = colorImage.height
        guard width > 0, height > 0 else { return nil }

        // Extract mask alpha and boost translucent interior pixels (alpha >= 0.5 -> 1.0)
        // while keeping transparent exterior and anti-aliased rounded corners intact.
        var maskAlpha = [UInt8](repeating: 0, count: width * height * 4)
        let deviceRGB = CGColorSpaceCreateDeviceRGB()
        guard let maskCtx = CGContext(
            data: &maskAlpha,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: deviceRGB,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        let rect = CGRect(x: 0, y: 0, width: width, height: height)
        maskCtx.clear(rect)
        maskCtx.draw(maskImage, in: rect)

        var hasTransparency = false
        var idx = 3
        while idx < maskAlpha.count {
            let a = maskAlpha[idx]
            if a < 250 {
                hasTransparency = true
            }
            // Gently ramp 0..127 -> 0..255 so translucent glass stays fully opaque against editor canvas
            maskAlpha[idx] = a >= 128 ? 255 : a &* 2
            idx += 4
        }
        guard hasTransparency, let boostedMask = maskCtx.makeImage() else {
            return hasTransparency ? nil : colorImage
        }

        let colorSpace = colorImage.colorSpace ?? deviceRGB
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let outCtx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        ) else {
            return nil
        }
        outCtx.clear(rect)
        outCtx.draw(colorImage, in: rect)
        outCtx.setBlendMode(.destinationIn)
        outCtx.draw(boostedMask, in: rect)
        return outCtx.makeImage()
    }

    static func captureWindowWithBackdrop(_ info: CapturedWindowInfo, displays: [SCDisplay] = []) async throws -> NSImage {
        guard let scWindow = info.scWindow else {
            throw CaptureError.captureFailed("창 스트림 필터를 생성할 수 없습니다.")
        }

        let candidateDisplays: [SCDisplay]
        if !displays.isEmpty {
            candidateDisplays = displays
        } else {
            candidateDisplays = (try? await listDisplays()) ?? []
        }
        guard let display = bestMatchingDisplay(for: info.frame, in: candidateDisplays) else {
            throw CaptureError.noDisplayFound
        }

        // Capture isolated window silhouette first (no shadows) for clean corner/alpha masking.
        let maskCG = await captureWindowIsolatedMask(scWindow, frame: info.frame)

        // Place a temporary solid-color backdrop window immediately behind the target window
        // so translucent/vibrancy system alerts sample a clean background instead of underlying windows.
        let backdropWindow: NSWindow = await MainActor.run {
            let primaryHeight = NSScreen.screens.first?.frame.height ?? display.frame.height
            let pad: CGFloat = 12
            let appKitRect = NSRect(
                x: info.frame.minX - pad,
                y: primaryHeight - info.frame.maxY - pad,
                width: info.frame.width + pad * 2,
                height: info.frame.height + pad * 2
            )
            let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let win = NSWindow(
                contentRect: appKitRect,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            win.level = NSWindow.Level(rawValue: max(0, info.windowLayer - 1))
            win.isOpaque = true
            win.hasShadow = false
            win.ignoresMouseEvents = true
            win.backgroundColor = isDark ? NSColor(white: 0.16, alpha: 1.0) : .white
            win.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
            win.orderFrontRegardless()
            return win
        }

        defer {
            Task { @MainActor in
                backdropWindow.orderOut(nil)
            }
        }

        // Give WindowServer a moment to composite the backdrop behind the target alert.
        try? await Task.sleep(nanoseconds: 70_000_000)

        let composited = try await captureRegion(info.frame, on: display)
        guard let compositedCG = composited.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return composited
        }

        if let maskCG, let masked = applyAlphaMask(from: maskCG, to: compositedCG) {
            return NSImage(cgImage: masked, size: NSSize(width: masked.width, height: masked.height))
        }

        return composited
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
