import AppKit
import CoreText
import Foundation

struct EmbeddedFontFamily: Identifiable, Hashable {
    var id: String { "\(category)|\(name)" }
    let name: String
    let category: String
    let weights: [EmbeddedFontItem]

    var defaultFont: EmbeddedFontItem {
        if let reg = weights.first(where: { $0.weightLabel == "Regular" || $0.weightLabel == "M" || $0.weightLabel == "Medium" }) {
            return reg
        }
        return weights[0]
    }
}

struct EmbeddedFontItem: Identifiable, Hashable {
    let id: String // PostScript name
    let postScriptName: String
    let displayName: String
    let familyName: String
    let weightLabel: String
    let category: String
    let fileName: String
}

struct EmbeddedFontCategory: Identifiable {
    var id: String { name }
    let name: String
    let fonts: [EmbeddedFontItem]
    let families: [EmbeddedFontFamily]
}

final class EmbeddedFontManager: ObservableObject {
    static let shared = EmbeddedFontManager()

    @Published private(set) var categories: [EmbeddedFontCategory] = []
    @Published private(set) var allFonts: [EmbeddedFontItem] = []
    private var fontByPostScript: [String: EmbeddedFontItem] = [:]
    private var fontByDisplay: [String: EmbeddedFontItem] = [:]
    private var familyByPostScript: [String: EmbeddedFontFamily] = [:]

    private init() {
        loadAndRegisterAll()
    }

    var defaultPostScriptName: String {
        if let pretendard = allFonts.first(where: { $0.fileName.localizedCaseInsensitiveContains("Pretendard") }) {
            return pretendard.postScriptName
        }
        return allFonts.first?.postScriptName ?? "Helvetica Neue"
    }

    func fontItem(for identifier: String) -> EmbeddedFontItem? {
        fontByPostScript[identifier] ?? fontByDisplay[identifier]
    }

    func family(for identifier: String) -> EmbeddedFontFamily? {
        if let item = fontItem(for: identifier) {
            return familyByPostScript[item.postScriptName]
        }
        return nil
    }

    func displayName(for identifier: String) -> String {
        fontItem(for: identifier)?.displayName ?? identifier
    }

    func nsFont(for identifier: String, size: CGFloat) -> NSFont {
        if let item = fontItem(for: identifier), let f = NSFont(name: item.postScriptName, size: size) {
            return f
        }
        if let f = NSFont(name: identifier, size: size) {
            return f
        }
        if let fallback = NSFont(name: defaultPostScriptName, size: size) {
            return fallback
        }
        return NSFont.systemFont(ofSize: size)
    }

    private func fontsDirectoryURL() -> URL? {
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("Fonts", isDirectory: true),
           FileManager.default.fileExists(atPath: resURL.path) {
            return resURL
        }
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        for dirName in ["Fonts", "fonts"] {
            let devURL = cwd.appendingPathComponent(dirName, isDirectory: true)
            if FileManager.default.fileExists(atPath: devURL.path) {
                return devURL
            }
        }
        return nil
    }

