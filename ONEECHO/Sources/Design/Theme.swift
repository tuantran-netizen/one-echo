import SwiftUI
import UIKit

// MARK: - Preferences

enum Prefs {
    static let appearance = "appearance"
    static let autoTranscribe = "autoTranscribe"
    static let speechLanguage = "speechLanguage"
    static let separateSpeakers = "separateSpeakers"
    static let haptics = "haptics"
    static let hasOnboarded = "hasOnboarded"
    static let sortOption = "sortOption"
    static let neuralEngine = "neuralEngine"
    static let whisperModel = "whisperModel"
    static let autoDetectLanguage = "autoDetectLanguage"
    static let liveTranslationTarget = "liveTranslationTarget"
    static let liveTranslationEnabled = "liveTranslationEnabled"
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Hệ thống"
        case .light: return "Sáng"
        case .dark: return "Tối"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

// MARK: - Design tokens

enum Echo {
    /// Mint at full brightness fails contrast on the light background (≈1.5:1),
    /// so the tint darkens for light mode while the gradient keeps the bright mint.
    static let accent = Color.dyn(light: 0x067F58, dark: 0x2FE6A8)
    static let mint = Color(hex: 0x2FE6A8)
    static let cyan = Color(hex: 0x5FD8FF)
    static let ink = Color(hex: 0x04120C)

    static let bg = Color.dyn(light: 0xF6F8F7, dark: 0x070A09)
    static let surface = Color.dyn(light: 0xFFFFFF, dark: 0x111614)
    static let surface2 = Color.dyn(light: 0xEDF1EF, dark: 0x1A2120)
    static let border = Color.dyn(light: 0xE1E7E4, dark: 0x232C29)
    static let text = Color.dyn(light: 0x0A110E, dark: 0xF1F6F3)
    static let muted = Color.dyn(light: 0x66716C, dark: 0x8E9C96)
    static let danger = Color.dyn(light: 0xC8373D, dark: 0xFF5C63)
    static let warning = Color.dyn(light: 0x96600A, dark: 0xFFB13B)

    static let gradient = LinearGradient(
        colors: [mint, cyan],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let radius: CGFloat = 24
    static let screenPadding: CGFloat = 20
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: alpha
        )
    }

    static func dyn(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha
        )
    }
}

extension Font {
    static func echo(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    static func numeral(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}
