import SwiftUI
import UIKit

// MARK: - Sections

extension MainTab {
    /// Bottom-bar order from the canvas.
    static let ordered: [MainTab] = [.today, .plans, .notes, .money, .workout]

    var accent: Color {
        switch self {
        case .today: return DS.Colors.today
        case .plans: return DS.Colors.plans
        case .notes: return DS.Colors.notes
        case .money: return DS.Colors.money
        case .workout: return DS.Colors.workout
        }
    }

    var barIcon: String {
        switch self {
        case .today: return "sun.max"
        case .plans: return "checklist"
        case .notes: return "square.and.pencil"
        case .money: return "wallet.bifold"
        case .workout: return "dumbbell"
        }
    }
}

// MARK: - Bottom bar

/// The glass capsule with the sections. A pressed icon opens its section at the touch, not when the finger is lifted.
/// A finger can also slide along the bar: the lit lens follows it in the colour of the section under it,
/// and that section opens where the finger is lifted.
/// The name of the lit section stands inside the lens and never leaves it.
struct ArnaTabBar: View {
    @Binding var selection: MainTab
    let tabs: [MainTab]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the finger is; resets itself when the system takes the touch away.
    @GestureState private var finger: CGPoint? = nil
    @State private var width: CGFloat = 0
    static let height: CGFloat = 52
    /// How far the lens reaches past its cell on each side: the longest name («Тренировка») fits inside with air around it.
    private static let spill: CGFloat = 7
    /// Lifted further than this above or below the bar, the finger opens nothing.
    private static let reach: CGFloat = 44

    private var cell: CGFloat { max(width / CGFloat(max(tabs.count, 1)), 1) }
    private var touched: MainTab? { finger.flatMap(tab(at:)) }
    private var lit: MainTab { touched ?? selection }

    private func tab(at point: CGPoint) -> MainTab? {
        guard width > 0, point.y > -Self.reach, point.y < Self.height + Self.reach else { return nil }
        return Self.tab(at: point.x, width: width, tabs: tabs)
    }

    /// The section under a point of the bar; past an end it is the last one on that side.
    static func tab(at x: CGFloat, width: CGFloat, tabs: [MainTab]) -> MainTab? {
        guard !tabs.isEmpty, width > 0 else { return nil }
        return tabs[min(max(Int(x / width * CGFloat(tabs.count)), 0), tabs.count - 1)]
    }

    /// From the safe area to the bar, so that it floats 21 pt above the screen's edge like the system's bar in iOS 26.
    /// Never lower than the home indicator allows (the keyboard also counts as safe area), and 8 pt on a phone without one.
    static func bottomPadding(safeArea: CGFloat) -> CGFloat { min(max(21 - safeArea, -13), 8) }

    /// The room for the name inside the lens, 5 pt off its edge on each side, for a bar this wide on screen.
    static func nameWidth(bar: CGFloat, tabs: Int) -> CGFloat {
        (bar - 2 * (5 + spill)) / CGFloat(max(tabs, 1)) + 2 * spill - 10
    }

    private func open(_ tab: MainTab, touched: Date = Date()) {
        guard tab != selection else { return }
        FrameMeter.shared.start(touched: touched)
        // Not `withAnimation`: it would also animate every small change inside both screens. `TabStage` moves them.
        selection = tab
    }

