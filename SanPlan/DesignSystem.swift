import SwiftUI
import UIKit

public enum DS {
    /// Palette of the approved sketches (docs/design/ui-2026-12): deep plum, lighter blocks lit from above, a thin bright edge.
    /// Contrast: block/background ≥ 1.3, edge/background ≥ 1.9, text ≥ 4.5 in both themes.
    public enum Colors {
        static func hex(_ v: UInt32, _ a: Double = 1) -> Color {
            Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255, opacity: a)
        }
        /// Light lilac by day, deep plum at night: follows the iPhone appearance.
        static func dyn(_ light: UInt32, _ dark: UInt32) -> Color {
            func ui(_ v: UInt32) -> UIColor {
                UIColor(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
            }
            return Color(UIColor { $0.userInterfaceStyle == .dark ? ui(dark) : ui(light) })
        }
        /// Soft card shadow and thin edge that replace the hard ink frame.
        public static let drop = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor.black.withAlphaComponent(0.35) : UIColor(red: 0.35, green: 0.25, blue: 0.6, alpha: 0.12) })
        public static let edge = dyn(0xA897D2, 0x604E86)
        /// The lit upper side of an edge, and dashed outlines.
        public static let edgeLit = dyn(0xA897D2, 0x9C89C6)
        public static let canvas = dyn(0xE4DAF6, 0x150C24)
        public static let surface = dyn(0xFFFFFF, 0x33274F)
        public static let surfaceRaised = dyn(0xEFE8FA, 0x43355F)
        public static let hairline = dyn(0xD3C8EC, 0x594876)
        public static let textPrimary = dyn(0x2B2242, 0xF4F0FF)
        public static let textSecondary = dyn(0x544B6E, 0xC9C0DE)
        public static let textMuted = dyn(0x635A7C, 0xAFA5C8)
        /// Text and pictures on a section colour: deep plum, softer than black.
        public static let ink = hex(0x1A1030)
        public static let accent = hex(0x8B6CF0)
        public static let accentDeep = hex(0x6A48D7)
        public static let onAccent = Color.white
        public static let alarmTint = hex(0x6A48D7)
        public static let controlTint = hex(0x8B6CF0)
        public static let accentGradientStart = hex(0x8B6CF0)
        public static let accentGradientEnd = hex(0x6A48D7)
        public static let positive = dyn(0x1C7A59, 0x6FD6B0)
        public static let warning = dyn(0x8A6200, 0xF2C879)
        public static let destructive = dyn(0xC43A27, 0xFF8A7A)

        /// Section accents, fixed by the owner 19.12: violet, blue, yellow, green, orange-red.
        /// As text they read on a block in both themes; fills under ink use their `satin`.
        public static let today = dyn(0x7B55E0, 0xB795FF)
        public static let plans = dyn(0x2F72D6, 0x6FB3FF)
        public static let notes = dyn(0x8F6500, 0xFFD05C)
        public static let money = dyn(0x1C7F5C, 0x6FE3B0)
        public static let workout = dyn(0xB5432C, 0xF7937C)
        /// Places outside the five sections: profile, progress, «Отменить»; events among the plans.
        public static let lilac = dyn(0x7B55E0, 0xB9A4FF)
        /// Beside the violet of «Сегодня»: habits.
        public static let rose = dyn(0xB8437F, 0xF59AC6)

        public static let accentGradient = LinearGradient(
            colors: [accentGradientStart, accentGradientEnd],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Onest everywhere: one family for words and numbers, bold for titles and sums; follows Dynamic Type.
    public enum Fonts {
        public static func face(_ weight: Font.Weight) -> String {
            switch weight {
            case .semibold: return "Onest-SemiBold"
            case .medium: return "Onest-Medium"
            case .bold, .heavy, .black: return "Onest-Bold"
            default: return "Onest-Regular"
            }
        }
        public static func display(_ size: CGFloat, relativeTo style: Font.TextStyle = .title) -> Font {
            text(size, .bold, relativeTo: style)
        }
        public static func text(_ size: CGFloat = 17, _ weight: Font.Weight = .regular, relativeTo style: Font.TextStyle = .body) -> Font {
            .custom(face(weight), size: size, relativeTo: style)
        }
        public static let title = display(28, relativeTo: .largeTitle)
        public static let body = text(17)
        public static let label = text(13, .bold, relativeTo: .caption)
    }

    public enum Metrics {
        public static let spacing4: CGFloat = 4
        public static let spacing8: CGFloat = 8
        public static let spacing12: CGFloat = 12
        public static let spacing16: CGFloat = 16
        public static let spacing24: CGFloat = 24
        public static let spacing32: CGFloat = 32

        public static let cardRadius: CGFloat = 20
        public static let innerRadius: CGFloat = 14
        public static let pillHeight: CGFloat = 50
        public static let screenGutter: CGFloat = 16
        /// Between the blocks of a screen.
        public static let blockGap: CGFloat = 10
        public static let minHitTarget: CGFloat = 44
    }
}

