import UIKit
import WidgetKit

/// The app's side of the Home Screen widgets: leaves the day in the shared folder and takes in the habits marked there.
@MainActor
enum WidgetBridge {
    /// Called when the app is left, not on every change: nobody sees a widget while A-san is open.
    static func publish(plans: PlanStore, habits: HabitStore = .shared, showsPlans: Bool? = nil,
                        skin: String? = nil, to shelf: WidgetShelf? = WidgetShelf.shared(), now: Date = Date()) {
        // Nothing is known about the plans yet: the last written day is closer to the truth than an empty one.
        guard let shelf, plans.hasLoadedPlans || !plans.plans.isEmpty else { return }
        let showsPlans = showsPlans ?? SectionSettings.shared.isOn(.plans), skin = skin ?? MascotWardrobe.shared.skinID
        let old = shelf.read()
        let today = PlanDomain.today(now: now, timeZone: plans.timeZone)
        let snapshot = WidgetSnapshot(days: (0..<3).compactMap { offset in
            let day = PlanDomain.addDays(dateStr: today, days: offset)
            return self.day(day, plans: plans, habits: habits, showsPlans: showsPlans, known: old?.days.first { $0.day == day }?.habits)
        }, skin: skin)
        guard snapshot != old else { return }
        do {
            if old?.skin != skin { try savePets(skin: skin, to: shelf) }
            try shelf.write(snapshot)
        } catch { return }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func takeTaps(into habits: HabitStore = .shared, from shelf: WidgetShelf? = WidgetShelf.shared()) {
        // No habits yet: they are still being read, and the marks wait.
        guard let shelf, !habits.habits.isEmpty else { return }
        let taps = shelf.taps()
        guard !taps.isEmpty else { return }
        // Into the written day first: without the files the widget would show these habits as not done again.
        if let shown = shelf.read() { try? shelf.write(shown.applying(taps.map(\.tap))) }
        for (url, tap) in taps {
            if let habit = habits.habits.first(where: { $0.id == tap.habit }) {
                // A glass of water is one more, not the number the widget knew: another device may have added its own.
                let adds = habit.target.isCountable && tap.amount > 0
                habits.setAmount(habit, on: tap.day, amount: adds ? min(habit.target.amount, habits.amount(habit, on: tap.day) + 1) : tap.amount)
            }
            shelf.remove(url)
        }
    }

    /// Sign-out: the next person at this phone must not see the last one's day.
    static func clear() {
        guard let shelf = WidgetShelf.shared() else { return }
        shelf.clear()
        WidgetCenter.shared.reloadAllTimelines()
    }

    private static func day(_ day: String, plans store: PlanStore, habits: HabitStore, showsPlans: Bool, known: [WidgetDay.Habit]?) -> WidgetDay? {
        func midnight(_ day: String) -> Date? {
            PlanDomain.zonedEpoch(dateStr: day, timeStr: "00:00", timeZone: store.timeZone).map { Date(timeIntervalSince1970: Double($0) / 1000) }
        }
        guard let start = midnight(day), let end = midnight(PlanDomain.addDays(dateStr: day, days: 1)) else { return nil }
        guard showsPlans else { return WidgetDay(day: day, start: start, end: end, plansDone: 0, plansTotal: 0, plans: [], habits: []) }
        let saved = Set(store.plans.map(\.id)), drafts = Set(store.draftPlans.map(\.id))
        let open = store.agenda(for: day).filter { agenda in
            let hasDay = agenda.item.date?.isEmpty == false
            return hasDay && agenda.item.completed != true && (saved.contains(agenda.id) || !drafts.contains(agenda.id))
        }
        let summary = store.daySummary(for: day)
        let habitsKnown = habits.usesCloud || !habits.habits.isEmpty
        return WidgetDay(
            day: day, start: start, end: end, plansDone: summary.done, plansTotal: summary.total,
            plans: open.sorted { ($0.startMin ?? .max) < ($1.startMin ?? .max) }.map { agenda in
                let hasTime = agenda.item.allDay != true, isTask = agenda.item.kind == "task"
                func moment(_ minutes: Int?) -> Date? { hasTime ? minutes.map { start.addingTimeInterval(Double($0) * 60) } : nil }
                return .init(title: agenda.item.title, start: moment(agenda.startMin), end: isTask ? nil : moment(agenda.endMin), isTask: isTask)
            },
            habits: habitsKnown ? habits.dueHabits(on: day).map { row($0, on: day, in: habits) } : known ?? []
        )
    }

    private static func row(_ habit: Habit, on day: String, in store: HabitStore) -> WidgetDay.Habit {
        let chosen = IconStore.shared.choice(.habit(habit.id))
        let symbol = chosen?.symbol ?? TitleIcon.symbol(habit.title) ?? "repeat"
        return .init(id: habit.id, title: habit.title,
                     // The drawings of the exercises live in the app only.
                     symbol: symbol.hasPrefix(ExerciseLook.prefix) ? "dumbbell" : symbol,
                     tint: (chosen?.tint ?? IconCatalog.entry(symbol)?.tint ?? .violet).rawValue,
                     amount: store.amount(habit, on: day), target: habit.target.amount, isAuto: store.isAutoDone(habit, on: day))
    }

    /// The hero to the waist: he looks out from behind the widget's lower edge.
    private static func savePets(skin: String, to shelf: WidgetShelf) throws {
        for (pose, key) in [(WidgetShelf.Pose.think, MascotPoseKey.think), (.cheer, .cheer)] {
            guard let name = MascotAssets.pose(key, skin: skin) ?? MascotAssets.pose(key, skin: MascotArcs.baseSkin),
                  let image = UIImage(named: name)?.cgImage else { continue }
            let w = CGFloat(image.width), h = CGFloat(image.height)
            guard let half = image.cropping(to: CGRect(x: w * 0.18, y: h * 0.15, width: w * 0.66, height: h * 0.5)),
                  let png = UIImage(cgImage: half).pngData() else { continue }
            try shelf.savePet(png, pose)
        }
    }
}
