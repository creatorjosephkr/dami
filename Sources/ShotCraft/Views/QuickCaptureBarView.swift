import SwiftUI

@MainActor
final class FloatingBarState: ObservableObject {
    @Published var isExpanded: Bool
    @Published var isShiftPressed: Bool = false
    var onToggleRequested: (() -> Void)?
    var onCardSizeChanged: ((CGSize) -> Void)?
    var onUserDragged: (() -> Void)?

    init(isExpanded: Bool = false) {
        self.isExpanded = isExpanded
    }
}

struct QuickCaptureBarView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var barState: FloatingBarState
    @ObservedObject var settings = AppSettings.shared
    @State private var dragHandleRect: CGRect = .zero
    let onOpenEditor: () -> Void
    let onOpenSettings: () -> Void

    private var isExpanded: Bool { barState.isExpanded }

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
                WindowDragArea(onDragged: {
                    barState.onUserDragged?()
                })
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

private struct WindowDragArea: NSViewRepresentable {
    var onHoverChanged: ((Bool) -> Void)? = nil
    var onDragged: (() -> Void)? = nil

    func makeNSView(context: Context) -> DragAreaNSView {
        let view = DragAreaNSView()
        view.onHoverChanged = onHoverChanged
        view.onDragged = onDragged
        return view
    }

    func updateNSView(_ nsView: DragAreaNSView, context: Context) {
        nsView.onHoverChanged = onHoverChanged
        nsView.onDragged = onDragged
    }
}

private final class DragAreaNSView: NSView {
    var onHoverChanged: ((Bool) -> Void)?
    var onDragged: (() -> Void)?
    private var isDragging = false
    private var dragStartMouseLocation: NSPoint = .zero
    private var dragStartWindowOrigin: NSPoint = .zero
    private var trackingAreaRef: NSTrackingArea?

    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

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
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil {
            endDragging()
        }
        super.viewWillMove(toWindow: newWindow)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}
