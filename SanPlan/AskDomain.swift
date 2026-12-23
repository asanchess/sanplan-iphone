import Foundation

// Вопросы в «+»: детерминированный разбор частых формулировок. Ответ считается кодом
// из сводок разделов, модель не участвует и ничего не уходит наружу.

public enum AskPeriod: Equatable {
    case today, yesterday, tomorrow, thisWeek, lastWeek, thisMonth, lastMonth

    /// Inclusive day range for the period, given today.
    public func range(today: String) -> (from: String, to: String) {
        switch self {
        case .today: return (today, today)
        case .yesterday: let d = ReviewCalendar.addDays(today, -1); return (d, d)
        case .tomorrow: let d = ReviewCalendar.addDays(today, 1); return (d, d)
        case .thisWeek: let s = ReviewCalendar.weekStart(today); return (s, ReviewCalendar.addDays(s, 6))
        case .lastWeek: let s = ReviewCalendar.addDays(ReviewCalendar.weekStart(today), -7); return (s, ReviewCalendar.addDays(s, 6))
        case .thisMonth: return (ReviewCalendar.monthStart(today), ReviewCalendar.monthEnd(today))
        case .lastMonth:
            let last = ReviewCalendar.addDays(ReviewCalendar.monthStart(today), -1)
            return (ReviewCalendar.monthStart(last), last)
        }
    }

    /// «в этом месяце», «на этой неделе»…
    public var phrase: String {
        switch self {
        case .today: return "сегодня"
        case .yesterday: return "вчера"
        case .tomorrow: return "завтра"
        case .thisWeek: return "на этой неделе"
        case .lastWeek: return "на прошлой неделе"
        case .thisMonth: return "в этом месяце"
        case .lastMonth: return "в прошлом месяце"
        }
    }
}

/// A spending subject the person named: its label for the answer and the finance categories it covers.
public struct AskCategory: Equatable {
    public var label: String
    public var names: Set<String>
}

public enum AskQuery: Equatable {
    case spent(AskPeriod, AskCategory?)
    case trainings(AskPeriod)
    case agenda(AskPeriod)
    case canSpendToday
    /// «Сколько у меня свободных денег», «сколько отложено».
    case balance
}

public enum AskParser {
    /// Examples shown when a question is not understood.
    public static let examples = [
        "Сколько я потратил на еду в этом месяце?",
        "Сколько тренировок на этой неделе?",
        "Что у меня завтра?",
        "Сколько можно потратить сегодня?"
    ]

    static let categoryGroups: [(words: [String], category: AskCategory)] = [
        (["еду ", "еда ", "еды ", "питани", "продукт"], AskCategory(label: "еду", names: ["Продукты", "Кафе и рестораны", "Доставка еды", "Еда"])),
        (["кафе", "ресторан"], AskCategory(label: "кафе и рестораны", names: ["Кафе и рестораны"])),
        (["доставк"], AskCategory(label: "доставку еды", names: ["Доставка еды"])),
        (["транспорт", "такси", "проезд", "бензин"], AskCategory(label: "транспорт", names: ["Транспорт"])),
        (["связь ", "связи ", "интернет", "телефон"], AskCategory(label: "связь и интернет", names: ["Связь и интернет", "Связь"])),
        (["здоровь", "лекарств", "аптек"], AskCategory(label: "здоровье", names: ["Здоровье"])),
        (["покупк", "одежд"], AskCategory(label: "покупки", names: ["Покупки"]))
    ]

    public static func normalize(_ text: String) -> String {
        let lowered = text.lowercased().replacingOccurrences(of: "ё", with: "е")
        let cleaned = lowered.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(cleaned).split(separator: " ").joined(separator: " ")
    }

    /// The stem starts a word of the normalized text; a space after it asks for the whole word.
    /// A bare substring would read «еда» in «победа» and «дела» in «сделал».
    private static func has(_ words: String, _ stem: String) -> Bool { " \(words) ".contains(" \(stem)") }

