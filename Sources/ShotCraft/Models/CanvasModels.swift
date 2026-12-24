import AppKit
import SwiftUI

struct CodableColor: Codable, Equatable, Hashable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    static let black = CodableColor(red: 0, green: 0, blue: 0, alpha: 1)
    static let white = CodableColor(red: 1, green: 1, blue: 1, alpha: 1)
    static let clear = CodableColor(red: 0, green: 0, blue: 0, alpha: 0)
    static let red = CodableColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1)
    static let blue = CodableColor(red: 0.23, green: 0.51, blue: 0.96, alpha: 1)
    static let green = CodableColor(red: 0.13, green: 0.77, blue: 0.37, alpha: 1)
    static let yellow = CodableColor(red: 0.98, green: 0.8, blue: 0.08, alpha: 1)
    static let orange = CodableColor(red: 0.98, green: 0.45, blue: 0.09, alpha: 1)

    init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(_ nsColor: NSColor) {
        let c = nsColor.usingColorSpace(.sRGB) ?? .black
        self.red = Double(c.redComponent)
        self.green = Double(c.greenComponent)
        self.blue = Double(c.blueComponent)
        self.alpha = Double(c.alphaComponent)
    }

    init(hue: Double, saturation: Double, brightness: Double, alpha: Double = 1.0) {
        let ns = NSColor(
            hue: CGFloat(min(max(hue, 0), 1)),
            saturation: CGFloat(min(max(saturation, 0), 1)),
            brightness: CGFloat(min(max(brightness, 0), 1)),
            alpha: CGFloat(min(max(alpha, 0), 1))
        )
        self.init(ns)
    }

    init?(hex: String, alpha: Double? = nil) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        if cleaned.count == 3 {
            cleaned = cleaned.map { "\($0)\($0)" }.joined()
        }
        guard cleaned.count == 6 || cleaned.count == 8,
              let value = UInt64(cleaned, radix: 16) else {
            return nil
        }
        if cleaned.count == 6 {
            self.red = Double((value >> 16) & 0xFF) / 255.0
            self.green = Double((value >> 8) & 0xFF) / 255.0
            self.blue = Double(value & 0xFF) / 255.0
            self.alpha = min(max(alpha ?? 1.0, 0.0), 1.0)
        } else {
            self.red = Double((value >> 24) & 0xFF) / 255.0
            self.green = Double((value >> 16) & 0xFF) / 255.0
            self.blue = Double((value >> 8) & 0xFF) / 255.0
            self.alpha = alpha.map { min(max($0, 0.0), 1.0) } ?? (Double(value & 0xFF) / 255.0)
        }
    }

    var hexString: String {
        let r = Int((min(max(red, 0), 1) * 255.0).rounded())
        let g = Int((min(max(green, 0), 1) * 255.0).rounded())
        let b = Int((min(max(blue, 0), 1) * 255.0).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    var hexDigits: String {
        String(hexString.dropFirst())
    }

    var hsb: (hue: Double, saturation: Double, brightness: Double) {
        let c = nsColor.usingColorSpace(.sRGB) ?? .black
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return (Double(h), Double(s), Double(b))
    }

    func approximatelyEquals(_ other: CodableColor, includeAlpha: Bool = true) -> Bool {
        let rgbSame = hexString == other.hexString
        guard includeAlpha else { return rgbSame }
        return rgbSame && abs(alpha - other.alpha) < 0.01
    }

    var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    var cgColor: CGColor {
        nsColor.cgColor
    }

    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

enum ShadowMode: String, Codable, CaseIterable, Identifiable {
    case directional
    case spread

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .directional: return "일반 그림자"
        case .spread: return "네 방향 퍼짐"
        }
    }
}

struct ShadowStyle: Codable, Equatable {
    var isEnabled: Bool
    var mode: ShadowMode
    var color: CodableColor

    // Directional shadow properties (preserved across mode switches)
    var directionalOpacity: Double
    var directionalRadius: Double
    var distance: Double
    var angle: Double // degrees: 0 = right, 90 = down, 180 = left, 270 = up

    // Spread shadow properties (preserved across mode switches)
    var spreadOpacity: Double
    var spreadRadius: Double

    var opacity: Double {
        get { mode == .directional ? directionalOpacity : spreadOpacity }
        set {
            if mode == .directional {
                directionalOpacity = newValue
            } else {
                spreadOpacity = newValue
            }
        }
    }

    var radius: Double {
        get { mode == .directional ? directionalRadius : spreadRadius }
        set {
            if mode == .directional {
                directionalRadius = newValue
            } else {
                spreadRadius = newValue
            }
        }
    }

