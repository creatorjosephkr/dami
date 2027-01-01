import AppKit
import ScreenCaptureKit
import SwiftUI

final class CaptureOverlayCoordinator {
    private var windows: [NSWindow] = []
    private var regionCompletion: ((CGRect?, NSScreen?) -> Void)?
    private var windowCompletion: ((CapturedWindowInfo?) -> Void)?
    private var hasPushedCursor = false
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var resignActiveObserver: NSObjectProtocol?

    deinit {
        removeEscapeMonitors()
    }

    static let cameraCursor: NSCursor = {
        let size = NSSize(width: 28, height: 24)
        let image = NSImage(size: size)
        image.lockFocus()
        let config = NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        if let sym = NSImage(systemSymbolName: "camera.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(config) {
            let drawRect = NSRect(
                x: (size.width - sym.size.width) / 2,
                y: (size.height - sym.size.height) / 2,
                width: sym.size.width,
                height: sym.size.height
            )
            // White outer glow/border for crisp visibility on dark & light screens
            if let tintedWhite = sym.copy() as? NSImage {
                tintedWhite.lockFocus()
                NSColor.white.set()
                NSRect(origin: .zero, size: tintedWhite.size).fill(using: .sourceAtop)
                tintedWhite.unlockFocus()
                for (dx, dy) in [(-1.2, 0), (1.2, 0), (0, -1.2), (0, 1.2)] {
                    tintedWhite.draw(in: drawRect.offsetBy(dx: dx, dy: dy))
                }
            }
            if let tintedBlack = sym.copy() as? NSImage {
                tintedBlack.lockFocus()
                NSColor.black.set()
                NSRect(origin: .zero, size: tintedBlack.size).fill(using: .sourceAtop)
                tintedBlack.unlockFocus()
                tintedBlack.draw(in: drawRect)
            }
        }
        image.unlockFocus()
        return NSCursor(image: image, hotSpot: NSPoint(x: size.width / 2, y: size.height / 2))
    }()

