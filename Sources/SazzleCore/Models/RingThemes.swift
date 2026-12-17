import Foundation
import SwiftUI

public struct ThemeHues: Codable, Equatable {
    public var tint: Double?
    public var accent: Double?

    public init(tint: Double?, accent: Double?) {
        self.tint = tint
        self.accent = accent
    }
}

public struct RingTheme: Identifiable, Equatable {
    public let id: String
    public let name: String
    public let hues: ThemeHues
}

public struct LookSettings: Codable, Equatable {
    public var themeId: String
    public var custom: ThemeHues
    public var frost: Double
    public var darkness: Double

    public static let `default` = LookSettings(
        themeId: "rose-gold",
        custom: ThemeHues(tint: 342, accent: 346),
        frost: 0.25,
        darkness: 0.38
    )

    public var effectiveHues: ThemeHues {
        if themeId == "custom" { return custom }
        return RingThemeCatalog.all.first(where: { $0.id == themeId })?.hues ?? RingThemeCatalog.all[0].hues
    }

    public var tokens: ThemeTokens {
        ThemeTokens(hues: effectiveHues, frost: frost, darkness: darkness)
    }
}

public struct ThemeTokens {
    public let tintColor: Color
    public let frostColor: Color
    public let accentColor: Color
    public let accentSecondaryColor: Color
    public let accentTextColor: Color
    public let accentGlowColor: Color

    public init(hues: ThemeHues, frost: Double, darkness: Double) {
        let clampedDark = min(max(darkness, 0.1), 0.85)
        let clampedFrost = min(max(frost, 0.05), 0.7)
        if let tint = hues.tint {
            let (r, g, b) = Self.hslToRgb(h: tint, s: 0.4, l: 0.1)
            tintColor = Color(red: r, green: g, blue: b).opacity(0.45 + clampedDark * 0.5)
            let (fr, fg, fb) = Self.hslToRgb(h: tint, s: 0.7, l: 0.9)
            frostColor = Color(red: fr, green: fg, blue: fb).opacity(0.10 + clampedFrost * 0.42)
        } else {
            tintColor = Color(red: 16.0 / 255.0, green: 18.0 / 255.0, blue: 26.0 / 255.0)
                .opacity(0.45 + clampedDark * 0.5)
            frostColor = Color.white.opacity(0.10 + clampedFrost * 0.35)
        }

        if let accent = hues.accent {
            let (r, g, b) = Self.hslToRgb(h: accent, s: 0.9, l: 0.78)
            let (r2, g2, b2) = Self.hslToRgb(h: accent, s: 0.8, l: 0.64)
            let (tr, tg, tb) = Self.hslToRgb(h: accent, s: 0.6, l: 0.13)
            let (gr, gg, gb) = Self.hslToRgb(h: accent, s: 0.9, l: 0.70)
            accentColor = Color(red: r, green: g, blue: b)
            accentSecondaryColor = Color(red: r2, green: g2, blue: b2)
            accentTextColor = Color(red: tr, green: tg, blue: tb)
            accentGlowColor = Color(red: gr, green: gg, blue: gb).opacity(0.45)
        } else {
            accentColor = .white
            accentSecondaryColor = Color(red: 0.875, green: 0.886, blue: 0.91)
            accentTextColor = Color(red: 0.11, green: 0.11, blue: 0.12)
            accentGlowColor = Color.white.opacity(0.35)
        }
    }

    public static func hslToRgb(h: Double, s: Double, l: Double) -> (Double, Double, Double) {
        let a = s * min(l, 1 - l)
        func f(_ n: Double) -> Double {
            let k = (n + h / 30.0).truncatingRemainder(dividingBy: 12.0)
            return l - a * max(-1, min(k - 3, 9 - k, 1))
        }
        return (f(0), f(8), f(4))
    }
}

public enum RingThemeCatalog {
    public static let all: [RingTheme] = [
        RingTheme(id: "rose-gold", name: "Rose Gold", hues: ThemeHues(tint: 342, accent: 346)),
        RingTheme(id: "rose", name: "Crimson Rose", hues: ThemeHues(tint: 338, accent: 38)),
        RingTheme(id: "midnight", name: "Midnight", hues: ThemeHues(tint: nil, accent: nil)),
        RingTheme(id: "ocean", name: "Ocean", hues: ThemeHues(tint: 210, accent: 198)),
        RingTheme(id: "violet", name: "Violet", hues: ThemeHues(tint: 262, accent: 258)),
        RingTheme(id: "sunset", name: "Sunset", hues: ThemeHues(tint: 22, accent: 32)),
        RingTheme(id: "forest", name: "Forest", hues: ThemeHues(tint: 150, accent: 142)),
    ]
}