    var offsetX: Double {
        guard mode == .directional else { return 0 }
        return distance * cos(angle * .pi / 180.0)
    }

    var offsetY: Double {
        guard mode == .directional else { return 0 }
        return distance * sin(angle * .pi / 180.0)
    }

    init(
        isEnabled: Bool,
        mode: ShadowMode = .spread,
        color: CodableColor = .black,
        opacity: Double? = nil,
        radius: Double? = nil,
        distance: Double = 5,
        angle: Double = 295,
        directionalOpacity: Double = 0.30,
        directionalRadius: Double = 5,
        spreadOpacity: Double = 0.20,
        spreadRadius: Double = 10
    ) {
        self.isEnabled = isEnabled
        self.mode = mode
        self.color = color
        self.distance = distance
        self.angle = angle
        self.directionalOpacity = (mode == .directional ? opacity : nil) ?? directionalOpacity
        self.directionalRadius = (mode == .directional ? radius : nil) ?? directionalRadius
        self.spreadOpacity = (mode == .spread ? opacity : nil) ?? spreadOpacity
        self.spreadRadius = (mode == .spread ? radius : nil) ?? spreadRadius
    }

    enum CodingKeys: String, CodingKey {
        case isEnabled, mode, color, distance, angle
        case directionalOpacity, directionalRadius
        case spreadOpacity, spreadRadius
        case opacity, radius // legacy fallback
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        let decodedMode = try c.decodeIfPresent(ShadowMode.self, forKey: .mode) ?? .spread
        self.mode = decodedMode
        self.color = try c.decodeIfPresent(CodableColor.self, forKey: .color) ?? .black
        self.distance = try c.decodeIfPresent(Double.self, forKey: .distance) ?? 5
        self.angle = try c.decodeIfPresent(Double.self, forKey: .angle) ?? 295

        let legacyOpacity = try c.decodeIfPresent(Double.self, forKey: .opacity)
        let legacyRadius = try c.decodeIfPresent(Double.self, forKey: .radius)

        self.directionalOpacity = try c.decodeIfPresent(Double.self, forKey: .directionalOpacity)
            ?? (decodedMode == .directional ? legacyOpacity : nil)
            ?? 0.30
        self.directionalRadius = try c.decodeIfPresent(Double.self, forKey: .directionalRadius)
            ?? (decodedMode == .directional ? legacyRadius : nil)
            ?? 5
        self.spreadOpacity = try c.decodeIfPresent(Double.self, forKey: .spreadOpacity)
            ?? (decodedMode == .spread ? legacyOpacity : nil)
            ?? 0.20
        self.spreadRadius = try c.decodeIfPresent(Double.self, forKey: .spreadRadius)
            ?? (decodedMode == .spread ? legacyRadius : nil)
            ?? 10
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(isEnabled, forKey: .isEnabled)
        try c.encode(mode, forKey: .mode)
        try c.encode(color, forKey: .color)
        try c.encode(distance, forKey: .distance)
        try c.encode(angle, forKey: .angle)
        try c.encode(directionalOpacity, forKey: .directionalOpacity)
        try c.encode(directionalRadius, forKey: .directionalRadius)
        try c.encode(spreadOpacity, forKey: .spreadOpacity)
        try c.encode(spreadRadius, forKey: .spreadRadius)
    }

    static let directionalDefault = ShadowStyle(
        isEnabled: true,
        mode: .directional,
        color: .black,
        distance: 5,
        angle: 295,
        directionalOpacity: 0.30,
        directionalRadius: 5,
        spreadOpacity: 0.20,
        spreadRadius: 10
    )

    static let spreadDefault = ShadowStyle(
        isEnabled: true,
        mode: .spread,
        color: .black,
        distance: 5,
        angle: 295,
        directionalOpacity: 0.30,
        directionalRadius: 5,
        spreadOpacity: 0.20,
        spreadRadius: 10
    )

    static let appendedRegionDefault = ShadowStyle(
        isEnabled: true,
        mode: .spread,
        color: .black,
        distance: 5,
        angle: 295,
        directionalOpacity: 0.30,
        directionalRadius: 5,
        spreadOpacity: 0.40,
        spreadRadius: 10
    )

    static let `default` = ShadowStyle.spreadDefault

    static let none = ShadowStyle(
        isEnabled: false,
        mode: .spread,
        color: .black,
        distance: 5,
        angle: 295,
        directionalOpacity: 0.30,
        directionalRadius: 5,
        spreadOpacity: 0.20,
        spreadRadius: 10
    )