public struct PillButton: View {
    public enum Style {
        case primary
        case secondary
        case destructive
    }

    private let title: String
    private let icon: String?
    private let style: Style
    private let isLoading: Bool
    private let isEnabled: Bool
    private let action: () -> Void
    /// Round 6: the primary pill takes the colour of the section it sits in (owner: «всё в цвет раздела»).
    @Environment(\.sectionAccent) private var accent

    public init(
        _ title: String,
        icon: String? = nil,
        style: Style = .primary,
        isLoading: Bool = false,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.style = style
        self.isLoading = isLoading
        self.isEnabled = isEnabled
        self.action = action
    }

    public var body: some View {
        Button(action: {
            guard !isLoading && isEnabled else { return }
            action()
        }) {
            HStack(spacing: DS.Metrics.spacing8) {
                if isLoading {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: foregroundColor))
                } else {
                    if let icon = icon {
                        Image(systemName: icon)
                            .font(.system(size: 16, weight: .semibold))
                    }
                    Text(title)
                        .font(DS.Fonts.text(17, .bold))
                }
            }
            .foregroundColor(foregroundColor)
            .frame(maxWidth: .infinity)
            .frame(height: DS.Metrics.pillHeight)
            .background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(style == .secondary ? DS.Colors.edge : .clear, lineWidth: 1))
            .shadow(color: style == .primary ? accent.vivid.opacity(0.28) : .clear, radius: 8, y: 2)
        }
        .buttonStyle(PressScaleStyle())
        .disabled(!isEnabled || isLoading)
        .opacity(isEnabled ? 1.0 : 0.45)
    }

    private var foregroundColor: Color {
        switch style {
        case .primary:
            return DS.Colors.ink
        case .secondary:
            return DS.Colors.textPrimary
        case .destructive:
            return DS.Colors.canvas
        }
    }

    private var fill: AnyShapeStyle {
        switch style {
        case .primary:
            return AnyShapeStyle(accent.satin)
        case .secondary:
            return AnyShapeStyle(DS.Colors.surfaceRaised)
        case .destructive:
            return AnyShapeStyle(DS.Colors.destructive)
        }
    }
}

public struct CircleIconButton: View {
    private let icon: String
    private let accessibilityLabelText: String
    private let action: () -> Void

    public init(
        icon: String,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) {
        self.icon = icon
        self.accessibilityLabelText = accessibilityLabel
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .regular))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                .block(radius: DS.Metrics.innerRadius)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(accessibilityLabelText)
    }
}

/// A round-ended header action that says what it does, for actions people must find without guessing.
public struct HeaderTextButton: View {
    private let title: String
    private let icon: String
    private let action: () -> Void

    public init(_ title: String, icon: String, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .padding(.horizontal, DS.Metrics.spacing12)
                .frame(minHeight: DS.Metrics.minHitTarget)
                .background(DS.Colors.surface)
                .clipShape(Capsule())
        }
    }
}

public struct Card<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block()
    }
}

