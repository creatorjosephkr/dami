import AppKit
import SwiftUI

private final class FloatingBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    let viewModel = EditorViewModel()
    var barWindow: NSWindow?
    var editorWindow: NSWindow?
    var settingsWindow: NSWindow?
    var sponsorWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        _ = EmbeddedFontManager.shared
        viewModel.onRequestShowEditor = { [weak self] in
            self?.openEditorWindow()
        }
        viewModel.onProjectURLChanged = { [weak self] url in
            self?.updateEditorWindowTitle(for: url)
        }
        showCaptureBar()
        UpdateChecker.shared.checkForUpdates(silent: true)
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

    func showCaptureBar() {
        if let existing = barWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let barView = QuickCaptureBarView(
            viewModel: viewModel,
            onOpenEditor: { [weak self] in
                self?.openEditorWindow()
            },
            onOpenSettings: { [weak self] in
                self?.openSettingsWindow()
            }
        )
        let hosting = NSHostingView(rootView: barView)
        let fit = hosting.fittingSize
        let barSize = NSSize(width: max(320, fit.width), height: max(48, fit.height))
        hosting.setFrameSize(barSize)

        let window = FloatingBarPanel(
            contentRect: NSRect(origin: .zero, size: barSize),
            styleMask: [.nonactivatingPanel, .borderless],
            backing: .buffered,
            defer: false
        )
        window.title = "빠른 캡처 바"
        window.hidesOnDeactivate = false
        window.isMovableByWindowBackground = true
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.contentView = hosting

        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let vf = screen.visibleFrame
            let x = vf.midX - barSize.width / 2
            let y = vf.maxY - barSize.height - 28
            window.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            window.center()
        }

        barWindow = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func openEditorWindow() {
        if let existing = editorWindow {
            viewModel.isEditorWindowVisible = true
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let editorView = MainEditorView(viewModel: viewModel)
            .frame(minWidth: 1080, minHeight: 640)
        let hosting = NSHostingView(rootView: editorView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1384, height: 736),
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
    }

    func openSettingsWindow() {
        if let existing = settingsWindow {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let settingsView = SettingsView()
        let hosting = NSHostingView(rootView: settingsView)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 500),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "담이 설정"
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: AppSettings.shared.model.appTheme.nsAppearanceName)
        window.contentView = hosting
        window.center()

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
            .applicationVersion: (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0",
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

    func windowWillClose(_ notification: Notification) {
        if let win = notification.object as? NSWindow, win === editorWindow {
            viewModel.isEditorWindowVisible = false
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
            Button("사각형 영역 캡처") {
                appDelegate.viewModel.startRegionCapture(append: false)
            }
            Button("창 캡처") {
                appDelegate.viewModel.startWindowCapture(append: false)
            }
            Button("이미지 파일 불러오기...") {
                appDelegate.viewModel.importImageLayer()
            }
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
            Button("캡처 바 열기") {
                appDelegate.showCaptureBar()
            }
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
            }
        }
    }
}
