import BitChordCore
import SwiftUI

// Ports ui/theme/Theme.kt. Android shipped SF Pro Display and hand-picked colours to look like
// Apple Music; on iOS the system font and semantic colours are that look already, so the palette
// only names the few values the app draws that iOS has no semantic colour for.

enum AppTheme {
    /// Apple Music's red, kept for the spots that want it whatever the theme (Replay's rank badge).
    static let accentRed = Color(red: 0xFA / 255, green: 0x2D / 255, blue: 0x48 / 255)

    /// Porcelain Rose shades palette (#F9DCEC → #4A4147) for tab-reactive backgrounds and active tint.
    static let porcelainRose = Color(red: 0xF9 / 255, green: 0xDC / 255, blue: 0xEC / 255)
    static let dustyRose = Color(red: 0xC7 / 255, green: 0xB3 / 255, blue: 0xBE / 255)
    static let fadedMauve = Color(red: 0x9C / 255, green: 0x8A / 255, blue: 0x95 / 255)
    static let antiquePlum = Color(red: 0x70 / 255, green: 0x62 / 255, blue: 0x6B / 255)
    static let elderberry = Color(red: 0x4A / 255, green: 0x41 / 255, blue: 0x47 / 255)
    static let dustyRoseInk = Color(red: 0x29 / 255, green: 0x21 / 255, blue: 0x26 / 255)

    /// Inverted monochrome ink for text/icons rendered over filled `Color.accentColor` pills
    /// (black on white in Dark Mode, white on black in Light Mode, matching Android `onPrimary`).
    static let onAccent = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? .black : .white })

    /// System iOS green kept on switch toggles now that global `AccentColor` is monochrome.
    static let switchTint = Color.green

    /// Subtle specular hairline around elevated glass / fallback pills.
    static let glassEdgeColor = Color.primary.opacity(0.10)

    /// Specular rim gradient shared by custom Liquid Glass capsules.
    static let glassRimGradient = LinearGradient(
        colors: [Color.white.opacity(0.32), Color.white.opacity(0.06), Color.white.opacity(0.16)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// The page gutter every shelf and row lines up on (Android's `PAGE_GUTTER`).
    static let gutter: CGFloat = 16
    /// Thumbnail corner shared by rows, the mini player and cards (Android's 8 dp).
    static let artCorner: CGFloat = 8
    /// The floating bars never run wider than this on an iPad or in landscape
    /// (Android's `FLOATING_BAR_MAX_WIDTH`).
    static let floatingBarMaxWidth: CGFloat = 640

    /// Read the observable preference when the view asks for a font, so a live change updates
    /// existing screens. The default scale softens each emphasis step, keeping body text regular.
    @MainActor
    enum Typeface {
        static func styled(_ base: Font, _ emphasis: Font.Weight) -> Font {
            if AppSettings.shared.appFont == .legacy { return base.weight(emphasis) }
            switch emphasis {
            case .heavy: return base.weight(.bold)
            case .bold: return base.weight(.semibold)
            case .semibold: return base.weight(.medium)
            case .medium: return base.weight(.regular)
            default: return base.weight(emphasis)
            }
        }

        static var display: Font { styled(.system(size: 34), .heavy) }
        static var headlineLarge: Font { styled(.system(size: 30), .heavy) }
        static var headline: Font { styled(.system(size: 22), .bold) }
        static var titleLarge: Font { styled(.system(size: 20), .bold) }
        static var title: Font { styled(.system(size: 16), .semibold) }
        static let body = Font.system(size: 16)
        static let bodySmall = Font.system(size: 14)
        static var label: Font { styled(.system(size: 12), .semibold) }
        static var labelSmall: Font { styled(.system(size: 11), .semibold) }
    }
}

extension ThemeMode {
    /// The colour scheme to force on the window: nil follows the system (Android's
    /// `isSystemInDarkTheme()` under `ThemeMode.SYSTEM`).
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    /// The UIKit style the same choice maps onto, for windows SwiftUI doesn't own (the sign-in
    /// web view, share sheets).
    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// Prominent monochrome capsule button ensuring crisp inverted ink regardless of host trait mismatches.
struct MonochromeCapsuleButtonStyle: ButtonStyle {
    var horizontalPadding: CGFloat = 18
    var verticalPadding: CGFloat = 10
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let ink: Color = colorScheme == .dark ? .black : .white
        let fill: Color = colorScheme == .dark ? .white : .black
        return configuration.label
            .foregroundStyle(ink)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.35)
    }
}

/// Resolved 5-stop Oklab Liquid Silk palette for the active `BackdropThemePreset` (or custom
/// Light + Dark color pair), driving `HomeBackdropView`, floating glass chrome, and active tints.
struct BackdropPalette: Equatable, Sendable {
    struct OklabStop: Equatable, Sendable {
        var l: Double
        var a: Double
        var b: Double
    }

    var preset: BackdropThemePreset
    var stops: [OklabStop]
    var swatchHexes: [String]
    var lightHex: String
    var darkHex: String
    var accentHex: String