    var requiredPadding: CGFloat {
        guard isEnabled else { return 0 }
        let distPad: CGFloat = mode == .directional ? CGFloat(abs(distance)) : 0
        return ceil(CGFloat(radius) * 1.9 + distPad)
    }
}

struct BorderStyle: Codable, Equatable {
    var isEnabled: Bool
    var color: CodableColor
    var width: Double
    var cornerRadius: Double
    var isDashed: Bool

    /// macOS Crayon "Aluminum" (#999999)
    static let aluminum = CodableColor(red: 0.6, green: 0.6, blue: 0.6, alpha: 1.0)
    /// macOS Crayon "Tin" / 주석 (#7F7F7F)
    static let tin = CodableColor(red: 0.498, green: 0.498, blue: 0.498, alpha: 1.0)

    static let none = BorderStyle(
        isEnabled: false,
        color: aluminum,
        width: 1,
        cornerRadius: 0,
        isDashed: false
    )

    static let regionDefault = BorderStyle(
        isEnabled: false,
        color: CodableColor(red: 144.0 / 255.0, green: 144.0 / 255.0, blue: 144.0 / 255.0, alpha: 1.0),
        width: 1,
        cornerRadius: 31,
        isDashed: false
    )

    static let appendedRegionDefault = BorderStyle(
        isEnabled: true,
        color: tin,
        width: 1,
        cornerRadius: 8,
        isDashed: false
    )
}

enum ToolKind: String, CaseIterable, Identifiable {
    case select
    case hand
    case crop
    case expand
    case removeBackground
    case rectangle
    case ellipse
    case line
    case polyline
    case arrow
    case curvedArrow
    case text
    case stamp
    case customIcon
    case marquee
    case mosaic

    var id: String { rawValue }

    var label: String {
        switch self {
        case .select: return "선택"
        case .hand: return "이동"
        case .crop: return "자르기"
        case .expand: return "확장"
        case .removeBackground: return "배경 제거 · 개체 인식"
        case .rectangle: return "사각형"
        case .ellipse: return "원"
        case .line: return "선"
        case .polyline: return "꺾은선"
        case .arrow: return "화살표"
        case .curvedArrow: return "곡선 화살표"
        case .text: return "텍스트"
        case .stamp: return "스탬프"
        case .customIcon: return "아이콘"
        case .marquee: return "마크"
        case .mosaic: return "모자이크"
        }
    }

    var systemImage: String {
        switch self {
        case .select: return "cursorarrow"
        case .hand: return "hand.raised"
        case .crop: return "crop"
        case .expand: return "arrow.up.left.and.arrow.down.right"
        case .removeBackground: return "wand.and.stars"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .polyline: return "point.topleft.down.to.point.bottomright.curvepath"
        case .arrow: return "arrow.up.right"
        case .curvedArrow: return "scribble.variable"
        case .text: return "textformat"
        case .stamp: return "number.circle"
        case .customIcon: return "star.square.on.square"
        case .marquee: return "rectangle.dashed"
        case .mosaic: return "checkerboard.rectangle"
        }
    }
}

enum ShapeKind: String, Codable, CaseIterable {
    case rectangle
    case ellipse
    case line
    case polyline
    case arrow
    case curvedArrow
}

enum ArrowStartStyle: String, Codable, CaseIterable, Identifiable {
    case butt
    case round
    case dot

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .butt: return "직각"
        case .round: return "라운드"
        case .dot: return "둥근 점"
        }
    }
}

enum PolylineArrowPosition: String, Codable, CaseIterable, Identifiable {
    case none
    case start
    case end
    case both

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "없음"
        case .start: return "시작"
        case .end: return "끝"
        case .both: return "양끝"
        }
    }
}

enum ArrowEndStyle: String, Codable, CaseIterable, Identifiable {
    case triangle
    case open
    case diamond
    case dot
    case none

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .triangle: return "삼각 화살촉"
        case .open: return "열린 화살촉"
        case .diamond: return "다이아몬드"
        case .dot: return "둥근 점"
        case .none: return "없음"
        }
    }
}

enum StampKind: String, Codable, CaseIterable, Identifiable {
    case circleNumber
    case squareNumber
    case arrowRight
    case checkMark
    case pin
    case exclamation
    case settings
    case folder
    case search
    case copy
    case thumbsUp
    case thumbsDown
    case plus
    case minus
    case multiply
    case divide
    case plusMinus
    case equal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .circleNumber: return "원 숫자"
        case .squareNumber: return "사각 숫자"
        case .arrowRight: return "화살표"
        case .checkMark: return "체크"
        case .pin: return "핀"
        case .exclamation: return "강조"
        case .settings: return "설정"
        case .folder: return "폴더"
        case .search: return "검색"
        case .copy: return "복사"
        case .thumbsUp: return "추천"
        case .thumbsDown: return "비추천"
        case .plus: return "플러스"
        case .minus: return "빼기"
        case .multiply: return "곱하기"
        case .divide: return "나누기"
        case .plusMinus: return "오차"
        case .equal: return "이퀄"
        }
    }
}

