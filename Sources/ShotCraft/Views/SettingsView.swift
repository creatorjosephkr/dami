import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var settings = AppSettings.shared
    @ObservedObject var iconStore = CustomIconStore.shared
    @ObservedObject var updateChecker = UpdateChecker.shared

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    var body: some View {
        VStack(spacing: 10) {
            TabView {
                generalTab
                    .tabItem { Label("일반/저장", systemImage: "gearshape") }

                watermarkTab
                    .tabItem { Label("워터마크", systemImage: "signature") }

                customIconsTab
                    .tabItem { Label("사용자 아이콘", systemImage: "star.square.on.square") }
            }

            HStack {
                Spacer()
                Button("닫기") {
                    NSApp.keyWindow?.close()
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(width: 520, height: 600)
        .padding()
        .background(theme.windowBackground)
        .background(AccentScrollApplier(accentColor: theme.accent))
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
        .onChange(of: settings.model.appTheme) { _, newTheme in
            let palette = AppThemePalette.current(newTheme)
            for window in NSApp.windows {
                window.appearance = NSAppearance(named: newTheme.nsAppearanceName)
                if window.title.contains("Screen Shot") {
                    window.backgroundColor = palette.headerBackground
                }
            }
        }
    }

    private var generalTab: some View {
        Form {
            Section("테마") {
                Picker("앱 색상 테마", selection: $settings.model.appTheme) {
                    ForEach(AppThemeMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section("플로팅 바") {
                Slider(value: $settings.model.floatingBarBackgroundOpacity, in: 0.0...1.0, step: 0.05) {
                    Text("배경 투명도: \(Int((settings.model.floatingBarBackgroundOpacity * 100).rounded()))%")
                }
                Text("배경 박스와 테두리에 적용되며 버튼은 선명하게 유지됩니다.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Toggle("테두리 표시", isOn: $settings.model.floatingBarBorderEnabled)
                if settings.model.floatingBarBorderEnabled {
                    HStack {
                        Text("테두리 색상")
                        Spacer()
                        PhotoshopColorPickerButton(
                            color: settings.model.floatingBarBorderColor,
                            supportsOpacity: true
                        ) { newColor in
                            settings.model.floatingBarBorderColor = newColor
                        }
                        Button("기본색 복원") {
                            settings.model.floatingBarBorderColor = AppSettings.DataModel.defaultFloatingBarBorderColor
                        }
                        .controlSize(.small)
                        .disabled(settings.model.floatingBarBorderColor == AppSettings.DataModel.defaultFloatingBarBorderColor)
                    }
                    Slider(value: $settings.model.floatingBarBorderWidth, in: 0.5...6.0, step: 0.5) {
                        Text("테두리 두께: \(String(format: "%.1f", settings.model.floatingBarBorderWidth))px")
                    }
                }
            }

            Section("저장 및 클립보드") {
                Toggle("캡처 시 클립보드 자동 저장 (투명도 유지 PNG)", isOn: $settings.model.autoCopyToClipboard)
                Toggle("캡처 시 파일 자동 저장", isOn: $settings.model.autoSaveToFile)
                HStack {
                    TextField("저장 폴더", text: $settings.model.autoSaveFolder)
                    Button("선택...") { pickFolder() }
                }
                HStack {
                    TextField("프로젝트 기본 폴더", text: $settings.model.defaultProjectFolder)
                    Button("선택...") { pickProjectFolder() }
                }
                TextField("파일명 규칙", text: $settings.model.filenameTemplate)
                Picker("기본 저장 형식", selection: $settings.model.defaultExportFormat) {
                    ForEach(ExportImageFormat.allCases) { f in
                        Text(f == .png ? "PNG (기본, 투명도 유지)" : "JPG").tag(f)
                    }
                }
                if settings.model.defaultExportFormat == .jpg {
                    Slider(value: $settings.model.jpgQuality, in: 0.4...1.0) {
                        Text("JPG 품질: \(Int(settings.model.jpgQuality * 100))%")
                    }
                }
            }

            Section("듀얼 모니터 캡처") {
                Picker("해상도 처리", selection: $settings.model.dualMonitorMode) {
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
            Toggle("워터마크 자동 삽입 활성화", isOn: $settings.model.watermark.isEnabled)
            Picker("유형", selection: $settings.model.watermark.type) {
                ForEach(WatermarkType.allCases) { t in
                    Text(t.displayName).tag(t)
                }
            }
            .pickerStyle(.segmented)

            if settings.model.watermark.type == .text {
                TextField("워터마크 문자", text: $settings.model.watermark.text)
                Slider(value: $settings.model.watermark.fontSize, in: 10...72) {
                    Text("글자 크기: \(Int(settings.model.watermark.fontSize))")
                }
                HStack {
                    Text("색상")
                    Spacer()
                    PhotoshopColorPickerButton(
                        color: settings.model.watermark.textColor,
                        supportsOpacity: true
                    ) { newColor in
                        settings.model.watermark.textColor = newColor
                    }
                }
            } else {
                HStack {
                    TextField("이미지 경로", text: $settings.model.watermark.imagePath)
                    Button("불러오기...") { pickWatermarkImage() }
                }
                Slider(value: $settings.model.watermark.imageScale, in: 0.05...0.5) {
                    Text("크기 비율: \(Int(settings.model.watermark.imageScale * 100))%")
                }
            }

            Slider(value: $settings.model.watermark.opacity, in: 0.1...1.0) {
                Text("투명도: \(Int(settings.model.watermark.opacity * 100))%")
            }
            Picker("위치", selection: $settings.model.watermark.position) {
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
            Slider(value: $settings.model.watermark.marginX, in: -200...200) {
                Text("가로 여백 (X): \(Int(settings.model.watermark.marginX))px")
            }
            Slider(value: $settings.model.watermark.marginY, in: -200...200) {
                Text("세로 여백 (Y): \(Int(settings.model.watermark.marginY))px")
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
        }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url {
            settings.model.autoSaveFolder = url.path
        }
    }

    private func pickProjectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if !settings.model.defaultProjectFolder.isEmpty {
            let current = URL(fileURLWithPath: settings.model.defaultProjectFolder)
            if FileManager.default.fileExists(atPath: current.path) {
                panel.directoryURL = current
            }
        }
        if panel.runModal() == .OK, let url = panel.url {
            settings.model.defaultProjectFolder = url.path
        }
    }

    private func pickWatermarkImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.png, .jpeg, .svg]
        if panel.runModal() == .OK, let url = panel.url {
            settings.model.watermark.imagePath = url.path
        }
    }
}