    private func loadAndRegisterAll() {
        guard let dir = fontsDirectoryURL() else { return }

        // Map normalized filename -> URL for NFC/NFD-safe Korean filename matching
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        var fileMap: [String: URL] = [:]
        for url in files {
            let ext = url.pathExtension.lowercased()
            guard ext == "ttf" || ext == "otf" else { continue }
            fileMap[url.lastPathComponent.precomposedStringWithCanonicalMapping] = url
        }

        let mdURL = dir.appendingPathComponent("fonts.md")
        guard let mdContent = try? String(contentsOf: mdURL, encoding: .utf8) else { return }

        var parsedCategories: [EmbeddedFontCategory] = []
        var currentCategoryName = "기타"
        var currentItems: [EmbeddedFontItem] = []

        func flushCategory() {
            if !currentItems.isEmpty {
                // Group items sharing the same familyName into EmbeddedFontFamily
                var familyOrder: [String] = []
                var grouped: [String: [EmbeddedFontItem]] = [:]
                for item in currentItems {
                    if grouped[item.familyName] == nil {
                        familyOrder.append(item.familyName)
                        grouped[item.familyName] = []
                    }
                    grouped[item.familyName]?.append(item)
                }
                let families = familyOrder.map { name in
                    EmbeddedFontFamily(name: name, category: currentCategoryName, weights: grouped[name]!)
                }
                for fam in families {
                    for w in fam.weights {
                        familyByPostScript[w.postScriptName] = fam
                    }
                }
                parsedCategories.append(EmbeddedFontCategory(name: currentCategoryName, fonts: currentItems, families: families))
                currentItems = []
            }
        }

        for rawLine in mdContent.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") {
                flushCategory()
                currentCategoryName = line.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("*") || line.hasPrefix("-") {
                let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
                guard let colonRange = body.range(of: ":") else { continue }
                let rawFileName = String(body[..<colonRange.lowerBound]).trimmingCharacters(in: .whitespaces)
                let normalizedFile = rawFileName.precomposedStringWithCanonicalMapping
                var display = String(body[colonRange.upperBound...]).trimmingCharacters(in: .whitespaces)

                // Clean up minor typos in fonts.md display names
                display = display
                    .replacingOccurrences(of: "Meditm", with: "Medium")
                    .replacingOccurrences(of: "Meduim", with: "Medium")
                    .replacingOccurrences(of: "tvB 즐거운", with: "tvN 즐거운")

                guard let fontURL = fileMap[normalizedFile] else { continue }

                // Register font for this process only
                CTFontManagerRegisterFontsForURL(fontURL as CFURL, .process, nil)

                guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(fontURL as CFURL) as? [CTFontDescriptor],
                      let firstDesc = descriptors.first,
                      let psName = CTFontDescriptorCopyAttribute(firstDesc, kCTFontNameAttribute) as? String else {
                    continue
                }

                let (familyName, weightLabel) = splitFamilyAndWeight(from: display)
                let item = EmbeddedFontItem(
                    id: psName,
                    postScriptName: psName,
                    displayName: display,
                    familyName: familyName,
                    weightLabel: weightLabel,
                    category: currentCategoryName,
                    fileName: rawFileName
                )
                currentItems.append(item)
                fontByPostScript[psName] = item
                fontByDisplay[display] = item
            }
        }
        flushCategory()

        self.categories = parsedCategories
        self.allFonts = parsedCategories.flatMap(\.fonts)
    }

    private func splitFamilyAndWeight(from display: String) -> (family: String, weight: String) {
        let suffixes: [(suffix: String, label: String)] = [
            (" Extra Light", "Extra Light"),
            (" Extra Bold", "Extra Bold"),
            (" Semi Bold", "Semi Bold"),
            (" SemiBold", "SemiBold"),
            (" Medium", "Medium"),
            (" Regular", "Regular"),
            (" Light", "Light"),
            (" Thin", "Thin"),
            (" Bold", "Bold"),
            (" Black", "Black"),
            (" B", "Bold (B)"),
            (" M", "Medium (M)"),
            (" L", "Light (L)"),
            (" R", "Regular (R)")
        ]
        for (suffix, label) in suffixes {
            if display.hasSuffix(suffix) {
                let fam = String(display.dropLast(suffix.count)).trimmingCharacters(in: .whitespaces)
                if !fam.isEmpty {
                    return (fam, label)
                }
            }
        }
        // Handle compact suffix without space like "신라 문화체M" / "신라 문화체B" / "날쌘돌이체L"
        for (ch, label) in [("B", "Bold (B)"), ("M", "Medium (M)"), ("L", "Light (L)"), ("R", "Regular (R)")] {
            if display.hasSuffix("체\(ch)") {
                let fam = String(display.dropLast(1))
                return (fam, label)
            }
        }
        return (display, "Regular")
    }
}
