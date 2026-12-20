import SwiftUI

struct QuickCaptureBarView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject var settings = AppSettings.shared
    let onOpenEditor: () -> Void
    let onOpenSettings: () -> Void

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    var body: some View {
        HStack(spacing: 6) {
            // Subtle drag grip handle
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(theme.secondaryText.opacity(0.8))
                .frame(width: 14, height: 34)
                .help("드래그하여 이동")

            timerControl

            barButton(title: "전체 화면", systemImage: "display") {
                onOpenEditorBind()
                viewModel.startFullScreenCaptureFlow(append: false)
            }

            barButton(title: "영역", systemImage: "viewfinder") {
                onOpenEditorBind()
                viewModel.startRegionCapture(append: false)
            }

            barButton(title: "창", systemImage: "macwindow") {
                onOpenEditorBind()
                viewModel.startWindowCapture(append: false)
            }

            barButton(title: "이미지 열기", systemImage: "photo") {
                onOpenEditorBind()
                viewModel.importImageLayer()
            }

            Divider()
                .frame(height: 24)
                .padding(.horizontal, 2)

            barButton(title: "에디터 열기", systemImage: "square.and.pencil") {
                onOpenEditorBind()
                onOpenEditor()
            }

            Button {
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
            .help("설정")

            Button {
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
            .help("앱 종료")
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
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
            .help("클릭하여 타이머 캡처 취소")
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
            .help("캡처 지연 타이머 (없음 / 3초 / 5초)")
        }
    }

    private func barButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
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
        window?.performDrag(with: event)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}
