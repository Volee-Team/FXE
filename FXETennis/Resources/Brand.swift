//
//  Brand.swift
//  FXETennis
//
//  Design tokens for the FXE Tennis app.
//  Single source of truth for colour, type, spacing, and radius.
//
//  The values are Kat's style guide's (docs/style-guide.md), the source of
//  truth for style. The web mirrors this file at web/tokens.css: change one,
//  change both. The club's own colours come from Club.swift, which
//  scripts/apply-club.py writes from clubs/<club>/club.json. Contrast ratios below are WCAG 2.1's, against `surface`;
//  small text needs 4.5:1, a control's outline 3:1.
//
//  Light appearance only (Info.plist UIUserInterfaceStyle, set in
//  project.yml): the guide has no dark set.
//

import SwiftUI
import UIKit
import CoreText

// MARK: - Colour

public enum Brand {

    // Brand core.

    /// Bars, headings, primary buttons, body text. 14.9:1.
    public static let navy = Color(hex: Club.Colors.primary)          // style guide navy-900
    /// Fills and small markers only: 4.4:1, under the floor for small text
    /// (`courtText` is the green for words).
    public static let court = Color(hex: Club.Colors.accent)         // gator-green: mascot, accent stripe
    /// Gator-green for TEXT: "Let's Play." and the active tab's label. Kat,
    /// 2026-10-01: "Use the darker green" for text (her #4F7A38 measures
    /// 4.42:1 on porcelain, under the 4.5 floor; this one 5.51:1). The guide's
    /// green stays for fills, the header line and the logo.
    public static let courtText = Color(hex: Club.Colors.accentText)
    /// The one accent in the interface, the same green. A fill, never text.
    public static let accent = Color(hex: Club.Colors.accent)

    // Surfaces.

    public static let surface = Color(hex: Club.Colors.page)       // porcelain: page background, secondary surfaces
    /// The bottom of the page gradient: the same cream, a shade warmer. Tara
    /// asked (2026-09-22, via Alex) for "a bit of separation of colors, not
    /// just pure white", the way Volee's screens run from one cream to a
    /// warmer one. Pages use `surfaceGradient`; cards stay `surfaceRaised`.
    public static let surfaceWarm = Color(hex: Club.Colors.pageWarm)   // porcelain, a shade warmer: the bottom of the page gradient (Tara's ask)
    public static var surfaceGradient: LinearGradient {
        LinearGradient(colors: [surface, surfaceWarm], startPoint: .top, endPoint: .bottom)
    }

    /// Cards and sheets lifted off the page.
    public static let surfaceRaised = Color(hex: 0xFFFFFF)

    // Text.

    public static let textPrimary = Color(hex: Club.Colors.primary)
    /// Secondary text. 8:1, dark because the court photo shows through the
    /// wash behind it.
    public static let textSecondary = Color(hex: 0x4A4843)
    public static let textOnNavy = Color(hex: 0xFFFFFF)     // surface-white, reversed
    public static let textOnNavyMuted = Color(hex: 0xC9CCD6)

    // Lines and states.

    /// Outline for interactive controls. 6:1, so it can be the only thing
    /// marking a control.
    public static let border = Color(hex: 0x5C5A55)

    /// Decorative separators between rows inside an already bounded card.
    /// Warm and low-contrast by design; WCAG 1.4.11 exempts purely decorative
    /// graphics. Never use it to outline a control.
    public static let hairline = Color(hex: 0xE3E0DA)

    /// Disabled controls. WCAG exempts inactive components from contrast.
    /// Always pair a disabled control with visible helper text explaining why.
    public static let disabled = Color(hex: 0xB5B2AC)

    /// Juniors programs' ball colours (decision 0065, Tara 2026-12-06: "label
    /// the orange dot ... with an orange line/bar/background color behind the
    /// words"). Behind white text: red 6.5:1, orange 5.2:1; yellow carries
    /// navy text, 10.5:1. Green is `courtText` (6.3:1), other programs navy.
    public static let programRed = Color(hex: 0xB3261E)
    public static let programOrange = Color(hex: 0xC2410C)
    public static let programYellow = Color(hex: 0xF5C542)
}