    private var lensX: CGFloat {
        if let finger, touched != nil { return min(max(finger.x - cell / 2, 0), max(width - cell, 0)) }
        return CGFloat(tabs.firstIndex(of: selection) ?? 0) * cell
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                let on = tab == lit
                // Two still pictures that fade into each other and are moved as one, here and in the lens. A colour on its
                // way to another one, and a shape between two pixels, were drawn anew in every frame, and the main thread
                // waited each time for the last frame to be shown.
                ZStack {
                    Image(systemName: tab.barIcon).foregroundColor(DS.Colors.textPrimary.opacity(0.85)).opacity(on ? 0 : 1)
                    Image(systemName: tab.barIcon).foregroundColor(tab.accent).opacity(on ? 1 : 0)
                }
                    .font(.system(size: 20, weight: .medium))
                    .frame(height: 24)
                    .movedAsPicture(y: on ? -7 : 0)
                    .frame(maxWidth: .infinity)
                    .frame(height: Self.height)
                    // Over the cell, not in it: the name takes the width of the lens and does not push the icons apart.
                    .overlay(alignment: .bottom) {
                        if on {
                            Text(tab.title)
                                .font(DS.Fonts.text(10, .semibold, relativeTo: .caption2))
                                .foregroundColor(DS.Colors.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(width: max(cell + 2 * Self.spill - 10, 0))
                                .padding(.bottom, 7)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(tab.title)
                    .accessibilityAddTraits(tab == selection ? [.isSelected, .isButton] : .isButton)
                    .accessibilityAction { open(tab) }
                    .accessibilityIdentifier("tab-\(tab.rawValue)")
            }
        }
        .background(alignment: .leading) { lens }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Rectangle().inset(by: -Self.spill))
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($finger) { value, state, _ in state = value.location }
                .onChanged { value in
                    if value.location == value.startLocation, let target = tab(at: value.location) { open(target, touched: value.time) }
                }
                .onEnded { value in
                    if let target = tab(at: value.location) { open(target, touched: value.time) }
                }
        )
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.78), value: lensX)
        .sensoryFeedback(.selection, trigger: lit) { _, _ in touched != nil }
        .padding(.vertical, 5)
        .padding(.horizontal, 5 + Self.spill)
        .barGlass(in: Capsule())
        // The icons and their labels keep their size, like the system's own bar.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("arna-tab-bar")
        // The mascot's lane sits right above this edge, wherever the bar ends up.
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { MascotCenter.shared.barTop = $0 }
    }

    private var lens: some View {
        ZStack { ForEach(tabs) { tab in Self.lens(tab.accent).opacity(tab == lit ? 1 : 0) } }
            .frame(width: cell + 2 * Self.spill, height: Self.height)
            .movedAsPicture(x: lensX - Self.spill)
            // Not before the bar has been measured.
            .opacity(width > 0 ? 1 : 0)
            .accessibilityHidden(true)
    }

    private static func lens(_ accent: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return shape
            .fill(LinearGradient(colors: [accent.vivid.opacity(0.5), accent.vivid.opacity(0.2)], startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(LinearGradient(colors: [accent.mix(with: .white, by: 0.35), accent.opacity(0.6)],
                                                       startPoint: .top, endPoint: .bottom), lineWidth: 1.2))
            .shadow(color: accent.opacity(0.35), radius: 8)
    }
}

/// The round glass «+» on the bar's line. In «Планы» and «Деньги» it opens the section's own field and turns into «×».
struct ArnaPlusButton: View {
    let accent: Color
    let hint: String
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .rotationEffect(.degrees(isOpen ? 45 : 0))
                .frame(width: ArnaTabBar.height + 10, height: ArnaTabBar.height + 10)
                .background(LinearGradient(colors: [accent.vivid.opacity(0.45), accent.vivid.opacity(0.15)], startPoint: .top, endPoint: .bottom), in: Circle())
                .barGlass(in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .animation(DS.Motion.quick, value: isOpen)
        .animation(DS.Motion.quick, value: accent)
        .tourTarget("shell.capture")
        .keyboardShortcut("n", modifiers: .command)
        .accessibilityLabel(isOpen ? "Закрыть поле" : "Записать")
        .accessibilityHint(isOpen ? "" : hint)
        .accessibilityIdentifier("shell-plus")
    }
}

private struct BarGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(DS.Colors.surface, in: shape)
                .overlay(shape.strokeBorder(Color.litEdge, lineWidth: 1).allowsHitTesting(false))
        } else {
            content
                .glassEffect(.regular.tint(DS.Colors.surface.opacity(0.55)).interactive(), in: shape)
                .overlay(shape.strokeBorder(Color.litEdge, lineWidth: 1).allowsHitTesting(false))
        }
    }
}