    /// Cheap check used by «+» to decide whether to offer an answer at all.
    public static func looksLikeQuestion(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 140, !trimmed.contains("\n") else { return false }
        return parse(trimmed) != nil
    }

    public static func period(in words: String) -> AskPeriod? {
        // Longest, most specific phrases first.
        let table: [(String, AskPeriod)] = [
            ("прошлом месяце", .lastMonth), ("прошлый месяц", .lastMonth), ("за прошлый месяц", .lastMonth),
            ("прошлого месяца", .lastMonth),
            ("прошлой неделе", .lastWeek), ("прошлую неделю", .lastWeek), ("прошлой недели", .lastWeek),
            ("этом месяце", .thisMonth), ("этот месяц", .thisMonth), ("за месяц", .thisMonth), ("месяц", .thisMonth),
            ("этой неделе", .thisWeek), ("эту неделю", .thisWeek), ("за неделю", .thisWeek), ("неделе", .thisWeek), ("неделю", .thisWeek),
            ("завтра", .tomorrow),
            ("вчера", .yesterday), ("сегодня", .today)
        ]
        return table.first { has(words, $0.0) }?.1
    }

    public static func parse(_ text: String) -> AskQuery? {
        let words = normalize(text)
        guard !words.isEmpty else { return nil }
        // Not supported: say so rather than answer for another day.
        if has(words, "послезавтра") || has(words, "позавчера") { return nil }
        // «Как удалить трату», «что такое Сегодня» ask about the app, not about the person's data.
        if ["как ", "где ", "куда ", "почему ", "зачем ", "можно ли ", "что такое ", "что за ", "что значит ", "что показывает "].contains(where: { words.hasPrefix($0) }) { return nil }
        let asked = period(in: words)

        // «Сколько можно потратить сегодня», «сколько могу потратить».
        let howMuch = has(words, "сколько ")
        if howMuch, has(words, "можно ") || has(words, "могу "), has(words, "потрат") {
            return .canSpendToday
        }
        // «Сколько я потратил на еду в этом месяце». Before trainings: «потратил на тренировки» is money.
        let spending = has(words, "трат") || has(words, "затрат") || has(words, "расход")
        if has(words, "потратил") || has(words, "потрачено") || (spending && (asked != nil || howMuch)) {
            let subject = categoryGroups.first { group in group.words.contains { has(words, $0) } }?.category
            return .spent(asked ?? .thisMonth, subject)
        }
        // «Сколько тренировок на этой неделе».
        if howMuch, has(words, "трениров") || has(words, "занятий ") || has(words, "занимался ") {
            return .trainings(asked ?? .thisWeek)
        }
        // «Сколько у меня денег», «сколько свободно», «сколько отложено».
        if howMuch, ["денег ", "свободн", "отложен", "на счетах "].contains(where: { has(words, $0) }) { return .balance }
        // «Что у меня завтра», «планы на сегодня».
        if words.hasPrefix("что") || has(words, "планы ") || has(words, "план на ") || has(words, "дела ") {
            if let asked, asked == .today || asked == .tomorrow || asked == .yesterday { return .agenda(asked) }
        }
        return nil
    }
}

// MARK: - Answers

/// Plain values the answers are computed from. Stores fill it; tests build it directly.
public struct AskData {
    public var today: String
    public var plans: [PlanItem]
    public var finance: FinanceState
    public var workouts: [WorkoutRecord]
    public var canSpend: CanSpendToday?
    public var timeZone: String

    public init(today: String, plans: [PlanItem] = [], finance: FinanceState = FinanceState(), workouts: [WorkoutRecord] = [], canSpend: CanSpendToday? = nil, timeZone: String = PlanDomain.defaultTimeZone) {
        self.today = today; self.plans = plans; self.finance = finance; self.workouts = workouts; self.canSpend = canSpend; self.timeZone = timeZone
    }
}

public struct AskAnswer: Equatable {
    public var text: String
    public var lines: [String]
    public var isUnderstood: Bool
}