// MARK: - Status

/// The four registration states. Terminology is locked in CLAUDE.md: do not
/// substitute synonyms for the `label` strings.
///
/// Accessibility contract, non-negotiable:
/// status is NEVER conveyed by colour alone. Every case carries a `label` and
/// an SF Symbol `symbolName`, and the only supported way to render a status is
/// `StatusChip`, which draws all three. If you find yourself reading `.ink`
/// directly to tint a bare dot, stop: that is the failure mode this type exists
/// to prevent.
public extension Brand {

    enum Status: String, CaseIterable, Sendable {
        case youreIn
        case playerPool
        case responseNeeded
        case canceled

        /// Visible text. Locked wording.
        public var label: String {
            switch self {
            case .youreIn: return "You're In!"
            case .playerPool: return "Waitlist"
            case .responseNeeded: return "Response Needed"
            case .canceled: return "Canceled"
            }
        }

        /// SF Symbol drawn beside the label. Shape carries the meaning for
        /// anyone who cannot separate these hues: filled check, hourglass,
        /// exclamation, cross. All four silhouettes differ at 16pt.
        public var symbolName: String {
            switch self {
            case .youreIn: return "checkmark.circle.fill"
            case .playerPool: return "hourglass"
            case .responseNeeded: return "exclamationmark.circle.fill"
            case .canceled: return "xmark.circle.fill"
            }
        }

        /// Text and icon colour. Also the only approved colour for a status
        /// marker of any kind, because the saturated hues fail 3:1 on light.
        public var ink: Color {
            switch self {
            case .youreIn: return Color(hex: 0x2C5A3E)         // forest, 6.8:1 on its tint
            case .playerPool: return Color(hex: 0x7A5E24)      // brass, 5.1:1 on its tint
            case .responseNeeded: return Color(hex: 0x1F4E5A)  // deep teal, distinct from both, 7.7:1
            case .canceled: return Color(hex: 0x992E22)        // brick red, 5.9:1
            }
        }

        /// Chip background. Pale enough that `ink` clears 4.5:1 on top of it.
        public var tint: Color {
            switch self {
            case .youreIn: return Color(hex: 0xE7F0E7)
            case .playerPool: return Color(hex: 0xF5EBD8)
            case .responseNeeded: return Color(hex: 0xDDEEF0)
            case .canceled: return Color(hex: 0xF6DED9)
            }
        }

        /// Read aloud by VoiceOver. Spelled out so the screen reader does not
        /// have to interpret an exclamation mark or a bare noun phrase.
        public var accessibilityLabel: String {
            switch self {
            case .youreIn: return "Status: you're in"
            case .playerPool: return "Status: on the Waitlist"
            case .responseNeeded: return "Status: response needed"
            case .canceled: return "Status: canceled"
            }
        }
    }
}

// MARK: - Typography

/// Type scale: Kat's style guide, in her two families at her sizes, and every
/// text style grows and shrinks with the iPhone's Larger Text setting.
///
/// Each style names the system text style whose Larger Text curve it
/// follows (`Role.textStyle`). Its point size is Kat's size scaled by
/// `UIFontMetrics(forTextStyle:)` for the current setting, so at the default
/// setting every size is exactly hers, and at the largest accessibility size
/// her 15-point body is drawn at about 42 points (UIFontMetrics' curve, which
/// takes a 17-point body to 48; measured on iOS 26.2). Scaled with
/// `scaledValue(for:)` and then built, rather than `scaledFont(for:)`, so that
/// Inter's optical-size axis is set to the size the text is actually drawn at.
///
/// The logo is the exception, on purpose: the "TENNIS" lockups are part of
/// the mark and keep their size (`textStyle` nil), which is also what keeps
/// the fixed-height navy header intact. `BrandTypeScaleTests` holds all of it.
///
/// Known limit: a font is computed when a view draws. A size changed in
/// Settings while the app is open reaches each screen the next time it
/// redraws (returning to the app reloads the main screens, which redraws
/// them), and every screen at the next launch.
public extension Brand {
    /// The two families from Kat's style guide, bundled as variable fonts
    /// (SIL Open Font License; the licences sit beside the files). Registered
    /// at first use by `register()`, so no Info.plist key is needed and a
    /// fresh XcodeGen project cannot forget them. A variable font's weight is
    /// set through the `wght` axis on a font descriptor: `UIFont(name:)` alone
    /// would give the Regular instance whatever weight was asked for.
    enum Fonts {
        nonisolated(unsafe) private static var registered = false
        static func register() {
            guard !registered else { return }
            registered = true
            let urls = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: nil) ?? []
            for url in urls {
                CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
            }
        }
        static let wghtAxis = 0x77676874   // 'wght'
        static let opszAxis = 0x6F70737A   // 'opsz'

