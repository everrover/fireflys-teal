import SwiftUI
import UIKit

/// Semantic tokens from `styles/tokens.css` (keep in sync with that file and lib/accents.js). Dark (neon orange emphasis) is the default; light uses blue accents.
struct Palette: Equatable {
    var isDark: Bool
    var accent = "auto"
    var ink, canvas, paper, surface, input, line, muted, subtle: Color
    var blue, accentHover, accentInk, emphasis, emphasisHover, highlight, highlightLine, buttonInk: Color
    var sidebar, sidebarInk, sidebarMuted, info, danger, dangerBg, dangerLine, shadow: Color
    private var emphasisRGB: (Double, Double, Double)
    private var surfaceRGB: (Double, Double, Double)

    static func == (a: Palette, b: Palette) -> Bool { a.isDark == b.isDark && a.accent == b.accent }

    /// The dark or light palette with an accent from Settings › Display applied, like `[data-accent]` in styles/tokens.css.
    /// `auto` changes nothing. Other accents also recolour the structural `blue` fill, as on the web.
    static func make(dark: Bool, accent id: String) -> Palette {
        var palette = dark ? Palette.dark : Palette.light
        let accent = Accent.named(id)
        guard accent.id != "auto" else { return palette }
        let v = dark ? accent.dark : accent.light
        palette.accent = accent.id
        palette.emphasis = c(v.emphasis); palette.emphasisHover = c(v.emphasisHover); palette.accentInk = c(v.emphasis)
        palette.blue = c(v.fill); palette.accentHover = c(v.fill)
        palette.highlight = c(v.highlight); palette.highlightLine = c(v.highlightLine)
        palette.emphasisRGB = rgb(v.emphasis)
        return palette
    }

    /// Primary/accent buttons: orange in dark mode, blue in light mode.
    var primaryFill: Color { isDark ? emphasis : blue }
    var primaryHover: Color { isDark ? emphasisHover : accentHover }

    /// `color-mix(in srgb, emphasis N%, surface)` used by heatmap levels.
    func emphasisMix(_ amount: Double) -> Color {
        Color(red: emphasisRGB.0 * amount + surfaceRGB.0 * (1 - amount),
              green: emphasisRGB.1 * amount + surfaceRGB.1 * (1 - amount),
              blue: emphasisRGB.2 * amount + surfaceRGB.2 * (1 - amount))
    }


    private static func rgb(_ hex: UInt32) -> (Double, Double, Double) {
        (Double((hex >> 16) & 0xFF) / 255, Double((hex >> 8) & 0xFF) / 255, Double(hex & 0xFF) / 255)
    }
    private static func c(_ hex: UInt32, _ alpha: Double = 1) -> Color {
        let (r, g, b) = rgb(hex)
        return Color(red: r, green: g, blue: b, opacity: alpha)
    }

    static let dark = Palette(
        isDark: true, ink: c(0xE8EDF3), canvas: c(0x101317), paper: c(0x171C22), surface: c(0x1E252D), input: c(0x12171D), line: c(0x35404D),
        muted: c(0xA1ADBB), subtle: c(0x8493A5), blue: c(0x00B8FF), accentHover: c(0x35C7FF), accentInk: c(0x65D4FF), emphasis: c(0xFF7A2B),
        emphasisHover: c(0xFF9454), highlight: c(0x30231B), highlightLine: c(0x885334), buttonInk: c(0x101317), sidebar: c(0x0B0E12),
        sidebarInk: c(0xE8EDF3), sidebarMuted: c(0xA1ADBB), info: c(0x152733), danger: c(0xFFB1A1), dangerBg: c(0x351E1A),
        dangerLine: c(0x8C4C40), shadow: c(0x000000, 0.47), emphasisRGB: rgb(0xFF7A2B), surfaceRGB: rgb(0x1E252D))

