import SwiftUI

struct ImageResizeSheetView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss

    @State private var unit: ImageResizeUnit = .pixels
    @State private var keepAspectRatio: Bool = true
    @State private var widthText: String = ""
    @State private var heightText: String = ""
    @State private var percentText: String = "100"
    @State private var quality: ImageResizeQuality = .smooth
    @State private var sharpness: Double = 0.25
    @State private var upscaleMode: ImageUpscaleMode = .natural
    @State private var isUpdatingFields: Bool = false

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    private var originalSize: (width: Int, height: Int) {
        viewModel.currentBasePixelSize()
    }

    private var aspectRatio: Double {
        let w = max(1, originalSize.width)
        let h = max(1, originalSize.height)
        return Double(w) / Double(h)
    }

    private var targetWidth: Int {
        max(1, Int(Double(widthText.trimmingCharacters(in: .whitespaces))?.rounded() ?? Double(originalSize.width)))
    }

    private var targetHeight: Int {
        max(1, Int(Double(heightText.trimmingCharacters(in: .whitespaces))?.rounded() ?? Double(originalSize.height)))
    }

    private var isUpscaling: Bool {
        targetWidth > originalSize.width || targetHeight > originalSize.height
    }

    private var scalePercentDisplay: Int {
        guard originalSize.width > 0 else { return 100 }
        return Int(((Double(targetWidth) / Double(originalSize.width)) * 100.0).rounded())
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("이미지 크기 조절")
                        .font(.title3.weight(.bold))
                        .foregroundColor(theme.primaryText)
                    Text("원본 \(originalSize.width) × \(originalSize.height) px → 변경 \(targetWidth) × \(targetHeight) px (\(scalePercentDisplay)%)")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(theme.secondaryText)
                }
                Spacer()
                if isUpscaling {
                    Text("확대")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.accent)
                        .cornerRadius(6)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(theme.panelBackground)

            Divider()

            Form {
                Section("크기 및 단위") {
                    Picker("단위", selection: $unit) {
                        ForEach(ImageResizeUnit.allCases) { u in
                            Text(u.label).tag(u)
                        }
                    }
                    .pickerStyle(.segmented)

                    if unit == .pixels {
                        HStack(spacing: 12) {
                            HStack(spacing: 6) {
                                Text("너비")
                                    .frame(width: 34, alignment: .leading)
                                TextField("px", text: $widthText)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 90)
                                    .onChange(of: widthText) { _, newValue in
                                        handleWidthChanged(newValue)
                                    }
                                Text("px").foregroundColor(.secondary)
                            }
                            Spacer()
                            HStack(spacing: 6) {
                                Text("높이")
                                    .frame(width: 34, alignment: .leading)
                                TextField("px", text: $heightText)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 90)
                                    .onChange(of: heightText) { _, newValue in
                                        handleHeightChanged(newValue)
                                    }
                                Text("px").foregroundColor(.secondary)
                            }
                        }
                        Toggle("가로/세로 비율 고정", isOn: $keepAspectRatio)
                            .onChange(of: keepAspectRatio) { _, locked in
                                if locked {
                                    handleWidthChanged(widthText)
                                }
                            }
                    } else {
                        HStack(spacing: 10) {
                            Text("비율")
                            TextField("%", text: $percentText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 84)
                                .onChange(of: percentText) { _, newValue in
                                    handlePercentChanged(newValue)
                                }
                            Text("%")
                                .foregroundColor(.secondary)
                            Spacer()
                            Text("\(targetWidth) × \(targetHeight) px")
                                .font(.callout.monospacedDigit())
                                .foregroundColor(theme.secondaryText)
                        }

                        HStack(spacing: 6) {
                            ForEach([25, 50, 75, 100, 150, 200], id: \.self) { preset in
                                Button("\(preset)%") {
                                    percentText = "\(preset)"
                                    handlePercentChanged("\(preset)")
                                }
                                .controlSize(.small)
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                }

                Section("이미지 품질 및 선명도") {
                    Picker("리샘플링 품질", selection: $quality) {
                        ForEach(ImageResizeQuality.allCases) { q in
                            Text(q.label).tag(q)
                        }
                    }
                    Text(quality.description)
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if quality != .pixelArt {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("선명도 (샤프닝)")
                                Spacer()
                                Text("\(Int((sharpness * 100).rounded()))%")
                                    .font(.callout.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                            Slider(value: $sharpness, in: 0.0...1.0, step: 0.05)
                        }
                    }
                }

                Section("이미지 확대 (업스케일링) 특성") {
                    Picker("확대 방식", selection: $upscaleMode) {
                        ForEach(ImageUpscaleMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .disabled(!isUpscaling)

                    Text(isUpscaling ? upscaleMode.description : "원본보다 큰 크기로 확대할 때 자동 적용됩니다.")
                        .font(.caption)
                        .foregroundColor(isUpscaling ? .secondary : .secondary.opacity(0.75))
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            Divider()

            HStack(spacing: 10) {
                Button("원본 크기로 초기화") {
                    resetToOriginal()
                }
                .controlSize(.large)

                Spacer()

                Button("취소") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.large)

                Button("크기 조절 적용") {
                    let options = ImageResizeOptions(
                        targetPixelWidth: min(max(targetWidth, 1), 16000),
                        targetPixelHeight: min(max(targetHeight, 1), 16000),
                        quality: quality,
                        sharpness: sharpness,
                        upscaleMode: upscaleMode
                    )
                    viewModel.applyImageResize(options: options)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(targetWidth < 1 || targetHeight < 1)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(theme.panelBackground)
        }
        .frame(width: 490, height: 520)
        .background(theme.windowBackground)
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
        .onAppear {
            resetToOriginal()
        }
    }

    private func resetToOriginal() {
        isUpdatingFields = true
        widthText = "\(originalSize.width)"
        heightText = "\(originalSize.height)"
        percentText = "100"
        sharpness = 0.25
        quality = .smooth
        upscaleMode = .natural
        isUpdatingFields = false
    }

    private func handleWidthChanged(_ raw: String) {
        guard !isUpdatingFields else { return }
        guard let w = Double(raw.trimmingCharacters(in: .whitespaces)), w >= 1 else { return }
        isUpdatingFields = true
        if keepAspectRatio {
            let h = max(1, Int((w / aspectRatio).rounded()))
            heightText = "\(h)"
        }
        if originalSize.width > 0 {
            let pct = Int(((w / Double(originalSize.width)) * 100.0).rounded())
            percentText = "\(max(1, pct))"
        }
        isUpdatingFields = false
    }

    private func handleHeightChanged(_ raw: String) {
        guard !isUpdatingFields else { return }
        guard let h = Double(raw.trimmingCharacters(in: .whitespaces)), h >= 1 else { return }
        isUpdatingFields = true
        if keepAspectRatio {
            let w = max(1, Int((h * aspectRatio).rounded()))
            widthText = "\(w)"
            if originalSize.width > 0 {
                let pct = Int(((Double(w) / Double(originalSize.width)) * 100.0).rounded())
                percentText = "\(max(1, pct))"
            }
        }
        isUpdatingFields = false
    }

    private func handlePercentChanged(_ raw: String) {
        guard !isUpdatingFields else { return }
        guard let pct = Double(raw.trimmingCharacters(in: .whitespaces)), pct >= 1 else { return }
        let clampedPct = min(pct, 1600)
        isUpdatingFields = true
        let w = max(1, Int((Double(originalSize.width) * clampedPct / 100.0).rounded()))
        let h = max(1, Int((Double(originalSize.height) * clampedPct / 100.0).rounded()))
        widthText = "\(w)"
        heightText = "\(h)"
        isUpdatingFields = false
    }
}
