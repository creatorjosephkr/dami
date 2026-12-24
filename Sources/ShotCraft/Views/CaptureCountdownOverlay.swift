import AppKit
import SwiftUI

@MainActor
final class CaptureCountdownOverlayController {
    private final class State: ObservableObject {
        @Published var remaining: Int
        @Published var label: String

        init(remaining: Int, label: String) {
            self.remaining = remaining
            self.label = label
        }
    }

    private var panel: NSPanel?
    private var state: State?
    private var localKeyMonitor: Any?
    private var globalKeyMonitor: Any?
    private var onCancel: (() -> Void)?

    func show(seconds: Int, label: String, on screen: NSScreen?, onCancel: @escaping () -> Void) {
        dismiss()

        let overlayState = State(remaining: seconds, label: label)
        self.state = overlayState
        self.onCancel = onCancel

        let contentView = CountdownHUDView(state: overlayState) { [weak self] in
            self?.triggerCancel()
        }
        let hosting = NSHostingView(rootView: contentView)
        let fit = hosting.fittingSize
        let size = NSSize(width: max(180, fit.width), height: max(124, fit.height))
        hosting.setFrameSize(size)

        let window = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)) + 1)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.contentView = hosting

        let targetScreen = screen ?? NSScreen.main ?? NSScreen.screens.first
        if let vf = targetScreen?.visibleFrame {
            let x = vf.midX - size.width / 2
            let y = vf.maxY - size.height - 96
            window.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            window.center()
        }

        window.orderFrontRegardless()
        self.panel = window

        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // ESC
                self?.triggerCancel()
                return nil
            }
            return event
        }
        globalKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { // ESC
                Task { @MainActor [weak self] in
                    self?.triggerCancel()
                }
            }
        }
    }

    func update(remaining: Int) {
        state?.remaining = remaining
    }

    func dismiss() {
        if let monitor = localKeyMonitor {
            NSEvent.removeMonitor(monitor)
            localKeyMonitor = nil
        }
        if let monitor = globalKeyMonitor {
            NSEvent.removeMonitor(monitor)
            globalKeyMonitor = nil
        }
        panel?.orderOut(nil)
        panel = nil
        state = nil
        onCancel = nil
    }

    private func triggerCancel() {
        let cb = onCancel
        dismiss()
        cb?()
    }

    private struct CountdownHUDView: View {
        @ObservedObject var state: State
        let onCancel: () -> Void

        var body: some View {
            VStack(spacing: 6) {
                Text(state.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white.opacity(0.85))

                Text("\(state.remaining)")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .frame(height: 50)

                Button(action: onCancel) {
                    Text("ESC 취소")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.16))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 14)
            .frame(minWidth: 180)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(0.78))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 1)
            )
        }
    }
}
