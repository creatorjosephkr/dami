import Foundation

enum FloatingBarLaunchMode: String, Codable, CaseIterable, Identifiable {
    case expanded
    case collapsed
    case hidden

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .expanded: return "펼치기"
        case .collapsed: return "닫기"
        case .hidden: return "숨기기"
        }
    }
}

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard
    private let key = "ShotCraft.AppSettings.v3"

    struct DataModel: Codable {
        var autoCopyToClipboard: Bool = true
        var captureSoundEnabled: Bool = true
        var autoSaveToFile: Bool = false
        var autoSaveFolder: String = {
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            return desktop?.path ?? NSHomeDirectory()
        }()
        var defaultProjectFolder: String = {
            let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            return desktop?.path ?? NSHomeDirectory()
        }()
        var filenameTemplate: String = "Dami_yyyy-MM-dd_HH-mm-ss"
        var defaultExportFormat: ExportImageFormat = .png
        var jpgQuality: Double = 0.9
        var jpgBackgroundColor: CodableColor = .white
        var dualMonitorMode: DualMonitorResolutionMode = .keepOriginal
        var defaultWindowShadow: ShadowStyle = .default
        var defaultRegionBorder: BorderStyle = .regionDefault
        var canvasBackground: CanvasBackgroundMode = .white
        static let defaultFloatingBarBorderColor = CodableColor(
            red: 171.0 / 255.0,
            green: 110.0 / 255.0,
            blue: 232.0 / 255.0,
            alpha: 1.0
        )
        static let defaultFavoriteColors: [CodableColor] = [
            CodableColor(red: 0.94, green: 0.27, blue: 0.27),
            CodableColor(red: 0.98, green: 0.45, blue: 0.09),
            CodableColor(red: 0.98, green: 0.80, blue: 0.08),
            CodableColor(red: 0.13, green: 0.77, blue: 0.37),
            CodableColor(red: 0.23, green: 0.51, blue: 0.96),
            CodableColor(red: 0.54, green: 0.39, blue: 0.86),
            CodableColor(red: 0.00, green: 0.00, blue: 0.00),
            CodableColor(red: 1.00, green: 1.00, blue: 1.00)
        ]

        var appTheme: AppThemeMode = .dami
        var floatingBarBackgroundOpacity: Double = 0.65
        var floatingBarBorderEnabled: Bool = true
        var floatingBarBorderColor: CodableColor = defaultFloatingBarBorderColor
        var floatingBarBorderWidth: Double = 1.0
        var floatingBarPinned: Bool = false
        var floatingBarPinnedX: Double? = nil
        var floatingBarPinnedY: Double? = nil
        var floatingBarPinnedExpanded: Bool = true
        var launchAtLogin: Bool = false
        var floatingBarLaunchMode: FloatingBarLaunchMode = .expanded
        var favoriteColors: [CodableColor] = defaultFavoriteColors
        var watermark: WatermarkConfig = .default
        var defaultStampSize: Double = 44

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            autoCopyToClipboard = try c.decodeIfPresent(Bool.self, forKey: .autoCopyToClipboard) ?? true
            captureSoundEnabled = try c.decodeIfPresent(Bool.self, forKey: .captureSoundEnabled) ?? true
            autoSaveToFile = try c.decodeIfPresent(Bool.self, forKey: .autoSaveToFile) ?? false
            let defaultDesktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first?.path ?? NSHomeDirectory()
            autoSaveFolder = try c.decodeIfPresent(String.self, forKey: .autoSaveFolder) ?? defaultDesktop
            defaultProjectFolder = try c.decodeIfPresent(String.self, forKey: .defaultProjectFolder) ?? defaultDesktop
            filenameTemplate = try c.decodeIfPresent(String.self, forKey: .filenameTemplate) ?? "Dami_yyyy-MM-dd_HH-mm-ss"
            defaultExportFormat = try c.decodeIfPresent(ExportImageFormat.self, forKey: .defaultExportFormat) ?? .png
            jpgQuality = try c.decodeIfPresent(Double.self, forKey: .jpgQuality) ?? 0.9
            jpgBackgroundColor = try c.decodeIfPresent(CodableColor.self, forKey: .jpgBackgroundColor) ?? .white
            dualMonitorMode = try c.decodeIfPresent(DualMonitorResolutionMode.self, forKey: .dualMonitorMode) ?? .keepOriginal
            defaultWindowShadow = try c.decodeIfPresent(ShadowStyle.self, forKey: .defaultWindowShadow) ?? .default
            defaultRegionBorder = try c.decodeIfPresent(BorderStyle.self, forKey: .defaultRegionBorder) ?? .regionDefault
            canvasBackground = try c.decodeIfPresent(CanvasBackgroundMode.self, forKey: .canvasBackground) ?? .white
            appTheme = try c.decodeIfPresent(AppThemeMode.self, forKey: .appTheme) ?? .dami
            floatingBarBackgroundOpacity = try c.decodeIfPresent(Double.self, forKey: .floatingBarBackgroundOpacity) ?? 0.65
            floatingBarBorderEnabled = try c.decodeIfPresent(Bool.self, forKey: .floatingBarBorderEnabled) ?? true
            floatingBarBorderColor = try c.decodeIfPresent(CodableColor.self, forKey: .floatingBarBorderColor)
                ?? Self.defaultFloatingBarBorderColor
            floatingBarBorderWidth = try c.decodeIfPresent(Double.self, forKey: .floatingBarBorderWidth) ?? 1.0
            floatingBarPinned = try c.decodeIfPresent(Bool.self, forKey: .floatingBarPinned) ?? false
            floatingBarPinnedX = try c.decodeIfPresent(Double.self, forKey: .floatingBarPinnedX)
            floatingBarPinnedY = try c.decodeIfPresent(Double.self, forKey: .floatingBarPinnedY)
            floatingBarPinnedExpanded = try c.decodeIfPresent(Bool.self, forKey: .floatingBarPinnedExpanded) ?? true
            launchAtLogin = try c.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
            floatingBarLaunchMode = try c.decodeIfPresent(FloatingBarLaunchMode.self, forKey: .floatingBarLaunchMode) ?? .expanded
            favoriteColors = try c.decodeIfPresent([CodableColor].self, forKey: .favoriteColors) ?? Self.defaultFavoriteColors
            watermark = try c.decodeIfPresent(WatermarkConfig.self, forKey: .watermark) ?? .default
            defaultStampSize = try c.decodeIfPresent(Double.self, forKey: .defaultStampSize) ?? 44
        }
    }

    struct FloatingBarPreview: Equatable {
        var backgroundOpacity: Double
        var borderEnabled: Bool
        var borderColor: CodableColor
        var borderWidth: Double
    }

    @Published var model: DataModel {
        didSet { save() }
    }
    @Published var floatingBarPreview: FloatingBarPreview? = nil

    private init() {
        let migrationKey = "ShotCraft.Migration.RegionBorderCornerRadius31"
        let floatingBarMigrationKey = "ShotCraft.Migration.FloatingBarDefaultsAB6EE8"
        let regionBorderDefaultMigrationKey = "ShotCraft.Migration.RegionBorderDisabled909090"
        if let data = defaults.data(forKey: key),
           var decoded = try? JSONDecoder().decode(DataModel.self, from: data) {
            var didMigrate = false
            if !defaults.bool(forKey: migrationKey) {
                if decoded.defaultRegionBorder.cornerRadius == 18 {
                    decoded.defaultRegionBorder.cornerRadius = 31
                }
                defaults.set(true, forKey: migrationKey)
                didMigrate = true
            }
            if !defaults.bool(forKey: floatingBarMigrationKey) {
                decoded.floatingBarBorderEnabled = true
                decoded.floatingBarBorderColor = DataModel.defaultFloatingBarBorderColor
                decoded.floatingBarBorderWidth = 1.0
                decoded.floatingBarBackgroundOpacity = 0.65
                defaults.set(true, forKey: floatingBarMigrationKey)
                didMigrate = true
            }
            if !defaults.bool(forKey: regionBorderDefaultMigrationKey) {
                decoded.defaultRegionBorder = .regionDefault
                defaults.set(true, forKey: regionBorderDefaultMigrationKey)
                didMigrate = true
            }
            self.model = decoded
            if didMigrate {
                save()
            }
        } else {
            defaults.set(true, forKey: migrationKey)
            defaults.set(true, forKey: floatingBarMigrationKey)
            defaults.set(true, forKey: regionBorderDefaultMigrationKey)
            self.model = DataModel()
        }
    }

    func save() {
        if let data = try? JSONEncoder().encode(model) {
            defaults.set(data, forKey: key)
        }
    }

    func addFavoriteColor(_ color: CodableColor) {
        guard !model.favoriteColors.contains(where: { $0.approximatelyEquals(color, includeAlpha: true) }) else {
            return
        }
        model.favoriteColors.append(color)
    }

    func removeFavoriteColor(at index: Int) {
        guard model.favoriteColors.indices.contains(index) else { return }
        model.favoriteColors.remove(at: index)
    }

    func generateFilename(ext: String) -> String {
        let formatter = DateFormatter()
        let template = model.filenameTemplate
        let now = Date()

        // Replace common date tokens if present
        let rawFormatted: String
        if template.contains("yyyy") || template.contains("HH") {
            formatter.dateFormat = template
                .replacingOccurrences(of: "Dami_", with: "'Dami_'")
                .replacingOccurrences(of: "ShotCraft_", with: "'ShotCraft_'")
            rawFormatted = formatter.string(from: now)
        } else {
            formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
            rawFormatted = "\(template)_\(formatter.string(from: now))"
        }

        let sanitized = Self.sanitizeFilenameComponent(rawFormatted)
        let safeExt = Self.sanitizeFilenameComponent(ext)
        let base = sanitized.isEmpty ? "Dami_\(Int(now.timeIntervalSince1970))" : sanitized
        return safeExt.isEmpty ? base : "\(base).\(safeExt)"
    }

    private static func sanitizeFilenameComponent(_ value: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:\0")
        let cleaned = value
            .components(separatedBy: forbidden)
            .joined(separator: "_")
            .replacingOccurrences(of: "..", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }
}
