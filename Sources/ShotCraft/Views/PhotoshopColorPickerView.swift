import AppKit
import SwiftUI

struct PhotoshopColorPickerButton: View {
    let color: CodableColor
    var supportsOpacity: Bool = true
    var showHexLabel: Bool = true
    let onChange: (CodableColor) -> Void

    @ObservedObject private var settings = AppSettings.shared
    @State private var isPresented = false

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    ColorCheckerboard(squareSize: 4)
                    color.swiftUIColor
                }
                .frame(width: 24, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(theme.border, lineWidth: 1)
                )

                if showHexLabel {
                    Text(color.hexString)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundColor(theme.primaryText)
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(theme.buttonBackground)
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isPresented ? theme.accent : theme.border, lineWidth: 1)
            )
            .cornerRadius(6)
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            PhotoshopColorPickerPopover(
                initialColor: color,
                supportsOpacity: supportsOpacity,
                onChange: onChange,
                onClose: { isPresented = false }
            )
        }
    }
}

struct PhotoshopColorPickerPopover: View {
    let initialColor: CodableColor
    var supportsOpacity: Bool = true
    let onChange: (CodableColor) -> Void
    let onClose: () -> Void

    @ObservedObject private var settings = AppSettings.shared

    @State private var hue: Double = 0
    @State private var saturation: Double = 1
    @State private var brightness: Double = 1
    @State private var alpha: Double = 1

    @State private var hexInput: String = ""
    @State private var rInput: String = ""
    @State private var gInput: String = ""
    @State private var bInput: String = ""
    @State private var copiedFeedback: Bool = false
    @State private var hoveredFavoriteIndex: Int? = nil

    @FocusState private var focusedField: PickerField?

    private enum PickerField: Hashable {
        case hex, red, green, blue
    }

    private var theme: AppThemePalette { .current(settings.model.appTheme) }

    private var currentColor: CodableColor {
        CodableColor(
            hue: hue,
            saturation: saturation,
            brightness: brightness,
            alpha: supportsOpacity ? alpha : 1.0
        )
    }

    private var isAlreadyFavorite: Bool {
        settings.model.favoriteColors.contains {
            $0.approximatelyEquals(currentColor, includeAlpha: supportsOpacity)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerPreviewBar

            HStack(spacing: 10) {
                saturationBrightnessSquare
                    .frame(width: 212, height: 174)
                hueSlider
                    .frame(width: 22, height: 174)
            }

            if supportsOpacity {
                opacitySlider
            }

            codeInputSection

            Divider()
                .opacity(0.6)

            favoritesSection
        }
        .padding(14)
        .frame(width: 272)
        .background(theme.windowBackground)
        .preferredColorScheme(theme.mode.colorScheme)
        .tint(theme.accent)
        .onAppear {
            loadColor(initialColor, preserveHue: false)
        }
    }

    // MARK: - Header Preview (New / Current + Eyedropper)

    private var headerPreviewBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                ZStack {
                    ColorCheckerboard(squareSize: 5)
                    currentColor.swiftUIColor
                }
                .help("새 색상: \(currentColor.hexString)")