    static let regionCaptureCursor: NSCursor = {
        let size = NSSize(width: 36, height: 36)
        let hotSpot = NSPoint(x: 10, y: 10)
        let image = NSImage(size: size, flipped: true) { _ in
            let cx = hotSpot.x
            let cy = hotSpot.y

            // Crosshair arms around the exact capture hotspot
            let armPath = NSBezierPath()
            armPath.lineCapStyle = .round
            let innerGap: CGFloat = 3.0
            let outerLen: CGFloat = 9.0
            armPath.move(to: NSPoint(x: cx - outerLen, y: cy))
            armPath.line(to: NSPoint(x: cx - innerGap, y: cy))
            armPath.move(to: NSPoint(x: cx + innerGap, y: cy))
            armPath.line(to: NSPoint(x: cx + outerLen, y: cy))
            armPath.move(to: NSPoint(x: cx, y: cy - outerLen))
            armPath.line(to: NSPoint(x: cx, y: cy - innerGap))
            armPath.move(to: NSPoint(x: cx, y: cy + innerGap))
            armPath.line(to: NSPoint(x: cx, y: cy + outerLen))

            NSColor.white.withAlphaComponent(0.95).setStroke()
            armPath.lineWidth = 3.0
            armPath.stroke()

            NSColor.black.setStroke()
            armPath.lineWidth = 1.2
            armPath.stroke()

            // Center reference point dot at exact hotspot
            let outerDot = NSRect(x: cx - 2.2, y: cy - 2.2, width: 4.4, height: 4.4)
            NSColor.white.setFill()
            NSBezierPath(ovalIn: outerDot).fill()

            let innerDot = NSRect(x: cx - 1.3, y: cy - 1.3, width: 2.6, height: 2.6)
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: innerDot).fill()

            // Camera icon badge at bottom-right of the reference point
            let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .semibold)
            if let sym = NSImage(systemSymbolName: "camera.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                let drawRect = NSRect(
                    x: size.width - sym.size.width - 2.5,
                    y: size.height - sym.size.height - 2.5,
                    width: sym.size.width,
                    height: sym.size.height
                )
                let whiteSym = NSImage(size: sym.size, flipped: false) { r in
                    sym.draw(in: r)
                    NSColor.white.set()
                    r.fill(using: .sourceAtop)
                    return true
                }
                for (dx, dy) in [(-1.1, 0.0), (1.1, 0.0), (0.0, -1.1), (0.0, 1.1)] {
                    whiteSym.draw(in: drawRect.offsetBy(dx: dx, dy: dy))
                }
                let blackSym = NSImage(size: sym.size, flipped: false) { r in
                    sym.draw(in: r)
                    NSColor.black.set()
                    r.fill(using: .sourceAtop)
                    return true
                }
                blackSym.draw(in: drawRect)
            }
            return true
        }
        return NSCursor(image: image, hotSpot: hotSpot)
    }()

    func beginRegionCapture(
        delaySeconds: Int = 0,
        frozenImages: [CGDirectDisplayID: NSImage] = [:],
        completion: @escaping (CGRect?, NSScreen?) -> Void
    ) {
        guard NSApp.modalWindow == nil else {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.modalWindow?.makeKeyAndOrderFront(nil)
            NSSound.beep()
            completion(nil, nil)
            return
        }
        self.regionCompletion = completion
        dismissAll()

        for screen in NSScreen.screens {
            let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                .map { CGDirectDisplayID($0.uint32Value) }
            let frozen = displayID.flatMap { frozenImages[$0] }
            let overlay = RegionOverlayWindow(screen: screen, delaySeconds: delaySeconds, frozenImage: frozen) { [weak self] rect, targetScreen in
                guard let self else { return }
                let cb = self.regionCompletion
                self.regionCompletion = nil
                self.dismissAll()
                cb?(rect, targetScreen)
            }
            overlay.makeKeyAndOrderFront(nil)
            windows.append(overlay)
        }
        if !hasPushedCursor {
            Self.regionCaptureCursor.push()
            hasPushedCursor = true
        }
        NSApp.activate(ignoringOtherApps: true)
        installEscapeMonitors(cancelOnResignActive: true)
    }

    func beginWindowCapture(
        windows list: [CapturedWindowInfo],
        displays: [SCDisplay] = [],
        delaySeconds: Int = 0,
        frozenImages: [CGDirectDisplayID: NSImage] = [:],
        completion: @escaping (CapturedWindowInfo?) -> Void
    ) {
        guard NSApp.modalWindow == nil else {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.modalWindow?.makeKeyAndOrderFront(nil)
            NSSound.beep()
            completion(nil)
            return
        }
        self.windowCompletion = completion
        dismissAll()

        for screen in NSScreen.screens {
            let displayID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                .map { CGDirectDisplayID($0.uint32Value) }
            let frozen = displayID.flatMap { frozenImages[$0] }
            let overlay = WindowPickerOverlayWindow(
                screen: screen,
                windows: list,
                displays: displays,
                frozenImages: frozenImages,
                delaySeconds: delaySeconds,
                frozenImage: frozen
            ) { [weak self] info in
                guard let self else { return }
                let cb = self.windowCompletion
                self.windowCompletion = nil
                self.dismissAll()
                cb?(info)
            }
            // Do not activate the app so transient/floating system panels (e.g. Character Viewer, Spotlight, Control Center) stay visible.
            overlay.orderFrontRegardless()
            windows.append(overlay)
        }
        if !hasPushedCursor {
            Self.cameraCursor.push()
            hasPushedCursor = true
        }
        installEscapeMonitors(cancelOnResignActive: false)
    }

    func cancelActiveCapture() {
        let regionCb = regionCompletion
        let windowCb = windowCompletion
        regionCompletion = nil
        windowCompletion = nil
        dismissAll()
        regionCb?(nil, nil)
        windowCb?(nil)
    }

    private func installEscapeMonitors(cancelOnResignActive: Bool = false) {
        removeEscapeMonitors()
        // Carbon global ESC hotkey works even without Accessibility permission and without activating the app.
        GlobalHotKeyManager.shared.registerEscapeHotKey { [weak self] in
            self?.cancelActiveCapture()
        }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // ESC
                self?.cancelActiveCapture()
                return nil
            }
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // ESC
                DispatchQueue.main.async { [weak self] in
                    self?.cancelActiveCapture()
                }
            }
        }
        if cancelOnResignActive {
            resignActiveObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didResignActiveNotification,
                object: NSApp,
                queue: .main
            ) { [weak self] _ in
                self?.cancelActiveCapture()
            }
        }
    }

    private func removeEscapeMonitors() {
        GlobalHotKeyManager.shared.unregisterEscapeHotKey()
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        if let monitor = globalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalKeyMonitor = nil
        }
        if let observer = resignActiveObserver {
            NotificationCenter.default.removeObserver(observer)
            resignActiveObserver = nil
        }
    }

    private func dismissAll() {
        removeEscapeMonitors()
        for w in windows {
            w.orderOut(nil)
        }
        windows.removeAll()
        if hasPushedCursor {
            NSCursor.pop()
            hasPushedCursor = false
        }
    }
}