public enum AskEngine {
    public static func answer(_ text: String, data: AskData) -> AskAnswer {
        guard let query = AskParser.parse(text) else {
            return AskAnswer(text: "Такой вопрос пока не разобрать. Можно спросить так:", lines: AskParser.examples, isUnderstood: false)
        }
        return answer(query, data: data)
    }

    public static func answer(_ query: AskQuery, data: AskData) -> AskAnswer {
        switch query {
        case .spent(let period, let category):
            let range = period.range(today: data.today)
            let money = ReviewSummaries.financePeriod(data.finance, from: range.from, to: range.to, categories: category?.names)
            let subject = category.map { " на \($0.label)" } ?? ""
            guard money.count > 0 else {
                return AskAnswer(text: "Трат\(subject) \(period.phrase) нет.", lines: [], isUnderstood: true)
            }
            let lines = category == nil ? money.byCategory.prefix(3).map { "\($0.name): \(ReviewFormat.tenge($0.amountMinor))" } : []
            return AskAnswer(
                text: "Потрачено\(subject) \(period.phrase): \(ReviewFormat.tenge(money.spentMinor)) (\(ReviewFormat.plural(money.count, "трата", "траты", "трат"))).",
                lines: Array(lines), isUnderstood: true)
        case .trainings(let period):
            let range = period.range(today: data.today)
            let training = ReviewSummaries.trainingPeriod(data.workouts, from: range.from, to: range.to)
            guard training.completed > 0 else {
                return AskAnswer(text: "Тренировок \(period.phrase) нет.", lines: [], isUnderstood: true)
            }
            return AskAnswer(text: "Тренировок \(period.phrase): \(training.completed).", lines: training.titles, isUnderstood: true)
        case .agenda(let period):
            let day = period.range(today: data.today).from
            let items = PlanDomain.getAgendaItems(plans: data.plans.filter { !($0.date ?? "").isEmpty }, targetDate: day, targetTimeZone: data.timeZone)
            guard !items.isEmpty else {
                return AskAnswer(text: "На \(period == .tomorrow ? "завтра" : period == .yesterday ? "вчера" : "сегодня") планов нет.", lines: [], isUnderstood: true)
            }
            let lines = items.prefix(6).map { $0.displayTime.isEmpty ? $0.item.title : "\($0.displayTime) — \($0.item.title)" }
            let more = items.count > 6 ? ["…и ещё \(items.count - 6)"] : []
            return AskAnswer(text: "\(period == .tomorrow ? "Завтра" : period == .yesterday ? "Вчера" : "Сегодня"): \(ReviewFormat.plural(items.count, "дело", "дела", "дел")).", lines: Array(lines) + more, isUnderstood: true)
        case .canSpendToday:
            guard let spend = data.canSpend else {
                return AskAnswer(text: "Не хватает данных: в «Деньги» нужны остатки на счетах.", lines: [], isUnderstood: true)
            }
            return AskAnswer(text: "Сегодня можно потратить \(ReviewFormat.tenge(max(0, spend.amount) * 100)).", lines: [spend.basis], isUnderstood: true)
        case .balance:
            guard let snap = try? FinanceBudgeting.snapshot(data.finance, today: data.today), let free = snap.freeMinor, let perDay = snap.perDayMinor else {
                return AskAnswer(text: "Не хватает данных: в «Деньги» нужны остатки на счетах.", lines: [], isUnderstood: true)
            }
            return AskAnswer(text: "Свободно \(ReviewFormat.tenge(free)), это \(ReviewFormat.tenge(perDay)) в день до конца месяца.",
                             lines: ["Отложено: \(ReviewFormat.tenge(snap.setAside.totalMinor))"], isUnderstood: true)
        }
    }
}

extension AskData {
    @MainActor
    static func current(plans: PlanStore, finance: FinanceStore, workouts: WorkoutStore) -> AskData {
        AskData(
            today: PlanDomain.today(timeZone: plans.timeZone),
            plans: plans.plans + plans.upcomingEvents,
            finance: finance.state,
            workouts: workouts.history.records,
            canSpend: finance.canSpendToday(on: PlanDomain.today(timeZone: plans.timeZone)),
            timeZone: plans.timeZone
        )
    }
}