                ZStack {
                    ColorCheckerboard(squareSize: 5)
                    initialColor.swiftUIColor
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    loadColor(initialColor, preserveHue: false)
                    onChange(initialColor)
                }
                .help("기존 색상으로 복원: \(initialColor.hexString)")
            }
            .frame(width: 72, height: 28)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(theme.border, lineWidth: 1)
            )

            VStack(alignment: .leading, spacing: 1) {
                Text(currentColor.hexString)
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.primaryText)
                Text(supportsOpacity ? "불투명도 \(Int((alpha * 100).rounded()))%" : "RGB")
                    .font(.system(size: 9.5))
                    .foregroundColor(theme.secondaryText)
            }

            Spacer()

            Button {
                sampleScreenColor()
            } label: {
                Image(systemName: "eyedropper")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(theme.primaryText)
                    .frame(width: 26, height: 26)
                    .background(theme.buttonBackground)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
            .help("화면에서 색상 추출 (스포이드)")

            Button {
                onClose()
            } label: {
                Text("완료")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(theme.accent)
                    .cornerRadius(6)
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - 2D Saturation / Brightness Square

    private var saturationBrightnessSquare: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let pureHue = Color(hue: hue, saturation: 1.0, brightness: 1.0)
            let thumbX = CGFloat(saturation) * w
            let thumbY = CGFloat(1.0 - brightness) * h

            ZStack(alignment: .topLeading) {
                LinearGradient(
                    colors: [.white, pureHue],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                LinearGradient(
                    colors: [.clear, .black],
                    startPoint: .top,
                    endPoint: .bottom
                )

                Circle()
                    .stroke(Color.white, lineWidth: 2)
                    .frame(width: 14, height: 14)
                    .overlay(
                        Circle()
                            .stroke(Color.black.opacity(0.65), lineWidth: 1)
                            .frame(width: 16, height: 16)
                    )
                    .shadow(color: .black.opacity(0.35), radius: 2)
                    .position(x: thumbX, y: thumbY)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(theme.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        focusedField = nil
                        saturation = min(max(Double(value.location.x / max(w, 1)), 0), 1)
                        brightness = min(max(Double(1.0 - value.location.y / max(h, 1)), 0), 1)
                        emitCurrentColor()
                    }
            )
        }
    }

    // MARK: - Vertical Hue Slider

    private var hueSlider: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let thumbY = CGFloat(hue) * h

            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [
                        Color(hue: 0.0, saturation: 1, brightness: 1),
                        Color(hue: 1.0 / 6.0, saturation: 1, brightness: 1),
                        Color(hue: 2.0 / 6.0, saturation: 1, brightness: 1),
                        Color(hue: 3.0 / 6.0, saturation: 1, brightness: 1),
                        Color(hue: 4.0 / 6.0, saturation: 1, brightness: 1),
                        Color(hue: 5.0 / 6.0, saturation: 1, brightness: 1),
                        Color(hue: 1.0, saturation: 1, brightness: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(theme.border, lineWidth: 1)
                )

                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.white)
                    .frame(width: geo.size.width + 4, height: 6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(Color.black.opacity(0.45), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.25), radius: 1.5)
                    .position(x: geo.size.width / 2, y: min(max(thumbY, 3), max(h - 3, 3)))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        focusedField = nil
                        hue = min(max(Double(value.location.y / max(h, 1)), 0), 1)
                        emitCurrentColor()
                    }
            )
        }
    }

    // MARK: - Opacity Slider

    private var opacitySlider: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("투명도")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundColor(theme.secondaryText)
                Spacer()
                Text("\(Int((alpha * 100).rounded()))%")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundColor(theme.primaryText)
            }

            GeometryReader { geo in
                let w = geo.size.width
                let thumbX = CGFloat(alpha) * w
                let baseColor = Color(hue: hue, saturation: saturation, brightness: brightness)

                ZStack(alignment: .leading) {
                    ColorCheckerboard(squareSize: 4)
                    LinearGradient(
                        colors: [baseColor.opacity(0), baseColor.opacity(1)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                }
                .clipShape(RoundedRectangle(cornerRadius: 5))
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(theme.border, lineWidth: 1)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.white)
                        .frame(width: 6, height: geo.size.height + 4)
                        .overlay(
                            RoundedRectangle(cornerRadius: 3)
                                .stroke(Color.black.opacity(0.45), lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.25), radius: 1.5)
                        .position(x: min(max(thumbX, 3), max(w - 3, 3)), y: geo.size.height / 2)
                )
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            focusedField = nil
                            alpha = min(max(Double(value.location.x / max(w, 1)), 0), 1)
                            emitCurrentColor()
                        }
                )
            }
            .frame(height: 14)
        }
    }

    // MARK: - HEX & RGB Input Fields

    private var codeInputSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Text("#")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(theme.secondaryText)

                TextField("FF453A", text: $hexInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .focused($focusedField, equals: .hex)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(theme.surfaceBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(focusedField == .hex ? theme.accent : theme.border, lineWidth: 1)
                    )
                    .cornerRadius(5)
                    .onChange(of: hexInput) { _, newValue in
                        guard focusedField == .hex else { return }
                        let filtered = newValue
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .replacingOccurrences(of: "#", with: "")
                        if (filtered.count == 6 || filtered.count == 8),
                           let parsed = CodableColor(hex: filtered, alpha: supportsOpacity ? alpha : 1.0) {
                            loadColor(parsed, preserveHue: true, updateHexField: false)
                            onChange(parsed)
                        }
                    }
                    .onSubmit {
                        commitHexInput()
                    }
                    .onChange(of: focusedField) { oldField, newField in
                        if oldField == .hex && newField != .hex {
                            commitHexInput()
                        }
                    }

                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(currentColor.hexString, forType: .string)
                    copiedFeedback = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                        copiedFeedback = false
                    }
                } label: {
                    Image(systemName: copiedFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(copiedFeedback ? theme.accent : theme.primaryText)
                        .frame(width: 24, height: 24)
                        .background(theme.buttonBackground)
                        .cornerRadius(5)
                }
                .buttonStyle(.plain)
                .help("HEX 색상코드 복사")
            }

            HStack(spacing: 6) {
                rgbField("R", text: $rInput, field: .red) { applyRGBInputs() }
                rgbField("G", text: $gInput, field: .green) { applyRGBInputs() }
                rgbField("B", text: $bInput, field: .blue) { applyRGBInputs() }
            }
        }
    }

    private func rgbField(_ label: String, text: Binding<String>, field: PickerField, onCommit: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(theme.secondaryText)
            TextField("0", text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.center)
                .focused($focusedField, equals: field)
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(theme.surfaceBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(focusedField == field ? theme.accent : theme.border, lineWidth: 1)
                )
                .cornerRadius(4)
                .onSubmit { onCommit() }
                .onChange(of: focusedField) { oldField, newField in
                    if oldField == field && newField != field {
                        onCommit()
                    }
                }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Saved Favorite Swatches

    private var favoritesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("자주 사용하는 색상")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(theme.secondaryText)
                Spacer()
                Button {
                    if focusedField == .hex {
                        commitHexInput()
                    } else if focusedField == .red || focusedField == .green || focusedField == .blue {
                        applyRGBInputs()
                    }
                    let target = currentColor
                    settings.addFavoriteColor(target)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: isAlreadyFavorite ? "checkmark" : "plus")
                            .font(.system(size: 9.5, weight: .bold))
                        Text(isAlreadyFavorite ? "등록됨" : "등록")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundColor(isAlreadyFavorite ? theme.secondaryText : theme.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(isAlreadyFavorite ? theme.buttonBackground.opacity(0.6) : theme.accent.opacity(0.14))
                    .cornerRadius(5)
                }
                .buttonStyle(.plain)
                .disabled(isAlreadyFavorite)
                .help("현재 색상을 자주 사용하는 색상에 등록")
            }

            let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(Array(settings.model.favoriteColors.enumerated()), id: \.offset) { index, fav in
                    let isSelected = fav.approximatelyEquals(currentColor, includeAlpha: supportsOpacity)
                    ZStack(alignment: .topTrailing) {
                        Button {
                            focusedField = nil
                            let applied = supportsOpacity
                                ? fav
                                : CodableColor(red: fav.red, green: fav.green, blue: fav.blue, alpha: 1.0)
                            loadColor(applied, preserveHue: false)
                            onChange(applied)
                        } label: {
                            ZStack {
                                ColorCheckerboard(squareSize: 4)
                                fav.swiftUIColor
                            }
                            .frame(width: 24, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(
                                RoundedRectangle(cornerRadius: 5)
                                    .stroke(isSelected ? theme.accent : theme.border, lineWidth: isSelected ? 2 : 1)
                            )
                        }
                        .buttonStyle(.plain)
                        .help("\(fav.hexString) (우클릭: 삭제)")
                        .contextMenu {
                            Button("색상코드 복사 (\(fav.hexString))") {
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.setString(fav.hexString, forType: .string)
                            }
                            Button("삭제", role: .destructive) {
                                settings.removeFavoriteColor(at: index)
                            }
                        }

                        if hoveredFavoriteIndex == index {
                            Button {
                                settings.removeFavoriteColor(at: index)
                                hoveredFavoriteIndex = nil
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 6.5, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 11, height: 11)
                                    .background(Color.black.opacity(0.75))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .offset(x: 4, y: -4)
                        }
                    }
                    .onHover { hovering in
                        hoveredFavoriteIndex = hovering ? index : (hoveredFavoriteIndex == index ? nil : hoveredFavoriteIndex)
                    }
                }
            }

            if settings.model.favoriteColors.isEmpty {
                Text("등록된 색상이 없습니다. '+ 등록' 버튼을 눌러 추가하세요.")
                    .font(.system(size: 10))
                    .foregroundColor(theme.secondaryText)
            }
        }
    }

    // MARK: - Helpers

    private func loadColor(_ color: CodableColor, preserveHue: Bool, updateHexField: Bool = true) {
        let components = color.hsb
        if !preserveHue || (components.saturation > 0.001 && components.brightness > 0.001) {
            hue = components.hue
        }
        saturation = components.saturation
        brightness = components.brightness
        alpha = supportsOpacity ? min(max(color.alpha, 0), 1) : 1.0
        syncInputFields(from: color, includeHex: updateHexField)
    }

    private func emitCurrentColor() {
        let c = currentColor
        syncInputFields(from: c, includeHex: true)
        onChange(c)
    }

    private func syncInputFields(from color: CodableColor, includeHex: Bool) {
        if includeHex {
            hexInput = color.hexDigits
        }
        rInput = "\(Int((min(max(color.red, 0), 1) * 255).rounded()))"
        gInput = "\(Int((min(max(color.green, 0), 1) * 255).rounded()))"
        bInput = "\(Int((min(max(color.blue, 0), 1) * 255).rounded()))"
    }

    private func commitHexInput() {
        if let parsed = CodableColor(hex: hexInput, alpha: supportsOpacity ? alpha : 1.0) {
            loadColor(parsed, preserveHue: false, updateHexField: true)
            onChange(parsed)
        } else {
            hexInput = currentColor.hexDigits
        }
    }

    private func applyRGBInputs() {
        let c = currentColor
        let r = Double(min(max(Int(rInput.trimmingCharacters(in: .whitespaces)) ?? Int((c.red * 255).rounded()), 0), 255)) / 255.0
        let g = Double(min(max(Int(gInput.trimmingCharacters(in: .whitespaces)) ?? Int((c.green * 255).rounded()), 0), 255)) / 255.0
        let b = Double(min(max(Int(bInput.trimmingCharacters(in: .whitespaces)) ?? Int((c.blue * 255).rounded()), 0), 255)) / 255.0
        let updated = CodableColor(red: r, green: g, blue: b, alpha: supportsOpacity ? alpha : 1.0)
        loadColor(updated, preserveHue: false, updateHexField: true)
        onChange(updated)
    }

    private func sampleScreenColor() {
        let sampler = NSColorSampler()
        sampler.show { selected in
            guard let selected else { return }
            DispatchQueue.main.async {
                let picked = CodableColor(selected)
                let final = CodableColor(
                    red: picked.red,
                    green: picked.green,
                    blue: picked.blue,
                    alpha: supportsOpacity ? alpha : 1.0
                )
                loadColor(final, preserveHue: false)
                onChange(final)
            }
        }
    }
}

private struct ColorCheckerboard: View {
    let squareSize: CGFloat

    var body: some View {
        Canvas { context, size in
            let cols = Int(ceil(size.width / squareSize))
            let rows = Int(ceil(size.height / squareSize))
            for r in 0..<rows {
                for c in 0..<cols {
                    let isDark = (r + c) % 2 == 1
                    let rect = CGRect(
                        x: CGFloat(c) * squareSize,
                        y: CGFloat(r) * squareSize,
                        width: squareSize,
                        height: squareSize
                    )
                    context.fill(
                        Path(rect),
                        with: .color(isDark ? Color.gray.opacity(0.28) : Color.white)
                    )
                }
            }
        }
    }
}