        enum Face {
            case inter, playfair, playfairItalic

            var postScriptName: String {
                switch self {
                case .inter: return "Inter-Regular"
                case .playfair: return "PlayfairDisplay-Regular"
                case .playfairItalic: return "PlayfairDisplay-Italic"
                }
            }
            /// Inter has an optical-size axis; Playfair does not.
            var hasOpticalSize: Bool { self == .inter }
        }

        /// `size` at the default setting, scaled along `textStyle`'s Larger
        /// Text curve for `traits` (nil: the app's current setting). A nil
        /// `textStyle` keeps `size`.
        static func pointSize(_ size: CGFloat, textStyle: UIFont.TextStyle?, traits: UITraitCollection? = nil) -> CGFloat {
            guard let textStyle else { return size }
            let metrics = UIFontMetrics(forTextStyle: textStyle)
            if let traits { return metrics.scaledValue(for: size, compatibleWith: traits) }
            return metrics.scaledValue(for: size)
        }

        static func uiFont(_ face: Face, size: CGFloat, weight: CGFloat,
                           textStyle: UIFont.TextStyle?, traits: UITraitCollection? = nil) -> UIFont {
            register()
            let points = pointSize(size, textStyle: textStyle, traits: traits)
            var axes: [Int: CGFloat] = [wghtAxis: weight]
            if face.hasOpticalSize { axes[opszAxis] = points }
            let descriptor = UIFontDescriptor(fontAttributes: [
                .name: face.postScriptName,
                UIFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): axes,
            ])
            return UIFont(descriptor: descriptor, size: points)
        }
    }

    /// Type styles, name for name from the style guide, then the app's older
    /// role names mapped onto them so every screen picks up the guide at once.
    /// Rule from the guide: serif for anything that greets or names; sans for
    /// anything tapped or read as an instruction. Never the serif inside a
    /// UI control.
    enum Typography {
        /// Every style in the scale: Kat's face, size and weight, and the
        /// system text style it grows with.
        enum Role: CaseIterable {
            // Guide styles (size / line; tracking applied at the call site).
            case greeting, greetingAccent, wordmarkLockup, navRowLabel, body
            // Roles the screens already use.
            case title, headline, bodyEmphasis, subheadline, caption, chip
            /// The "TENNIS" under the small gator in Home's header: part of
            /// the mark, so it does not grow and burst the header.
            case wordmarkCompact

            var face: Fonts.Face {
                switch self {
                case .greeting, .wordmarkLockup, .title: return .playfair
                case .greetingAccent: return .playfairItalic
                case .navRowLabel, .body, .headline, .bodyEmphasis,
                     .subheadline, .caption, .chip, .wordmarkCompact: return .inter
                }
            }

            /// Kat's size: the size at the default Larger Text setting.
            var size: CGFloat {
                switch self {
                case .greeting: return 34
                case .greetingAccent: return 23
                case .wordmarkLockup: return 15
                case .navRowLabel: return 19
                case .body: return 15
                case .title: return 22
                case .headline: return 17
                case .bodyEmphasis: return 15
                case .subheadline: return 13
                case .caption: return 12
                case .chip: return 12
                case .wordmarkCompact: return 9
                }
            }

            var weight: CGFloat {
                switch self {
                case .greeting: return 700
                case .greetingAccent, .chip: return 500
                case .wordmarkLockup, .navRowLabel, .title, .headline, .bodyEmphasis: return 600
                case .body, .subheadline, .caption, .wordmarkCompact: return 400
                }
            }

            /// The system style whose curve this one follows, matched by role
            /// (a button label reads as a headline, a chip as a caption). Nil
            /// for the logo, which keeps its size.
            var textStyle: UIFont.TextStyle? {
                switch self {
                case .greeting: return .largeTitle
                case .greetingAccent, .title: return .title2
                case .navRowLabel, .headline: return .headline
                case .body, .bodyEmphasis: return .body
                case .subheadline: return .subheadline
                case .caption, .chip: return .caption1
                case .wordmarkLockup, .wordmarkCompact: return nil
                }
            }

            /// The font for `traits`; nil means the app's current setting.
            func uiFont(traits: UITraitCollection? = nil) -> UIFont {
                Fonts.uiFont(face, size: size, weight: weight, textStyle: textStyle, traits: traits)
            }

            var font: Font { Font(uiFont()) }

            /// Two more names for the same styles.
            static let display = Role.greeting
            static let button = Role.navRowLabel

            /// The font at a Dynamic Type size. A `Font(UIFont)` is fixed at
            /// the size it was made with, so text built from `font` ignored a
            /// Larger Text change until the screen was rebuilt; the audit
            /// (2026-09-28) reported that on every screen. `.brandFont(_:)`
            /// reads the size from the environment and calls this, so the text
            /// grows the moment the setting changes.
            func font(at size: DynamicTypeSize) -> Font {
                Font(uiFont(traits: UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))))
            }
        }

        // The wordmark's own two; everything a person reads uses
        // `.brandFont(_:)`, which follows Larger Text live.
        public static var wordmarkLockup: Font  { Role.wordmarkLockup.font }
        public static var wordmarkCompact: Font { Role.wordmarkCompact.font }
    }
}