private class OverlayBaseWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    init(screen: NSScreen) {
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)
        self.isOpaque = false
        self.backgroundColor = .clear
        self.hasShadow = false
        self.ignoresMouseEvents = false
        self.acceptsMouseMovedEvents = true
        self.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }
}

private final class RegionOverlayWindow: OverlayBaseWindow {
    init(screen: NSScreen, delaySeconds: Int = 0, frozenImage: NSImage? = nil, onFinish: @escaping (CGRect?, NSScreen?) -> Void) {
        super.init(screen: screen)
        let view = RegionSelectionView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            screen: screen,
            delaySeconds: delaySeconds,
            frozenImage: frozenImage,
            onFinish: onFinish
        )
        self.contentView = view
    }
}

private final class RegionSelectionView: NSView {
    private let screenRef: NSScreen
    private let delaySeconds: Int
    private let frozenImage: NSImage?
    private let onFinish: (CGRect?, NSScreen?) -> Void
    private var startPoint: CGPoint?
    private var currentPoint: CGPoint?

    init(frame: NSRect, screen: NSScreen, delaySeconds: Int = 0, frozenImage: NSImage? = nil, onFinish: @escaping (CGRect?, NSScreen?) -> Void) {
        self.screenRef = screen
        self.delaySeconds = delaySeconds
        self.frozenImage = frozenImage
        self.onFinish = onFinish
        super.init(frame: frame)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: CaptureOverlayCoordinator.regionCaptureCursor)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) {
        CaptureOverlayCoordinator.regionCaptureCursor.set()
    }

    override func mouseMoved(with event: NSEvent) {
        CaptureOverlayCoordinator.regionCaptureCursor.set()
    }

    override func draw(_ dirtyRect: NSRect) {
        if let frozenImage {
            frozenImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1.0)
        }
        NSColor.black.withAlphaComponent(0.28).setFill()
        bounds.fill()

        guard let s = startPoint, let c = currentPoint else {
            let hint = delaySeconds > 0
                ? "드래그하여 영역 지정 (지정 후 \(delaySeconds)초 뒤 캡처) · ESC 취소"
                : "드래그하여 영역 지정 · ESC 취소"
            drawHint(hint)
            return
        }

        let rect = CGRect(
            x: min(s.x, c.x),
            y: min(s.y, c.y),
            width: abs(c.x - s.x),
            height: abs(c.y - s.y)
        )

        // Show crisp un-dimmed selection area
        if let frozenImage {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(rect: rect).addClip()
            frozenImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1.0)
            NSGraphicsContext.restoreGraphicsState()
        } else {
            NSGraphicsContext.current?.cgContext.clear(rect)
        }

        // Draw selection border
        NSColor.systemBlue.setStroke()
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 2
        path.stroke()

        // Size badge (actual captured pixel resolution)
        let displayScale: CGFloat = {
            if let num = screenRef.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                return ScreenCaptureService.displayScaleFactor(for: CGDirectDisplayID(num.uint32Value))
            }
            return screenRef.backingScaleFactor
        }()
        let pixelW = Int((rect.width * displayScale).rounded())
        let pixelH = Int((rect.height * displayScale).rounded())
        let label = "\(pixelW) × \(pixelH) px" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.white
        ]
        let size = label.size(withAttributes: attrs)
        let badgeRect = NSRect(x: rect.minX, y: min(bounds.height - size.height - 10, rect.maxY + 8), width: size.width + 14, height: size.height + 6)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: badgeRect, xRadius: 5, yRadius: 5).fill()
        label.draw(at: NSPoint(x: badgeRect.minX + 7, y: badgeRect.minY + 3), withAttributes: attrs)
    }

    private func drawHint(_ text: String) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 16, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let str = text as NSString
        let size = str.size(withAttributes: attrs)
        let rect = NSRect(x: bounds.midX - size.width / 2 - 16, y: bounds.midY - size.height / 2 - 10, width: size.width + 32, height: size.height + 20)
        NSColor.black.withAlphaComponent(0.65).setFill()
        NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
        str.draw(at: NSPoint(x: rect.minX + 16, y: rect.minY + 10), withAttributes: attrs)
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        startPoint = p
        currentPoint = p
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        currentPoint = convert(event.locationInWindow, from: nil)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let s = startPoint, let c = currentPoint else {
            onFinish(nil, nil)
            return
        }
        let local = CGRect(x: min(s.x, c.x), y: min(s.y, c.y), width: abs(c.x - s.x), height: abs(c.y - s.y))
        guard local.width > 4, local.height > 4 else {
            onFinish(nil, nil)
            return
        }

        // Convert AppKit bottom-left to CoreGraphics top-left global coordinates
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screenRef.frame.height
        let screenOrigin = screenRef.frame.origin
        let cgX = screenOrigin.x + local.minX
        let cgY = primaryHeight - (screenOrigin.y + local.maxY)
        let globalCG = CGRect(x: cgX, y: cgY, width: local.width, height: local.height)
        onFinish(globalCG, screenRef)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { // ESC
            onFinish(nil, nil)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onFinish(nil, nil)
    }
}

