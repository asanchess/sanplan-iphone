import Foundation

// Сводки раздела «Деньги» для остальных разделов (docs/contracts/DOMAINS.md §2).
// Чистые функции над FinanceState. Все суммы здесь — целые тенге (не minor-единицы записей),
// даты — «YYYY-MM-DD». Ничего не уходит с телефона.

public struct FinanceDaySummary: Equatable {
    public let spent: Int64
    public let byCategory: [String: Int64]
    public let currency: String
}

public struct FinancePeriodSummary: Equatable {
    public let spent: Int64
    public let count: Int
    public let byCategory: [String: Int64]
}

/// «Можно потратить сегодня»: сумма в тенге и одна строка «почему такая сумма».
public struct CanSpendToday: Equatable {
    public let amount: Int64
    public let basis: String
    /// Сколько на день выходило утром и сколько из этого уже потрачено (тенге); nil — без расчёта по дням.
    public var dayLimit: Int64? = nil
    public var spentToday: Int64 = 0
}

public struct SavingsGoalSummary: Equatable, Identifiable {
    public let id: String
    public let title: String
    public let saved: Int64
    public let target: Int64
}

public enum FinanceSummaries {
    static let currency = "KZT"

    /// Траты, которые считаются в сводках: расходы без исключённых и без переводов между своими счетами.
    static func spending(_ state: FinanceState) -> [FinanceRecord] {
        FinanceBudgeting.counted(state).filter { $0.kind == "expense" && !FinanceBudgeting.isOwnTransfer($0) }
    }

    static func name(_ r: FinanceRecord) -> String { r.category ?? "Без категории" }

    static func tenge(_ minor: Int64) -> Int64 { minor / FinanceBudgeting.oneTenge }

    static func totals(_ records: [FinanceRecord]) -> (spent: Int64, byCategory: [String: Int64]) {
        var by: [String: Int64] = [:]
        var sum: Int64 = 0
        for r in records {
            let amount = r.amountMinor ?? 0
            sum += amount
            by[name(r), default: 0] += amount
        }
        return (tenge(sum), by.filter { $0.value > 0 }.mapValues(tenge))
    }

    /// Tenge spent on every day that has spending: one pass over the ledger for a whole chart.
    static func spentByDay(_ state: FinanceState) -> [String: Int64] {
        Dictionary(grouping: spending(state), by: { $0.date ?? "" }).mapValues { totals($0).spent }
    }

    public static func day(_ state: FinanceState, _ day: String) -> FinanceDaySummary {
        let t = totals(spending(state).filter { $0.date == day })
        return FinanceDaySummary(spent: t.spent, byCategory: t.byCategory, currency: currency)
    }

    public static func period(_ state: FinanceState, from: String, to: String, category: String? = nil) -> FinancePeriodSummary {
        let picked = spending(state).filter { r in
            guard let d = r.date, d >= from, d <= to else { return false }
            if let category, name(r) != category { return false }
            return true
        }
        let t = totals(picked)
        return FinancePeriodSummary(spent: t.spent, count: picked.count, byCategory: t.byCategory)
    }

    /// Дни с реальными операциями (доход или расход) в [from, to], по возрастанию, без повторов.
    public static func activityDays(_ state: FinanceState, from: String, to: String) -> [String] {
        let days = FinanceBudgeting.counted(state).compactMap(\.date).filter { $0 >= from && $0 <= to }
        return Array(Set(days)).sorted()
    }

    public static func savingsGoals(_ state: FinanceState) -> [SavingsGoalSummary] {
        state.records.filter { $0.kind == "goal" }.map {
            SavingsGoalSummary(id: $0.id, title: $0.title, saved: tenge($0.savedMinor ?? 0), target: tenge($0.amountMinor ?? 0))
        }
    }

    /// «Можно потратить сегодня»: («Свободно» − неоплаченные платежи до конца месяца) ÷ дни до конца месяца с сегодняшним.
    /// `dayLimit` — то же деление для утра этого дня: потраченное сегодня ещё не ушло. Лимиты категорий не участвуют.
    /// Nil, пока остаток какого-то счёта неизвестен.
    public static func canSpendToday(_ state: FinanceState, on today: String) -> CanSpendToday? {
        guard isValidDateString(today), let snap = try? FinanceBudgeting.snapshot(state, today: today),
              let free = snap.freeMinor, let perDay = snap.perDayMinor else { return nil }
        // Paid from an «Откладываю» account: it took nothing from «Свободно».
        let savings = Set((state.ledger?.accounts ?? []).filter(\.isSavings).map(\.id))
        let spent = FinanceBudgeting.flexibleExpenses(state, month: String(today.prefix(7)), upTo: today)
            .filter { $0.date == today && !FinanceBudgeting.isOwnTransfer($0) && !savings.contains($0.accountId ?? "") }
            .reduce(Int64(0)) { $0 + ($1.amountMinor ?? 0) }
        let morning = max(0, free + spent - snap.unpaidPaymentsMinor) / Int64(snap.daysLeft)
        var basis = "Свободно \(FinanceBudgeting.money(free))"
        if snap.missingMinor > 0 {
            basis += ", на платежи до конца месяца не хватает \(FinanceBudgeting.money(snap.missingMinor))"
        } else {
            if snap.unpaidPaymentsMinor > 0 { basis += " минус платежи \(FinanceBudgeting.money(snap.unpaidPaymentsMinor))" }
            basis += " на \(snap.daysLeft) \(dayWord(snap.daysLeft)) до конца месяца"
        }
        return CanSpendToday(amount: tenge(perDay), basis: basis, dayLimit: tenge(morning), spentToday: tenge(max(0, spent)))
    }

    static func dayWord(_ n: Int) -> String {
        if n % 10 == 1 && n % 100 != 11 { return "день" }
        if (2...4).contains(n % 10) && !(12...14).contains(n % 100) { return "дня" }
        return "дней"
    }
}

extension FinanceSummaries {
    /// Одна строка, чего не хватает для «Можно потратить сегодня»; nil, если сумма считается.
    /// Раздел «Сегодня» показывает её с кнопкой «Открыть деньги».
    public static func canSpendGap(_ state: FinanceState, on today: String) -> String? {
        canSpendToday(state, on: today) == nil ? "Чтобы считать сумму на день, укажите остатки на счетах" : nil
    }
}

extension FinanceStore {
    public func canSpendGap(on today: String) -> String? { FinanceSummaries.canSpendGap(state, on: today) }

    public func daySummary(for day: String) -> FinanceDaySummary { FinanceSummaries.day(state, day) }

    public func periodSummary(from: String, to: String, category: String? = nil) -> FinancePeriodSummary {
        FinanceSummaries.period(state, from: from, to: to, category: category)
    }

    public func canSpendToday(on day: String) -> CanSpendToday? { FinanceSummaries.canSpendToday(state, on: day) }

    public var savingsGoals: [SavingsGoalSummary] { FinanceSummaries.savingsGoals(state) }

    public func activityDays(from: String, to: String) -> [String] {
        FinanceSummaries.activityDays(state, from: from, to: to)
    }
}
