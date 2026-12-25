import Combine
import Foundation

/// A place inside a section that another screen (Progress, Today, Summary, the mascot) can open exactly.
/// Owner, round 6: «каждая цифра ведёт точно туда, о чём она».
public enum DeepLink: Equatable {
    public enum Period: String, Equatable { case week, month }

    case today
    /// «+» over «Сегодня».
    case capture
    /// Деньги / Сводка, with «Траты по дням» on this period.
    case moneyOverview(Period)
    /// Деньги / Отложено (envelopes).
    case moneySaved
    /// Деньги / План (payments and limits).
    case moneyPlan
    /// Деньги / Операции.
    case moneyOperations
    /// Планы / Планы with the «Все» filter (not the last open tab).
    case plansAll
    /// Планы / Планы on this day («YYYY-MM-DD»).
    case plansDay(String)
    case habits
    case goals
    /// Будильники (the clock in the Plans header).
    case alarms
    /// Тренировка: today's plan or the workout that is on.
    case workout
    /// Тренировка / История on this period.
    case workoutHistory(Period)
    /// One finished workout in История, by its id.
    case workoutSession(String)
    case notes

    /// The tab this place lives in (`MainTab` raw value).
    public var tabRawValue: Int {
        switch self {
        case .today, .capture: return 0
        case .moneyOverview, .moneySaved, .moneyPlan, .moneyOperations: return 1
        case .plansAll, .plansDay, .habits, .goals, .alarms: return 2
        case .workout, .workoutHistory, .workoutSession: return 3
        case .notes: return 4
        }
    }
}

/// One shared mailbox: a screen calls `DeepLinks.shared.open(.moneyOverview(.month))`;
/// RootView switches the tab and closes sheets, and the section that owns the place shows it and calls `consume()`.
@MainActor
public final class DeepLinks: ObservableObject {
    public static let shared = DeepLinks()
    @Published public private(set) var pending: DeepLink?

    public func open(_ link: DeepLink) { pending = link }

    /// The place a widget or the Live Activity names; nil for anything else.
    nonisolated public static func link(for url: URL) -> DeepLink? {
        guard url.scheme == "arna" else { return nil }
        switch url.host {
        case "today": return .today
        case "habits": return .habits
        case "workout": return .workout
        case "plans":
            // Any app can open such a link: a day that is not a date must not reach the calendar.
            let day = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "day" }?.value
            guard let day, PlanDomain.zonedEpoch(dateStr: day, timeStr: "00:00", timeZone: "GMT") != nil else { return .plansAll }
            return .plansDay(day)
        default: return nil
        }
    }

    /// The section calls this after it has shown the place, so a later visit opens normally.
    public func consume() { pending = nil }
}