extension View {
    /// The bar's glass in our colours; «Уменьшение прозрачности» gets an opaque block instead.
    func barGlass<S: InsettableShape>(in shape: S) -> some View { modifier(BarGlass(shape: shape)) }
}

/// Moves a view as a picture. With `.offset` every block of a section got a new place on the screen in each frame,
/// and each of them reported it to the mascot and the tour: that work made the section change stutter.
private struct PageSlide: GeometryEffect {
    var x: CGFloat = 0
    var y: CGFloat = 0
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(x, y) }
        set { (x, y) = (newValue.first, newValue.second) }
    }

    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: x, y: y)) }
}

private extension View {
    /// Drawn once where it stands and only moved after that.
    func movedAsPicture(x: CGFloat = 0, y: CGFloat = 0) -> some View {
        compositingGroup().modifier(PageSlide(x: x, y: y).ignoredByLayout())
    }
}

/// Keeps a tab's screen alive once opened (no reload on return) and lets the new one rise in.
struct TabStage<Content: View>: View {
    let isActive: Bool
    /// -1 or 1 for a section to the left or right of the open one in the bar: it waits there and comes in from there.
    let side: CGFloat
    let keyboard: Bool
    let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isActive: Bool, side: CGFloat, keyboard: Bool, @ViewBuilder content: () -> Content) {
        self.isActive = isActive
        self.side = side
        self.keyboard = keyboard
        self.content = content()
    }

    var body: some View {
        content
            // The whole section as one picture to fade and slide. Without the group every text, icon and edge in it got
            // its own new opacity and place in each frame; a scroll moves one layer, and it never stuttered.
            .compositingGroup()
            // Only these two move; nothing inside the section is animated along.
            .animation(isActive ? DS.Motion.appear : DS.Motion.leave) { $0.opacity(isActive ? 1 : 0) }
            .animation(isActive ? DS.Motion.page : DS.Motion.leave) {
                $0.modifier(PageSlide(x: isActive || reduceMotion ? 0 : side * 28).ignoredByLayout())
            }
            // A section nobody sees does not squeeze itself for the keyboard of the open one. Without a keyboard
            // nothing changes here: other edges on every section change laid both sections out anew.
            .ignoresSafeArea(.keyboard, edges: keyboard && !isActive ? .bottom : [])
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 1 : 0)
    }
}

/// The section on the screen. One object for the app's whole life and not an environment value: any new value in the
/// environment makes SwiftUI work out every colour below it again and redraw each edge and glow, and with two sections
/// at once that was the stutter of a section change.
@MainActor @Observable
final class OpenSection {
    static let shared = OpenSection()
    /// nil until the first section is up.
    var tab: MainTab?
}

/// False in a tab kept alive in the background: its «+» and shortcuts must not answer. True outside the five sections.
@MainActor @propertyWrapper
struct TabIsActive: DynamicProperty {
    @Environment(\.sectionTab) private var section
    @Environment(\.tabIsActive) private var allowed

    var wrappedValue: Bool { allowed && Self.isOpen(section, open: OpenSection.shared.tab) }

    nonisolated static func isOpen(_ section: MainTab?, open: MainTab?) -> Bool { section == nil || open == nil || section == open }
}

private struct TabIsActiveKey: EnvironmentKey { static let defaultValue = true }
private struct SectionTabKey: EnvironmentKey { static let defaultValue: MainTab? = nil }
private struct ShellBarInsetKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// Height of the shared bottom bar. UIKit-backed containers (NavigationSplitView) do not receive
    /// the shell's safe-area inset, so they reserve this space themselves via `shellRoot()`.
    var shellBarInset: CGFloat {
        get { self[ShellBarInsetKey.self] }
        set { self[ShellBarInsetKey.self] = newValue }
    }

    /// The section a view belongs to; nil outside the five sections.
    var sectionTab: MainTab? {
        get { self[SectionTabKey.self] }
        set { self[SectionTabKey.self] = newValue }
    }

    /// False for a copy of a section's views elsewhere, as on the mascot's cards. Views read `@TabIsActive`, never this,
    /// and nothing may change it while the app runs (see `OpenSection`).
    var tabIsActive: Bool {
        get { self[TabIsActiveKey.self] }
        set { self[TabIsActiveKey.self] = newValue }
    }
}

