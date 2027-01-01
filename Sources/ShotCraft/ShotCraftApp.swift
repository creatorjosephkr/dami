import AppKit
import SwiftUI

private final class FloatingBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    let viewModel = EditorViewModel()
    let barState = FloatingBarState(isExpanded: false)
    private var barExpandedSize: NSSize = NSSize(width: 820, height: 50)
    private var barCollapsedSize: NSSize = NSSize(width: 190, height: 50)
    private var barShrinkWorkItem: DispatchWorkItem?
    private var barExpandFinalizeWorkItem: DispatchWorkItem?
    private var barExpandEndTime: Date = .distantPast
    private var barAnimationGeneration: Int = 0
    private var barLogicalCenterX: CGFloat?
    private var barLogicalCenterY: CGFloat?
    private var isCaptureBarDockedToEditor: Bool = false
    private var wasCaptureBarExpandedBeforeEditor: Bool = true
    private var barDockWorkItem: DispatchWorkItem?
    private var barFollowWorkItem: DispatchWorkItem?
    private var localFlagsMonitor: Any?
    private var globalFlagsMonitor: Any?
    private var isShiftSizeTransition: Bool = false
    var barWindow: NSWindow?
    @Published var isCaptureBarVisible: Bool = false

    private enum BarHorizontalAnchor {
        case leading
        case center
    }
    var editorWindow: NSWindow?
    var openProjectWin: NSWindow?
    var settingsWindow: NSWindow?
    var sponsorWindow: NSWindow?
    var shortcutsHelpWindow: NSWindow?
    var toolsHelpWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let bundleID = Bundle.main.bundleIdentifier {
            let currentPID = ProcessInfo.processInfo.processIdentifier
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != currentPID && !$0.isTerminated }
            if let existing = others.first {
                existing.activate(options: [.activateAllWindows])
                NSApp.terminate(nil)
                return
            }
        }
        NSApp.setActivationPolicy(.regular)
        _ = EmbeddedFontManager.shared
        viewModel.onRequestShowEditor = { [weak self] in
            self?.openEditorWindow()
        }
        viewModel.onRequestHideEditorForCapture = { [weak self] in
            self?.hideEditorWindowForCapture() ?? false
        }
        viewModel.onRequestRestoreEditorAfterCapture = { [weak self] in
            self?.restoreEditorWindowAfterCapture()
        }
        viewModel.onRequestShowOpenProject = { [weak self] in
            self?.openProjectWindow()
        }
        viewModel.onProjectURLChanged = { [weak self] url in
            self?.updateEditorWindowTitle(for: url)
        }
        installModifierKeyMonitors()
        installGlobalCaptureHotKeys()
        let launchMode = AppSettings.shared.model.floatingBarLaunchMode
        if launchMode != .hidden {
            showCaptureBar(launchMode: launchMode)
        } else {
            isCaptureBarVisible = false
        }
        UpdateChecker.shared.checkForUpdates(silent: true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        GlobalHotKeyManager.shared.unregisterAll()
        if let local = localFlagsMonitor {
            NSEvent.removeMonitor(local)
            localFlagsMonitor = nil
        }
        if let global = globalFlagsMonitor {
            NSEvent.removeMonitor(global)
            globalFlagsMonitor = nil
        }
    }

    private func installModifierKeyMonitors() {
        let updateShift: (NSEvent.ModifierFlags) -> Void = { [weak self] flags in
            guard let self else { return }
            let pressed = flags.contains(.shift)
            if self.barState.isShiftPressed != pressed {
                self.isShiftSizeTransition = true
                self.barState.isShiftPressed = pressed
            }
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            Task { @MainActor in
                updateShift(event.modifierFlags)
            }
            return event
        }
        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
            Task { @MainActor in
                updateShift(event.modifierFlags)
            }
        }
    }

    private func installGlobalCaptureHotKeys() {
        GlobalHotKeyManager.shared.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .fullScreenCapture:
                self.viewModel.startFullScreenCaptureFlow(append: false)
            case .regionCapture:
                self.viewModel.startRegionCapture(append: false)
            case .windowCapture:
                self.viewModel.startWindowCapture(append: false)
            }
        }
        GlobalHotKeyManager.shared.registerDefaultHotKeys()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            if url.pathExtension.lowercased() == ProjectService.fileExtension {
                viewModel.openProject(from: url)
                return
            }
        }
    }

    private func updateEditorWindowTitle(for url: URL?) {
        guard let window = editorWindow else { return }
        if let url {
            window.title = "\(url.lastPathComponent) — 담이 (Dami) - Mac OS Screen Shot"
        } else {
            window.title = "담이 (Dami) - Mac OS Screen Shot"
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showCaptureBar()
        }
        return true
    }

    func hideCaptureBar() {
        barShrinkWorkItem?.cancel()
        barShrinkWorkItem = nil
        barExpandFinalizeWorkItem?.cancel()
        barExpandFinalizeWorkItem = nil
        barDockWorkItem?.cancel()
        barDockWorkItem = nil
        barFollowWorkItem?.cancel()
        barFollowWorkItem = nil
        barWindow?.orderOut(nil)
        isCaptureBarVisible = false
    }

    func showCaptureBar(launchMode: FloatingBarLaunchMode? = nil) {
        if let existing = barWindow {
            existing.makeKeyAndOrderFront(nil)
            isCaptureBarVisible = true
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let measureExpanded = NSHostingView(rootView: QuickCaptureBarView(
            viewModel: viewModel,
            barState: FloatingBarState(isExpanded: true),
            onOpenEditor: {},
            onOpenSettings: {}
        ))
        measureExpanded.layoutSubtreeIfNeeded()
        let expandedFit = measureExpanded.fittingSize
        barExpandedSize = NSSize(width: max(320, ceil(expandedFit.width)), height: max(48, ceil(expandedFit.height)))

        let measureCollapsed = NSHostingView(rootView: QuickCaptureBarView(
            viewModel: viewModel,
            barState: FloatingBarState(isExpanded: false),
            onOpenEditor: {},
            onOpenSettings: {}
        ))
        measureCollapsed.layoutSubtreeIfNeeded()
        let collapsedFit = measureCollapsed.fittingSize
        barCollapsedSize = NSSize(width: max(120, ceil(collapsedFit.width)), height: max(48, ceil(collapsedFit.height)))

        let savedModel = AppSettings.shared.model
        let isPinned = savedModel.floatingBarPinned
        let initialExpanded: Bool
        let shouldAutoExpand: Bool
        if let launchMode {
            switch launchMode {
            case .expanded:
                initialExpanded = isPinned ? true : false
                shouldAutoExpand = !isPinned
            case .collapsed:
                initialExpanded = false
                shouldAutoExpand = false
            case .hidden:
                return
            }
        } else {
            initialExpanded = isPinned ? savedModel.floatingBarPinnedExpanded : false
            shouldAutoExpand = !isPinned
        }

        barState.isPinned = isPinned
        barState.isExpanded = initialExpanded
        barState.onToggleRequested = { [weak self] in
            self?.toggleCaptureBarExpansion()
        }
        barState.onPinToggleRequested = { [weak self] in
            self?.toggleCaptureBarPinned()
        }
        barState.onHideRequested = { [weak self] in
            self?.hideCaptureBar()
        }
        barState.onCardSizeChanged = { [weak self] size in
            self?.handleCaptureBarCardSizeChanged(size)
        }
        barState.onUserDragged = { [weak self] in
            self?.isCaptureBarDockedToEditor = false
            self?.barDockWorkItem?.cancel()
            self?.barDockWorkItem = nil
            self?.barFollowWorkItem?.cancel()
            self?.barFollowWorkItem = nil
            if let frame = self?.barWindow?.frame {
                self?.barLogicalCenterX = frame.midX
                self?.barLogicalCenterY = frame.midY
            }
        }
        barState.onUserDragEnded = { [weak self] in
            self?.persistPinnedBarStateIfNeeded()
        }

        let barView = QuickCaptureBarView(
            viewModel: viewModel,
            barState: barState,
            onOpenEditor: { [weak self] in
                self?.openEditorWindow()
            },
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            }
        )
        let hosting = NSHostingView(rootView: barView)
        hosting.sizingOptions = []
        let initialSize = initialExpanded ? barExpandedSize : barCollapsedSize
        hosting.setFrameSize(initialSize)

        let window = FloatingBarPanel(
            contentRect: NSRect(origin: .zero, size: initialSize),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        window.title = "빠른 캡처 바"
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.contentView = hosting

        if isPinned,
           let savedX = savedModel.floatingBarPinnedX,
           let savedY = savedModel.floatingBarPinnedY {
            let clampedOrigin = clampedBarOrigin(NSPoint(x: savedX, y: savedY), size: initialSize)
            window.setFrameOrigin(clampedOrigin)
        } else if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            // Position left edge so the bar lands centered once expanded on launch
            let x = max(vf.minX, vf.midX - barExpandedSize.width / 2)
            let y = vf.maxY - initialSize.height - 28
            window.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            window.center()
        }
        barLogicalCenterX = window.frame.midX
        barLogicalCenterY = window.frame.midY

        barWindow = window
        window.makeKeyAndOrderFront(nil)
        isCaptureBarVisible = true
        NSApp.activate(ignoringOtherApps: true)

        if shouldAutoExpand {
            // Smoothly expand from collapsed state on initial app launch
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                guard let self,
                      self.barWindow != nil,
                      self.isCaptureBarVisible,
                      !self.barState.isPinned,
                      !self.barState.isExpanded else { return }
                self.setCaptureBarExpanded(true, animated: true)
            }
        }
    }

    private func clampedBarOrigin(_ origin: NSPoint, size: NSSize) -> NSPoint {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return origin }
        let targetScreen = screens.first(where: { $0.frame.contains(origin) })
            ?? screens.min(by: { a, b in
                let da = hypot(origin.x - a.visibleFrame.midX, origin.y - a.visibleFrame.midY)
                let db = hypot(origin.x - b.visibleFrame.midX, origin.y - b.visibleFrame.midY)
                return da < db
            })
            ?? NSScreen.main
            ?? screens[0]
        let vf = targetScreen.visibleFrame
        let clampedX = min(max(origin.x, vf.minX), max(vf.minX, vf.maxX - size.width))
        let clampedY = min(max(origin.y, vf.minY), max(vf.minY, vf.maxY - size.height))
        return NSPoint(x: clampedX.rounded(), y: clampedY.rounded())
    }

    private func toggleCaptureBarPinned() {
        let nextPinned = !barState.isPinned
        barState.isPinned = nextPinned
        if nextPinned {
            isCaptureBarDockedToEditor = false
            barDockWorkItem?.cancel()
            barDockWorkItem = nil
            barFollowWorkItem?.cancel()
            barFollowWorkItem = nil
            persistPinnedBarStateIfNeeded()
        } else {
            AppSettings.shared.model.floatingBarPinned = false
        }
    }

    private func persistPinnedBarStateIfNeeded() {
        guard barState.isPinned, let frame = barWindow?.frame else { return }
        var model = AppSettings.shared.model
        model.floatingBarPinned = true
        model.floatingBarPinnedX = Double(frame.origin.x)
        model.floatingBarPinnedY = Double(frame.origin.y)
        model.floatingBarPinnedExpanded = barState.isExpanded
        AppSettings.shared.model = model
    }

    private func toggleCaptureBarExpansion() {
        setCaptureBarExpanded(!barState.isExpanded, animated: true)
        persistPinnedBarStateIfNeeded()
    }

    private func setCaptureBarExpanded(_ expand: Bool, animated: Bool) {
        guard let window = barWindow,
              let hosting = window.contentView else { return }

        barShrinkWorkItem?.cancel()
        barShrinkWorkItem = nil
        barExpandFinalizeWorkItem?.cancel()
        barExpandFinalizeWorkItem = nil
        barAnimationGeneration += 1
        let gen = barAnimationGeneration

        if expand {
            // Widen panel before SwiftUI animation so the expanding bar never clips
            let targetSize = NSSize(
                width: max(window.frame.width, barExpandedSize.width),
                height: max(barExpandedSize.height, barCollapsedSize.height)
            )
            applyCaptureBarWindowSize(targetSize, to: window, hosting: hosting, horizontalAnchor: .leading)

            if animated {
                let expandDuration = 0.42
                barExpandEndTime = Date().addingTimeInterval(expandDuration + 0.06)
                withAnimation(.timingCurve(0.42, 0.0, 0.22, 1.0, duration: expandDuration)) {
                    barState.isExpanded = true
                }
                let finalize = DispatchWorkItem { [weak self] in
                    guard let self,
                          self.barAnimationGeneration == gen,
                          self.barState.isExpanded,
                          let win = self.barWindow,
                          let host = win.contentView else { return }
                    self.barExpandFinalizeWorkItem = nil
                    self.barExpandEndTime = .distantPast
                    // Fit window tightly to the actual rendered card size (no leftover right margin)
                    self.applyCaptureBarWindowSize(self.barExpandedSize, to: win, hosting: host, horizontalAnchor: .leading)
                }
                barExpandFinalizeWorkItem = finalize
                DispatchQueue.main.asyncAfter(deadline: .now() + expandDuration + 0.06, execute: finalize)
            } else {
                barExpandEndTime = .distantPast
                barState.isExpanded = true
                applyCaptureBarWindowSize(barExpandedSize, to: window, hosting: hosting, horizontalAnchor: .leading)
            }
        } else {
            let collapseDuration = 0.34
            if animated {
                withAnimation(.timingCurve(0.42, 0.0, 0.22, 1.0, duration: collapseDuration)) {
                    barState.isExpanded = false
                }
                let work = DispatchWorkItem { [weak self] in
                    guard let self,
                          self.barAnimationGeneration == gen,
                          !self.barState.isExpanded,
                          let win = self.barWindow,
                          let host = win.contentView else { return }
                    self.barShrinkWorkItem = nil
                    self.applyCaptureBarWindowSize(self.barCollapsedSize, to: win, hosting: host, horizontalAnchor: .leading)
                }
                barShrinkWorkItem = work
                DispatchQueue.main.asyncAfter(deadline: .now() + collapseDuration + 0.05, execute: work)
            } else {
                barState.isExpanded = false
                applyCaptureBarWindowSize(barCollapsedSize, to: window, hosting: hosting, horizontalAnchor: .leading)
            }
        }
    }

    private func handleCaptureBarCardSizeChanged(_ size: CGSize) {
        let rounded = NSSize(width: max(120, ceil(size.width)), height: max(48, ceil(size.height)))
        let isShowingShiftNotice = viewModel.canAppendToCurrentCanvas && barState.isShiftPressed
        let useLeadingAnchor = isShiftSizeTransition || isShowingShiftNotice || isCaptureBarDockedToEditor || barState.isPinned
        isShiftSizeTransition = false
        let anchor: BarHorizontalAnchor = useLeadingAnchor ? .leading : .center

        if barState.isExpanded {
            if !isShowingShiftNotice {
                barExpandedSize = rounded
            }
            guard let window = barWindow, let hosting = window.contentView else { return }
            if Date() >= barExpandEndTime && barShrinkWorkItem == nil {
                applyCaptureBarWindowSize(rounded, to: window, hosting: hosting, horizontalAnchor: anchor)
            } else if rounded.width > window.frame.width + 0.5 || rounded.height > window.frame.height + 0.5 {
                applyCaptureBarWindowSize(
                    NSSize(width: max(rounded.width, window.frame.width), height: max(rounded.height, window.frame.height)),
                    to: window,
                    hosting: hosting,
                    horizontalAnchor: .leading
                )
            }
        } else {
            if !isShowingShiftNotice {
                barCollapsedSize = rounded
            }
            if let window = barWindow,
               let hosting = window.contentView,
               barShrinkWorkItem == nil {
                applyCaptureBarWindowSize(rounded, to: window, hosting: hosting, horizontalAnchor: anchor)
            }
        }
    }

    private func applyCaptureBarWindowSize(
        _ rawSize: NSSize,
        to window: NSWindow,
        hosting: NSView,
        horizontalAnchor: BarHorizontalAnchor
    ) {
        let newSize = NSSize(width: ceil(rawSize.width), height: ceil(rawSize.height))
        let oldFrame = window.frame
        guard abs(oldFrame.width - newSize.width) > 0.5 || abs(oldFrame.height - newSize.height) > 0.5 else {
            return
        }

        let anchorCenterX = barLogicalCenterX ?? oldFrame.midX
        let anchorCenterY = barLogicalCenterY ?? oldFrame.midY
        hosting.setFrameSize(newSize)
        var newX: CGFloat
        switch horizontalAnchor {
        case .leading:
            newX = oldFrame.minX
        case .center:
            newX = (anchorCenterX - newSize.width / 2).rounded()
        }
        let newY = (anchorCenterY - newSize.height / 2).rounded()
        if let vf = (window.screen ?? NSScreen.main)?.visibleFrame {
            if newX + newSize.width > vf.maxX {
                newX = max(vf.minX, vf.maxX - newSize.width)
            }
            if newX < vf.minX {
                newX = vf.minX
            }
        }
        let newFrame = NSRect(origin: NSPoint(x: newX, y: newY), size: newSize)
        window.setFrame(newFrame, display: true, animate: false)
        if horizontalAnchor == .leading {
            barLogicalCenterX = newFrame.midX
        }
    }

    func hideEditorWindowForCapture() -> Bool {
        guard let existing = editorWindow, existing.isVisible, !existing.isMiniaturized else {
            return false
        }
        viewModel.isEditorWindowVisible = false
        existing.orderOut(nil)
        return true
    }

    func restoreEditorWindowAfterCapture() {
        guard let existing = editorWindow else { return }
        viewModel.isEditorWindowVisible = true
        existing.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openEditorWindow() {
        viewModel.clearHiddenEditorForCaptureState()
        if let existing = editorWindow {
            let wasVisible = existing.isVisible && viewModel.isEditorWindowVisible
            viewModel.isEditorWindowVisible = true
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if !wasVisible {
                collapseAndDockCaptureBar(to: existing)
            }
            return
        }

        let editorView = MainEditorView(viewModel: viewModel)
            .frame(minWidth: 1200, minHeight: 640)
        let hosting = NSHostingView(rootView: editorView)

        let desiredWidth: CGFloat = 1748
        let desiredHeight: CGFloat = 900
        let visibleFrame = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
        let initialWidth = visibleFrame.map { max(1200, min(desiredWidth, $0.width - 24)) } ?? desiredWidth
        let initialHeight = visibleFrame.map { max(640, min(desiredHeight, $0.height - 36)) } ?? desiredHeight

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: initialWidth, height: initialHeight),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "담이 (Dami) - Mac OS Screen Shot"
        window.isReleasedWhenClosed = false
        window.delegate = self
        let currentTheme = AppSettings.shared.model.appTheme
        window.appearance = NSAppearance(named: currentTheme.nsAppearanceName)
        window.titlebarAppearsTransparent = false
        window.backgroundColor = AppThemePalette.current(currentTheme).headerBackground
        window.contentView = hosting
        window.center()

        editorWindow = window
        viewModel.isEditorWindowVisible = true
        updateEditorWindowTitle(for: viewModel.currentProjectURL)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        collapseAndDockCaptureBar(to: window)
    }

    private func dockedBarOrigin(for editor: NSWindow, barSize: NSSize) -> NSPoint {
        let ef = editor.frame
        let vf = (editor.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let isFullScreen = editor.styleMask.contains(.fullScreen)
        let hasRoomAboveEditor = !isFullScreen && (ef.maxY + 8 + barSize.height <= vf.maxY)

        if hasRoomAboveEditor {
            let x = min(max(ef.minX, vf.minX), vf.maxX - barSize.width)
            let y = ef.maxY + 8
            return NSPoint(x: x.rounded(), y: y.rounded())
        } else {
            // Fullscreen or no vertical space above editor -> screen top-center
            let x = min(max(vf.midX - barSize.width / 2, vf.minX), vf.maxX - barSize.width)
            let y = vf.maxY - barSize.height - 12
            return NSPoint(x: x.rounded(), y: y.rounded())
        }
    }

    private func scheduleDockedCaptureBarFollow() {
        guard !barState.isPinned,
              isCaptureBarDockedToEditor,
              barDockWorkItem == nil,
              let editor = editorWindow,
              editor.isVisible,
              !editor.isMiniaturized,
              barWindow != nil else { return }

        barFollowWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self, weak editor] in
            guard let self,
                  self.isCaptureBarDockedToEditor,
                  let ed = editor,
                  ed.isVisible,
                  !ed.isMiniaturized,
                  let bar = self.barWindow else { return }

            self.barFollowWorkItem = nil
            let targetSize = bar.frame.size
            let targetOrigin = self.dockedBarOrigin(for: ed, barSize: targetSize)
            guard hypot(bar.frame.minX - targetOrigin.x, bar.frame.minY - targetOrigin.y) > 0.5 else {
                return
            }

            let targetFrame = NSRect(origin: targetOrigin, size: targetSize)
            self.barLogicalCenterX = targetFrame.midX
            self.barLogicalCenterY = targetFrame.midY

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.36
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.42, 0.0, 0.22, 1.0)
                bar.animator().setFrame(targetFrame, display: true)
            }
        }
        barFollowWorkItem = work
        // Wait until window stops moving, then gently glide over with ease-in-out
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14, execute: work)
    }

    private func collapseAndDockCaptureBar(to editor: NSWindow) {
        guard barWindow != nil, !barState.isPinned else { return }
        wasCaptureBarExpandedBeforeEditor = barState.isExpanded
        barDockWorkItem?.cancel()
        barDockWorkItem = nil
        barFollowWorkItem?.cancel()
        barFollowWorkItem = nil

        let moveToEditorTopLeft: (Int) -> Void = { [weak self, weak editor] expectedGen in
            guard let self,
                  self.barAnimationGeneration == expectedGen,
                  !self.barState.isExpanded,
                  let bar = self.barWindow,
                  let ed = editor,
                  let host = bar.contentView else { return }

            self.barDockWorkItem = nil
            let targetSize = NSSize(width: ceil(self.barCollapsedSize.width), height: ceil(self.barCollapsedSize.height))
            let targetOrigin = self.dockedBarOrigin(for: ed, barSize: targetSize)

            let targetFrame = NSRect(origin: targetOrigin, size: targetSize)
            host.setFrameSize(targetSize)
            self.barLogicalCenterX = targetFrame.midX
            self.barLogicalCenterY = targetFrame.midY
            self.isCaptureBarDockedToEditor = true

            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.36
                ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.42, 0.0, 0.22, 1.0)
                bar.animator().setFrame(targetFrame, display: true)
            }
        }

        if barState.isExpanded {
            setCaptureBarExpanded(false, animated: true)
            let gen = barAnimationGeneration
            let work = DispatchWorkItem {
                moveToEditorTopLeft(gen)
            }
            barDockWorkItem = work
            // Wait for collapse + shrink animation to complete, then smoothly slide onto editor top-left
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42, execute: work)
        } else {
            let gen = barAnimationGeneration
            moveToEditorTopLeft(gen)
        }
    }

    func openProjectWindow() {
        if let existing = openProjectWin {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let projectView = OpenProjectWindowView(
            viewModel: viewModel,
            onClose: { [weak self] in
                self?.openProjectWin?.close()
            }
        )
        let hosting = NSHostingView(rootView: projectView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 500),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "프로젝트 열기"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: AppSettings.shared.model.appTheme.nsAppearanceName)
        window.contentView = hosting
        window.center()

        openProjectWin = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func positionSettingsWindowBelowCaptureBar(_ window: NSWindow) {
        window.contentView?.layoutSubtreeIfNeeded()
        let winSize = window.frame.size
        guard let bar = barWindow, bar.isVisible else {
            window.center()
            return
        }

        let barFrame = bar.frame
        let vf = (bar.screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let gap: CGFloat = 12
        var x = barFrame.midX - winSize.width / 2
        var y = barFrame.minY - gap - winSize.height

        x = min(max(x, vf.minX + 8), vf.maxX - winSize.width - 8)
        y = min(max(y, vf.minY + 8), vf.maxY - winSize.height - 8)
        window.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }

    func openSettingsWindow() {
        if let existing = settingsWindow {
            existing.contentView = NSHostingView(rootView: SettingsView())
            existing.appearance = NSAppearance(named: AppSettings.shared.model.appTheme.nsAppearanceName)
            positionSettingsWindowBelowCaptureBar(existing)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let settingsView = SettingsView()
        let hosting = NSHostingView(rootView: settingsView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 612, height: 792),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "담이 설정"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.appearance = NSAppearance(named: AppSettings.shared.model.appTheme.nsAppearanceName)
        window.contentView = hosting
        positionSettingsWindowBelowCaptureBar(window)

        settingsWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openAboutPanel() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        let credits = NSAttributedString(
            string: "Mac OS 화면을 예쁘게 캡처하고 예쁘게 꾸미기",
            attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: .medium),
                .foregroundColor: NSColor.labelColor,
                .paragraphStyle: paragraph
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "담이 (Dami)",
            .applicationVersion: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.5.0",
            .credits: credits
        ])
        NSApp.activate(ignoringOtherApps: true)
    }

    func openSponsorWindow() {
        if let existing = sponsorWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let sponsorView = SponsorSheetView()
        let hosting = NSHostingView(rootView: sponsorView)
        let fit = hosting.fittingSize

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: NSSize(width: max(522, fit.width), height: max(420, fit.height))),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "담이 (Dami) 후원하기"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: AppSettings.shared.model.appTheme.nsAppearanceName)
        window.contentView = hosting
        window.center()

        sponsorWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openShortcutsHelpWindow() {
        if let existing = shortcutsHelpWindow {
            existing.appearance = NSAppearance(named: AppSettings.shared.model.appTheme.nsAppearanceName)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let helpView = ShortcutsHelpView { [weak self] in
            self?.shortcutsHelpWindow?.close()
        }
        let hosting = NSHostingView(rootView: helpView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "단축키 안내 — 담이 (Dami)"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: AppSettings.shared.model.appTheme.nsAppearanceName)
        window.contentView = hosting
        window.center()

        shortcutsHelpWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openToolsHelpWindow() {
        if let existing = toolsHelpWindow {
            existing.appearance = NSAppearance(named: AppSettings.shared.model.appTheme.nsAppearanceName)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let helpView = ToolsHelpView { [weak self] in
            self?.toolsHelpWindow?.close()
        }
        let hosting = NSHostingView(rootView: helpView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 660),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "도구 설명 — 담이 (Dami)"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: AppSettings.shared.model.appTheme.nsAppearanceName)
        window.contentView = hosting
        window.center()

        toolsHelpWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === editorWindow {
            let shouldClose = viewModel.confirmCloseEditor()
            if shouldClose {
                viewModel.isEditorWindowVisible = false
            }
            return shouldClose
        }
        return true
    }

    func windowDidMove(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === editorWindow {
            scheduleDockedCaptureBarFollow()
        }
    }

    func windowDidResize(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === editorWindow {
            scheduleDockedCaptureBarFollow()
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === editorWindow {
            scheduleDockedCaptureBarFollow()
        }
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === editorWindow {
            scheduleDockedCaptureBarFollow()
        }
    }

    func windowWillClose(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === settingsWindow {
            AppSettings.shared.floatingBarPreview = nil
        } else if let win = notification.object as? NSWindow, win === editorWindow {
            viewModel.isEditorWindowVisible = false
            isCaptureBarDockedToEditor = false
            barDockWorkItem?.cancel()
            barDockWorkItem = nil
            barFollowWorkItem?.cancel()
            barFollowWorkItem = nil
            if !barState.isPinned && barWindow != nil && wasCaptureBarExpandedBeforeEditor && !barState.isExpanded {
                setCaptureBarExpanded(true, animated: true)
            }
        }
    }
}

@main
struct ShotCraftApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra("담이 (Dami)", systemImage: "camera.viewfinder") {
            Button("전체 화면 캡처") {
                appDelegate.viewModel.startFullScreenCaptureFlow(append: false)
            }
            .keyboardShortcut("3", modifiers: [.control, .shift])
            Button("사각형 영역 캡처") {
                appDelegate.viewModel.startRegionCapture(append: false)
            }
            .keyboardShortcut("4", modifiers: [.control, .shift])
            Button("창 캡처") {
                appDelegate.viewModel.startWindowCapture(append: false)
            }
            .keyboardShortcut("5", modifiers: [.control, .shift])
            Button("빈 캔버스...") {
                appDelegate.openEditorWindow()
                appDelegate.viewModel.requestNewCanvas()
            }
            Button("이미지 가져오기...") {
                appDelegate.openEditorWindow()
                appDelegate.viewModel.importImageLayer(append: true)
            }
            Button("이미지 파일 불러오기...") {
                appDelegate.viewModel.importImageLayer()
            }
            ResizeImageMenuButton(
                viewModel: appDelegate.viewModel,
                onOpenEditor: { appDelegate.openEditorWindow() }
            )
            Divider()
            Button("프로젝트 열기...") {
                appDelegate.viewModel.openProject()
            }
            Button(appDelegate.viewModel.currentProjectURL != nil ? "현재 프로젝트에 저장" : "프로젝트 저장...") {
                appDelegate.viewModel.saveProject()
            }
            Divider()
            Button("클립보드 복사") {
                appDelegate.viewModel.copyToClipboard()
            }
            Button("저장 (PNG/JPG)...") {
                appDelegate.viewModel.saveAs()
            }
            Divider()
            Button("에디터 창 열기") {
                appDelegate.openEditorWindow()
            }
            CaptureBarMenuButton(appDelegate: appDelegate)
            Button("설정...") {
                appDelegate.openSettingsWindow()
            }
            Button("업데이트 확인...") {
                UpdateChecker.shared.checkForUpdates(silent: false)
            }
            Divider()
            Button("앱 종료") {
                if appDelegate.viewModel.confirmCloseEditor() {
                    NSApp.terminate(nil)
                }
            }
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("담이 (Dami)에 관하여") {
                    appDelegate.openAboutPanel()
                }
            }
            CommandGroup(after: .appInfo) {
                Divider()
                Button("개발자 블로그") {
                    if let url = URL(string: "https://blog.naver.com/josephk1010") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("개발자 GitHub 저장소") {
                    if let url = URL(string: "https://github.com/creatorjosephkr/dami") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Button("개발자 후원") {
                    appDelegate.openSponsorWindow()
                }
            }
            CommandGroup(after: .newItem) {
                Button("빈 캔버스...") {
                    appDelegate.openEditorWindow()
                    appDelegate.viewModel.requestNewCanvas()
                }
                .keyboardShortcut("n", modifiers: .command)

                Button("이미지 가져오기...") {
                    appDelegate.openEditorWindow()
                    appDelegate.viewModel.importImageLayer(append: true)
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Button("프로젝트 열기...") {
                    appDelegate.viewModel.openProject()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("프로젝트 저장") {
                    appDelegate.viewModel.saveProject()
                }
                .keyboardShortcut("s", modifiers: [.command, .option])

                Button("다른 이름으로 프로젝트 저장...") {
                    appDelegate.viewModel.saveProjectAs()
                }
                .keyboardShortcut("s", modifiers: [.command, .option, .shift])
            }
            CommandGroup(replacing: .pasteboard) {
                Button("잘라내기") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSText.cut(_:)), to: nil, from: nil)
                    } else if NSApp.keyWindow === appDelegate.editorWindow {
                        appDelegate.viewModel.cutSelectedLayers()
                    }
                }
                .keyboardShortcut("x", modifiers: .command)

                Button("복사") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
                    } else if NSApp.keyWindow === appDelegate.editorWindow {
                        appDelegate.viewModel.copyAction()
                    }
                }
                .keyboardShortcut("c", modifiers: .command)

                Button("붙여넣기") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSText.paste(_:)), to: nil, from: nil)
                    } else if NSApp.keyWindow === appDelegate.editorWindow {
                        appDelegate.viewModel.pasteAction()
                    }
                }
                .keyboardShortcut("v", modifiers: .command)

                Button("복제") {
                    if NSApp.keyWindow === appDelegate.editorWindow,
                       !(NSApp.keyWindow?.firstResponder is NSTextView) {
                        appDelegate.viewModel.duplicateSelectedLayers()
                    }
                }
                .keyboardShortcut("d", modifiers: .command)

                Divider()

                Button("모두 선택") {
                    if NSApp.keyWindow?.firstResponder is NSTextView {
                        NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
                    } else if NSApp.keyWindow === appDelegate.editorWindow {
                        appDelegate.viewModel.selectAllLayers()
                    }
                }
                .keyboardShortcut("a", modifiers: .command)

                Divider()

                ResizeImageMenuButton(
                    viewModel: appDelegate.viewModel,
                    onOpenEditor: { appDelegate.openEditorWindow() }
                )
            }
            CommandGroup(replacing: .help) {
                Button("단축키 안내...") {
                    appDelegate.openShortcutsHelpWindow()
                }
                Button("도구 설명...") {
                    appDelegate.openToolsHelpWindow()
                }
            }
        }
    }
}

private struct ResizeImageMenuButton: View {
    @ObservedObject var viewModel: EditorViewModel
    let onOpenEditor: () -> Void

    var body: some View {
        Button("이미지 크기 조절...") {
            onOpenEditor()
            viewModel.requestResizeImage()
        }
        .disabled(viewModel.document.baseImage == nil)
    }
}

private struct CaptureBarMenuButton: View {
    @ObservedObject var appDelegate: AppDelegate

    var body: some View {
        Button(appDelegate.isCaptureBarVisible ? "플로팅 바 숨기기" : "플로팅 바 표시") {
            if appDelegate.isCaptureBarVisible {
                appDelegate.hideCaptureBar()
            } else {
                appDelegate.showCaptureBar()
            }
        }
    }
}
