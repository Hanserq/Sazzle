import SwiftUI

/// Rose-Crimson, Soft Blush, Warm Cream-Gold & Charcoal-Obsidian UI palette (inspired by user's Vorssaint / Tackpad screenshots).
public enum SazzlePalette {
    // Deep charcoal / obsidian shells
    public static let obsidianBg      = Color(red: 0.082, green: 0.072, blue: 0.088) // #151216
    public static let sidebarBg       = Color(red: 0.068, green: 0.060, blue: 0.075) // #110F13
    public static let cardBg          = Color(red: 0.125, green: 0.110, blue: 0.132) // #201C22
    public static let elevatedBg      = Color(red: 0.165, green: 0.145, blue: 0.175) // #2A252D
    public static let cardBorder      = Color.white.opacity(0.085)

    // Red-pink / rose / blush / cream-gold accents
    public static let rosePink        = Color(red: 0.925, green: 0.305, blue: 0.455) // #EC4E74
    public static let crimsonDeep     = Color(red: 0.805, green: 0.215, blue: 0.370) // #CD375E
    public static let blush           = Color(red: 0.965, green: 0.710, blue: 0.775) // #F6B5C6
    public static let blushFill       = Color(red: 0.925, green: 0.340, blue: 0.490).opacity(0.16)
    public static let blushBorder     = Color(red: 0.955, green: 0.560, blue: 0.675).opacity(0.42)
    public static let creamGold       = Color(red: 0.955, green: 0.840, blue: 0.700) // #F4D6B3
    public static let creamGoldDeep   = Color(red: 0.865, green: 0.705, blue: 0.515) // #DDB483

    public static let textPrimary     = Color.white.opacity(0.95)
    public static let textSecondary   = Color(red: 0.84, green: 0.79, blue: 0.82).opacity(0.68)

    public static var activeGradient: LinearGradient {
        LinearGradient(colors: [rosePink, crimsonDeep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    public static var barGradient: LinearGradient {
        LinearGradient(colors: [rosePink, blush, creamGold], startPoint: .leading, endPoint: .trailing)
    }
}

public struct SazzleSwitchStyle: ToggleStyle {
    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 8)
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(
                        configuration.isOn
                            ? AnyShapeStyle(LinearGradient(colors: [SazzlePalette.blush, SazzlePalette.rosePink], startPoint: .leading, endPoint: .trailing))
                            : AnyShapeStyle(Color.white.opacity(0.16))
                    )
                    .frame(width: 38, height: 21)
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.28), radius: 2, y: 1)
                    .frame(width: 17, height: 17)
                    .padding(2)
            }
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: configuration.isOn)
            .onTapGesture { configuration.isOn.toggle() }
        }
    }
}

public struct VorssaintSectionCard<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(SazzlePalette.cardBg)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(SazzlePalette.cardBorder, lineWidth: 1)
                )
        )
    }
}

public struct VorssaintIconTile: View {
    public let systemName: String
    public let tint: Color

    public init(_ systemName: String, tint: Color = SazzlePalette.rosePink) {
        self.systemName = systemName
        self.tint = tint
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(tint.opacity(0.16))
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(tint.opacity(0.32), lineWidth: 0.75)
            )
            .overlay(
                Image(systemName: systemName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
            )
            .frame(width: 28, height: 28)
    }
}