extension View {
    /// The one look of a block: lighter than the background, lit from above, with a thin edge, so nothing melts into the screen.
    func block(radius: CGFloat = DS.Metrics.cardRadius, fill: Color = DS.Colors.surface) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background {
            shape.fill(fill)
                .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.07), .clear], startPoint: .top, endPoint: .center)))
        }
        .overlay(shape.strokeBorder(Color.litEdge, lineWidth: 1).allowsHitTesting(false))
        .contentShape(shape)
        // The mascot may sit on any block's top edge.
        .modifier(MascotLedge())
    }

    /// The same finish for a pill: a time, a count, a search field.
    func pill(fill: Color = DS.Colors.surfaceRaised) -> some View {
        background(fill, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.litEdge, lineWidth: 1).allowsHitTesting(false))
    }
}

/// The coloured square with an icon in front of a row: ink on the colour reads in both themes.
struct IconTile: View {
    let icon: String
    let color: Color
    var size: CGFloat = 32

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
        Image(systemName: icon)
            .font(.system(size: size * 0.5, weight: .medium))
            .foregroundColor(DS.Colors.ink)
            .frame(width: size, height: size)
            .background(color.satin, in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.3), lineWidth: 0.75))
            .accessibilityHidden(true)
    }
}

extension Color {
    /// The night shade of a section colour in both themes, for fills under dark ink: the day shades are darkened
    /// so that they read as text on white, and a filled tag or button in them looks muddy.
    var vivid: Color { Color(UIColor(self).resolvedColor(with: UITraitCollection(userInterfaceStyle: .dark))) }

    /// `vivid` lit from above: the fill of buttons, tags, tiles and chosen segments in the sketches.
    var satin: LinearGradient {
        LinearGradient(colors: [vivid.mix(with: .white, by: 0.25), vivid.mix(with: DS.Colors.ink, by: 0.1)],
                       startPoint: .top, endPoint: .bottom)
    }

    static var litEdge: LinearGradient {
        LinearGradient(colors: [DS.Colors.edgeLit, DS.Colors.edge], startPoint: .top, endPoint: .bottom)
    }
}

/// A small outlined pill with a short fact: a time, a count, a streak.
struct Chip: View {
    let text: String
    var icon: String? = nil
    var iconColor: Color = DS.Colors.textSecondary
    /// A chevron says the chip can be opened.
    var opens = false

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon).font(.system(size: 12, weight: .medium)).foregroundColor(iconColor)
            }
            Text(text)
                .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
            if opens {
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundColor(DS.Colors.textSecondary).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 27)
        .pill()
    }
}

/// The dashed «+ добавить» block: an empty place that can be filled.
struct AddTile: View {
    let title: String
    /// In a row of tiles it grows to the height of its neighbour.
    var fillsRow = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
                .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 48, maxHeight: fillsRow ? .infinity : nil)
                .dashedEdge(radius: DS.Metrics.innerRadius)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

extension View {
    func dashedEdge(radius: CGFloat, color: Color = DS.Colors.edgeLit) -> some View {
        overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(color, style: StrokeStyle(lineWidth: 1.2, dash: [6, 5]))
            .allowsHitTesting(false))
    }
}

/// The background of every screen: deep canvas with a soft glow of the section's colour at the top.
struct SectionBackdrop: View {
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        DS.Colors.canvas
            // No height of its own: as the strip under the clock it would lie over the first 210 pt of the screen.
            .overlay(RadialGradient(colors: [accent.vivid.opacity(0.5), accent.vivid.opacity(0.14), accent.vivid.opacity(0)], center: .top, startRadius: 0, endRadius: 210))
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The one top bar every tab uses: the section's name with its accent tag on one line (under it when the line is short),
/// the screen's own actions, then Бобик and the hero avatar that opens «Профиль» (supplied by the root through the environment).
public struct ScreenHeader<Actions: View>: View {
    private let title: String
    private let kicker: String?
    private let actions: Actions
    @Environment(\.sectionAccent) private var accent
    @Environment(\.headerShortcuts) private var shortcuts

