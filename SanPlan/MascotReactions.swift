import SwiftUI

/// What the mascot answers with a silent movement.
enum MascotEvent: CaseIterable {
    case planDone, setDone, workoutDone
    case planAdded, expense, bigExpense, noteSaved, habitChecked, envelopeEnough, envelopeBought
    /// One more counted week of the streak.
    case streakWeek

    /// Worth a jump, not only a cheer.
    var important: Bool { self == .planDone || self == .workoutDone || self == .streakWeek }
}

/// Spots the events in store changes. Each returns nil when the change is not that event
/// (a reload, a sync, a restored session), so the mascot reacts only once and only to a real action.
enum MascotReactions {
    static func plan(old: PlanDaySummary, new: PlanDaySummary) -> MascotEvent? {
        new.total == old.total && new.done == old.done + 1 ? .planDone : nil
    }

    static func workout(old: WorkoutPhase?, new: WorkoutPhase?) -> MascotEvent? {
        guard new == .complete, let old, old != .complete else { return nil }
        return .workoutDone
    }

    /// Done sets of the running workout: exactly one more within the same session.
    static func sets(old: Int?, new: Int?) -> MascotEvent? {
        guard let old, let new, new == old + 1 else { return nil }
        return .setDone
    }

    /// A counter that went up by exactly one (a load or a sync usually moves it by more).
    static func step(old: Int, new: Int, _ event: MascotEvent) -> MascotEvent? {
        new == old + 1 ? event : nil
    }

    /// More than three times the average expense, or more than 20 000 ₸ without history.
    static func isBigExpense(_ amountMinor: Int64, history: [Int64]) -> Bool {
        guard !history.isEmpty else { return amountMinor > 2_000_000 }
        let average = history.reduce(0, +) / Int64(history.count)
        return amountMinor > average * 3
    }

    /// Exactly one new expense record.
    static func expense(old: [FinanceRecord], new: [FinanceRecord]) -> MascotEvent? {
        guard new.count == old.count + 1 else { return nil }
        let known = Set(old.map(\.id))
        guard let added = new.first(where: { !known.contains($0.id) }), added.kind == "expense" else { return nil }
        let history = old.filter { $0.kind == "expense" }.compactMap(\.amountMinor).filter { $0 > 0 }
        return isBigExpense(added.amountMinor ?? 0, history: history) ? .bigExpense : .expense
    }

    /// Envelope items: [covered («Хватает»), bought].
    static func envelopeCounts(_ records: [FinanceRecord]) -> [Int] {
        var enough = 0
        var bought = 0
        for record in records where record.items != nil {
            bought += (record.items ?? []).filter { $0.bought == true }.count
            enough += FinanceBudgeting.itemFills(record).filter(\.isEnough).count
        }
        return [enough, bought]
    }
}

/// Watches the stores for the events the mascot reacts to. Invisible; lives behind the tabs.
struct MascotEventWatcher: View {
    @ObservedObject var plans: PlanStore
    @ObservedObject var finance: FinanceStore
    @ObservedObject var workouts: WorkoutStore
    @ObservedObject var notes: NotesStore
    @ObservedObject var habits: HabitStore = .shared

    var body: some View {
        let day = PlanDomain.today(timeZone: plans.timeZone)
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            // The streak is counted here, not only when «Профиль» is opened; the pause lets the data arrive.
            // Only finished weeks count, so once a day and when the data first arrives is enough.
            .task(id: "\(day)|\(plans.plans.isEmpty)|\(workouts.records.isEmpty)") {
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled, !ScreenshotRoute.demoData, !plans.plans.isEmpty || !workouts.records.isEmpty else { return }
                MascotWardrobe.shared.update(countedWeeks: MascotArcs.countedWeeks(plans: plans.plans, records: workouts.records, today: day))
            }
            .onChange(of: plans.daySummary(for: day)) { old, new in
                react(MascotReactions.plan(old: old, new: new))
            }
            .onChange(of: plans.plans.count) { old, new in
                react(MascotReactions.step(old: old, new: new, .planAdded))
            }
            .onChange(of: workouts.activeSession?.phase) { old, new in
                react(MascotReactions.workout(old: old, new: new))
            }
            .onChange(of: workouts.activeSession?.exercises.reduce(0) { $0 + $1.doneCount }) { old, new in
                react(MascotReactions.sets(old: old, new: new))
            }
            .onChange(of: finance.state.records) { old, new in
                react(MascotReactions.expense(old: old, new: new))
                let before = MascotReactions.envelopeCounts(old)
                let after = MascotReactions.envelopeCounts(new)
                react(MascotReactions.step(old: before[1], new: after[1], .envelopeBought)
                      ?? MascotReactions.step(old: before[0], new: after[0], .envelopeEnough))
            }
            .onChange(of: notes.notes.map(\.updatedAt).max() ?? 0) { old, new in
                if old > 0, new > old { react(.noteSaved) }
            }
            .onChange(of: habits.daySummary(for: day).done) { old, new in
                react(MascotReactions.step(old: old, new: new, .habitChecked))
            }
    }

    private func react(_ event: MascotEvent?) {
        if let event { MascotCenter.shared.react(event) }
    }
}