private final class WindowPickerOverlayWindow: OverlayBaseWindow {
    init(
        screen: NSScreen,
        windows: [CapturedWindowInfo],
        displays: [SCDisplay] = [],
        frozenImages: [CGDirectDisplayID: NSImage] = [:],
        delaySeconds: Int = 0,
        frozenImage: NSImage? = nil,
        onFinish: @escaping (CapturedWindowInfo?) -> Void
    ) {
        super.init(screen: screen)
        let view = WindowPickerView(
            frame: NSRect(origin: .zero, size: screen.frame.size),
            screen: screen,
            windows: windows,
            displays: displays,
            frozenImages: frozenImages,
            delaySeconds: delaySeconds,
            frozenImage: frozenImage,
            onFinish: onFinish
        )
        self.contentView = view
    }
}

private final class WindowPickerView: NSView {
    private let screenRef: NSScreen
    private let windows: [CapturedWindowInfo]
    private let displays: [SCDisplay]
    private let frozenImages: [CGDirectDisplayID: NSImage]
    private let delaySeconds: Int
    private let frozenImage: NSImage?
    private let onFinish: (CapturedWindowInfo?) -> Void
    private var hoveredWindow: CapturedWindowInfo?
    private var hoveredModal: DetectedModal?
    private var lastCGPoint: CGPoint?
    private var modalCache: [CGWindowID: [DetectedModal]] = [:]
    private var pendingDetections = Set<CGWindowID>()
    private var localFlagsMonitor: Any?
    private var globalFlagsMonitor: Any?