    public init(_ title: String, kicker: String? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.kicker = kicker
        self.actions = actions()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 7) {
                    name
                    tag(size: 14)
                }
                HStack(spacing: 7) {
                    name
                    tag(size: 12)
                }
                VStack(alignment: .leading, spacing: 4) {
                    name
                    tag(size: 16)
                }
            }
            .tourTarget("header.title")
            .frame(maxWidth: .infinity, alignment: .leading)
            actions
            if let shortcuts {
                if let bobik = shortcuts.openBobik {
                    BobikHeaderButton(action: bobik)
                }
                ProfileAvatarButton(action: shortcuts.openProfile)
                    .tourTarget("header.profile")
            }
        }
    }

    private var name: some View {
        Text(title)
            .font(DS.Fonts.text(20, .bold, relativeTo: .title3))
            .foregroundColor(DS.Colors.textPrimary)
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func tag(size: CGFloat) -> some View {
        if let kicker, !kicker.isEmpty { SkewTag(kicker, color: accent, size: size) }
    }
}

/// The skewed accent label of the sketches: dark slanted text on the section colour, round corners, a slight tilt.
public struct SkewTag: View {
    private let text: String
    private let color: Color
    private let size: CGFloat

    public init(_ text: String, color: Color, size: CGFloat = 12) {
        self.text = text
        self.color = color
        self.size = size
    }

    public var body: some View {
        Text(text.uppercased())
            .font(DS.Fonts.text(size, .bold, relativeTo: .caption))
            .tracking(0.2)
            .foregroundColor(DS.Colors.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.65)
            .padding(.horizontal, size * 0.6)
            .padding(.vertical, size * 0.3)
            .background(color.satin, in: RoundedRectangle(cornerRadius: size * 0.5, style: .continuous))
            .transformEffect(CGAffineTransform(a: 1, b: 0, c: -0.176, d: 1, tx: 3, ty: 0))
            .rotationEffect(.degrees(-1.5))
            .padding(.leading, 3)
    }
}

/// The hero's head in a ringed circle: the way into «Профиль и настройки».
public struct ProfileAvatarButton: View {
    let action: () -> Void

    public var body: some View {
        Button(action: action) {
            avatar
                .frame(width: 42, height: 42, alignment: .top)
                .clipped()
                .background(DS.Colors.surfaceRaised)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.litEdge, lineWidth: 1.5))
                .frame(width: 44, height: 44)
                // The full-body picture is only drawn clipped: without this it takes taps below the circle.
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Профиль и настройки")
    }

    /// Drawn skins have their own head crop: their full frames carry wide empty margins.
    @ViewBuilder private var avatar: some View {
        let head = "mascot-\(MascotWardrobe.shared.skinID)-head"
        if MascotAssets.exists(head) {
            Image(head).resizable().scaledToFit()
        } else {
            Image(MascotWardrobe.shared.heroImage(.think))
                .resizable()
                .scaledToFit()
                .frame(height: 76)
                .padding(.top, 2)
        }
    }
}

/// Root-supplied header buttons, so every tab shows the same Бобик and avatar.
public struct HeaderShortcuts {
    public var openProfile: () -> Void
    /// Owner only: the 🐶 «сообщить Бобику, что не так».
    public var openBobik: (() -> Void)? = nil
}

private struct SectionAccentKey: EnvironmentKey { static let defaultValue: Color = DS.Colors.lilac }
private struct HeaderShortcutsKey: EnvironmentKey { static let defaultValue: HeaderShortcuts? = nil }

public extension EnvironmentValues {
    var sectionAccent: Color {
        get { self[SectionAccentKey.self] }
        set { self[SectionAccentKey.self] = newValue }
    }
    var headerShortcuts: HeaderShortcuts? {
        get { self[HeaderShortcutsKey.self] }
        set { self[HeaderShortcutsKey.self] = newValue }
    }
}

/// Small press-down scale used by every tappable surface; none under «Уменьшение движения».
public struct PressScaleStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

public extension View {
    /// The soft frame (was the hard «ink» one) for the screen's main card and main buttons.
    func inked(cornerRadius: CGFloat = DS.Metrics.cardRadius, shadow: CGFloat = 6) -> some View {
        self
            .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(Color.litEdge, lineWidth: 1))
            .shadow(color: DS.Colors.drop, radius: shadow * 2, y: shadow / 2)
    }
}

public struct SectionHeader: View {
    private let title: String

    public init(_ title: String) {
        self.title = title
    }