enum ArrowStampStyle: String, Codable, CaseIterable, Identifiable {
    case classic
    case notched
    case chevron
    case doubleChevron
    case doubleHeaded
    case slim
    case circleBadge
    case curved

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .classic: return "기본"
        case .notched: return "꼬리 홈"
        case .chevron: return "꺾쇠"
        case .doubleChevron: return "이중 꺾쇠"
        case .doubleHeaded: return "양방향"
        case .slim: return "얇은 선"
        case .circleBadge: return "원형 배지"
        case .curved: return "곡선"
        }
    }

    var systemImage: String {
        switch self {
        case .classic: return "arrowshape.right.fill"
        case .notched: return "paperplane.fill"
        case .chevron: return "chevron.right"
        case .doubleChevron: return "chevron.right.2"
        case .doubleHeaded: return "arrow.left.and.right"
        case .slim: return "arrow.right"
        case .circleBadge: return "arrow.right.circle.fill"
        case .curved: return "arrowshape.turn.up.right.fill"
        }
    }
}

enum MarqueeSelectionMode: String, Codable, CaseIterable, Identifiable {
    case rectangle
    case ellipse
    case freehand

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rectangle: return "사각형"
        case .ellipse: return "원형"
        case .freehand: return "자유형"
        }
    }
}

enum MosaicMode: String, Codable, CaseIterable {
    case pixelate
    case blur

    var displayName: String {
        switch self {
        case .pixelate: return "모자이크"
        case .blur: return "블러"
        }
    }
}

enum MosaicSelectionMode: String, Codable, CaseIterable, Identifiable {
    case rectangle
    case ellipse
    case lasso
    case polygonalLasso

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rectangle: return "사각형"
        case .ellipse: return "원형"
        case .lasso: return "올가미(Lasso)"
        case .polygonalLasso: return "선형 올가미(Polygonal Lasso)"
        }
    }

    var systemImage: String {
        switch self {
        case .rectangle: return "rectangle.dashed"
        case .ellipse: return "circle.dashed"
        case .lasso: return "lasso"
        case .polygonalLasso: return "pentagon"
        }
    }
}

enum ExportImageFormat: String, Codable, CaseIterable, Identifiable {
    case png
    case jpg

    var id: String { rawValue }
    var displayName: String { rawValue.uppercased() }
}

enum CanvasBackgroundMode: String, Codable, CaseIterable, Identifiable {
    case white
    case darkTransparent

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .white: return "흰색 배경"
        case .darkTransparent: return "투명 배경"
        }
    }
}

enum DualMonitorResolutionMode: String, Codable, CaseIterable, Identifiable {
    case keepOriginal
    case fitHeight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .keepOriginal: return "원본 해상도 유지"
        case .fitHeight: return "크기 맞춤"
        }
    }
}

enum WatermarkType: String, Codable, CaseIterable, Identifiable {
    case text
    case image

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .text: return "텍스트"
        case .image: return "이미지"
        }
    }
}

enum WatermarkPosition: String, Codable, CaseIterable, Identifiable {
    case topLeft, topCenter, topRight
    case middleLeft, center, middleRight
    case bottomLeft, bottomCenter, bottomRight

    var id: String { rawValue }
}

struct WatermarkConfig: Codable, Equatable {
    var isEnabled: Bool
    var type: WatermarkType
    var text: String
    var fontName: String
    var fontSize: Double
    var textColor: CodableColor
    var imagePath: String
    var imageScale: Double
    var opacity: Double
    var position: WatermarkPosition
    var marginX: Double
    var marginY: Double

    static let `default` = WatermarkConfig(
        isEnabled: false,
        type: .text,
        text: "© MyBlog",
        fontName: "Helvetica Neue",
        fontSize: 18,
        textColor: CodableColor(red: 0, green: 0, blue: 0, alpha: 0.75),
        imagePath: "",
        imageScale: 0.15,
        opacity: 0.7,
        position: .bottomRight,
        marginX: 20,
        marginY: 20
    )
}

enum ArrangeAction {
    case bringToFront
    case bringForward
    case sendBackward
    case sendToBack
}

