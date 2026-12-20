import SwiftUI

struct QuickCaptureBarView: View {
    @ObservedObject var viewModel: EditorViewModel
    let onOpenEditor: () -> Void
    let onOpenSettings: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            // Subtle drag grip handle
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.secondary.opacity(0.65))
                .frame(width: 14, height: 34)
                .help("드래그하여 이동")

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

            Divider()
                .frame(height: 24)
                .padding(.horizontal, 2)

            Button {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.primary.opacity(0.9))
                    .frame(width: 34, height: 34)
                    .background(Color.secondary.opacity(0.18))
                    .cornerRadius(8)
            }
            .buttonStyle(.plain)
            .help("설정")

            Button {
                NSApp.terminate(nil)
            } label: {
                Image(systemName: "power")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.red.opacity(0.9))
                    .frame(width: 34, height: 34)
                    .background(Color.red.opacity(0.14))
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
                Color(nsColor: .windowBackgroundColor)
                WindowDragArea()
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
                .allowsHitTesting(false)
        )
        .cornerRadius(12)
        .fixedSize()
        .preferredColorScheme(.dark)
        .onAppear {
            onOpenEditorBind()
        }
    }

    private func onOpenEditorBind() {
        viewModel.onRequestShowEditor = onOpenEditor
    }

    private func barButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(Color.secondary.opacity(0.18))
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