    public var body: some View {
        Text(title.uppercased())
            .font(DS.Fonts.label)
            .tracking(0.8)
            .foregroundColor(DS.Colors.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            // VoiceOver reads the words as written, not a shouted spelling.
            .accessibilityLabel(title)
            .accessibilityAddTraits(.isHeader)
    }
}

public struct EmptyState: View {
    private let title: String
    private let message: String?
    private let icon: String?

    public init(title: String, message: String? = nil, icon: String? = nil) {
        self.title = title
        self.message = message
        self.icon = icon
    }

    public var body: some View {
        VStack(spacing: DS.Metrics.spacing12) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 38, weight: .light))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            Text(title)
                .font(DS.Fonts.text(17, .medium, relativeTo: .headline))
                .foregroundColor(DS.Colors.textPrimary)
                .multilineTextAlignment(.center)
            if let message = message {
                Text(message)
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(DS.Metrics.spacing24)
        .frame(maxWidth: .infinity)
    }
}

public struct ErrorBanner: View {
    private let message: String
    private let dismissAction: (() -> Void)?

    public init(message: String, dismissAction: (() -> Void)? = nil) {
        self.message = message
        self.dismissAction = dismissAction
    }

    public var body: some View {
        HStack(alignment: .center, spacing: DS.Metrics.spacing12) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundColor(DS.Colors.destructive)
                .font(.system(size: 18, weight: .medium))

            Text(message)
                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let dismissAction = dismissAction {
                Button(action: dismissAction) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(DS.Colors.textSecondary)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Закрыть уведомление об ошибке")
            }
        }
        .padding(DS.Metrics.spacing12)
        .background(DS.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DS.Metrics.innerRadius))
        .overlay(
            RoundedRectangle(cornerRadius: DS.Metrics.innerRadius)
                .stroke(DS.Colors.destructive.opacity(0.3), lineWidth: 1)
        )
    }
}

/// Extra buttons a screen puts on the left of the keyboard bar (the notes editor: lists and heading),
/// plus what «Готово» should do besides hiding the keyboard. Compared by identity.
public final class KeyboardBarTools: Equatable {
    public struct Item: Identifiable {
        public let id: String
        public let icon: String
        public let label: String
        public let action: @MainActor () -> Void
        public init(id: String, icon: String, label: String, action: @escaping @MainActor () -> Void) {
            self.id = id; self.icon = icon; self.label = label; self.action = action
        }
    }
    public let items: [Item]
    public let onDone: @MainActor () -> Void
    public init(items: [Item], onDone: @escaping @MainActor () -> Void = {}) {
        self.items = items
        self.onDone = onDone
    }
    public static func == (a: KeyboardBarTools, b: KeyboardBarTools) -> Bool { a === b }
}

/// The keyboard bar's mailbox, handed down the environment (it reaches pushed screens, unlike preferences).
@MainActor
public final class KeyboardBarChannel: ObservableObject {
    @Published public var tools: KeyboardBarTools?
    public init() {}
}

private struct KeyboardBarChannelKey: EnvironmentKey {
    static let defaultValue: KeyboardBarChannel? = nil
}

public extension EnvironmentValues {
    var keyboardBarChannel: KeyboardBarChannel? {
        get { self[KeyboardBarChannelKey.self] }
        set { self[KeyboardBarChannelKey.self] = newValue }
    }
}

/// Gives any screen with text input a way to put the keyboard away: drag the content down,
/// or tap «Готово» on the bar that rides above the keyboard. Multi-line fields treat Return as a new line,
/// so without this the keyboard could not be closed. The bar takes the section's colour.
public struct KeyboardDismissBar: ViewModifier {
    @State private var isKeyboardVisible = false
    @StateObject private var channel = KeyboardBarChannel()
    @Environment(\.sectionAccent) private var accent

    private var tools: KeyboardBarTools? { channel.tools }