enum AlignmentKind: String, CaseIterable {
    case left
    case centerHorizontal
    case right
    case top
    case centerVertical
    case bottom
    case distributeHorizontal
    case distributeVertical
}

enum TextHorizontalAlignment: String, Codable, CaseIterable, Identifiable {
    case left
    case center
    case right

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        }
    }

    var nsTextAlignment: NSTextAlignment {
        switch self {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        }
    }
}

struct TextProperties: Codable, Equatable {
    var text: String
    var fontName: String
    var fontSize: Double
    var isBold: Bool
    var isItalic: Bool
    var alignment: TextHorizontalAlignment
    var textColor: CodableColor
    var strokeEnabled: Bool
    var strokeColor: CodableColor
    var strokeWidth: Double
    var backgroundEnabled: Bool
    var backgroundColor: CodableColor
    var backgroundOpacity: Double
    var backgroundCornerRadius: Double
    var backgroundPadding: Double
    var backgroundBorderEnabled: Bool
    var backgroundBorderColor: CodableColor
    var backgroundBorderWidth: Double
    var backgroundBorderOpacity: Double
    var backgroundShadow: ShadowStyle
    var shadow: ShadowStyle

    init(
        text: String,
        fontName: String,
        fontSize: Double,
        isBold: Bool,
        isItalic: Bool,
        alignment: TextHorizontalAlignment,
        textColor: CodableColor,
        strokeEnabled: Bool,
        strokeColor: CodableColor,
        strokeWidth: Double,
        backgroundEnabled: Bool,
        backgroundColor: CodableColor,
        backgroundOpacity: Double = 1.0,
        backgroundCornerRadius: Double,
        backgroundPadding: Double,
        backgroundBorderEnabled: Bool,
        backgroundBorderColor: CodableColor,
        backgroundBorderWidth: Double,
        backgroundBorderOpacity: Double,
        backgroundShadow: ShadowStyle = .none,
        shadow: ShadowStyle
    ) {
        self.text = text
        self.fontName = fontName
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.alignment = alignment
        self.textColor = textColor
        self.strokeEnabled = strokeEnabled
        self.strokeColor = strokeColor
        self.strokeWidth = strokeWidth
        self.backgroundEnabled = backgroundEnabled
        self.backgroundColor = backgroundColor
        self.backgroundOpacity = backgroundOpacity
        self.backgroundCornerRadius = backgroundCornerRadius
        self.backgroundPadding = backgroundPadding
        self.backgroundBorderEnabled = backgroundBorderEnabled
        self.backgroundBorderColor = backgroundBorderColor
        self.backgroundBorderWidth = backgroundBorderWidth
        self.backgroundBorderOpacity = backgroundBorderOpacity
        self.backgroundShadow = backgroundShadow
        self.shadow = shadow
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decode(String.self, forKey: .text)
        fontName = try c.decode(String.self, forKey: .fontName)
        fontSize = try c.decode(Double.self, forKey: .fontSize)
        isBold = try c.decode(Bool.self, forKey: .isBold)
        isItalic = try c.decode(Bool.self, forKey: .isItalic)
        alignment = try c.decode(TextHorizontalAlignment.self, forKey: .alignment)
        textColor = try c.decode(CodableColor.self, forKey: .textColor)
        strokeEnabled = try c.decode(Bool.self, forKey: .strokeEnabled)
        strokeColor = try c.decode(CodableColor.self, forKey: .strokeColor)
        strokeWidth = try c.decode(Double.self, forKey: .strokeWidth)
        backgroundEnabled = try c.decode(Bool.self, forKey: .backgroundEnabled)
        backgroundColor = try c.decode(CodableColor.self, forKey: .backgroundColor)
        backgroundOpacity = try c.decodeIfPresent(Double.self, forKey: .backgroundOpacity) ?? 1.0
        backgroundCornerRadius = try c.decode(Double.self, forKey: .backgroundCornerRadius)
        backgroundPadding = try c.decode(Double.self, forKey: .backgroundPadding)
        backgroundBorderEnabled = try c.decodeIfPresent(Bool.self, forKey: .backgroundBorderEnabled) ?? false
        backgroundBorderColor = try c.decodeIfPresent(CodableColor.self, forKey: .backgroundBorderColor) ?? .white
        backgroundBorderWidth = try c.decodeIfPresent(Double.self, forKey: .backgroundBorderWidth) ?? 2
        backgroundBorderOpacity = try c.decodeIfPresent(Double.self, forKey: .backgroundBorderOpacity) ?? 1.0
        backgroundShadow = try c.decodeIfPresent(ShadowStyle.self, forKey: .backgroundShadow) ?? .none
        shadow = try c.decodeIfPresent(ShadowStyle.self, forKey: .shadow) ?? .none
    }