private struct ShellRoot: ViewModifier {
    @Environment(\.shellBarInset) private var inset
    @TabIsActive private var tabIsActive

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: inset).accessibilityHidden(true)
            }
            // Repeated here: TabStage's accessibilityHidden does not reach through UIKit-backed stacks,
            // so VoiceOver (and UI tests) found the hidden Today tab's buttons from other tabs.
            .accessibilityHidden(!tabIsActive)
    }
}

extension View {
    /// Apply at the root inside a NavigationStack / NavigationSplitView column: keeps content
    /// above the shared bottom bar and hides the whole tab from accessibility while it is in the background.
    func shellRoot() -> some View { modifier(ShellRoot()) }
}

// MARK: - Undo

/// One «Отменить» bar for the whole app. Any action that can be taken back offers it here for 5 seconds.
@MainActor
final class UndoCenter: ObservableObject {
    static let shared = UndoCenter()

    struct Offer: Identifiable {
        let id = UUID()
        let message: String
        let undo: () -> Void
    }

    @Published private(set) var offer: Offer?
    private var timer: Task<Void, Never>?

    func show(_ message: String, undo: @escaping () -> Void) {
        let new = Offer(message: message, undo: undo)
        offer = new
        UIAccessibility.post(notification: .announcement, argument: message + ". Можно отменить")
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            if self?.offer?.id == new.id { self?.offer = nil }
        }
    }

    func performUndo() {
        guard let current = offer else { return }
        offer = nil
        timer?.cancel()
        current.undo()
        UIAccessibility.post(notification: .announcement, argument: "Отменено")
    }

    func dismiss() {
        offer = nil
        timer?.cancel()
    }
}

struct UndoToast: View {
    @ObservedObject var center: UndoCenter