    static let light = Palette(
        isDark: false, ink: c(0x111111), canvas: c(0xF3F3ED), paper: c(0xFFFFFF), surface: c(0xEAEAE3), input: c(0xFFFFFF), line: c(0xCECEC5),
        muted: c(0x62675F), subtle: c(0x72786F), blue: c(0x00B8FF), accentHover: c(0x35C7FF), accentInk: c(0x006B96), emphasis: c(0x006B96),
        emphasisHover: c(0x005475), highlight: c(0xE7F6FF), highlightLine: c(0x9BD8F1), buttonInk: c(0x101317), sidebar: c(0x0B0E12),
        sidebarInk: c(0xE8EDF3), sidebarMuted: c(0xA1ADBB), info: c(0xEDF6FC), danger: c(0xA43108), dangerBg: c(0xFFF0E7),
        dangerLine: c(0xE6AE97), shadow: c(0x000000, 0.13), emphasisRGB: rgb(0x006B96), surfaceRGB: rgb(0xEAEAE3))
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette.dark }
extension EnvironmentValues {
    var palette: Palette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

/// Arial for text, a monospace face for labels (Consolas on the web; Menlo on iOS), Georgia for italic quotes.
enum Fonts {
    static func text(_ size: CGFloat, bold: Bool = false, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(bold ? "Arial-BoldMT" : "ArialMT", size: size, relativeTo: style)
    }
    static func mono(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "Menlo-Bold" : "Menlo-Regular", size: size, relativeTo: .caption)
    }
    static func serifItalic(_ size: CGFloat) -> Font { .custom("Georgia-Italic", size: size, relativeTo: .body) }
}

enum ButtonKind { case normal, primary, text, danger, recording }

struct ThemedButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    @Environment(\.isEnabled) private var enabled
    var kind: ButtonKind = .normal
    var small = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let fill: Color = switch kind {
        case .primary: pressed ? palette.primaryHover : palette.primaryFill
        case .text: .clear
        case .danger: palette.dangerBg
        case .recording: palette.dangerBg
        case .normal: pressed ? palette.surface : palette.paper
        }
        let ink: Color = switch kind {
        case .primary: palette.buttonInk
        case .danger, .recording: palette.danger
        case .text: palette.emphasis
        case .normal: palette.ink
        }
        let border: Color = switch kind {
        case .primary: palette.primaryFill
        case .text: .clear
        case .danger, .recording: palette.dangerLine
        case .normal: palette.line
        }
        return configuration.label
            .font(Fonts.text(small ? 12 : 13, bold: true))
            .foregroundStyle(ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, kind == .text ? 4 : (small ? 11 : 15))
            .padding(.vertical, small ? 7 : 10)
            .frame(minHeight: small ? 36 : 44)
            .background(fill, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(border, lineWidth: 1))
            .opacity(enabled ? 1 : 0.45)
            .contentShape(Rectangle())
    }
}

struct IconButtonStyle: ButtonStyle {
    @Environment(\.palette) private var palette
    var active = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 19))
            .foregroundStyle(active || configuration.isPressed ? palette.emphasis : palette.muted)
            .frame(minWidth: 36, minHeight: 36)
            .background(configuration.isPressed ? palette.surface : .clear, in: RoundedRectangle(cornerRadius: 4))
            .contentShape(Rectangle())
    }
}

extension View {
    func themedButton(_ kind: ButtonKind = .normal, small: Bool = false) -> some View { buttonStyle(ThemedButtonStyle(kind: kind, small: small)) }

    func card(_ palette: Palette, radius: CGFloat = 7, border: Color? = nil) -> some View {
        background(palette.paper, in: RoundedRectangle(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(border ?? palette.line, lineWidth: 1))
    }

    func field(_ palette: Palette) -> some View {
        font(Fonts.text(15))
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(palette.input, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.line, lineWidth: 1))
    }
}

/// Theme choice ("dark" default or "light"), per device.
enum ThemePreference {
    private static var defaults: UserDefaults { .standard }
    static var value: String {
        get { defaults.string(forKey: "deyli-theme") == "light" ? "light" : "dark" }
        set { defaults.set(newValue == "light" ? "light" : "dark", forKey: "deyli-theme") }
    }
    /// Accent colour id (see `Accent.all`); unknown values fall back to `auto`. Device-only, like the theme.
    static var accent: String {
        get { Accent.named(defaults.string(forKey: "deyli-accent") ?? "auto").id }
        set { defaults.set(Accent.named(newValue).id, forKey: "deyli-accent") }
    }
    static var palette: Palette { Palette.make(dark: value != "light", accent: accent) }
}