    static let `default` = TextProperties(
        text: "여기에 입력",
        fontName: EmbeddedFontManager.shared.defaultPostScriptName,
        fontSize: 28,
        isBold: true,
        isItalic: false,
        alignment: .center,
        textColor: .white,
        strokeEnabled: false,
        strokeColor: .black,
        strokeWidth: 2,
        backgroundEnabled: true,
        backgroundColor: CodableColor(red: 0.1, green: 0.1, blue: 0.14, alpha: 1.0),
        backgroundOpacity: 0.85,
        backgroundCornerRadius: 8,
        backgroundPadding: 10,
        backgroundBorderEnabled: false,
        backgroundBorderColor: .white,
        backgroundBorderWidth: 2,
        backgroundBorderOpacity: 1.0,
        backgroundShadow: .none,
        shadow: .none
    )
}

struct MosaicProperties: Codable, Equatable {
    var mode: MosaicMode
    var intensity: Double // pixel scale or blur radius
    var isEllipse: Bool
    var cornerRadiusEnabled: Bool
    var cornerRadius: Double

    init(
        mode: MosaicMode,
        intensity: Double,
        isEllipse: Bool,
        cornerRadiusEnabled: Bool = false,
        cornerRadius: Double = 16
    ) {
        self.mode = mode
        self.intensity = intensity
        self.isEllipse = isEllipse
        self.cornerRadiusEnabled = cornerRadiusEnabled
        self.cornerRadius = cornerRadius
    }

    enum CodingKeys: String, CodingKey {
        case mode, intensity, isEllipse, cornerRadiusEnabled, cornerRadius
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = try c.decode(MosaicMode.self, forKey: .mode)
        intensity = try c.decode(Double.self, forKey: .intensity)
        isEllipse = try c.decode(Bool.self, forKey: .isEllipse)
        cornerRadiusEnabled = try c.decodeIfPresent(Bool.self, forKey: .cornerRadiusEnabled) ?? false
        cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 16
    }

    static let `default` = MosaicProperties(
        mode: .pixelate,
        intensity: 10,
        isEllipse: false,
        cornerRadiusEnabled: false,
        cornerRadius: 16
    )
}

struct StampProperties: Codable, Equatable {
    var kind: StampKind
    var number: Int
    var backgroundEnabled: Bool
    var color: CodableColor
    var textColor: CodableColor
    var shadow: ShadowStyle
    var arrowStyle: ArrowStampStyle

    init(
        kind: StampKind,
        number: Int,
        backgroundEnabled: Bool = true,
        color: CodableColor,
        textColor: CodableColor,
        shadow: ShadowStyle,
        arrowStyle: ArrowStampStyle = .classic
    ) {
        self.kind = kind
        self.number = number
        self.backgroundEnabled = backgroundEnabled
        self.color = color
        self.textColor = textColor
        self.shadow = shadow
        self.arrowStyle = arrowStyle
    }

    enum CodingKeys: String, CodingKey {
        case kind, number, backgroundEnabled, color, textColor, shadow, arrowStyle
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(StampKind.self, forKey: .kind)
        number = try c.decode(Int.self, forKey: .number)
        backgroundEnabled = try c.decodeIfPresent(Bool.self, forKey: .backgroundEnabled) ?? true
        color = try c.decode(CodableColor.self, forKey: .color)
        textColor = try c.decode(CodableColor.self, forKey: .textColor)
        shadow = try c.decode(ShadowStyle.self, forKey: .shadow)
        arrowStyle = try c.decodeIfPresent(ArrowStampStyle.self, forKey: .arrowStyle) ?? .classic
    }

    static let `default` = StampProperties(
        kind: .circleNumber,
        number: 1,
        backgroundEnabled: true,
        color: .red,
        textColor: .white,
        shadow: ShadowStyle(isEnabled: true, mode: .directional, color: .black, opacity: 0.25, radius: 6, distance: 3, angle: 90),
        arrowStyle: .classic
    )
}

struct CustomIconProperties: Codable, Equatable {
    var iconID: UUID
    var tintEnabled: Bool
    var tintColor: CodableColor
    var shadow: ShadowStyle
}

struct ShapeProperties: Codable, Equatable {
    var kind: ShapeKind
    var fillEnabled: Bool
    var fillColor: CodableColor
    var fillOpacity: Double
    var strokeEnabled: Bool
    var strokeColor: CodableColor
    var strokeWidth: Double
    var cornerRadius: Double
    var isDashed: Bool
    var arrowStartStyle: ArrowStartStyle
    var arrowEndStyle: ArrowEndStyle
    var polylineArrowPosition: PolylineArrowPosition
    var polylineArrowStyle: ArrowEndStyle
    var shadow: ShadowStyle

