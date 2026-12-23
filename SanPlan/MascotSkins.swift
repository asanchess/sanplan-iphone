import SwiftUI
import UIKit

// Arcs and mascot skins (owner decisions 17.11.2026, docs/design/ARCS-R6.md).
//
// - An arc lasts 6 counted weeks. A week counts with 3 workouts or 5 days with closed plans
//   (the same rule as «Прогресс»); a missed week resets nothing.
// - Passing an arc opens the next one: its scene and its skin(s). «Никто» and the `base` skin are open from the start.
// - Opened skins can be worn in «Профиль → Маскот» whatever the current arc is.
// - Every arc holds a LIST of skins (one each for now; more per arc later).
//
// Assets (a missing one shows a placeholder, never a broken image):
// - skin pose: `mascot-<skin>-<pose>`, pose = cheer / point / rest / shrug / think / yawn;
// - looking out from behind the left side of the screen: `mascot-<skin>-peek`;
// - arc scene: `arc-<arc id>`.
//
// Reading from other screens (e.g. Progress):
//     MascotArcs.all                         // the catalogue, in order
//     MascotArcs.current(countedWeeks: n)    // the arc the person is in
//     MascotWardrobe.shared.update(countedWeeks: n)  // opens what n weeks have earned
//     MascotArcs.countedWeeks(plans:records:)        // total counted weeks from the person's data

struct MascotSkin: Identifiable, Equatable {
    let id: String
    let title: String
}

struct MascotArc: Identifiable, Equatable {
    let id: String
    let title: String
    let skins: [MascotSkin]

    /// Asset of the arc scene; nil until it is drawn.
    @MainActor var sceneAsset: String? { MascotAssets.exists("arc-\(id)") ? "arc-\(id)" : nil }
}

enum MascotArcs {
    /// Weeks one arc lasts.
    static let weeksPerArc = 6

    static let all: [MascotArc] = [
        MascotArc(id: "nobody", title: "Никто", skins: [MascotSkin(id: "base", title: "Обычный")]),
        MascotArc(id: "shinobi", title: "Шиноби", skins: [MascotSkin(id: "naruto", title: "Наруто")]),
        MascotArc(id: "pirate", title: "Пират", skins: [MascotSkin(id: "luffy", title: "Луффи")]),
        MascotArc(id: "reaper", title: "Жнец душ", skins: [MascotSkin(id: "ichigo", title: "Ичиго")]),
        MascotArc(id: "hunter", title: "Охотник", skins: [MascotSkin(id: "tanjiro", title: "Танджиро")]),
    ]

    static let baseSkin = "base"

    /// Index of the arc the person is in after `countedWeeks` counted weeks.
    static func currentIndex(countedWeeks: Int) -> Int {
        min(max(countedWeeks, 0) / weeksPerArc, all.count - 1)
    }

    static func current(countedWeeks: Int) -> MascotArc { all[currentIndex(countedWeeks: countedWeeks)] }

    /// Counted weeks inside the current arc (0...6); the last arc keeps counting up to 6.
    static func weeksInCurrent(countedWeeks: Int) -> Int {
        let index = currentIndex(countedWeeks: countedWeeks)
        return min(max(countedWeeks, 0) - index * weeksPerArc, weeksPerArc)
    }

    /// The arc that owns a skin.
    static func arc(ofSkin skin: String) -> MascotArc? { all.first { $0.skins.contains { $0.id == skin } } }

    static func skin(_ id: String) -> MascotSkin? { all.lazy.flatMap(\.skins).first { $0.id == id } }

    /// Skins open after this many counted weeks: every skin of every arc reached so far.
    static func openSkins(countedWeeks: Int) -> Set<String> {
        let index = currentIndex(countedWeeks: countedWeeks)
        return Set(all.prefix(index + 1).flatMap { $0.skins.map(\.id) })
    }

