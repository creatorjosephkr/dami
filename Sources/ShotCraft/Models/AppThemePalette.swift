import AppKit
import SwiftUI

enum AppThemeMode: String, Codable, CaseIterable, Identifiable {
    case dami
    case dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .dami: return "담이 테마"
        case .dark: return "다크 테마"
        }
    }

    var colorScheme: ColorScheme {
        switch self {
        case .dami: return .light
        case .dark: return .dark
        }
    }

    var nsAppearanceName: NSAppearance.Name {
        switch self {
        case .dami: return .aqua
        case .dark: return .darkAqua
        }
    }
}

struct AppThemePalette {
    let mode: AppThemeMode

    var isDark: Bool { mode == .dark }

    /// Main window & toolbar background
    var windowBackground: Color {
        isDark
            ? Color(nsColor: .windowBackgroundColor)
            : Color(red: 0.965, green: 0.945, blue: 0.985) // soft lavender cream
    }

    /// Sidebar & Inspector panel background
    var panelBackground: Color {
        isDark
            ? Color(nsColor: .controlBackgroundColor)
            : Color(red: 0.988, green: 0.976, blue: 0.996) // warm ivory-lavender
    }

    /// Subtle elevated card/control surface
    var surfaceBackground: Color {
        isDark
            ? Color.white.opacity(0.08)
            : Color(red: 0.93, green: 0.90, blue: 0.96) // muted lilac mist
    }

    /// Hover / inactive button background
    var buttonBackground: Color {
        isDark
            ? Color.secondary.opacity(0.18)
            : Color(red: 0.91, green: 0.87, blue: 0.95)
    }

    /// Primary text color (high contrast)
    var primaryText: Color {
        isDark
            ? Color.white
            : Color(red: 0.19, green: 0.13, blue: 0.21) // deep plum-charcoal from Dami icon
    }

    /// Secondary text color
    var secondaryText: Color {
        isDark
            ? Color.white.opacity(0.65)
            : Color(red: 0.44, green: 0.36, blue: 0.47)
    }

    /// Primary brand accent (Dami soft violet-lavender / macOS blue in dark)
    var accent: Color {
        isDark
            ? Color(red: 0.22, green: 0.60, blue: 1.0)
            : Color(red: 0.54, green: 0.39, blue: 0.86) // Dami pastel violet
    }

    /// Coral-red accent matching Dami's marker pen
    var coralAccent: Color {
        Color(red: 0.86, green: 0.25, blue: 0.23)
    }

    /// Soft divider / border stroke
    var border: Color {
        isDark
            ? Color.white.opacity(0.14)
            : Color(red: 0.84, green: 0.78, blue: 0.90)
    }

    /// Slider inactive track
    var sliderTrack: Color {
        isDark
            ? Color.white.opacity(0.18)
            : Color(red: 0.82, green: 0.76, blue: 0.89)
    }

    /// Subtle pastel bar gradient matching Dami icon background
    var barBackground: some View {
        Group {
            if isDark {
                Color(nsColor: .windowBackgroundColor)
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.93, green: 0.89, blue: 0.98), // soft lavender
                        Color(red: 0.99, green: 0.93, blue: 0.92), // soft blush peach
                        Color(red: 0.91, green: 0.94, blue: 0.99)  // soft sky blue
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    /// Subtle empty-state backdrop gradient matching Dami icon
    var emptyCanvasBackground: some View {
        Group {
            if isDark {
                Color.clear
            } else {
                LinearGradient(
                    colors: [
                        Color(red: 0.95, green: 0.92, blue: 0.99),
                        Color(red: 0.99, green: 0.95, blue: 0.94),
                        Color(red: 0.93, green: 0.96, blue: 0.99)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    static func current(_ mode: AppThemeMode) -> AppThemePalette {
        AppThemePalette(mode: mode)
    }
}