public extension Brand {

    enum Spacing {
        public static let xxs: CGFloat = 4
        public static let xs: CGFloat = 8
        public static let sm: CGFloat = 12
        public static let md: CGFloat = 16
        public static let lg: CGFloat = 24
        public static let xl: CGFloat = 32
        public static let xxl: CGFloat = 48

        /// Standard page gutter.
        public static let pageMargin: CGFloat = 24    // space-6, screen outer margin (guide)
        /// Padding inside a card.
        public static let cardPadding: CGFloat = 16
    }
}

// MARK: - Radius and layout

public extension Brand {

    enum Radius {
        public static let sm: CGFloat = 8     // radius-sm: icon glyph containers only
        /// Default for cards.
        public static let md: CGFloat = 16    // radius-md: compact chips, secondary controls, cards
        /// Sheets and hero panels.
        public static let lg: CGFloat = 28    // radius-lg: every tappable row or button
    }

    enum Layout {
        /// Apple's minimum. Treat as a floor, not a target: this app is used
        /// standing on a court, often one handed.
        public static let minTapTarget: CGFloat = 44
        /// Preferred tap target for primary actions.
        public static let comfortableTapTarget: CGFloat = 52
        public static let hairlineWidth: CGFloat = 1
        public static let borderWidth: CGFloat = 1.5
    }
}

// MARK: - Status chip

/// The only approved way to render a status.
///
/// Draws the symbol, the locked label, and the tint together, so a status can
/// never ship as a bare coloured dot. Truncation is disabled: "Response Needed"
/// must survive the largest Dynamic Type sizes, which is why the chip wraps
/// rather than shrinks.
public struct StatusChip: View {

    private let status: Brand.Status

    public init(_ status: Brand.Status) {
        self.status = status
    }

