#if DEBUG
import Foundation

/// Made-up money for the cloud screenshots (`--screenshot-demo-data`), with the numbers of the approved sketches
/// (docs/design/ui-2026-12), so the real screens can be laid next to them. Nothing here is a real person's data and
/// nothing is ever saved: `FinanceStore.showScreenshotDemo` keeps it in memory with no owner.
enum MoneyDemo {
    static let importId = "demo-kaspi"
    private static let main = "demo-main", salary = "demo-salary", cash = "acc-cash", deposit = "demo-deposit"

    static func state(today: String) -> FinanceState {
        let monthStart = String(today.prefix(7)) + "-01"
        /// Days back; this month's operations never slip into the last one.
        let day = { (offset: Int) in max(MoneyDays.shift(today, by: -offset), monthStart) }
        let long = { (offset: Int) in MoneyDays.shift(today, by: -offset) }
        let tenge = { (value: Int64) in value * 100 }
        var records: [FinanceRecord] = []

        func operation(_ id: String, _ kind: String, _ title: String, _ amount: Int64, _ date: String, _ category: String, account: String = main) {
            var r = FinanceRecord(id: "demo-" + id, kind: kind, title: title, amountMinor: tenge(amount), date: date, category: category)
            r.accountId = account
            r.importId = date < day(3) ? importId : nil
            records.append(r)
        }

        operation("shop-1", "expense", "Магазин", 2_300, today, "Продукты")
        operation("coffee", "expense", "Кофе", 1_200, today, "Кафе и рестораны")
        operation("grant", "income", "Стипендия", 60_000, day(1), "Пополнения", account: salary)
        operation("taxi", "expense", "Такси", 1_170, day(2), "Транспорт")
        operation("lunch-1", "expense", "Обед", 3_800, day(3), "Кафе и рестораны")
        operation("shop-2", "expense", "Магнум", 8_400, day(4), "Продукты")
        operation("tech", "expense", "Технодом", 14_500, day(5), "Покупки")
        operation("lunch-2", "expense", "Пицца", 2_600, day(6), "Кафе и рестораны")
        operation("work", "income", "Подработка", 30_850, day(7), "Пополнения")
        operation("shop-3", "expense", "Small", 5_900, day(8), "Продукты")
        operation("net", "expense", "Интернет", 6_500, day(9), "Связь и интернет")
        operation("lunch-3", "expense", "Кофейня", 2_400, day(10), "Кафе и рестораны")
        operation("market", "expense", "Маркетплейс", 6_500, day(11), "Покупки")
        operation("shop-4", "expense", "Магнум", 7_400, day(13), "Продукты")
        if let i = records.firstIndex(where: { $0.id == "demo-net" }) { records[i].obligationId = "demo-ob-net" }

        // Charged every month and not in the plan: offered in «Подписки и долги». Past months only, the sketch's sums stay.
        let monthsBack = { (count: Int) in (0..<count).reduce(String(today.prefix(7))) { month, _ in FinanceInsights.previousMonth(month) } }
        for count in 1...2 { operation("cloud-\(count)", "expense", "Облако", 990, monthsBack(count) + "-14", "Подписки") }

        // Cash taken from the main card: two sides of one move, neither is spending.
        for (id, kind, account) in [("demo-out", "expense", main), ("demo-in", "income", cash)] {
            var r = FinanceRecord(id: id, kind: kind, title: "Снятие наличных", amountMinor: tenge(10_000), date: day(1), category: "Переводы")
            r.accountId = account
            r.excluded = true
            r.pairedWith = id == "demo-out" ? "demo-in" : "demo-out"
            r.transfer = FinanceTransfer(from: main, to: cash)
            records.append(r)
        }

        let payments: [(String, String, Int64)] = [("demo-ob-phone", "Связь", 3_500), ("demo-ob-sub", "Подписка", 2_490), ("demo-ob-net", "Интернет", 6_500)]
        for (id, title, amount) in payments {
            records.append(FinanceRecord(id: id, kind: "obligation", title: title, amountMinor: tenge(amount), date: long(60), frequency: "monthly"))
        }

        records.append(FinanceRecord(id: "demo-goal-trip", kind: "goal", title: "Отпуск", amountMinor: tenge(300_000), date: long(60),
                                     savedMinor: tenge(182_000), dueDate: long(-180)))
        records.append(FinanceRecord(id: "demo-goal-cushion", kind: "goal", title: "Подушка", amountMinor: tenge(500_000), savedMinor: tenge(118_000)))

        var budget = FinanceBudget(
            limits: ["Продукты": tenge(40_000), "Кафе и рестораны": tenge(12_000), "Покупки": tenge(20_000)],
            savingsGoalId: "demo-goal-cushion",
            handledIncomes: ["demo-grant", "demo-work"],
            reviewedMonths: [FinanceInsights.previousMonth(String(today.prefix(7)))],
            freeOfferMonths: [String(today.prefix(7))],
            envelopeLog: [
                EnvelopeLogEntry(id: "demo-log-1", goalId: "demo-goal-trip", amountMinor: tenge(150_000), date: long(45), account: deposit),
                EnvelopeLogEntry(id: "demo-log-2", goalId: "demo-goal-cushion", amountMinor: tenge(80_000), date: long(40), account: deposit),
                EnvelopeLogEntry(id: "demo-log-3", goalId: "demo-goal-trip", amountMinor: tenge(15_000), date: day(1), account: cash),
            ]
        )
        budget.envelopeParts = [
            "demo-goal-trip": [deposit: tenge(150_000), cash: tenge(32_000)],
            "demo-goal-cushion": [deposit: tenge(80_000), cash: tenge(38_000)],
        ]
        budget.paymentDays = ["demo-ob-phone": 22, "demo-ob-sub": 27]
        budget.debts = [
            FinanceDebt(id: "demo-debt-1", person: "Коллега", amountMinor: tenge(15_000), owedToMe: true, date: long(12), dueDate: long(-9)),
            FinanceDebt(id: "demo-debt-2", person: "Сосед", amountMinor: tenge(5_000), owedToMe: false, date: long(5)),
        ]

        func account(_ id: String, _ bank: String, _ kind: String, _ name: String, _ tag: String, _ masks: [String], _ minor: Int64) -> FinanceAccount {
            FinanceAccount(id: id, bank: bank, kind: kind, name: name, identifiers: masks, anchorMinor: tenge(minor), anchorDate: today, tag: tag)
        }
        var ledger = FinanceLedgerState()
        ledger.accounts = [
            account(main, "Kaspi", "card", "Основная", "Основной", ["card:4821"], 94_200),
            account(salary, "Halyk", "card", "Зарплатная", "Зарплата", ["card:0937"], 71_700),
            account(cash, "Cash", "cash", "Наличка", "Запасной", [], 90_500),
            account(deposit, "Kaspi", "deposit", "Депозит", FinanceAccount.savingsTag, [], 250_000),
        ]

        let statement = FinanceImport(
            id: importId, bank: "Kaspi Gold", fileName: "kaspi-gold-demo.pdf", periodStart: monthStart, periodEnd: day(4), importedAt: day(3),
            count: records.filter { $0.importId == importId }.count
        )
        var state = FinanceState(records: records, imports: [statement], budget: budget)
        state.ledger = ledger
        return (try? validateFinance(state)) ?? state
    }
}
#endif