    var lightColor: Color { Self.color(fromHex: lightHex) }
    var darkColor: Color { Self.color(fromHex: darkHex) }
    var accentColor: Color { Self.color(fromHex: accentHex) }
    /// True only when a custom "light" base color is actually dark enough to require white text.
    var prefersDarkChrome: Bool { (stops.first?.l ?? 0.9) < 0.54 }

    @MainActor
    static func resolve(from settings: AppSettings) -> BackdropPalette {
        resolve(
            preset: settings.backdropThemePreset,
            customLightHex: settings.customBackdropLightHex,
            customDarkHex: settings.customBackdropDarkHex
        )
    }

    static func resolve(
        preset: BackdropThemePreset,
        customLightHex: String = "#F9DCEC",
        customDarkHex: String = "#4A4147"
    ) -> BackdropPalette {
        switch preset {
        case .porcelainRose:
            let hexes = ["#F9DCEC", "#C7B3BE", "#9C8A95", "#70626B", "#4A4147"]
            return BackdropPalette(
                preset: preset,
                stops: hexes.map(srgbHexToOklab),
                swatchHexes: hexes,
                lightHex: "#F9DCEC",
                darkHex: "#4A4147",
                accentHex: "#9C8A95"
            )
        case .coffee:
            let hexes = ["#E8D8C4", "#C7B7A3", "#9A706B", "#6D2932", "#561C24"]
            return BackdropPalette(
                preset: preset,
                stops: hexes.map(srgbHexToOklab),
                swatchHexes: ["#E8D8C4", "#C7B7A3", "#6D2932", "#561C24"],
                lightHex: "#E8D8C4",
                darkHex: "#561C24",
                accentHex: "#6D2932"
            )
        case .oceanSlate:
            let hexes = ["#AFB3B7", "#69818D", "#2D4A53", "#132E35", "#0D1F23"]
            return BackdropPalette(
                preset: preset,
                stops: hexes.map(srgbHexToOklab),
                swatchHexes: ["#AFB3B7", "#5A636A", "#69818D", "#2D4A53", "#132E35", "#0D1F23"],
                lightHex: "#AFB3B7",
                darkHex: "#0D1F23",
                accentHex: "#2D4A53"
            )
        case .emeraldMist:
            let hexes = ["#B7E6E5", "#599D9C", "#317978", "#184948", "#113B3A"]
            return BackdropPalette(
                preset: preset,
                stops: hexes.map(srgbHexToOklab),
                swatchHexes: ["#B7E6E5", "#599D9C", "#317978", "#235E5D", "#184948", "#113B3A"],
                lightHex: "#B7E6E5",
                darkHex: "#113B3A",
                accentHex: "#235E5D"
            )
        case .holst:
            let hexes = ["#FFDDDA", "#F1A7A9", "#977C96", "#48527E", "#0B1F3B"]
            return BackdropPalette(
                preset: preset,
                stops: hexes.map(srgbHexToOklab),
                swatchHexes: ["#FFDDDA", "#F1A7A9", "#B18CA0", "#7C6D8C", "#48527E", "#1B3763", "#0B1F3B"],
                lightHex: "#FFDDDA",
                darkHex: "#0B1F3B",
                accentHex: "#48527E"
            )
        case .custom:
            let cleanLight = normalizedHex(customLightHex, fallback: "#F9DCEC")
            let cleanDark = normalizedHex(customDarkHex, fallback: "#4A4147")
            let c0 = srgbHexToOklab(cleanLight)
            let c1 = srgbHexToOklab(cleanDark)
            let steps: [Double] = [0.0, 0.25, 0.50, 0.75, 1.0]
            let generated = steps.map { t in
                OklabStop(
                    l: c0.l + (c1.l - c0.l) * t,
                    a: c0.a + (c1.a - c0.a) * t,
                    b: c0.b + (c1.b - c0.b) * t
                )
            }
            let generatedHexes = generated.map(oklabToHex)
            let accentStop = OklabStop(
                l: c0.l + (c1.l - c0.l) * 0.56,
                a: c0.a + (c1.a - c0.a) * 0.56,
                b: c0.b + (c1.b - c0.b) * 0.56
            )
            return BackdropPalette(
                preset: .custom,
                stops: generated,
                swatchHexes: generatedHexes,
                lightHex: cleanLight,
                darkHex: cleanDark,
                accentHex: oklabToHex(accentStop)
            )
        }
    }

    // MARK: - Titles (Arabic & English localized inline)

    static func title(for preset: BackdropThemePreset, arabic: Bool) -> String {
        switch preset {
        case .porcelainRose: return arabic ? "وردي خزفي (الافتراضي)" : "Porcelain Rose"
        case .coffee: return arabic ? "قهوة دافئة (Coffee)" : "Warm Coffee"
        case .oceanSlate: return arabic ? "أردوازي محيطي (Slate)" : "Ocean Slate"
        case .emeraldMist: return arabic ? "زمرد ضبابي (Emerald)" : "Emerald Mist"
        case .holst: return arabic ? "غسق بحري (Holst)" : "Holst Dusk"
        case .custom: return arabic ? "تصميمك المخصص" : "Custom Gradient"
        }
    }

