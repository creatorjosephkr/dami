import SwiftUI

struct NewCanvasSheetView: View {
    @ObservedObject var viewModel: EditorViewModel
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss

    @State private var nameText: String = "새 캔버스"
    @State private var widthText: String = "1280"
    @State private var heightText: String = "720"
    @State private var resolutionText: String = "72"

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    private var parsedWidth: Int {
        min(max(Int(widthText.trimmingCharacters(in: .whitespaces)) ?? 1280, 1), 16000)
    }

    private var parsedHeight: Int {
        min(max(Int(heightText.trimmingCharacters(in: .whitespaces)) ?? 720, 1), 16000)
    }

    private var parsedResolution: Int {
        min(max(Int(resolutionText.trimmingCharacters(in: .whitespaces)) ?? 72, 1), 1200)
    }

    private var isValid: Bool {
        (Int(widthText.trimmingCharacters(in: .whitespaces)) ?? 0) >= 1 &&
        (Int(heightText.trimmingCharacters(in: .whitespaces)) ?? 0) >= 1 &&
        (Int(resolutionText.trimmingCharacters(in: .whitespaces)) ?? 0) >= 1
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("새 빈 캔버스 만들기")
                        .font(.title3.weight(.bold))
                        .foregroundColor(theme.primaryText)
                    Text("\(parsedWidth) × \(parsedHeight) px · \(parsedResolution) dpi")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(theme.secondaryText)
                }
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(theme.panelBackground)

            Divider()

            Form {
                Section("캔버스 정보") {
                    TextField("캔버스 이름", text: $nameText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 14))
                        .foregroundColor(Color(nsColor: .textColor))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background(Color(nsColor: .textBackgroundColor))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(theme.border, lineWidth: 1)
                        )
                        .cornerRadius(7)
                }

                Section("크기 (픽셀)") {
                    HStack(spacing: 12) {
                        HStack(spacing: 6) {
                            Text("가로")
                                .frame(width: 34, alignment: .leading)
                            TextField("px", text: $widthText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 96)
                            Text("px").foregroundColor(.secondary)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            Text("세로")
                                .frame(width: 34, alignment: .leading)
                            TextField("px", text: $heightText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 96)
                            Text("px").foregroundColor(.secondary)
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach([
                            ("1280×720", 1280, 720),
                            ("1920×1080", 1920, 1080),
                            ("1080×1080", 1080, 1080),
                            ("800×600", 800, 600)
                        ], id: \.0) { label, w, h in
                            Button {
                                widthText = "\(w)"
                                heightText = "\(h)"
                            } label: {
                                Text(label)
                                    .frame(minHeight: 28)
                                    .padding(.horizontal, 6)
                            }
                            .controlSize(.large)
                            .buttonStyle(.bordered)
                        }
                    }

                    Button {
                        let finalName = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
                        let safeDPI = parsedResolution
                        dismiss()
                        viewModel.selectNewCanvasAreaFromScreen(
                            name: finalName.isEmpty ? "새 캔버스" : finalName,
                            dpi: safeDPI
                        )
                    } label: {
                        Label("화면 영역 드래그로 크기 설정하여 바로 만들기", systemImage: "viewfinder")
                            .font(.system(size: 13.5, weight: .semibold))
                            .frame(maxWidth: .infinity, minHeight: 38)
                    }
                    .controlSize(.large)
                    .buttonStyle(.bordered)
                }

                Section("해상도 (Resolution)") {
                    HStack(spacing: 8) {
                        Text("해상도")
                        TextField("dpi", text: $resolutionText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 84)
                        Text("dpi (ppi)")
                            .foregroundColor(.secondary)
                        Spacer()
                        ForEach([72, 144, 300], id: \.self) { dpi in
                            Button {
                                resolutionText = "\(dpi)"
                            } label: {
                                Text("\(dpi)")
                                    .frame(minWidth: 36, minHeight: 26)
                            }
                            .controlSize(.large)
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            Divider()

            HStack(spacing: 12) {
                Spacer()

                Button {
                    dismiss()
                } label: {
                    Text("취소")
                        .font(.system(size: 13.5, weight: .medium))
                        .frame(minWidth: 96, minHeight: 34)
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.large)

                Button {
                    let finalName = nameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    viewModel.createBlankCanvas(
                        name: finalName.isEmpty ? "새 캔버스" : finalName,
                        width: parsedWidth,
                        height: parsedHeight,
                        dpi: parsedResolution
                    )
                    dismiss()
                } label: {
                    Text("생성")
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(minWidth: 96, minHeight: 34)
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!isValid)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .background(theme.panelBackground)
        }
        .frame(width: 540, height: 560)
        .background(theme.windowBackground)
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
    }
}