    /// Total counted weeks (Mon–Sun, finished weeks only, as in «Прогресс»), looking back at most `maxWeeks`.
    /// The days are taken out of the data once: asked for day by day, two years of them held up the screen.
    static func countedWeeks(plans: [PlanItem], records: [WorkoutRecord], today: String, maxWeeks: Int = 104) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = WorkoutSummary.zone
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        guard let now = formatter.date(from: today),
              let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start else { return 0 }
        let trainingDays = WorkoutSummary.counted(records).map { WorkoutSummary.dayKey($0.startedAt) }
        let closedDays = Set(PlanDomain.visibleItems(plans)
            .filter { $0.kind == "task" && $0.completed == true && $0.alarmDeleted != true }
            .compactMap(\.date))
        var counted = 0
        for back in 1...max(maxWeeks, 1) {
            guard let start = calendar.date(byAdding: .day, value: -7 * back, to: weekStart) else { continue }
            let from = formatter.string(from: start)
            let to = PlanDomain.addDays(dateStr: from, days: 6)
            let inWeek = { (day: String) in day >= from && day <= to }
            if trainingDays.filter(inWeek).count >= 3 || closedDays.filter(inWeek).count >= 5 { counted += 1 }
        }
        return counted
    }
}

/// Timing of the drawn frames (docs/design/mascot/*/README.md): walk 12 frames at 80 ms, jump 8 frames.
enum MascotFrames {
    static let walkCount = 12
    static let walkStep = 0.08
    static let jumpCount = 8
    static let blinkEvery = 4.6
    static let blinkLasts = 0.14
}

enum MascotPoseKey: String, CaseIterable {
    case cheer, point, rest, shrug, think, yawn
}

/// Asset lookups with a cache: `UIImage(named:)` is not free and the walking hero asks every frame.
@MainActor
/// Hero size as a multiple of 64×84 pt: the default, and the range the profile slider allows.
enum MascotSize {
    /// A new key with the larger hero (20.12): the old middle is the new minimum, so the old choice is not carried over.
    static let key = "pet.scale.v3"
    static let standard = 1.5
    static let range = 1.1...2.0
    static func clamp(_ value: Double) -> CGFloat { CGFloat(min(max(value, range.lowerBound), range.upperBound)) }
}

enum MascotAssets {
    private static var cache: [String: Bool] = [:]

    static func exists(_ name: String) -> Bool {
        if let known = cache[name] { return known }
        let found = UIImage(named: name) != nil
        cache[name] = found
        return found
    }

    /// The image of a skin in a pose, or nil when it is not drawn yet.
    static func pose(_ pose: MascotPoseKey, skin: String) -> String? {
        let name = "mascot-\(skin)-\(pose.rawValue)"
        return exists(name) ? name : nil
    }

    /// The hidden hero looking out from behind the left side; the base one while the skin has none.
    static func peek(skin: String) -> String {
        let own = "mascot-\(skin)-peek"
        return exists(own) ? own : "mascot-\(MascotArcs.baseSkin)-peek"
    }
}

/// Which skins are open and which one the mascot wears. Kept on the device.
@MainActor
final class MascotWardrobe: ObservableObject {
    static let shared = MascotWardrobe()

    static let skinKey = "mascot.skin.v1"
    static let weeksKey = "mascot.countedWeeks.v1"

    @Published private(set) var skinID: String
    /// Total counted weeks last reported by a screen that can count them (Profile, Progress).
    @Published private(set) var countedWeeks: Int
    /// False until some screen has counted the weeks at least once: then the profile shows no week numbers.
    @Published private(set) var isCounted: Bool

