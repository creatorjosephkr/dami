import SwiftUI

struct QuickCaptureBarView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings = AppSettings.shared
    let onOpenEditor: () -> Void
    let onOpenSettings: () -> Void

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    private var isAppendMode: Bool { viewModel.isAppendCaptureMode }

    var body: some View {
        HStack(spacing: 6) {
            // Subtle drag grip handle
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.secondaryText.opacity(0.8))
                .frame(width: 14, height: 34)
                .floatingBarTooltip("드래그하여 플로팅 바 이동", id: "drag")

            timerControl
                .floatingBarTooltip(
                    viewModel.countdownRemaining != nil
                        ? "클릭하여 타이머 캡처 취소"
                        : "캡처 지연 타이머 설정 (없음 / 3초 / 5초)",
                    id: "timer"
                )

            barButton(
                title: "전체 화면",
                systemImage: "display",
                tooltip: isAppendMode ? "현재 화면에 전체 화면 캡처 추가" : "전체 화면 캡처",
                tooltipID: "fullscreen"
            ) {
                FloatingBarTooltipController.shared.hideAll()
                onOpenEditorBind()
                viewModel.startFullScreenCaptureFlow(append: isAppendMode)
            }

            barButton(
                title: "영역",
                systemImage: "viewfinder",
                tooltip: isAppendMode ? "현재 화면에 영역 캡처 추가" : "선택한 영역을 캡처",
                tooltipID: "region"
            ) {
                FloatingBarTooltipController.shared.hideAll()
                onOpenEditorBind()
                viewModel.startRegionCapture(append: isAppendMode)
            }

            barButton(
                title: "창",
                systemImage: "macwindow",
                tooltip: isAppendMode ? "현재 화면에 창 캡처 추가" : "선택한 창을 캡처",
                tooltipID: "window"
            ) {
                FloatingBarTooltipController.shared.hideAll()
                onOpenEditorBind()
                viewModel.startWindowCapture(append: isAppendMode)
            }

            barButton(
                title: "이미지 열기",
                systemImage: "photo",
                tooltip: isAppendMode ? "현재 화면에 이미지 추가" : "이미지 파일 열기",
                tooltipID: "importImage"
            ) {
                FloatingBarTooltipController.shared.hideAll()
                onOpenEditorBind()
                viewModel.importImageLayer()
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
                    .background(theme.coralAccent.opacity(0.14))
                    .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .floatingBarTooltip("담이 앱 종료", id: "quit")
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .coordinateSpace(name: "floatingBar")
        .background(
            ZStack {
                theme.barBackground
                WindowDragArea()
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(theme.border, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .cornerRadius(12)
        .fixedSize()
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
        .onAppear {
            onOpenEditorBind()
        }
        .onDisappear {
            FloatingBarTooltipController.shared.hideAll()
        }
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
                .background(theme.coralAccent.opacity(0.16))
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
                .background(isActive ? theme.accent.opacity(0.16) : theme.buttonBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isActive ? theme.accent.opacity(0.55) : Color.clear, lineWidth: 1)
                )
                .cornerRadius(8)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private func barButton(
        title: String,
        systemImage: String,
        tooltip: String,
        tooltipID: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundColor(theme.primaryText)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(theme.buttonBackground)
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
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
    func makeNSView(context: Context) -> NSView {
        let view = DragAreaNSView()
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

private final class DragAreaNSView: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        FloatingBarTooltipController.shared.hideAll()
        window?.performDrag(with: event)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}
