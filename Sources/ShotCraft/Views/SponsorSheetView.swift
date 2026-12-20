import AppKit
import SwiftUI

enum SponsorAssets {
    static let paypalURL = URL(string: "https://www.paypal.com/paypalme/tech1010?locale.x=ko_KR&country.x=KR")!

    static func image(named fileName: String) -> NSImage? {
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("Spon/\(fileName)"),
           let img = NSImage(contentsOf: resURL) {
            return img
        }
        let devURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("spon/\(fileName)")
        return NSImage(contentsOf: devURL)
    }
}

struct SponsorSheetView: View {
    @ObservedObject private var settings = AppSettings.shared
    @Environment(\.dismiss) private var dismiss

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    var body: some View {
        VStack(spacing: 18) {
            VStack(spacing: 6) {
                Text("담이 (Dami) 후원하기")
                    .font(.title2.weight(.bold))
                    .foregroundColor(theme.primaryText)
                Text("작은 응원이 더 좋은 기능과 꾸준한 업데이트에 큰 힘이 됩니다.")
                    .font(.callout)
                    .foregroundColor(theme.secondaryText)
            }

            HStack(spacing: 18) {
                // Left: KakaoBank
                VStack(spacing: 10) {
                    Text("카카오뱅크")
                        .font(.headline)
                        .foregroundColor(theme.primaryText)

                    if let kakaoImg = SponsorAssets.image(named: "kakaobank.png") {
                        Image(nsImage: kakaoImg)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 190, height: 190)
                            .padding(8)
                            .background(Color.white)
                            .cornerRadius(12)
                    } else {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.secondary.opacity(0.15))
                            .frame(width: 190, height: 190)
                    }

                    Text("QR 코드를 스캔해 후원하기")
                        .font(.caption)
                        .foregroundColor(theme.secondaryText)
                }
                .padding(16)
                .frame(width: 230, height: 280)
                .background(theme.panelBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(theme.border, lineWidth: 1)
                )
                .cornerRadius(14)

                // Right: PayPal
                VStack(spacing: 10) {
                    Text("PayPal")
                        .font(.headline)
                        .foregroundColor(theme.primaryText)

                    Button {
                        NSWorkspace.shared.open(SponsorAssets.paypalURL)
                    } label: {
                        VStack(spacing: 12) {
                            if let paypalImg = SponsorAssets.image(named: "paypal.png") {
                                Image(nsImage: paypalImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 150, height: 120)
                                    .padding(12)
                                    .background(Color.white)
                                    .cornerRadius(12)
                            }
                            Label("PayPal로 후원하기", systemImage: "arrow.up.right.square")
                                .font(.callout.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(theme.accent)
                                .foregroundColor(.white)
                                .cornerRadius(8)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 0)
                }
                .padding(16)
                .frame(width: 230, height: 280)
                .background(theme.panelBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 14)
                        .stroke(theme.border, lineWidth: 1)
                )
                .cornerRadius(14)
            }

            HStack {
                Spacer()
                Button("닫기") {
                    dismiss()
                    if let win = NSApp.windows.first(where: { $0.title == "담이 (Dami) 후원하기" }) {
                        win.close()
                    }
                }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 522)
        .background(theme.windowBackground)
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
    }
}