    static func subtitle(for preset: BackdropThemePreset, arabic: Bool) -> String {
        switch preset {
        case .porcelainRose: return arabic ? "تدرج حريري وردي ناعم مع موف هادئ" : "Porcelain Rose & Faded Mauve"
        case .coffee: return arabic ? "كريمي رملي دافئ مع عنابي القهوة العميق" : "Sand Cream & Deep Espresso Burgundy"
        case .oceanSlate: return arabic ? "فضي ضبابي مع كحلي محيطي داكن" : "Misty Silver & Deep Ocean Teal"
        case .emeraldMist: return arabic ? "نعناعي فاتح منعش مع أخضر زمردي فخم" : "Mint Mist & Deep Emerald Pine"
        case .holst: return arabic ? "خوخي دافئ يتدرج لبنفسجي وكحلي الغسق" : "Warm Peach, Mauve & Midnight Navy"
        case .custom: return arabic ? "تدرج حريري مولّد تلقائيًا من لونيك الفاتح والغامق" : "Perceptual Oklab blend from your colors"
        }
    }

    // MARK: - Color Space Math (sRGB <-> Linear <-> Oklab)

    static func normalizedHex(_ raw: String, fallback: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        guard cleaned.count == 6, UInt32(cleaned, radix: 16) != nil else { return fallback }
        return "#" + cleaned
    }

    static func parseHexRGB(_ hex: String) -> (Double, Double, Double) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = UInt32(cleaned, radix: 16) else {
            return (0xF9 / 255.0, 0xDC / 255.0, 0xEC / 255.0)
        }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return (r, g, b)
    }

    static func color(fromHex hex: String) -> Color {
        let (r, g, b) = parseHexRGB(hex)
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    static func hexString(from color: Color) -> String? {
        let ui = UIColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        let ri = Int((max(0, min(1, r)) * 255).rounded())
        let gi = Int((max(0, min(1, g)) * 255).rounded())
        let bi = Int((max(0, min(1, b)) * 255).rounded())
        return String(format: "#%02X%02X%02X", ri, gi, bi)
    }

    private static func srgbToLinear(_ c: Double) -> Double {
        let clamped = max(0.0, min(1.0, c))
        return clamped <= 0.04045 ? clamped / 12.92 : pow((clamped + 0.055) / 1.055, 2.4)
    }

    static func linearToSRGB(_ c: Double) -> Double {
        let clamped = max(0.0, min(1.0, c))
        return clamped <= 0.0031308 ? 12.92 * clamped : 1.055 * pow(clamped, 1.0 / 2.4) - 0.055
    }

    static func srgbHexToOklab(_ hex: String) -> OklabStop {
        let (sr, sg, sb) = parseHexRGB(hex)
        let r = srgbToLinear(sr)
        let g = srgbToLinear(sg)
        let b = srgbToLinear(sb)

        let l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
        let m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
        let s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b

        let lRoot = cbrt(max(0, l))
        let mRoot = cbrt(max(0, m))
        let sRoot = cbrt(max(0, s))

        return OklabStop(
            l: 0.2104542553 * lRoot + 0.7936177850 * mRoot - 0.0040720468 * sRoot,
            a: 1.9779984951 * lRoot - 2.4285922050 * mRoot + 0.4505937099 * sRoot,
            b: 0.0259040371 * lRoot + 0.7827717662 * mRoot - 0.8086757660 * sRoot
        )
    }

    static func oklabToColor(l: Double, a: Double, b: Double) -> Color {
        let (sr, sg, sb) = oklabToSRGB(l: l, a: a, b: b)
        return Color(.sRGB, red: sr, green: sg, blue: sb, opacity: 1.0)
    }

    static func oklabToHex(_ stop: OklabStop) -> String {
        let (sr, sg, sb) = oklabToSRGB(l: stop.l, a: stop.a, b: stop.b)
        let ri = Int((sr * 255).rounded())
        let gi = Int((sg * 255).rounded())
        let bi = Int((sb * 255).rounded())
        return String(format: "#%02X%02X%02X", max(0, min(255, ri)), max(0, min(255, gi)), max(0, min(255, bi)))
    }

    private static func oklabToSRGB(l: Double, a: Double, b: Double) -> (Double, Double, Double) {
        let lRoot = l + 0.3963377774 * a + 0.2158037573 * b
        let mRoot = l - 0.1055613458 * a - 0.0638541728 * b
        let sRoot = l - 0.0894841775 * a - 1.2914855480 * b

        let lLin = lRoot * lRoot * lRoot
        let mLin = mRoot * mRoot * mRoot
        let sLin = sRoot * sRoot * sRoot

        let rLin =  4.0767416621 * lLin - 3.3077115913 * mLin + 0.2309699292 * sLin
        let gLin = -1.2684380046 * lLin + 2.6097574011 * mLin - 0.3413193965 * sLin
        let bLin = -0.0041960863 * lLin - 0.7034186147 * mLin + 1.7076147010 * sLin

        return (linearToSRGB(rLin), linearToSRGB(gLin), linearToSRGB(bLin))
    }
}