    init(
        kind: ShapeKind,
        fillEnabled: Bool,
        fillColor: CodableColor,
        fillOpacity: Double = 0.2,
        strokeEnabled: Bool = true,
        strokeColor: CodableColor,
        strokeWidth: Double,
        cornerRadius: Double,
        isDashed: Bool,
        arrowStartStyle: ArrowStartStyle,
        arrowEndStyle: ArrowEndStyle,
        polylineArrowPosition: PolylineArrowPosition = .none,
        polylineArrowStyle: ArrowEndStyle = .triangle,
        shadow: ShadowStyle
    ) {
        self.kind = kind
        self.fillEnabled = fillEnabled
        self.fillColor = fillColor
        self.fillOpacity = fillOpacity
        self.strokeEnabled = strokeEnabled
        self.strokeColor = strokeColor
        self.strokeWidth = strokeWidth
        self.cornerRadius = cornerRadius
        self.isDashed = isDashed
        self.arrowStartStyle = arrowStartStyle
        self.arrowEndStyle = arrowEndStyle
        self.polylineArrowPosition = polylineArrowPosition
        self.polylineArrowStyle = polylineArrowStyle
        self.shadow = shadow
    }

    enum CodingKeys: String, CodingKey {
        case kind, fillEnabled, fillColor, fillOpacity
        case strokeEnabled, strokeColor, strokeWidth, cornerRadius, isDashed
        case arrowStartStyle, arrowEndStyle, polylineArrowPosition, polylineArrowStyle, shadow
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.kind = try c.decode(ShapeKind.self, forKey: .kind)
        self.fillEnabled = try c.decodeIfPresent(Bool.self, forKey: .fillEnabled) ?? false
        self.fillColor = try c.decodeIfPresent(CodableColor.self, forKey: .fillColor) ?? .red
        self.fillOpacity = try c.decodeIfPresent(Double.self, forKey: .fillOpacity) ?? 1.0
        self.strokeEnabled = try c.decodeIfPresent(Bool.self, forKey: .strokeEnabled) ?? true
        self.strokeColor = try c.decodeIfPresent(CodableColor.self, forKey: .strokeColor) ?? .red
        self.strokeWidth = try c.decodeIfPresent(Double.self, forKey: .strokeWidth) ?? 4
        self.cornerRadius = try c.decodeIfPresent(Double.self, forKey: .cornerRadius) ?? 8
        self.isDashed = try c.decodeIfPresent(Bool.self, forKey: .isDashed) ?? false
        self.arrowStartStyle = try c.decodeIfPresent(ArrowStartStyle.self, forKey: .arrowStartStyle) ?? .round
        self.arrowEndStyle = try c.decodeIfPresent(ArrowEndStyle.self, forKey: .arrowEndStyle)
            ?? ((kind == .arrow || kind == .curvedArrow) ? .triangle : .none)
        self.polylineArrowPosition = try c.decodeIfPresent(PolylineArrowPosition.self, forKey: .polylineArrowPosition) ?? .none
        self.polylineArrowStyle = try c.decodeIfPresent(ArrowEndStyle.self, forKey: .polylineArrowStyle) ?? .triangle
        self.shadow = try c.decodeIfPresent(ShadowStyle.self, forKey: .shadow) ?? .none
    }

    static func `default`(kind: ShapeKind) -> ShapeProperties {
        ShapeProperties(
            kind: kind,
            fillEnabled: false,
            fillColor: .red,
            fillOpacity: 0.2,
            strokeEnabled: true,
            strokeColor: .red,
            strokeWidth: 4,
            cornerRadius: 8,
            isDashed: false,
            arrowStartStyle: .round,
            arrowEndStyle: (kind == .arrow || kind == .curvedArrow) ? .triangle : .none,
            shadow: .none
        )
    }
}

enum LayerContent: Equatable {
    case image(NSImage, border: BorderStyle, shadow: ShadowStyle)
    case shape(ShapeProperties)
    case text(TextProperties)
    case stamp(StampProperties)
    case customIcon(CustomIconProperties)
    case mosaic(MosaicProperties)
}

struct BezierHandleOffset: Codable, Equatable {
    var inOffset: CGPoint
    var outOffset: CGPoint
    var hasCustomIn: Bool
    var hasCustomOut: Bool