    init(
        frame: NSRect,
        screen: NSScreen,
        windows: [CapturedWindowInfo],
        displays: [SCDisplay] = [],
        frozenImages: [CGDirectDisplayID: NSImage] = [:],
        delaySeconds: Int = 0,
        frozenImage: NSImage? = nil,
        onFinish: @escaping (CapturedWindowInfo?) -> Void
    ) {
        self.screenRef = screen
        self.windows = windows
        self.displays = displays
        self.frozenImages = frozenImages
        self.delaySeconds = delaySeconds
        self.frozenImage = frozenImage
        self.onFinish = onFinish
        super.init(frame: frame)
        installFlagsMonitors()
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let m = localFlagsMonitor { NSEvent.removeMonitor(m) }
        if let m = globalFlagsMonitor { NSEvent.removeMonitor(m) }
    }

    private func installFlagsMonitors() {
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.updateHoverForCurrentPoint(optionPressed: event.modifierFlags.contains(.option))
            return event
        }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            DispatchQueue.main.async { [weak self] in
                self?.updateHoverForCurrentPoint(optionPressed: event.modifierFlags.contains(.option))
            }
        }
    }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: CaptureOverlayCoordinator.cameraCursor)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect], owner: self, userInfo: nil))
    }

    override func cursorUpdate(with event: NSEvent) {
        CaptureOverlayCoordinator.cameraCursor.set()
    }

    private func convertToLocalRect(_ cgRect: CGRect) -> NSRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screenRef.frame.height
        let appKitY = primaryHeight - cgRect.maxY
        return NSRect(
            x: cgRect.minX - screenRef.frame.origin.x,
            y: appKitY - screenRef.frame.origin.y,
            width: cgRect.width,
            height: cgRect.height
        )
    }

    private func convertToCGPoint(_ local: NSPoint) -> CGPoint {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screenRef.frame.height
        let gx = screenRef.frame.origin.x + local.x
        let gy = primaryHeight - (screenRef.frame.origin.y + local.y)
        return CGPoint(x: gx, y: gy)
    }

    private func scheduleModalDetectionIfNeeded(for window: CapturedWindowInfo) {
        guard modalCache[window.id] == nil,
              !pendingDetections.contains(window.id),
              !displays.isEmpty,
              let display = ScreenCaptureService.bestMatchingDisplay(for: window.frame, in: displays),
              let snapshot = frozenImages[display.displayID] else {
            return
        }

        // Use the exact intersection with display.frame so coordinates never shift on partially off-screen windows.
        let clippedFrame = window.frame.intersection(display.frame)
        guard !clippedFrame.isNull, clippedFrame.width > 120, clippedFrame.height > 90,
              let cropped = try? ScreenCaptureService.cropRegion(clippedFrame, from: snapshot, on: display),
              let cgCrop = cropped.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return
        }

        let windowID = window.id
        pendingDetections.insert(windowID)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let detected = ModalRegionDetector.detectModals(in: clippedFrame, windowImage: cgCrop)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.pendingDetections.remove(windowID)
                self.modalCache[windowID] = detected
                if self.hoveredWindow?.id == windowID {
                    self.updateHoverForCurrentPoint(optionPressed: NSEvent.modifierFlags.contains(.option))
                }
            }
        }
    }

    private func updateHoverForCurrentPoint(optionPressed: Bool) {
        guard let cgPt = lastCGPoint, let hovered = hoveredWindow else {
            hoveredModal = nil
            needsDisplay = true
            return
        }
        if optionPressed {
            hoveredModal = nil
            needsDisplay = true
            return
        }
        if let modals = modalCache[hovered.id] {
            hoveredModal = ModalRegionDetector.bestModal(containing: cgPt, in: modals)
        } else {
            hoveredModal = nil
        }
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) {
        CaptureOverlayCoordinator.cameraCursor.set()
        let local = convert(event.locationInWindow, from: nil)
        let cgPt = convertToCGPoint(local)
        lastCGPoint = cgPt
        let hit = windows.first { $0.frame.contains(cgPt) }
        hoveredWindow = hit
        if let hit {
            scheduleModalDetectionIfNeeded(for: hit)
        }
        updateHoverForCurrentPoint(optionPressed: event.modifierFlags.contains(.option))
    }

    override func draw(_ dirtyRect: NSRect) {
        if let frozenImage {
            frozenImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1.0)
        }
        NSColor.black.withAlphaComponent(0.18).setFill()
        bounds.fill()

        if let hovered = hoveredWindow {
            let isModal = (hoveredModal != nil)
            let targetFrame = hoveredModal?.rect ?? hovered.frame
            let highlightRadius = isModal ? (hoveredModal?.cornerRadius ?? 0) : 10
            let localRect = convertToLocalRect(targetFrame)
            let path = NSBezierPath(roundedRect: localRect, xRadius: highlightRadius, yRadius: highlightRadius)
            if let frozenImage {
                NSGraphicsContext.saveGraphicsState()
                path.addClip()
                frozenImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1.0)
                NSGraphicsContext.restoreGraphicsState()
            }
            let accentColor: NSColor = isModal ? .systemPurple : .systemBlue
            accentColor.withAlphaComponent(0.16).setFill()
            path.fill()
            accentColor.setStroke()
            path.lineWidth = 3
            path.stroke()

            let titleText: String
            if isModal {
                let displayScale: CGFloat = {
                    if let num = screenRef.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
                        return ScreenCaptureService.displayScaleFactor(for: CGDirectDisplayID(num.uint32Value))
                    }
                    return screenRef.backingScaleFactor
                }()
                let pxW = Int((targetFrame.width * displayScale).rounded())
                let pxH = Int((targetFrame.height * displayScale).rounded())
                titleText = "모달 · \(pxW) × \(pxH) px · ⌥ 전체 창"
            } else {
                titleText = "\(hovered.appName) — \(hovered.title)"
            }
            let title = titleText as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.white
            ]
            let size = title.size(withAttributes: attrs)
            let badgeY: CGFloat = isModal
                ? min(bounds.height - size.height - 16, localRect.maxY + 10)
                : max(12, localRect.midY - size.height / 2 - 6)
            let badge = NSRect(
                x: max(12, min(bounds.width - size.width - 36, localRect.midX - size.width / 2 - 12)),
                y: badgeY,
                width: size.width + 24,
                height: size.height + 12
            )
            NSColor.black.withAlphaComponent(0.78).setFill()
            NSBezierPath(roundedRect: badge, xRadius: 8, yRadius: 8).fill()
            title.draw(at: NSPoint(x: badge.minX + 12, y: badge.minY + 6), withAttributes: attrs)
        }

        if delaySeconds > 0 {
            let hint = "캡처할 창 클릭 (클릭 후 \(delaySeconds)초 뒤 캡처) · ESC 취소" as NSString
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15, weight: .medium),
                .foregroundColor: NSColor.white
            ]
            let size = hint.size(withAttributes: attrs)
            let rect = NSRect(
                x: bounds.midX - size.width / 2 - 16,
                y: bounds.maxY - size.height - 90,
                width: size.width + 32,
                height: size.height + 18
            )
            NSColor.black.withAlphaComponent(0.72).setFill()
            NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10).fill()
            hint.draw(at: NSPoint(x: rect.minX + 16, y: rect.minY + 9), withAttributes: attrs)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let local = convert(event.locationInWindow, from: nil)
        let cgPt = convertToCGPoint(local)
        guard let target = hoveredWindow ?? windows.first(where: { $0.frame.contains(cgPt) }) else {
            onFinish(nil)
            return
        }
        let optionPressed = event.modifierFlags.contains(.option)
        if !optionPressed,
           let modal = hoveredModal ?? modalCache[target.id].flatMap({ ModalRegionDetector.bestModal(containing: cgPt, in: $0) }) {
            let modalInfo = CapturedWindowInfo(
                id: target.id,
                scWindow: nil,
                ownerPID: target.ownerPID,
                windowLayer: target.windowLayer,
                title: "\(target.title) (모달)",
                appName: target.appName,
                frame: modal.rect,
                isDetectedModal: true,
                cornerRadius: modal.cornerRadius
            )
            onFinish(modalInfo)
            return
        }
        onFinish(target)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            onFinish(nil)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onFinish(nil)
    }
}