    public var body: some View {
        HStack(spacing: Brand.Spacing.xxs) {
            Image(systemName: status.symbolName)
                .imageScale(.small)
            Text(status.label)
                .fixedSize(horizontal: false, vertical: true)
        }
        .brandFont(.chip)
        .foregroundStyle(status.ink)
        .padding(.horizontal, Brand.Spacing.xs)
        .padding(.vertical, Brand.Spacing.xxs)
        .background(status.tint, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.accessibilityLabel)
        .accessibilityIdentifier("statusChip")
    }
}

// MARK: - Hex helper

private extension Color {
    /// 0xRRGGBB. Kept private so no call site can smuggle in a colour that is
    /// not one of the tokens above.
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: 1.0
        )
    }
}

// MARK: - Text links

/// A quiet text link ("Create an account", "Sign Out", "Privacy Policy") with
/// Apple's full 44-point tap target. Found by the accessibility audit
/// (2026-09-28): a plain-style Button answers taps only where its glyphs are
/// drawn, so a frame set around it looks right and still misses the thumb.
/// The frame and the tap shape have to be inside the button, which a style
/// guarantees for every link at once.
struct QuietLinkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(minWidth: Brand.Layout.minTapTarget, minHeight: Brand.Layout.minTapTarget)
            .contentShape(Rectangle())
            // Pressed feedback by colour weight, not opacity: an opacity
            // modifier on the label made the accessibility audit read navy
            // text as failing contrast (2026-09-28).
            .brightness(configuration.isPressed ? 0.25 : 0)
    }
}

// MARK: - Live Dynamic Type

private struct BrandFont: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size
    let role: Brand.Typography.Role
    func body(content: Content) -> some View { content.font(role.font(at: size)) }
}

extension View {
    /// A style from the scale that follows the Larger Text setting live.
    /// Use this on anything a person reads.
    func brandFont(_ role: Brand.Typography.Role) -> some View {
        modifier(BrandFont(role: role))
    }
}

// MARK: - Page titles

extension Brand {
    /// The system navigation titles ("Clinics", "Profile", a sheet's title)
    /// were SF Pro in black: a third family the guide rules out ("No third
    /// family") in a colour it does not use for headlines (navy-900). A page
    /// title names the page, so it takes the serif (2026-09-28). Called once
    /// at launch; the appearance proxy covers every bar after that.
    ///
    /// Since 2026-09-29 the titles are white: every bar is the navy banner
    /// (`navyBanner()`), so a navy title would vanish into it.
    @MainActor static func styleNavigationTitles() {
        Fonts.register()
        let white = UIColor(Brand.textOnNavy)
        let bar = UINavigationBar.appearance()
        bar.largeTitleTextAttributes = [
            .font: Fonts.uiFont(.playfair, size: 34, weight: 700, textStyle: .largeTitle),
            .foregroundColor: white,
        ]
        bar.titleTextAttributes = [
            .font: Fonts.uiFont(.playfair, size: 18, weight: 700, textStyle: .headline),
            .foregroundColor: white,
        ]
        // The back chevron and bar buttons. Earlier iOS draws them bare on
        // the navy, so white. iOS 26 sets each in a glass bubble that turns
        // light or dark by itself, and picks its own glyph colour to match;
        // a fixed tint fought it (navy "Done" on a dark bubble, 2026-09-29),
        // so there it is left to the system.
        if #unavailable(iOS 26.0) {
            bar.tintColor = white
        }
    }
}

extension View {
    /// Keeps a screen's navigation title for VoiceOver and the back button
    /// but does not draw it in the bar, where it repeated the page's own
    /// serif heading (a clinic's page, 2026-09-28). iOS 18 and later; on 17
    /// the title stays.
    ///
    /// On iOS 17, which has no `toolbar(removing:)`, an empty principal item
    /// takes the title's place: the system's own title drew navy on the navy
    /// banner there (a clinic's page, iPhone 15, iOS 17.5, 2026-10-01).
    @ViewBuilder func hidesBarTitle() -> some View {
        if #available(iOS 18.0, *) {
            self.toolbar(removing: .title)
        } else {
            self.toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
        }
    }
}