/// Accent colours for Settings › Display, mirroring lib/accents.js and the [data-accent] tokens in styles/tokens.css.
/// `auto` keeps the original look: neon orange in dark mode, blue in light mode.
struct Accent: Identifiable, Equatable {
    struct Variant: Equatable { let emphasis, emphasisHover, fill, highlight, highlightLine: UInt32 }
    let id: String
    let label: String
    let dark: Variant
    let light: Variant

    static let all: [Accent] = [
        Accent(id: "auto", label: "Auto",
               dark: .init(emphasis: 0xFF7A2B, emphasisHover: 0xFF9454, fill: 0xFF7A2B, highlight: 0x30231B, highlightLine: 0x885334),
               light: .init(emphasis: 0x006B96, emphasisHover: 0x005475, fill: 0x00B8FF, highlight: 0xE7F6FF, highlightLine: 0x9BD8F1)),
        Accent(id: "pink", label: "Pink",
               dark: .init(emphasis: 0xFF5FA8, emphasisHover: 0xFF86BE, fill: 0xFF5FA8, highlight: 0x35192A, highlightLine: 0x8C3D64),
               light: .init(emphasis: 0xB0246A, emphasisHover: 0x8E1C55, fill: 0xFF6FB0, highlight: 0xFFEAF4, highlightLine: 0xF3B2D2)),
        Accent(id: "yellow", label: "Yellow",
               dark: .init(emphasis: 0xFFD23F, emphasisHover: 0xFFDD6B, fill: 0xFFD23F, highlight: 0x332B12, highlightLine: 0x8A7329),
               light: .init(emphasis: 0x8A6A00, emphasisHover: 0x6E5400, fill: 0xFFD23F, highlight: 0xFFF8DC, highlightLine: 0xECD681)),
        Accent(id: "blue", label: "Blue",
               dark: .init(emphasis: 0x4CC3FF, emphasisHover: 0x7AD2FF, fill: 0x00B8FF, highlight: 0x13293A, highlightLine: 0x2F6F94),
               light: .init(emphasis: 0x006B96, emphasisHover: 0x005475, fill: 0x00B8FF, highlight: 0xE7F6FF, highlightLine: 0x9BD8F1)),
        Accent(id: "orange", label: "Orange",
               dark: .init(emphasis: 0xFF7A2B, emphasisHover: 0xFF9454, fill: 0xFF7A2B, highlight: 0x30231B, highlightLine: 0x885334),
               light: .init(emphasis: 0xB4500F, emphasisHover: 0x8F3F0B, fill: 0xFF8A3D, highlight: 0xFFF1E6, highlightLine: 0xF2C29F)),
        Accent(id: "green", label: "Green",
               dark: .init(emphasis: 0x3DDC84, emphasisHover: 0x6BE59F, fill: 0x3DDC84, highlight: 0x15301F, highlightLine: 0x2F7A4C),
               light: .init(emphasis: 0x1A7A43, emphasisHover: 0x135F34, fill: 0x3DDC84, highlight: 0xE6F7EC, highlightLine: 0xA6DCB9)),
        Accent(id: "gray", label: "Gray",
               dark: .init(emphasis: 0xB8C2CF, emphasisHover: 0xCED6E0, fill: 0xB8C2CF, highlight: 0x252B33, highlightLine: 0x56606C),
               light: .init(emphasis: 0x4B5563, emphasisHover: 0x374151, fill: 0xC5CCD5, highlight: 0xEEF0F2, highlightLine: 0xC5CAD1)),
        Accent(id: "white", label: "White",
               dark: .init(emphasis: 0xFFFFFF, emphasisHover: 0xE6E9EE, fill: 0xF4F6F8, highlight: 0x262C34, highlightLine: 0x69737F),
               light: .init(emphasis: 0x1F2328, emphasisHover: 0x000000, fill: 0xE3E6EA, highlight: 0xECECEA, highlightLine: 0xBDBDB6)),
    ]
    static func named(_ id: String) -> Accent { all.first { $0.id == id } ?? all[0] }
}