    static let auto = BezierHandleOffset(inOffset: .zero, outOffset: .zero, hasCustomIn: false, hasCustomOut: false)
}

struct CanvasLayer: Identifiable, Equatable {
    let id: UUID
    var groupID: UUID?
    var frame: CGRect // top-left origin in document coordinates
    var startPoint: CGPoint? // used for line/arrow
    var endPoint: CGPoint?   // used for line/arrow
    var controlPoints: [CGPoint]? // used for curved arrow anchor points
    var handleOffsets: [BezierHandleOffset]? // optional custom Bezier curvature handles per anchor
    var rotation: Double     // degrees
    var opacity: Double
    var content: LayerContent

    init(
        id: UUID = UUID(),
        groupID: UUID? = nil,
        frame: CGRect,
        startPoint: CGPoint? = nil,
        endPoint: CGPoint? = nil,
        controlPoints: [CGPoint]? = nil,
        handleOffsets: [BezierHandleOffset]? = nil,
        rotation: Double = 0,
        opacity: Double = 1.0,
        content: LayerContent
    ) {
        self.id = id
        self.groupID = groupID
        self.frame = frame
        self.startPoint = startPoint
        self.endPoint = endPoint
        self.controlPoints = controlPoints
        self.handleOffsets = handleOffsets
        self.rotation = rotation
        self.opacity = opacity
        self.content = content
    }

    var displayName: String {
        switch content {
        case .image: return "이미지"
        case .shape(let p):
            switch p.kind {
            case .rectangle: return "사각형"
            case .ellipse: return "원"
            case .line: return "선"
            case .polyline: return "꺾은선"
            case .arrow: return "화살표"
            case .curvedArrow: return "곡선 화살표"
            }
        case .text(let p): return p.text.isEmpty ? "텍스트" : String(p.text.prefix(12))
        case .stamp(let p): return "\(p.kind.displayName) \(p.number)"
        case .customIcon: return "등록 아이콘"
        case .mosaic(let p): return p.mode.displayName
        }
    }

    static func == (lhs: CanvasLayer, rhs: CanvasLayer) -> Bool {
        lhs.id == rhs.id &&
        lhs.groupID == rhs.groupID &&
        lhs.frame == rhs.frame &&
        lhs.startPoint == rhs.startPoint &&
        lhs.endPoint == rhs.endPoint &&
        lhs.controlPoints == rhs.controlPoints &&
        lhs.handleOffsets == rhs.handleOffsets &&
        lhs.rotation == rhs.rotation &&
        lhs.opacity == rhs.opacity &&
        lhs.content == rhs.content
    }
}

enum CanvasExpandUnit: String, CaseIterable, Identifiable {
    case pixels
    case percent

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pixels: return "픽셀 (px)"
        case .percent: return "퍼센트 (%)"
        }
    }
}

struct CanvasExpansion: Codable, Equatable {
    var top: CGFloat = 0
    var bottom: CGFloat = 0
    var left: CGFloat = 0
    var right: CGFloat = 0
    var backgroundColor: CodableColor = .white

    var isExpanded: Bool {
        top > 0 || bottom > 0 || left > 0 || right > 0
    }

    static let none = CanvasExpansion()
}

struct CanvasDocument: Equatable {
    var contentSize: CGSize // size of the main captured image (without shadow padding)
    var baseImage: NSImage?
    var baseBorder: BorderStyle = .regionDefault
    var baseShadow: ShadowStyle = .default
    var canvasExpansion: CanvasExpansion = .none
    var showWatermark: Bool = false
    var layers: [CanvasLayer] = []

    var totalPadding: CGFloat {
        let shadowPad = baseShadow.requiredPadding
        let borderPad = baseBorder.isEnabled ? CGFloat(baseBorder.width) : 0
        return max(shadowPad, borderPad)
    }

    var originalCanvasSize: CGSize {
        let pad = totalPadding
        return CGSize(width: contentSize.width + pad * 2, height: contentSize.height + pad * 2)
    }

    var canvasSize: CGSize {
        let orig = originalCanvasSize
        return CGSize(
            width: orig.width + canvasExpansion.left + canvasExpansion.right,
            height: orig.height + canvasExpansion.top + canvasExpansion.bottom
        )
    }

    var baseContentRect: CGRect {
        let pad = totalPadding
        return CGRect(
            x: pad + canvasExpansion.left,
            y: pad + canvasExpansion.top,
            width: contentSize.width,
            height: contentSize.height
        )
    }

    static func empty() -> CanvasDocument {
        CanvasDocument(contentSize: CGSize(width: 960, height: 600), baseImage: nil)
    }
}
