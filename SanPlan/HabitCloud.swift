import Foundation

/// Запись коллекции `habits` (зашифрованный слой, DOMAINS.md §3). Три вида записей:
/// - `habit` — определение привычки, id `h-<id привычки>`;
/// - `marks` — отметки одной привычки за месяц, id `m-<id привычки>-<ГГГГММ>` (две правки с разных устройств
///   в разных месяцах не затирают друг друга);
/// - `freezes` — дни «серия восстановлена» одной привычки за месяц, id `f-<id привычки>-<ГГГГММ>`;
/// - `streak` — настройки дней отдыха, id `s-streak`.
public struct HabitPayload: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case habit, marks, freezes, streak }
    public var kind: Kind
    public var habit: Habit?
    public var habitId: String?
    public var month: String?
    public var amounts: [String: Int]?
    public var days: [String]?
    public var streak: StreakSettings?
}

public struct HabitRecordEntry: Equatable {
    public let id: String
    public let payload: HabitPayload
}

public enum HabitCloud {
    /// Правило сервера (8–64 знака A-Z a-z 0-9 _ -), то же, что `VaultCollection.isValidID`.
    public static func isValidID(_ id: String) -> Bool {
        (8...64).contains(id.count) && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    public static let streakRecordID = "s-streak"

    /// Default rest days never create the record: on a phone that has not heard from the server yet they would
    /// overwrite the account's own (the site does the same, src/habits-cloud.mjs `isBlankStreak`).
    public static func isBlank(_ entry: HabitRecordEntry) -> Bool {
        entry.id == streakRecordID && entry.payload.streak == .standard
    }
    public static func habitRecordID(_ habitId: String) -> String { "h-\(habitId)" }
    public static func marksRecordID(_ habitId: String, month: String) -> String {
        "m-\(habitId)-\(month.replacingOccurrences(of: "-", with: ""))"
    }
    public static func freezesRecordID(_ habitId: String, month: String) -> String {
        "f-\(habitId)-\(month.replacingOccurrences(of: "-", with: ""))"
    }

    /// Все записи, которые должны лежать в коллекции для этого состояния. Записи с недопустимым id
    /// (короче 8 знаков и т. п.) пропускаются: такая привычка остаётся только на устройстве.
    public static func records(habits: [Habit], marks: [String: [String: Int]], freezes: [String: Set<String>] = [:],
                               streak: StreakSettings) -> [HabitRecordEntry] {
        var out: [HabitRecordEntry] = []
        for habit in habits where isValidID(habitRecordID(habit.id)) {
            out.append(HabitRecordEntry(id: habitRecordID(habit.id),
                                        payload: HabitPayload(kind: .habit, habit: habit)))
            var byMonth: [String: [String: Int]] = [:]
            for (day, amount) in marks[habit.id] ?? [:] where amount > 0 {
                byMonth[String(day.prefix(7)), default: [:]][day] = amount
            }
            for (month, amounts) in byMonth {
                let id = marksRecordID(habit.id, month: month)
                guard isValidID(id) else { continue }
                out.append(HabitRecordEntry(id: id, payload: HabitPayload(kind: .marks, habitId: habit.id, month: month, amounts: amounts)))
            }
            let frozenByMonth = Dictionary(grouping: freezes[habit.id] ?? [], by: { String($0.prefix(7)) })
            for (month, days) in frozenByMonth {
                let id = freezesRecordID(habit.id, month: month)
                guard isValidID(id) else { continue }
                out.append(HabitRecordEntry(id: id, payload: HabitPayload(kind: .freezes, habitId: habit.id, month: month, days: days.sorted())))
            }
        }
        out.append(HabitRecordEntry(id: streakRecordID, payload: HabitPayload(kind: .streak, streak: streak)))
        return out
    }

    /// Состояние из записей коллекции. Отметки без привычки отбрасываются.
    public static func state(from items: [VaultItem<HabitPayload>])
        -> (habits: [Habit], marks: [String: [String: Int]], freezes: [String: Set<String>], streak: StreakSettings) {
        var habits: [Habit] = []
        var streak = StreakSettings.standard
        var rawMarks: [String: [String: Int]] = [:]
        var rawFreezes: [String: Set<String>] = [:]
        for item in items {
            guard let p = item.data else { continue }
            switch p.kind {
            case .habit:
                if let h = p.habit { habits.append(h) }
            case .marks:
                if let id = p.habitId, let amounts = p.amounts {
                    for (day, n) in amounts where n > 0 { rawMarks[id, default: [:]][day] = n }
                }
            case .freezes:
                if let id = p.habitId, let days = p.days { rawFreezes[id, default: []].formUnion(days) }
            case .streak:
                if let s = p.streak { streak = s }
            }
        }
        habits.sort { ($0.createdDay, $0.id) < ($1.createdDay, $1.id) }
        let ids = Set(habits.map(\.id))
        return (habits, rawMarks.filter { ids.contains($0.key) }, rawFreezes.filter { ids.contains($0.key) }, streak)
    }
}