    public func body(content: Content) -> some View {
        content
            .environment(\.keyboardBarChannel, channel)
            .scrollDismissesKeyboard(.interactively)
            .onAppear { KeyboardTapDismisser.shared.install() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if isKeyboardVisible {
                    HStack(spacing: 2) {
                        ForEach(tools?.items ?? []) { item in
                            Button { item.action() } label: {
                                Image(systemName: item.icon)
                                    .font(.system(size: 19, weight: .semibold))
                                    .foregroundColor(DS.Colors.textPrimary)
                                    .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(PressScaleStyle())
                            .accessibilityLabel(item.label)
                            .accessibilityIdentifier("kbd-\(item.id)")
                        }
                        Spacer()
                        Button {
                            tools?.onDone()
                            hideKeyboard()
                        } label: {
                            Text("Готово")
                                .font(DS.Fonts.text(17, .bold, relativeTo: .body))
                                .foregroundColor(DS.Colors.ink)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                                .background(accent.satin, in: Capsule())
                        }
                        .padding(.trailing, DS.Metrics.spacing12)
                        .frame(minHeight: DS.Metrics.minHitTarget)
                        .accessibilityLabel("Готово")
                        .accessibilityHint("Сохраняет и прячет клавиатуру")
                        .accessibilityIdentifier("kbd-done")
                    }
                    .padding(.leading, 6)
                    .background(DS.Colors.surface)
                    .overlay(alignment: .top) { Rectangle().fill(DS.Colors.hairline).frame(height: 1) }
                    // Taps on the bar must not count as «tap outside the text» and close the keyboard.
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                        KeyboardTapDismisser.shared.keepRect = $0
                    }
                    .onDisappear { KeyboardTapDismisser.shared.keepRect = .null }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
    }
}

/// One window-level tap recogniser: a tap outside any text field or text view ends editing.
/// It never cancels the tap, so buttons and rows under the finger still work.
@MainActor
final class KeyboardTapDismisser: NSObject, UIGestureRecognizerDelegate {
    static let shared = KeyboardTapDismisser()
    private weak var installedWindow: UIWindow?
    /// The keyboard bar's frame in window coordinates: taps there keep the keyboard.
    var keepRect: CGRect = .null

    func install() {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
        guard let window, window !== installedWindow else { return }
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        window.addGestureRecognizer(tap)
        installedWindow = window
    }

    @objc private func tapped() {
        hideKeyboard()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if !keepRect.isNull, let window = installedWindow, keepRect.contains(touch.location(in: window)) { return false }
        var view = touch.view
        while let current = view {
            // Text inputs, and the edit menu (Вставить, Скопировать) that sits over them: a tap there must reach its action.
            if current is UITextField || current is UITextView { return false }
            let name = String(describing: type(of: current))
            if name.contains("Menu") || name.contains("Callout") { return false }
            view = current.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }
}

public func hideKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

public extension View {
    func keyboardDismissBar() -> some View { modifier(KeyboardDismissBar()) }
}

// MARK: - Section switcher

/// Replaces the grey system segmented control for a screen's own sections: the chosen one is lit in the section colour.
/// With `icons` a picture stands above each word, so that three or four long names fit.
public struct ArnaSegmented<Value: Hashable>: View {
    private let title: String
    @Binding private var selection: Value
    private let options: [(value: Value, label: String)]
    private let icons: [String]
    @Environment(\.sectionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ title: String, selection: Binding<Value>, options: [(value: Value, label: String)], icons: [String] = []) {
        self.title = title
        self._selection = selection
        self.options = options
        self.icons = icons
    }

    public var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let isOn = option.value == selection
                Button {
                    withAnimation(.easeOut(duration: reduceMotion ? 0.12 : 0.2)) { selection = option.value }
                } label: {
                    VStack(spacing: 2) {
                        if icons.indices.contains(index) {
                            Image(systemName: icons[index])
                                .font(.system(size: 16, weight: .medium))
                                .frame(height: 19)
                                .accessibilityHidden(true)
                        }
                        Text(option.label)
                            .font(DS.Fonts.text(icons.isEmpty ? 15 : 12, .semibold, relativeTo: .subheadline))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    // Dark ink on the section colour in both themes: white on the salmon of «Тренировка» was about 2:1.
                    .foregroundColor(isOn ? DS.Colors.ink : DS.Colors.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background {
                        if isOn {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(accent.satin)
                                .shadow(color: accent.vivid.opacity(0.3), radius: 6)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .padding(4)
        .block(radius: 18)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}
