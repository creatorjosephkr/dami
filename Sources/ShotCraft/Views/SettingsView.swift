import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var iconStore = CustomIconStore.shared
    @ObservedObject var updateChecker = UpdateChecker.shared
    @State private var draftModel: AppSettings.DataModel = AppSettings.shared.model

    private var theme: AppThemePalette { .current(draftModel.appTheme) }

    var body: some View {
        VStack(spacing: 12) {
            TabView {
                generalTab
                    .tabItem { Label("일반/저장", systemImage: "gearshape") }

                watermarkTab
                    .tabItem { Label("워터마크", systemImage: "signature") }

                customIconsTab
                    .tabItem { Label("사용자 아이콘", systemImage: "star.square.on.square") }
            }

            HStack(spacing: 12) {
                Spacer()
                Button {
                    settings.floatingBarPreview = nil
                    closeSettingsWindow()
                } label: {
                    Text("닫기")
                        .font(.system(size: 13.5, weight: .medium))
                        .frame(minWidth: 96, minHeight: 30)
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.large)

                Button {
                    if let error = LoginItemService.setEnabled(draftModel.launchAtLogin) {
                        draftModel.launchAtLogin = LoginItemService.isEnabled
                        let alert = NSAlert()
                        alert.alertStyle = .warning
                        alert.messageText = "자동 실행 설정 변경 실패"
                        alert.informativeText = error.localizedDescription
                        alert.addButton(withTitle: "확인")
                        alert.runModal()
                    }
                    settings.model = draftModel
                    settings.floatingBarPreview = nil
                    applyThemeToAllWindows(draftModel.appTheme)
                    closeSettingsWindow()
                } label: {
                    Text("저장")
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(minWidth: 96, minHeight: 30)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(.top, 2)
        }
        .frame(width: 580, height: 760)
        .padding()
        .background(theme.windowBackground)
        .background(AccentScrollApplier(accentColor: theme.accent))
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
        .onAppear {
            draftModel = settings.model
            draftModel.launchAtLogin = LoginItemService.isEnabled
            syncFloatingBarPreview()
        }
        .onDisappear {
            settings.floatingBarPreview = nil
        }
        .onChange(of: draftModel.floatingBarBackgroundOpacity) { _, _ in syncFloatingBarPreview() }
        .onChange(of: draftModel.floatingBarBorderEnabled) { _, _ in syncFloatingBarPreview() }
        .onChange(of: draftModel.floatingBarBorderColor) { _, _ in syncFloatingBarPreview() }
        .onChange(of: draftModel.floatingBarBorderWidth) { _, _ in syncFloatingBarPreview() }
    }

    private func syncFloatingBarPreview() {
        settings.floatingBarPreview = AppSettings.FloatingBarPreview(
            backgroundOpacity: draftModel.floatingBarBackgroundOpacity,
            borderEnabled: draftModel.floatingBarBorderEnabled,
            borderColor: draftModel.floatingBarBorderColor,
            borderWidth: draftModel.floatingBarBorderWidth
        )
    }

    private func closeSettingsWindow() {
        if let settingsWin = NSApp.windows.first(where: { $0.title == "담이 설정" }) {
            settingsWin.close()
        } else {
            NSApp.keyWindow?.close()
        }
    }

    private func applyThemeToAllWindows(_ newTheme: AppThemeMode) {
        let palette = AppThemePalette.current(newTheme)
        for window in NSApp.windows {
            window.appearance = NSAppearance(named: newTheme.nsAppearanceName)
            if window.title.contains("Screen Shot") {
                window.backgroundColor = palette.headerBackground
            }
        }
    }

    private var generalTab: some View {
        Form {
            Section("테마") {
                Picker("앱 색상 테마", selection: $draftModel.appTheme) {
                    ForEach(AppThemeMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("시스템 시작") {
                Toggle("시스템 시작 시 자동 실행", isOn: $draftModel.launchAtLogin)
                Picker("자동 실행 시 플로팅 바", selection: $draftModel.floatingBarLaunchMode) {
                    ForEach(FloatingBarLaunchMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                Text("앱이 시작될 때 플로팅 바의 기본 표시 상태를 선택합니다.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("플로팅 바") {
                Slider(value: $draftModel.floatingBarBackgroundOpacity, in: 0.0...1.0, step: 0.05) {
                    Text("배경 투명도: \(Int((draftModel.floatingBarBackgroundOpacity * 100).rounded()))%")
                }
                Text("배경 박스와 테두리에 적용되며 버튼은 선명하게 유지됩니다.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Toggle("테두리 표시", isOn: $draftModel.floatingBarBorderEnabled)
                if draftModel.floatingBarBorderEnabled {
                    HStack {
                        Text("테두리 색상")
                        Spacer()
                        PhotoshopColorPickerButton(
                            color: draftModel.floatingBarBorderColor,
                            supportsOpacity: true
                        ) { newColor in
                            draftModel.floatingBarBorderColor = newColor
                        }
                        Button("기본색 복원") {
                            draftModel.floatingBarBorderColor = AppSettings.DataModel.defaultFloatingBarBorderColor
                        }
                        .controlSize(.small)
                        .disabled(draftModel.floatingBarBorderColor == AppSettings.DataModel.defaultFloatingBarBorderColor)
                    }
                    Slider(value: $draftModel.floatingBarBorderWidth, in: 0.5...6.0, step: 0.5) {
                        Text("테두리 두께: \(String(format: "%.1f", draftModel.floatingBarBorderWidth))px")
                    }
                }
            }

            Section("저장 및 클립보드") {
                HStack {
                    Toggle("캡처 시 효과음 재생", isOn: $draftModel.captureSoundEnabled)
                    Spacer()
                    Button("미리듣기") {
                        CaptureSoundPlayer.play()
                    }
                    .controlSize(.small)
                }
                Toggle("캡처 시 클립보드 자동 저장 (투명도 유지 PNG)", isOn: $draftModel.autoCopyToClipboard)
                Toggle("캡처 시 파일 자동 저장", isOn: $draftModel.autoSaveToFile)
                HStack {
                    TextField("이미지 저장 폴더", text: $draftModel.autoSaveFolder)
                    Button("선택...") { pickFolder() }
                }
                HStack {
                    TextField("프로젝트 기본 폴더", text: $draftModel.defaultProjectFolder)
                    Button("선택...") { pickProjectFolder() }
                }
                TextField("파일명 규칙", text: $draftModel.filenameTemplate)
                Picker("기본 저장 형식", selection: $draftModel.defaultExportFormat) {
                    ForEach(ExportImageFormat.allCases) { f in
                        Text(f == .png ? "PNG (기본, 투명도 유지)" : "JPG").tag(f)
                    }
                }
                if draftModel.defaultExportFormat == .jpg {
                    Slider(value: $draftModel.jpgQuality, in: 0.4...1.0) {
                        Text("JPG 품질: \(Int(draftModel.jpgQuality * 100))%")
                    }
                }
            }

            Section("듀얼 모니터 캡처") {
                Picker("해상도 처리", selection: $draftModel.dualMonitorMode) {
                    ForEach(DualMonitorResolutionMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
            }

            Section("버전 및 업데이트") {
                HStack {
                    Text("현재 버전: v\(updateChecker.currentVersion)")
                        .font(.callout.monospacedDigit())
                    Spacer()
                    Button(updateChecker.isChecking ? "확인 중..." : "업데이트 확인") {
                        updateChecker.checkForUpdates(silent: false)
                    }
                    .disabled(updateChecker.isChecking)
                }
                if !updateChecker.statusText.isEmpty {
                    HStack {
                        Text(updateChecker.statusText)
                            .font(.caption)
                            .foregroundColor(updateChecker.hasUpdate ? .accentColor : .secondary)
                        if updateChecker.hasUpdate {
                            Spacer()
                            Button("릴리즈 열기") {
                                updateChecker.openReleasePage()
                            }
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private var watermarkTab: some View {
        Form {
            Toggle("워터마크 자동 삽입 활성화", isOn: $draftModel.watermark.isEnabled)
            Picker("유형", selection: $draftModel.watermark.type) {
                ForEach(WatermarkType.allCases) { t in
                    Text(t.displayName).tag(t)
                }
            }
            .pickerStyle(.segmented)

            if draftModel.watermark.type == .text {
                TextField("워터마크 문자", text: $draftModel.watermark.text)
                Slider(value: $draftModel.watermark.fontSize, in: 10...72) {
                    Text("글자 크기: \(Int(draftModel.watermark.fontSize))")
                }
                HStack {
                    Text("색상")
                    Spacer()
                    PhotoshopColorPickerButton(
                        color: draftModel.watermark.textColor,
                        supportsOpacity: true
                    ) { newColor in
                        draftModel.watermark.textColor = newColor
                    }
                }
            } else {
                HStack {
                    TextField("이미지 경로", text: $draftModel.watermark.imagePath)
                    Button("불러오기...") { pickWatermarkImage() }
                }
                Slider(value: $draftModel.watermark.imageScale, in: 0.05...0.5) {
                    Text("크기 비율: \(Int(draftModel.watermark.imageScale * 100))%")
                }
            }

            Slider(value: $draftModel.watermark.opacity, in: 0.1...1.0) {
                Text("투명도: \(Int(draftModel.watermark.opacity * 100))%")
            }
            Picker("위치", selection: $draftModel.watermark.position) {
                Text("좌측 상단").tag(WatermarkPosition.topLeft)
                Text("중앙 상단").tag(WatermarkPosition.topCenter)
                Text("우측 상단").tag(WatermarkPosition.topRight)
                Text("좌측 중앙").tag(WatermarkPosition.middleLeft)
                Text("정중앙").tag(WatermarkPosition.center)
                Text("우측 중앙").tag(WatermarkPosition.middleRight)
                Text("좌측 하단").tag(WatermarkPosition.bottomLeft)
                Text("중앙 하단").tag(WatermarkPosition.bottomCenter)
                Text("우측 하단").tag(WatermarkPosition.bottomRight)
            }
            Slider(value: $draftModel.watermark.marginX, in: -200...200) {
                Text("가로 여백 (X): \(Int(draftModel.watermark.marginX))px")
            }
            Slider(value: $draftModel.watermark.marginY, in: -200...200) {
                Text("세로 여백 (Y): \(Int(draftModel.watermark.marginY))px")
            }
        }
    }

    private var customIconsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("등록된 사용자 아이콘 (SVG / PNG)")
                    .font(.headline)
                Spacer()
                Button("+ 아이콘 등록") {
                    _ = iconStore.presentImportPanel()
                }
            }
            List {
                ForEach(iconStore.items) { item in
                    HStack(spacing: 10) {
                        if let img = iconStore.image(for: item.id) {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 28, height: 28)
                        }
                        VStack(alignment: .leading) {
                            Text(item.name).font(.body)
                            Text(item.format.displayName)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("삭제", role: .destructive) {
                            iconStore.deleteIcon(id: item.id)
                        }
                    }
                }
            }
            .background(ScreenRectDropZoneTracker(zoneID: "settingsCustomIcons"))
            .overlay(
                Group {
                    if iconStore.isCanvasDragHoveringDropZone {
                        RoundedRectangle(cornerRadius: 8)
                            .fill(theme.accent.opacity(0.14))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                            )
                            .allowsHitTesting(false)
                    }
                }
            )
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            draftModel.autoSaveFolder = url.path
        }
    }

    private func pickProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if !draftModel.defaultProjectFolder.isEmpty {
            let current = URL(fileURLWithPath: draftModel.defaultProjectFolder)
            if FileManager.default.fileExists(atPath: current.path) {
                panel.directoryURL = current
            }
        }
        if panel.runModal() == .OK, let url = panel.url {
            draftModel.defaultProjectFolder = url.path
        }
    }

    private func pickWatermarkImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .svg]
        if panel.runModal() == .OK, let url = panel.url {
            draftModel.watermark.imagePath = url.path
        }
    }
}
