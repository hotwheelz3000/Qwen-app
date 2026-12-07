import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// Light / dark / follow the phone. Stored in Settings.
enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark

    var id: Self { self }

    var label: String {
        switch self {
        case .system: "Auto"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct AccentPreset: Identifiable {
    let name: String
    let hex: String
    var id: String { hex }
}

/// The app's colors: warm neutrals plus one accent the user picks.
enum Theme {
    static let appearanceKey = "appearance"
    static let accentKey = "accentHex"
    static let defaultAccent = "D4734A"

    static let presets: [AccentPreset] = [
        AccentPreset(name: "Ember", hex: "D4734A"),
        AccentPreset(name: "Ocean", hex: "3B82C4"),
        AccentPreset(name: "Forest", hex: "3F8F5F"),
        AccentPreset(name: "Grape", hex: "8B5CC7"),
        AccentPreset(name: "Rose", hex: "D0567A"),
        AccentPreset(name: "Graphite", hex: "707070"),
    ]

    static let background = Color.dynamic(light: 0xF7F5F0, dark: 0x1C1B19)
    static let surface = Color.dynamic(light: 0xEDE9E1, dark: 0x2A2825)
    static let border = Color.dynamic(light: 0xDDD8CE, dark: 0x3A3733)
}

extension Color {
    /// "D4734A" or "#D4734A". Falls back to the default accent if it can't be read.
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        let value = UInt32(cleaned, radix: 16) ?? UInt32(Theme.defaultAccent, radix: 16) ?? 0
        self.init(rgb: value)
    }

    init(rgb: UInt32) {
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    /// "RRGGBB" for saving a color picked in Settings.
    var hexString: String {
        #if canImport(UIKit)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        let clamp = { (part: CGFloat) in Int((min(max(part, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", clamp(red), clamp(green), clamp(blue))
        #else
        return Theme.defaultAccent
        #endif
    }

    static func dynamic(light: UInt32, dark: UInt32) -> Color {
        #if canImport(UIKit)
        let lightColor = UIColor(Color(rgb: light))
        let darkColor = UIColor(Color(rgb: dark))
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? darkColor : lightColor
        })
        #else
        return Color(rgb: dark)
        #endif
    }
}
