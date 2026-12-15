import SwiftUI
import UIKit
import FocusVaultCore

// MARK: - Color tokens

extension Color {
    /// A color that resolves differently in light and dark mode.
    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }

    /// Parses "#RRGGBB" / "RRGGBB".
    init?(hexString: String) {
        let s = hexString.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(hex: v)
    }

    var hexString: String {
        let c = UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02X%02X%02X", Int(round(r * 255)), Int(round(g * 255)), Int(round(b * 255)))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

/// Semantic design tokens. Views use these, never raw colors.
enum Theme {
    static let surfaceBase = Color(light: 0xF7F5F0, dark: 0x17181A)
    static let surfaceRaised = Color(light: 0xFFFFFF, dark: 0x212226)
    static let surfaceSunken = Color(light: 0xEFECE5, dark: 0x111214)
    static let borderSubtle = Color(light: 0xE3DFD6, dark: 0x2E3035)
    static let textPrimary = Color(light: 0x1D1D1F, dark: 0xF2F1EE)
    static let textSecondary = Color(light: 0x6B6A66, dark: 0xA3A29E)
    static let textTertiary = Color(light: 0x9C9A94, dark: 0x6E6D6A)
    static let accent = Color(light: 0x3D5A80, dark: 0x8FB3E0)
    static let danger = Color(light: 0xB54A3C, dark: 0xE8806F)
    static let success = Color(light: 0x4F7A56, dark: 0x8DBF8F)
    static let warning = Color(light: 0xA9741F, dark: 0xE2B866)
    static let codeBackground = Color(light: 0xF1EEE7, dark: 0x1C1D20)

    /// Default quadrant accents (muted coral, blue, amber, sage). Users can override them in Settings.
    static func defaultQuadrantColor(_ q: Quadrant) -> Color {
        switch q {
        case .doFirst: Color(light: 0xD9735F, dark: 0xE58B78)
        case .schedule: Color(light: 0x5B84B1, dark: 0x7FA3CC)
        case .delegate: Color(light: 0xD4A247, dark: 0xE2B866)
        case .eliminate: Color(light: 0x7E9F7F, dark: 0x9BB99B)
        }
    }

    /// Named swatches offered for projects, tags and quadrant overrides.
    static let swatches: [(name: String, hex: String)] = [
        ("Coral", "#D9735F"), ("Blue", "#5B84B1"), ("Amber", "#D4A247"), ("Sage", "#7E9F7F"),
        ("Plum", "#8E6C8A"), ("Teal", "#4E8F8B"), ("Slate", "#6B7785"), ("Rose", "#C46F86"),
        ("Ink", "#3D5A80"), ("Moss", "#6E7F4A")
    ]
}

// MARK: - Spacing, radii, motion

enum Spacing {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
}

enum Radius {
    static let chip: CGFloat = 8
    static let card: CGFloat = 12
    static let panel: CGFloat = 20
}

enum Metrics {
    /// Minimum practical touch target.
    static let minTouch: CGFloat = 44
}

enum Motion {
    /// Standard spring for state changes; collapses to a fade when Reduce Motion is on.
    static func standard(reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .snappy(duration: 0.28)
    }
}

// MARK: - Surfaces

struct CardSurface: ViewModifier {
    var radius: CGFloat = Radius.card
    var padding: CGFloat = Spacing.m

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.borderSubtle, lineWidth: 1))
            .shadow(color: .black.opacity(0.05), radius: 3, x: 0, y: 1)
    }
}

extension View {
    func cardSurface(radius: CGFloat = Radius.card, padding: CGFloat = Spacing.m) -> some View {
        modifier(CardSurface(radius: radius, padding: padding))
    }

    /// Standard warm background for full screens.
    func screenBackground() -> some View {
        background(Theme.surfaceBase.ignoresSafeArea())
    }
}

// MARK: - Typography

enum Typo {
    static let largeTitle = Font.largeTitle.weight(.bold)
    static let title = Font.title2.weight(.semibold)
    static let sectionHeader = Font.footnote.weight(.semibold)
    static let body = Font.body
    static let rowTitle = Font.body
    static let rowMeta = Font.footnote
    static let caption = Font.caption
    static let code = Font.system(.callout, design: .monospaced)
    /// Reading font for the knowledge editor (New York when "serif" is chosen in Settings).
    static func reading(serif: Bool) -> Font { .system(.body, design: serif ? .serif : .default) }
}