    private let defaults: UserDefaults
    /// Screenshot demo data lives in memory only.
    private let persists: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if ScreenshotRoute.demoData {
            persists = false
            countedWeeks = ScreenshotRoute.mascotSkin == nil ? 15 : 30
            isCounted = true
            skinID = ScreenshotRoute.mascotSkin ?? "naruto"
        } else {
            persists = true
            countedWeeks = defaults.integer(forKey: Self.weeksKey)
            isCounted = defaults.object(forKey: Self.weeksKey) != nil
            let stored = defaults.string(forKey: Self.skinKey) ?? MascotArcs.baseSkin
            skinID = stored == "killua" ? "tanjiro" : stored  // the hunter skin was renamed
        }
        if !openSkins.contains(skinID) { skinID = MascotArcs.baseSkin }
    }

    var openSkins: Set<String> { MascotArcs.openSkins(countedWeeks: countedWeeks) }
    var currentArc: MascotArc { MascotArcs.current(countedWeeks: countedWeeks) }
    var weeksInCurrentArc: Int { MascotArcs.weeksInCurrent(countedWeeks: countedWeeks) }
    var nextArc: MascotArc? {
        let index = MascotArcs.currentIndex(countedWeeks: countedWeeks)
        return index + 1 < MascotArcs.all.count ? MascotArcs.all[index + 1] : nil
    }

    func isOpen(_ skin: String) -> Bool { openSkins.contains(skin) }

    func wear(_ skin: String) {
        guard isOpen(skin), skin != skinID else { return }
        skinID = skin
        if persists { defaults.set(skin, forKey: Self.skinKey) }
    }

    /// A screen that counted the weeks reports them; arcs never close again once open.
    func update(countedWeeks weeks: Int) {
        guard persists else { return }
        // The first count only records what was already earned; later growth is a new week.
        // A jump of several weeks is data arriving, not a week just earned.
        let grew = defaults.object(forKey: Self.weeksKey) != nil && weeks == countedWeeks + 1
        if grew { MascotCenter.shared.react(.streakWeek) }
        isCounted = true
        guard weeks > countedWeeks else {
            if defaults.object(forKey: Self.weeksKey) == nil { defaults.set(countedWeeks, forKey: Self.weeksKey) }
            return
        }
        countedWeeks = weeks
        defaults.set(weeks, forKey: Self.weeksKey)
    }

    /// A frame of the worn skin (`idle`, `blink`, `walk-1`…`walk-12`, `jump-1`…`jump-8`), or nil while it is not drawn.
    func frame(_ name: String) -> String? {
        let asset = "mascot-\(skinID)-\(name)"
        return MascotAssets.exists(asset) ? asset : nil
    }

    /// The image the walking hero shows in this pose: the worn skin, or the base mascot while that skin is not drawn.
    func heroImage(_ pose: MascotPoseKey) -> String {
        MascotAssets.pose(pose, skin: skinID) ?? "mascot-\(MascotArcs.baseSkin)-\(pose.rawValue)"
    }
}

/// A skin's picture in a pose, or a dashed placeholder while it is not drawn.
struct MascotSkinImage: View {
    let skin: String
    var pose: MascotPoseKey = .cheer
    var height: CGFloat
    /// The worn skin on the profile: while it is not drawn, the base mascot stands in instead of the placeholder.
    var fallbackToBase = false

    private var imageName: String? {
        MascotAssets.pose(pose, skin: skin)
            ?? (fallbackToBase ? MascotAssets.pose(pose, skin: MascotArcs.baseSkin) : nil)
    }

    var body: some View {
        if let name = imageName {
            Image(name)
                .resizable()
                // The frames have empty sides and an empty top: they hang over, so `height` is the height of the figure.
                .frame(width: height / 0.77 * 480 / 688, height: height / 0.77)
                .frame(width: height * 0.7, height: height, alignment: .bottom)
                .accessibilityHidden(true)
        } else {
            MascotPlaceholder(height: height)
        }
    }
}

struct MascotPlaceholder: View {
    var height: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .strokeBorder(DS.Colors.textMuted, style: StrokeStyle(lineWidth: 2, dash: [6, 5]))
            .overlay {
                Image(systemName: "tshirt")
                    .font(.system(size: min(height * 0.3, 28), weight: .semibold))
                    .foregroundColor(DS.Colors.textMuted)
            }
            .frame(width: height * 0.72, height: height)
            .accessibilityLabel("Картинки пока нет")
    }
}