    var body: some View {
        if let offer = center.offer {
            HStack(spacing: 12) {
                Text(offer.message)
                    .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Отменить") { center.performUndo() }
                    .font(DS.Fonts.text(15, .heavy, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .plate(DS.Colors.lilac, in: Capsule())
                    .buttonStyle(PressScaleStyle())
                    .accessibilityIdentifier("undo-button")
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .background(DS.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: 16))
            .inked(cornerRadius: 16, shadow: 4)
            .padding(.horizontal, DS.Metrics.screenGutter)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(offer.id)
        }
    }
}

// MARK: - Recently deleted

/// Something deleted that can still come back for 30 days.
struct DeletedItem: Identifiable, Hashable {
    let id: String
    let title: String
    let section: MainTab
    let deletedAt: Date
}

/// Each section store that keeps deleted things for 30 days registers itself here.
@MainActor
protocol RecentlyDeletedSource: AnyObject {
    var deletedItems: [DeletedItem] { get }
    func restoreDeleted(id: String)
    func purgeDeleted(id: String)
    /// For a store whose deleted things live on the server.
    func refreshDeleted() async
}

extension RecentlyDeletedSource {
    func refreshDeleted() async {}
}

@MainActor
final class RecentlyDeleted: ObservableObject {
    static let shared = RecentlyDeleted()
    /// Why the server refused to bring back or erase something.
    @Published var errorMessage: String?
    /// «Настройки → Заметки → Хранить удалённое»: 7, 30 or 90 days; 30 when not set.
    nonisolated static var keepDays: Int { SectionPrefs.keepDays() }
    private var sources: [ObjectIdentifier: RecentlyDeletedSource] = [:]

    func register(_ source: RecentlyDeletedSource) {
        sources[ObjectIdentifier(source)] = source
        objectWillChange.send()
    }

    func refresh() async {
        for source in sources.values { await source.refreshDeleted() }
    }

    var items: [DeletedItem] {
        let limit = Date().addingTimeInterval(-Double(Self.keepDays) * 86_400)
        return sources.values.flatMap { $0.deletedItems }
            .filter { $0.deletedAt >= limit }
            .sorted { $0.deletedAt > $1.deletedAt }
    }

    func restore(_ item: DeletedItem) {
        objectWillChange.send()
        sources.values.first { source in source.deletedItems.contains { $0.id == item.id } }?.restoreDeleted(id: item.id)
    }

    /// «Удалить навсегда»: the owning store erases the item the same way the 30-day expiry does
    /// (goal and habit trash on this phone; a plan on the server; a note keeps only its empty tombstone, so other devices drop it too).
    func purge(_ item: DeletedItem) {
        objectWillChange.send()
        sources.values.first { source in source.deletedItems.contains { $0.id == item.id } }?.purgeDeleted(id: item.id)
    }

    /// «Очистить всё»: every registered store erases everything it keeps as deleted.
    func purgeAll() {
        objectWillChange.send()
        for source in sources.values {
            for item in source.deletedItems { source.purgeDeleted(id: item.id) }
        }
    }
}

struct RecentlyDeletedScreen: View {
    /// What «Удалить навсегда» is about to erase: one item or everything.
    private enum PurgeRequest {
        case one(DeletedItem)
        case all
    }

    @ObservedObject var store = RecentlyDeleted.shared
    @State private var purgeRequest: PurgeRequest?
    @Environment(\.dismiss) private var dismiss

    private var purgeTitle: String {
        if case .all? = purgeRequest { return "Очистить всё?" }
        return "Удалить навсегда?"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                ProfileHeader(kicker: "Профиль", title: "Недавно удалённые", backLabel: "Назад") { dismiss() }
                    .padding(.bottom, 8)
                Text("Здесь лежит удалённое за последние \(RecentlyDeleted.keepDays) дней. Потом оно стирается само.")
                    .font(DS.Fonts.text(15, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
                if let error = store.errorMessage {
                    ErrorBanner(message: error) { store.errorMessage = nil }
                }
                if !store.items.isEmpty {
                    HStack {
                        Text("Удержите запись, чтобы удалить её навсегда.")
                            .font(DS.Fonts.text(13, relativeTo: .caption))
                            .foregroundColor(DS.Colors.textMuted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button("Очистить всё") { purgeRequest = .all }
                            .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.destructive)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("recently-deleted-clear")
                    }
                }
                if store.items.isEmpty {
                    EmptyState(title: "Пусто", message: "Удалённые записи появятся здесь", icon: "trash")
                }
                ForEach(store.items) { item in
                    HStack(spacing: 12) {
                        Circle().fill(item.section.accent).frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(DS.Fonts.text(17, .semibold))
                                .foregroundColor(DS.Colors.textPrimary)
                                .lineLimit(2)
                            Text("\(item.section.title) · \(item.deletedAt.formatted(.relative(presentation: .named)))")
                                .font(DS.Fonts.text(13, relativeTo: .caption))
                                .foregroundColor(DS.Colors.textSecondary)
                        }
                        Spacer(minLength: 8)
                        Button("Вернуть") { store.restore(item) }
                            .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                            .foregroundColor(item.section.accent)
                            .frame(minHeight: 44)
                    }
                    .padding(14)
                    .block(radius: 18)
                    .contextMenu {
                        Button("Вернуть", systemImage: "arrow.uturn.backward") { store.restore(item) }
                        Button("Удалить навсегда", systemImage: "trash", role: .destructive) { purgeRequest = .one(item) }
                    }
                    .accessibilityAction(named: "Удалить навсегда") { purgeRequest = .one(item) }
                }
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .background(SectionBackdrop())
        .toolbar(.hidden, for: .navigationBar)
        // `presenting:` hands the request to the buttons even after the binding has been reset by the dismissal.
        .alert(purgeTitle, isPresented: Binding(get: { purgeRequest != nil }, set: { if !$0 { purgeRequest = nil } }),
               presenting: purgeRequest) { request in
            Button("Удалить навсегда", role: .destructive) {
                switch request {
                case .one(let item): store.purge(item)
                case .all: store.purgeAll()
                }
            }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text("Восстановить будет нельзя.")
        }
    }
}

// The mascot (targets, walking hero, highlight) lives in MascotLayer.swift.
