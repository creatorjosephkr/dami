import SwiftUI

@MainActor
final class FloatingBarState: ObservableObject {
    @Published var isExpanded: Bool
    @Published var isShiftPressed: Bool = false
    @Published var isPinned: Bool
    var onToggleRequested: (() -> Void)?
    var onPinToggleRequested: (() -> Void)?
    var onHideRequested: (() -> Void)?
    var onCardSizeChanged: ((CGSize) -> Void)?
    var onUserDragged: (() -> Void)?
    var onUserDragEnded: (() -> Void)?

    init(isExpanded: Bool = false, isPinned: Bool = false) {
        self.isExpanded = isExpanded
        self.isPinned = isPinned
    }
}

struct QuickCaptureBarView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var barState: FloatingBarState
    @ObservedObject var settings = AppSettings.shared
    @State private var dragHandleRect: CGRect = .zero
    @State private var isHoveringBar: Bool = false
    let onOpenEditor: () -> Void
    let onOpenSettings: () -> Void

    private var isExpanded: Bool { barState.isExpanded }
    private var showControlButtons: Bool { isHoveringBar }

    private var theme: AppThemePalette { .current(settings.model.appTheme) }
    private var barBackgroundOpacity: Double {
        let value = settings.floatingBarPreview?.backgroundOpacity ?? settings.model.floatingBarBackgroundOpacity
        return min(max(value, 0.0), 1.0)
    }
    private var barBorderEnabled: Bool {
        settings.floatingBarPreview?.borderEnabled ?? settings.model.floatingBarBorderEnabled
    }
    private var barBorderWidth: CGFloat {
        let value = settings.floatingBarPreview?.borderWidth ?? settings.model.floatingBarBorderWidth
        return CGFloat(min(max(value, 0.5), 6.0))
    }
    private var barBorderColor: Color {
        (settings.floatingBarPreview?.borderColor ?? settings.model.floatingBarBorderColor).swiftUIColor
    }
    private var outerBorderInset: CGFloat {
        (barBorderEnabled && barBorderWidth > 0) ? barBorderWidth : 0
    }
    private var opaqueButtonBackground: Color {
        theme.isDark
            ? Color(red: 0.24, green: 0.24, blue: 0.27)
            : Color(red: 0.91, green: 0.87, blue: 0.95)
    }

    private var isAppendMode: Bool {
        viewModel.canAppendToCurrentCanvas && barState.isShiftPressed
    }

    private var effectiveAppendMode: Bool {
        viewModel.canAppendToCurrentCanvas && (barState.isShiftPressed || NSEvent.modifierFlags.contains(.shift))
    }

    var body: some View {
        HStack(spacing: 6) {
            dragGripHandle

            collapseToggleButton

            if isAppendMode {
                appendModeNotice
            }

            if isExpanded {
                timerControl
                    .fixedSize()
                    .floatingBarTooltip(
                        viewModel.countdownRemaining != nil
                            ? "클릭하여 타이머 캡처 취소"
                            : "캡처 지연 타이머 설정 (없음 / 3초 / 5초)",
                        id: "timer"
                    )
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.92, anchor: .leading)),
                        removal: .opacity
                    ))
            }

            barButton(
                title: "전체 화면",
                systemImage: "display",
                tooltip: isAppendMode
                    ? "현재 화면에 전체 화면 캡처 추가"
                    : (viewModel.canAppendToCurrentCanvas ? "전체 화면 캡처 (⌃⇧3 · Shift: 현재 화면에 추가)" : "전체 화면 캡처 (⌃⇧3)"),
                tooltipID: "fullscreen",
                iconOnly: !isExpanded
            ) {
                FloatingBarTooltipController.shared.hideAll()
                onOpenEditorBind()
                viewModel.startFullScreenCaptureFlow(append: effectiveAppendMode)
            }

            barButton(
                title: "영역",
                systemImage: "viewfinder",
                tooltip: isAppendMode
                    ? "현재 화면에 영역 캡처 추가"
                    : (viewModel.canAppendToCurrentCanvas ? "선택한 영역을 캡처 (⌃⇧4 · Shift: 현재 화면에 추가)" : "선택한 영역을 캡처 (⌃⇧4)"),
                tooltipID: "region",
                iconOnly: !isExpanded
            ) {
                FloatingBarTooltipController.shared.hideAll()
                onOpenEditorBind()
                viewModel.startRegionCapture(append: effectiveAppendMode)
            }

            barButton(
                title: "창",
                systemImage: "macwindow",
                tooltip: isAppendMode
                    ? "현재 화면에 창 캡처 추가"
                    : (viewModel.canAppendToCurrentCanvas ? "선택한 창을 캡처 (⌃⇧5 · Shift: 현재 화면에 추가)" : "선택한 창을 캡처 (⌃⇧5)"),
                tooltipID: "window",
                iconOnly: !isExpanded
            ) {
                FloatingBarTooltipController.shared.hideAll()
                onOpenEditorBind()
                viewModel.startWindowCapture(append: effectiveAppendMode)
            }

            if isExpanded {
                HStack(spacing: 6) {
                    barButton(
                        title: "이미지 열기",
                        systemImage: "photo",
                        tooltip: isAppendMode
                            ? "현재 화면에 이미지 추가"
                            : (viewModel.canAppendToCurrentCanvas ? "이미지 파일 열기 (Shift: 현재 화면에 추가)" : "이미지 파일 열기"),
                        tooltipID: "importImage"
                    ) {
                        FloatingBarTooltipController.shared.hideAll()
                        onOpenEditorBind()
                        viewModel.importImageLayer(append: effectiveAppendMode)
                    }

                    barButton(
                        title: "클립보드",
                        systemImage: "doc.on.clipboard",
                        tooltip: !viewModel.hasClipboardImage
                            ? "클립보드에 이미지가 없습니다"
                            : (isAppendMode
                                ? "현재 화면에 클립보드 이미지 추가"
                                : (viewModel.canAppendToCurrentCanvas ? "클립보드 이미지로 캔버스 만들기 (Shift: 현재 화면에 추가)" : "클립보드 이미지로 캔버스 만들기")),
                        tooltipID: "clipboardImage",
                        isDisabled: !viewModel.hasClipboardImage
                    ) {
                        FloatingBarTooltipController.shared.hideAll()
                        onOpenEditorBind()
                        viewModel.importClipboardImage(append: effectiveAppendMode)
                    }

                    barButton(
                        title: "빈 캔버스",
                        systemImage: "doc.badge.plus",
                        tooltip: "새 빈 캔버스 만들기 (⌘N)",
                        tooltipID: "newCanvas"
                    ) {
                        FloatingBarTooltipController.shared.hideAll()
                        onOpenEditorBind()
                        viewModel.requestNewCanvas()
                    }

                    barButton(
                        title: "프로젝트 열기",
                        systemImage: "folder",
                        tooltip: "저장된 프로젝트(.dami) 열기",
                        tooltipID: "openProject"
                    ) {
                        FloatingBarTooltipController.shared.hideAll()
                        onOpenEditorBind()
                        viewModel.openProject()
                    }

                    Divider()
                        .frame(height: 24)
                        .padding(.horizontal, 2)

                    barButton(
                        title: "에디터 열기",
                        systemImage: "square.and.pencil",
                        tooltip: "에디터 창 열기",
                        tooltipID: "openEditor"
                    ) {
                        FloatingBarTooltipController.shared.hideAll()
                        onOpenEditorBind()
                        onOpenEditor()
                    }

                    Button {
                        FloatingBarTooltipController.shared.hideAll()
                        onOpenSettings()
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundColor(theme.primaryText)
                            .frame(width: 34, height: 34)
                            .background(theme.buttonBackground)
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                    .floatingBarTooltip("앱 설정 열기", id: "settings")

                    Button {
                        FloatingBarTooltipController.shared.hideAll()
                        if viewModel.confirmCloseEditor() {
                            NSApp.terminate(nil)
                        }
                    } label: {
                        Image(systemName: "power")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(theme.coralAccent)
                            .frame(width: 34, height: 34)
                            .background(
                                ZStack {
                                    opaqueButtonBackground
                                    theme.coralAccent.opacity(0.14)
                                }
                            )
                            .cornerRadius(8)
                    }
                    .buttonStyle(.plain)
                    .floatingBarTooltip("담이 앱 종료", id: "quit")
                }
                .fixedSize()
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .offset(x: -10)),
                    removal: .opacity
                ))
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, isExpanded ? 12 : 8)
        .padding(.vertical, 8)
        .background(
            ZStack {
                theme.barBackground
                    .opacity(barBackgroundOpacity)
                WindowDragArea(
                    excludedTopLeftSize: showControlButtons ? CGSize(width: 44, height: 22) : .zero,
                    onDragged: {
                        barState.onUserDragged?()
                    },
                    onDragEnded: {
                        barState.onUserDragEnded?()
                    }
                )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            Group {
                if barBorderEnabled && barBorderWidth > 0 {
                    RoundedRectangle(cornerRadius: 12 + barBorderWidth)
                        .strokeBorder(barBorderColor.opacity(barBackgroundOpacity), lineWidth: barBorderWidth)
                        .padding(-barBorderWidth)
                        .allowsHitTesting(false)
                }
            }
        )
        .overlay(alignment: .topLeading) {
            HStack(spacing: 3) {
                pinLockButton
                hideBarButton
            }
            .padding(.top, 2)
            .padding(.leading, 2)
        }
        .overlay(
            FloatingBarHoverTracker { hovering in
                isHoveringBar = hovering
            }
        )
        .padding(outerBorderInset)
        .coordinateSpace(name: "floatingBar")
        .fixedSize()
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        barState.onCardSizeChanged?(geo.size)
                    }
                    .onChange(of: geo.size) { _, newSize in
                        barState.onCardSizeChanged?(newSize)
                    }
            }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
        .onAppear {
            onOpenEditorBind()
            viewModel.refreshClipboardImageState(force: true)
        }
        .onDisappear {
            FloatingBarTooltipController.shared.hideAll()
        }
    }

    private var dragGripHandle: some View {
        ZStack {
            opaqueButtonBackground
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.secondaryText)
            WindowDragArea(
                excludedTopLeftSize: showControlButtons ? CGSize(width: 38, height: 14) : .zero,
                onHoverChanged: { hovering in
                    if hovering {
                        FloatingBarTooltipController.shared.show(
                            text: "드래그하여 플로팅 바 이동",
                            id: "drag",
                            localRect: dragHandleRect
                        )
                    } else {
                        FloatingBarTooltipController.shared.hide(ifMatching: "drag")
                    }
                },
                onDragged: {
                    barState.onUserDragged?()
                },
                onDragEnded: {
                    barState.onUserDragEnded?()
                }
            )
        }
        .frame(width: 24, height: 34)
        .cornerRadius(8)
        .contentShape(Rectangle())
        .background(
            GeometryReader { geo in
                Color.clear
                    .onAppear {
                        dragHandleRect = geo.frame(in: .named("floatingBar"))
                    }
                    .onChange(of: geo.frame(in: .named("floatingBar"))) { _, newRect in
                        dragHandleRect = newRect
                    }
            }
        )
    }

    private var pinLockButton: some View {
        Button {
            FloatingBarTooltipController.shared.hideAll()
            barState.onPinToggleRequested?()
        } label: {
            Image(systemName: barState.isPinned ? "lock.fill" : "lock.open.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(barState.isPinned ? .white : theme.primaryText)
                .frame(width: 18, height: 18)
                .background(
                    Circle()
                        .fill(barState.isPinned ? theme.accent : opaqueButtonBackground)
                )
                .overlay(
                    Circle()
                        .strokeBorder(
                            barState.isPinned ? Color.white.opacity(0.35) : theme.border,
                            lineWidth: 1
                        )
                )
                .shadow(color: Color.black.opacity(0.22), radius: 2, x: 0, y: 1)
        }
        .buttonStyle(.plain)
        .floatingBarTooltip(
            barState.isPinned ? "플로팅 바 화면 고정 해제" : "현재 위치와 상태로 플로팅 바 고정",
            id: "pinBar"
        )
        .opacity(showControlButtons ? 1.0 : 0.0)
        .scaleEffect(showControlButtons ? 1.0 : 0.85)
        .allowsHitTesting(showControlButtons)
        .animation(.easeInOut(duration: 0.22), value: showControlButtons)
    }

    private var hideBarButton: some View {
        Button {
            FloatingBarTooltipController.shared.hideAll()
            barState.onHideRequested?()
        } label: {
            Image(systemName: "eye.slash")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundColor(theme.primaryText)
                .frame(width: 18, height: 18)
                .background(
                    Circle()
                        .fill(opaqueButtonBackground)
                )
                .overlay(
                    Circle()
                        .strokeBorder(theme.border, lineWidth: 1)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 2, x: 0, y: 1)
        }
        .buttonStyle(.plain)
        .floatingBarTooltip("플로팅 바 숨기기", id: "hideBar")
        .opacity(showControlButtons ? 1.0 : 0.0)
        .scaleEffect(showControlButtons ? 1.0 : 0.85)
        .allowsHitTesting(showControlButtons)
        .animation(.easeInOut(duration: 0.22), value: showControlButtons)
    }

    private var collapseToggleButton: some View {
        Button {
            FloatingBarTooltipController.shared.hideAll()
            barState.onToggleRequested?()
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.secondaryText)
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                .frame(width: 24, height: 34)
                .background(theme.buttonBackground)
                .cornerRadius(8)
        }
        .buttonStyle(.plain)
        .floatingBarTooltip(isExpanded ? "플로팅 바 접기" : "플로팅 바 펼치기", id: "toggleExpand")
    }

    private var appendModeNotice: some View {
        HStack(spacing: 4) {
            Image(systemName: "plus.rectangle.on.rectangle")
                .font(.system(size: 11, weight: .semibold))
            Text("현재 화면에 캡처하여 추가")
                .font(.system(size: 11.5, weight: .semibold))
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundColor(.white)
        .padding(.horizontal, 9)
        .frame(height: 34)
        .background(theme.accent)
        .cornerRadius(8)
        .fixedSize()
    }

    private func onOpenEditorBind() {
        viewModel.onRequestShowEditor = onOpenEditor
    }

    @ViewBuilder
    private var timerControl: some View {
        if let remaining = viewModel.countdownRemaining {
            Button {
                viewModel.cancelCountdown()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Text("\(remaining)초")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                }
                .foregroundColor(theme.coralAccent)
                .frame(width: 78, height: 34)
                .background(
                    ZStack {
                        opaqueButtonBackground
                        theme.coralAccent.opacity(0.16)
                    }
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(theme.coralAccent.opacity(0.5), lineWidth: 1)
                )
                .cornerRadius(8)
            }
            .buttonStyle(.plain)
        } else {
            let isActive = viewModel.captureDelay != .none
            Menu {
                ForEach(CaptureDelayOption.allCases) { option in
                    Button {
                        viewModel.captureDelay = option
                    } label: {
                        if viewModel.captureDelay == option {
                            Label(option.menuTitle, systemImage: "checkmark")
                        } else {
                            Text(option.menuTitle)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "timer")
                        .font(.system(size: 13, weight: .medium))
                    Text(viewModel.captureDelay.shortLabel)
                        .font(.system(size: 12, weight: isActive ? .semibold : .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .opacity(0.75)
                }
                .foregroundColor(isActive ? theme.accent : theme.primaryText)
                .frame(width: 78, height: 34)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .frame(width: 78, height: 34)
            .background(
                ZStack {
                    opaqueButtonBackground
                    if isActive {
                        theme.accent.opacity(0.16)
                    }
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .stroke(isActive ? theme.accent.opacity(0.55) : Color.clear, lineWidth: 1)
                    .allowsHitTesting(false)
            )
            .cornerRadius(8)
        }
    }

    private func barButton(
        title: String,
        systemImage: String,
        tooltip: String,
        tooltipID: String,
        iconOnly: Bool = false,
        isDisabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: iconOnly ? 0 : 6) {
                Image(systemName: systemImage)
                    .font(.system(size: iconOnly ? 15 : 14, weight: .medium))
                    .frame(width: iconOnly ? 34 : nil, height: 34)
                if !iconOnly {
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, iconOnly ? 0 : 10)
            .frame(height: 34)
            .foregroundColor(isDisabled ? theme.secondaryText.opacity(0.45) : theme.primaryText)
            .background(isDisabled ? theme.buttonBackground.opacity(0.45) : theme.buttonBackground)
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .fixedSize()
        .floatingBarTooltip(tooltip, id: tooltipID)
    }
}

@MainActor
private final class FloatingBarTooltipController {
    static let shared = FloatingBarTooltipController()

    private var panel: NSPanel?
    private var activeID: String?

    func show(text: String, id: String, localRect: CGRect) {
        guard let barWindow = NSApp.windows.first(where: { $0.title == "빠른 캡처 바" && $0.isVisible }) else {
            return
        }
        activeID = id

        let barFrame = barWindow.frame
        let buttonScreenRect = NSRect(
            x: barFrame.minX + localRect.minX,
            y: barFrame.maxY - localRect.maxY,
            width: localRect.width,
            height: localRect.height
        )

        let tooltipView = Text(text)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color(nsColor: NSColor(srgbRed: 0.11, green: 0.11, blue: 0.14, alpha: 0.94)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(Color.white.opacity(0.16), lineWidth: 1)
                    )
            )
            .fixedSize()

        let hosting = NSHostingView(rootView: tooltipView)
        let size = hosting.fittingSize
        hosting.setFrameSize(size)

        let p: NSPanel
        if let existing = panel {
            p = existing
            p.contentView = hosting
        } else {
            p = NSPanel(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.ignoresMouseEvents = true
            p.hidesOnDeactivate = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            p.contentView = hosting
            panel = p
        }

        let visibleFrame = (barWindow.screen ?? NSScreen.main)?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        let isOnRightSide = buttonScreenRect.midX > barFrame.midX
        var x: CGFloat
        if isOnRightSide {
            // Right-side button: place tooltip extending toward the left
            x = buttonScreenRect.maxX - size.width
            if x < visibleFrame.minX + 8 {
                x = buttonScreenRect.minX
            }
        } else {
            // Left-side button: place tooltip extending toward the right
            x = buttonScreenRect.minX
            if x + size.width > visibleFrame.maxX - 8 {
                x = buttonScreenRect.maxX - size.width
            }
        }
        x = min(max(x, visibleFrame.minX + 8), visibleFrame.maxX - size.width - 8)

        var y = barFrame.minY - size.height - 6
        if y < visibleFrame.minY + 8 {
            y = barFrame.maxY + 6
        }

        p.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
        p.orderFront(nil)
    }

    func hide(ifMatching id: String) {
        guard activeID == id else { return }
        hideAll()
    }

    func hideAll() {
        activeID = nil
        panel?.orderOut(nil)
    }
}

private struct FloatingBarTooltipModifier: ViewModifier {
    let text: String
    let id: String
    @State private var buttonRect: CGRect = .zero
    @State private var isHovering: Bool = false

    func body(content: Content) -> some View {
        content
            .background(
                GeometryReader { geo in
                    Color.clear
                        .onAppear {
                            buttonRect = geo.frame(in: .named("floatingBar"))
                        }
                        .onChange(of: geo.frame(in: .named("floatingBar"))) { _, newRect in
                            buttonRect = newRect
                        }
                }
            )
            .onHover { hovering in
                isHovering = hovering
                if hovering {
                    FloatingBarTooltipController.shared.show(text: text, id: id, localRect: buttonRect)
                } else {
                    FloatingBarTooltipController.shared.hide(ifMatching: id)
                }
            }
            .onChange(of: text) { _, newText in
                if isHovering {
                    FloatingBarTooltipController.shared.show(text: newText, id: id, localRect: buttonRect)
                }
            }
    }
}

private extension View {
    func floatingBarTooltip(_ text: String, id: String) -> some View {
        modifier(FloatingBarTooltipModifier(text: text, id: id))
    }
}

private struct FloatingBarHoverTracker: NSViewRepresentable {
    var onHoverChanged: (Bool) -> Void

    func makeNSView(context: Context) -> HoverTrackingNSView {
        let view = HoverTrackingNSView()
        view.onHoverChanged = onHoverChanged
        return view
    }

    func updateNSView(_ nsView: HoverTrackingNSView, context: Context) {
        nsView.onHoverChanged = onHoverChanged
    }
}

private final class HoverTrackingNSView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    private var trackingAreaRef: NSTrackingArea?
    private var isCurrentlyHovered = false

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
        syncHoverState()
    }

    override func mouseEntered(with event: NSEvent) {
        setHovered(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHovered(false)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            setHovered(false)
        }
        super.viewWillMove(toWindow: newWindow)
    }

    private func syncHoverState() {
        guard let window else {
            setHovered(false)
            return
        }
        let mouseInWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let mouseInView = convert(mouseInWindow, from: nil)
        setHovered(bounds.contains(mouseInView))
    }

    private func setHovered(_ hovered: Bool) {
        guard isCurrentlyHovered != hovered else { return }
        isCurrentlyHovered = hovered
        DispatchQueue.main.async { [weak self] in
            self?.onHoverChanged?(hovered)
        }
    }
}

private struct WindowDragArea: NSViewRepresentable {
    var excludedTopLeftSize: CGSize = .zero
    var onHoverChanged: ((Bool) -> Void)? = nil
    var onDragged: (() -> Void)? = nil
    var onDragEnded: (() -> Void)? = nil

    func makeNSView(context: Context) -> DragAreaNSView {
        let view = DragAreaNSView()
        view.excludedTopLeftSize = excludedTopLeftSize
        view.onHoverChanged = onHoverChanged
        view.onDragged = onDragged
        view.onDragEnded = onDragEnded
        return view
    }

    func updateNSView(_ nsView: DragAreaNSView, context: Context) {
        let exclusionChanged = nsView.excludedTopLeftSize != excludedTopLeftSize
        nsView.excludedTopLeftSize = excludedTopLeftSize
        nsView.onHoverChanged = onHoverChanged
        nsView.onDragged = onDragged
        nsView.onDragEnded = onDragEnded
        if exclusionChanged {
            nsView.window?.invalidateCursorRects(for: nsView)
        }
    }
}

private final class DragAreaNSView: NSView {
    var excludedTopLeftSize: CGSize = .zero
    var onHoverChanged: ((Bool) -> Void)?
    var onDragged: (() -> Void)?
    var onDragEnded: (() -> Void)?
    private var isDragging = false
    private var dragStartMouseLocation: NSPoint = .zero
    private var dragStartWindowOrigin: NSPoint = .zero
    private var trackingAreaRef: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var excludedTopLeftRect: NSRect {
        guard excludedTopLeftSize.width > 0, excludedTopLeftSize.height > 0 else { return .zero }
        return NSRect(
            x: 0,
            y: max(0, bounds.height - excludedTopLeftSize.height),
            width: excludedTopLeftSize.width,
            height: excludedTopLeftSize.height
        )
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let localPoint = convert(point, from: superview)
        if !excludedTopLeftRect.isEmpty && excludedTopLeftRect.contains(localPoint) {
            return nil
        }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    override func mouseEntered(with event: NSEvent) {
        guard !isDragging else { return }
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        guard !isDragging else { return }
        onHoverChanged?(false)
    }

    override func mouseDown(with event: NSEvent) {
        FloatingBarTooltipController.shared.hideAll()
        onHoverChanged?(false)
        guard let window else { return }
        isDragging = true
        dragStartMouseLocation = NSEvent.mouseLocation
        dragStartWindowOrigin = window.frame.origin
        NSCursor.closedHand.push()
    }

    override func mouseDragged(with event: NSEvent) {
        guard isDragging, let window else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - dragStartMouseLocation.x
        let dy = current.y - dragStartMouseLocation.y
        window.setFrameOrigin(NSPoint(
            x: dragStartWindowOrigin.x + dx,
            y: dragStartWindowOrigin.y + dy
        ))
        onDragged?()
    }

    override func mouseUp(with event: NSEvent) {
        endDragging()
    }

    private func endDragging() {
        guard isDragging else { return }
        isDragging = false
        NSCursor.pop()
        window?.invalidateCursorRects(for: self)
        onDragEnded?()
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            endDragging()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func resetCursorRects() {
        let excluded = excludedTopLeftRect
        guard !excluded.isEmpty else {
            addCursorRect(bounds, cursor: .openHand)
            return
        }
        let bottomRect = NSRect(
            x: bounds.minX,
            y: bounds.minY,
            width: bounds.width,
            height: max(0, excluded.minY - bounds.minY)
        )
        if bottomRect.width > 0 && bottomRect.height > 0 {
            addCursorRect(bottomRect, cursor: .openHand)
        }
        let rightTopRect = NSRect(
            x: excluded.maxX,
            y: excluded.minY,
            width: max(0, bounds.maxX - excluded.maxX),
            height: max(0, bounds.maxY - excluded.minY)
        )
        if rightTopRect.width > 0 && rightTopRect.height > 0 {
            addCursorRect(rightTopRect, cursor: .openHand)
        }
    }
}
