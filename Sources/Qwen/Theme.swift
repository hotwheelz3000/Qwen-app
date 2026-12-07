import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// Light / dark / follow the phone. Studio is a dark design; Dark is the default.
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

/// Studio design tokens. Every value here is listed by role in DESIGN.md; change both together.
enum Theme {
    static let appearanceKey = "appearance"
    static let accentKey = "accentHex"
    static let defaultAccent = "D4FF3A"

    /// Signal colours, like the LEDs on a mixer. All pass 7:1 against `onAccent` ink.
    static let presets: [AccentPreset] = [
        AccentPreset(name: "Lime", hex: "D4FF3A"),
        AccentPreset(name: "Amber", hex: "FFD23F"),
        AccentPreset(name: "Ember", hex: "FF7A45"),
        AccentPreset(name: "Rose", hex: "FF6B9A"),
        AccentPreset(name: "Violet", hex: "B79CFF"),
        AccentPreset(name: "Chalk", hex: "E8E8E3"),
    ]

    // MARK: Color roles

    static let background = Color.dynamic(light: 0xF3F4F2, dark: 0x0B0C0E)   // color-ground
    static let surface = Color.dynamic(light: 0xFFFFFF, dark: 0x121418)      // color-surface
    static let raised = Color.dynamic(light: 0xE9EBE7, dark: 0x1A1D22)       // color-raised
    static let border = Color.dynamic(light: 0xD3D6D0, dark: 0x262A30)       // color-line
    static let text = Color.dynamic(light: 0x111214, dark: 0xECEDEE)         // color-text
    static let textMuted = Color.dynamic(light: 0x4C5157, dark: 0xA3A9B0)    // color-text-muted
    static let textFaint = Color.dynamic(light: 0x5F646B, dark: 0x858B93)    // color-text-faint
    static let danger = Color.dynamic(light: 0xC2412D, dark: 0xFF6B6B)       // color-danger

    // MARK: Spacing (space-1 … space-8)

    static let space1: CGFloat = 4
    static let space2: CGFloat = 8
    static let space3: CGFloat = 12
    static let space4: CGFloat = 16
    static let space5: CGFloat = 20
    static let space6: CGFloat = 24
    static let space8: CGFloat = 32

    // MARK: Radii

    static let radiusChip: CGFloat = 8
    static let radiusControl: CGFloat = 12
    static let radiusField: CGFloat = 16
    static let radiusBubble: CGFloat = 18

    // MARK: Sizes

    static let controlSize: CGFloat = 44

    // MARK: Type roles

    static let display = Font.system(size: 34, weight: .bold).width(.expanded)          // type-display
    static let title = Font.system(size: 17, weight: .semibold).width(.expanded)        // type-title
    static let body = Font.system(size: 16)                                             // type-body
    static let label = Font.system(size: 14, weight: .medium)                           // type-label
    static let data = Font.system(size: 11, weight: .medium, design: .monospaced)       // type-data
    static let dataLarge = Font.system(size: 17, weight: .bold, design: .monospaced)    // type-data-lg

    // MARK: Motion

    /// Press: fast compress, spring back with a small overshoot.
    static let press = Animation.spring(response: 0.22, dampingFraction: 0.62)
    /// Rows and panels arriving.
    static let enter = Animation.spring(response: 0.34, dampingFraction: 0.86)
    /// Exits are quicker than entrances.
    static let exit = Animation.easeOut(duration: 0.14)
}

extension Color {
    /// "D4FF3A" or "#D4FF3A". Falls back to the default accent if it can't be read.
    init(hex: String) {
        self.init(rgb: Self.rgbValue(hex))
    }

    init(rgb: UInt32) {
        self.init(
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    static func rgbValue(_ hex: String) -> UInt32 {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        return UInt32(cleaned, radix: 16) ?? UInt32(Theme.defaultAccent, radix: 16) ?? 0
    }

    /// Ink for text and icons on an accent fill: near-black on light accents, white on dark ones.
    static func onAccent(_ hex: String) -> Color {
        let rgb = rgbValue(hex)
        func channel(_ shift: UInt32) -> Double {
            let value = Double((rgb >> shift) & 0xFF) / 255
            return value <= 0.039_28 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        return luminance > 0.18 ? Color(rgb: 0x0B0C0E) : .white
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

/// The app-wide accent hex, so views can pick ink that reads on it.
private struct AccentHexKey: EnvironmentKey {
    static let defaultValue = Theme.defaultAccent
}

extension EnvironmentValues {
    var accentHex: String {
        get { self[AccentHexKey.self] }
        set { self[AccentHexKey.self] = newValue }
    }
}
