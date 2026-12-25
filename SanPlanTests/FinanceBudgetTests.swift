import XCTest
@testable import SanPlan

final class FinanceBudgetTests: XCTestCase {

    // MARK: Fixtures (synthetic, amounts in tenge)

    private func op(_ id: String, _ kind: String, _ tenge: Int64, _ date: String, category: String? = nil,
                    merchant: String? = nil, importId: String? = nil) -> FinanceRecord {
        var r = FinanceRecord(id: id, kind: kind, title: merchant ?? id, amountMinor: tenge * 100, date: date, category: category)
        r.merchant = merchant
        r.importId = importId
        return r
    }

    private var rent: FinanceRecord {
        FinanceRecord(id: "rent", kind: "obligation", title: "Аренда", amountMinor: 120_000_00, date: "2026-09-01", frequency: "monthly")
    }

    private var cushion: FinanceRecord {
        FinanceRecord(id: "cushion", kind: "goal", title: "Подушка", amountMinor: 500_000_00, savedMinor: 50_000_00)
    }

    /// 320 000 on the accounts on 1 Nov, 20 000 spent in a cafe, 50 000 set aside, rent 120 000 unpaid,
    /// a cafe limit of 80 000.
    private func november() -> FinanceState {
        FinanceState(
            records: [
                FinanceRecord(id: "b1", kind: "balance", title: "Остаток", amountMinor: 320_000_00, date: "2026-11-01"),
                op("cafe1", "expense", 20_000, "2026-11-05", category: "Кафе и рестораны", merchant: "Coffee Point"),
                cushion,
                rent,
            ],
            budget: FinanceBudget(limits: ["Кафе и рестораны": 80_000_00])
        )
    }

    // MARK: «Свободно» and «в день»

    /// Less than half a tenge below zero rounds to 0 and must not show «−0 ₸».
    func testMoneyNeverShowsMinusZero() {
        XCTAssertEqual(FinanceBudgeting.money(-30), "0 ₸")
        XCTAssertEqual(FinanceBudgeting.money(-150_000), "-1 500 ₸")
        XCTAssertEqual(FinanceBudgeting.money(1_234_567_00), "1 234 567 ₸")
    }

    func testFreeTakesOutEnvelopesAndPerDayTakesOutUnpaidPayments() throws {
        let snap = try FinanceBudgeting.snapshot(november(), today: "2026-11-10")
        XCTAssertEqual(snap.onAccountsMinor, 300_000_00)
        XCTAssertEqual(snap.setAside.totalMinor, 50_000_00)
        XCTAssertEqual(snap.unpaidPaymentsMinor, 120_000_00)
        XCTAssertEqual(snap.freeMinor, 250_000_00)
        XCTAssertEqual(snap.daysLeft, 21)
        XCTAssertEqual(snap.perDayMinor, (250_000_00 - 120_000_00) / 21)
        XCTAssertEqual(snap.missingMinor, 0)
        XCTAssertEqual(snap.asOf, "2026-11-01")
        XCTAssertTrue(snap.isStale, "a balance nine days old asks for a fresh statement")
    }

    /// The day shown on a payment: the owner's, else the day it was paid last time, never past the month's end.
    func testPaymentDay() throws {
        let today = "2027-02-10"
        var state = november()
        let ob = try XCTUnwrap(state.records.first { $0.id == "rent" })
        XCTAssertNil(FinanceBudgeting.paymentDate(state, obligation: ob, today: today), "nobody said when")
        var paid = op("paid", "expense", 120_000, "2027-01-28")
        paid.obligationId = "rent"
        state.records.append(paid)
        XCTAssertEqual(FinanceBudgeting.paymentDate(state, obligation: ob, today: today), "2027-02-28")
        state = try FinanceBudgeting.updateBudget(state) { $0.paymentDays = ["rent": 31, "gone": 5, "cafe1": 0] }
        XCTAssertEqual(state.budget?.paymentDays, ["rent": 31], "only payments of the plan keep a day")
        XCTAssertEqual(FinanceBudgeting.paymentDate(state, obligation: ob, today: today), "2027-02-28")
        XCTAssertEqual(FinanceBudgeting.paymentDate(state, obligation: ob, today: "2027-03-01"), "2027-03-31")
        let weekly = FinanceRecord(id: "w", kind: "obligation", title: "Зал", amountMinor: 1_000_00, date: "2027-02-01", frequency: "weekly")
        XCTAssertEqual(FinanceBudgeting.paymentDate(state, obligation: weekly, today: today), "2027-02-15")
    }

    func testPaymentsThatDoNotFitLeaveNothingPerDay() throws {
        var state = november()
        state.records[0].amountMinor = 100_000_00
        let snap = try FinanceBudgeting.snapshot(state, today: "2026-11-10")
        XCTAssertEqual(snap.freeMinor, 30_000_00)
        XCTAssertEqual(snap.perDayMinor, 0)
        XCTAssertEqual(snap.missingMinor, 90_000_00)
    }

    // MARK: Accounts and the parts of envelopes

    /// The owner's own example: 90 500 in cash with 70 000 of it in envelopes, a deposit, two cards.
    private func wallet() throws -> FinanceState {
        var state = november()
        state.records.removeAll { $0.kind == "balance" || $0.kind == "expense" }
        state.records[0].savedMinor = 0
        let accounts: [(String, String, String, String?, Int64)] = [
            ("Kaspi", "card", "Основная", "Основной", 94_200), ("Halyk", "card", "Зарплатная", "Зарплата", 71_700),
            ("Cash", "cash", "Наличка", "Запасной", 90_500), ("Kaspi", "deposit", "Депозит", nil, 250_000),
        ]
        for (bank, kind, name, tag, tenge) in accounts {
            state = try FinanceLedger.addAccount(bank: bank, kind: kind, name: name, tag: tag, minor: tenge * 100, today: "2026-11-10", in: state)
        }
        return state
    }

    private func id(_ name: String, _ state: FinanceState) throws -> String {
        try XCTUnwrap(state.ledger?.accounts.first { $0.name == name }?.id)
    }

    func testFreeLeavesOutSavingsAccountsAndEnvelopesInCash() throws {
        var state = try wallet()
        let cash = try id("Наличка", state), deposit = try id("Депозит", state)
        state = try FinanceBudgeting.setAside(state, amountMinor: 70_000_00, goalId: "cushion", place: .account(cash))
        state = try FinanceBudgeting.setAside(state, amountMinor: 230_000_00, goalId: "cushion", place: .account(deposit))
        let snap = try FinanceBudgeting.snapshot(state, today: "2026-11-10")
        XCTAssertEqual(snap.freeMinor, (94_200 + 71_700 + 20_500) * 100)
        XCTAssertEqual(snap.setAside.totalMinor, 320_000_00)
        XCTAssertEqual(snap.setAside.held[cash], 70_000_00)
        XCTAssertEqual(snap.setAside.waiting, [.init(accountId: deposit, minor: 20_000_00)], "the deposit holds 20 000 no envelope claims")
        XCTAssertEqual((snap.freeMinor ?? 0) + snap.setAside.totalMinor, snap.onAccountsMinor, "no tenge is counted twice or lost")
    }

    /// Until the owner says where the old envelopes lie, they are taken to be on the savings account first.
    func testEnvelopesWithoutAPlaceFillTheSavingsAccountFirstAndCanBePlaced() throws {
        var state = try wallet()
        state = try FinanceBudgeting.setAside(state, amountMinor: 300_000_00, goalId: "cushion")
        var snap = try FinanceBudgeting.snapshot(state, today: "2026-11-10")
        XCTAssertEqual(snap.setAside.unplacedMinor, 300_000_00)
        XCTAssertEqual(snap.setAside.reservedMinor, 50_000_00, "the deposit has room for 250 000 of them")
        XCTAssertTrue(snap.setAside.waiting.isEmpty)
        XCTAssertEqual((snap.freeMinor ?? 0) + snap.setAside.totalMinor, snap.onAccountsMinor)

        state = try FinanceBudgeting.relocate(state, goalId: "cushion", from: .unplaced, to: .outside)
        snap = try FinanceBudgeting.snapshot(state, today: "2026-11-10")
        XCTAssertEqual(snap.setAside.unplacedMinor, 0)
        XCTAssertEqual(snap.freeMinor, 256_400_00)
        XCTAssertEqual(snap.setAside.totalMinor, 550_000_00)
        XCTAssertEqual(state.records.first { $0.id == "cushion" }?.savedMinor, 300_000_00, "placing money changes no total")
        XCTAssertEqual(FinanceBudgeting.envelopeHistory(state, goalId: "cushion").count, 1, "and writes no history")
    }

    func testPartsFollowUndoPurchasesAndAWebEditThatLoweredTheEnvelope() throws {
        var state = try wallet()
        let cash = try id("Наличка", state), deposit = try id("Депозит", state)
        state = try FinanceBudgeting.setAside(state, amountMinor: 30_000_00, goalId: "cushion", place: .account(cash))
        let line = try XCTUnwrap(FinanceBudgeting.envelopeHistory(state, goalId: "cushion").first)
        XCTAssertEqual(line.account, cash)
        XCTAssertThrowsError(try FinanceBudgeting.withdraw(state, amountMinor: 1_00, goalId: "cushion", place: .account(deposit)))
        let undone = try FinanceBudgeting.undoEnvelopeLine(state, lineId: line.id)
        XCTAssertNil(undone.budget?.envelopeParts)
        XCTAssertEqual(undone.records.first { $0.id == "cushion" }?.savedMinor, 0)

        state = try FinanceBudgeting.setAside(state, amountMinor: 50_000_00, goalId: "cushion", place: .account(deposit))
        let i = try XCTUnwrap(state.records.firstIndex { $0.id == "cushion" })
        state.records[i].savedMinor = 40_000_00
        let parts = try XCTUnwrap(validateFinance(state).budget?.envelopeParts?["cushion"])
        XCTAssertEqual(parts.values.reduce(0, +), 40_000_00, "the parts never hold more than the envelope")
    }

    func testMovedEnvelopeMoneyCanBeUndoneAndADeletedAccountLetsItsPartGo() throws {
        var state = try wallet()
        let cash = try id("Наличка", state), deposit = try id("Депозит", state)
        state = try FinanceBudgeting.setAside(state, amountMinor: 30_000_00, goalId: "cushion", place: .account(cash))
        state = try FinanceBudgeting.relocate(state, goalId: "cushion", from: .account(cash), to: .account(deposit))
        let line = try XCTUnwrap(FinanceBudgeting.envelopeHistory(state, goalId: "cushion").first)
        XCTAssertEqual(line.account, deposit, "the history line follows its money")
        let undone = try FinanceBudgeting.undoEnvelopeLine(state, lineId: line.id)
        XCTAssertEqual(undone.records.first { $0.id == "cushion" }?.savedMinor, 0)
        XCTAssertNil(undone.budget?.envelopeParts)

        var budget = try XCTUnwrap(state.budget)
        budget.dropEnvelopeParts(on: deposit)
        state.budget = budget
        state = try validateFinance(state)
        XCTAssertNil(state.budget?.envelopeParts)
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").setAside.unplacedMinor, 30_000_00, "no money is lost, it waits for a place")
    }

    func testPlacesOfEnvelopesSurviveTheCloud() throws {
        var state = try wallet()
        state = try FinanceBudgeting.setAside(state, amountMinor: 30_000_00, goalId: "cushion", place: .account(id("Наличка", state)))
        let entries = FinanceCloud.plan(existing: [:], state: state).puts
        let back = FinanceCloud.state(from: entries.map { VaultItem(id: $0.id, updatedAt: 1, data: $0.data) })
        XCTAssertEqual(back.budget?.envelopeParts, state.budget?.envelopeParts)
        XCTAssertEqual(back.ledger?.accounts.map(\.shownTag), ["Основной", "Зарплата", "Запасной", "Откладываю"])
    }

    func testNewEnvelopeMoneyGoesWhereTheIncomeCameOrToTheMainAccount() throws {
        var state = try wallet()
        let halyk = try id("Зарплатная", state), main = try id("Основная", state)
        XCTAssertEqual(FinanceBudgeting.defaultPlace(state, today: "2026-11-10"), .account(main))
        var salary = op("pay", "income", 100_000, "2026-11-10")
        salary.accountId = halyk
        state.records.append(salary)
        XCTAssertEqual(FinanceBudgeting.defaultPlace(state, incomeId: "pay", today: "2026-11-10"), .account(halyk))
        XCTAssertEqual(FinanceBudgeting.defaultPlace(november(), today: "2026-11-10"), .unplaced)
    }

    func testFeedShowsAnOwnTransferOnceAndEnvelopeMovesOfTheDay() throws {
        var out = op("out", "expense", 10_000, "2026-11-09"), back = op("in", "income", 10_000, "2026-11-09")
        out.pairedWith = "in"; out.excluded = true; out.transfer = .init(from: "a", to: "b")
        back.pairedWith = "out"; back.excluded = true; back.transfer = .init(from: "a", to: "b")
        var state = november()
        state.records += [out, back]
        state = try FinanceBudgeting.setAside(state, amountMinor: 5_000_00, goalId: "cushion", date: "2026-11-08")
        let days = FinanceBudgeting.ledger(state, filter: LedgerFilter(month: "2026-11"))
        XCTAssertEqual(days.map(\.date), ["2026-11-09", "2026-11-08", "2026-11-05"])
        XCTAssertEqual(days[0].entries.map(\.id), ["out"])
        XCTAssertEqual(days[1].moves.map(\.amountMinor), [5_000_00])
        XCTAssertTrue(FinanceBudgeting.ledger(state, filter: LedgerFilter(kind: .expense)).allSatisfy { $0.moves.isEmpty })
    }

    func testReconcileReplacesTheSameDayAndBecomesTheBalance() throws {
        var state = try FinanceBudgeting.reconcile(november(), totalMinor: 290_000_00, today: "2026-11-10", id: "r1")
        state = try FinanceBudgeting.reconcile(state, totalMinor: 295_000_00, today: "2026-11-10", id: "r2")
        XCTAssertEqual(state.records.filter { $0.title == FinanceBudgeting.reconcileTitle }.count, 1)
        let snap = try FinanceBudgeting.snapshot(state, today: "2026-11-10")
        XCTAssertEqual(snap.onAccountsMinor, 295_000_00)
        XCTAssertEqual(snap.asOf, "2026-11-10")
        XCTAssertFalse(snap.isStale)
    }

    // MARK: Payments of the plan

    func testPaidRentLeavesPerDayUnchangedAndTheMerchantIsLearned() throws {
        var state = november()
        state.records.append(op("pay1", "expense", 120_000, "2026-11-06", category: "Переводы", merchant: "Иванов А."))
        // A transfer to a person shares no word with «Аренда»: nothing is guessed the first time.
        XCTAssertTrue(FinanceBudgeting.paymentMatches(state, today: "2026-11-10").isEmpty)

        state = try FinanceBudgeting.linkPayment(state, recordId: "pay1", obligationId: "rent")
        let snap = try FinanceBudgeting.snapshot(state, today: "2026-11-10")
        XCTAssertEqual(snap.unpaidPaymentsMinor, 0)
        XCTAssertEqual(snap.freeMinor, 130_000_00)
        XCTAssertEqual(snap.perDayMinor, 130_000_00 / 21, "paying a planned payment does not change «в день»")
        let cafe = FinanceBudgeting.limitStatuses(state, month: "2026-11", today: "2026-11-10").first { $0.category == "Кафе и рестораны" }
        XCTAssertEqual(cafe?.remainingMinor, 60_000_00, "a payment of the plan never eats a limit")

        // Next month the same person within 10 % is offered as the rent; a far amount is not.
        state.records.append(op("pay2", "expense", 125_000, "2026-12-02", category: "Переводы", merchant: "Иванов  А."))
        state.records.append(op("big", "expense", 200_000, "2026-12-02", category: "Покупки", merchant: "Аренда склада"))
        let matches = FinanceBudgeting.paymentMatches(state, today: "2026-12-03")
        XCTAssertEqual(matches.map(\.recordId), ["pay2"])
        XCTAssertEqual(matches.first?.obligationTitle, "Аренда")
    }

    func testMatchByTitleWordAndDismissal() throws {
        var state = FinanceState(records: [
            FinanceRecord(id: "phone", kind: "obligation", title: "Связь", amountMinor: 5_000_00, date: "2026-09-01", frequency: "monthly"),
            op("beeline", "expense", 5_200, "2026-11-04", category: "Связь и интернет", merchant: "Beeline"),
        ])
        let matches = FinanceBudgeting.paymentMatches(state, today: "2026-11-10")
        XCTAssertEqual(matches.map(\.id), ["phone|beeline"])
        state = try FinanceBudgeting.dismissMatch(state, matches[0])
        XCTAssertTrue(FinanceBudgeting.paymentMatches(state, today: "2026-11-10").isEmpty)
    }

    // MARK: Limits

    func testAutoLimitsGiveWayToManualOnes() throws {
        var state = FinanceState(records: [
            op("s1", "income", 300_000, "2026-09-10", category: "Зарплата"),
            op("s2", "income", 300_000, "2026-10-10", category: "Зарплата"),
            op("c1", "expense", 30_000, "2026-10-05", category: "Кафе и рестораны"),
        ])
        let auto = try XCTUnwrap(FinanceBudgeting.limitStatuses(state, month: "2026-11", today: "2026-11-03").first { $0.category == "Кафе и рестораны" })
        XCTAssertTrue(auto.isAuto)
        XCTAssertEqual(auto.limitMinor, 15_000_00)
        state = try FinanceBudgeting.setLimits(state, ["Кафе и рестораны": 50_000_00])
        let manual = try XCTUnwrap(FinanceBudgeting.limitStatuses(state, month: "2026-11", today: "2026-11-03").first { $0.category == "Кафе и рестораны" })
        XCTAssertFalse(manual.isAuto)
        XCTAssertEqual(manual.limitMinor, 50_000_00)
    }

    func testSuggestedLimitsAverageWholeMonthsAndRoundUp() {
        var state = FinanceState(records: [
            op("s1", "expense", 30_500, "2026-09-10", category: "Кафе и рестораны"),
            op("o1", "expense", 41_000, "2026-10-10", category: "Кафе и рестораны"),
            op("aug", "expense", 900_000, "2026-08-10", category: "Кафе и рестораны"),
            op("now", "expense", 99_000, "2026-11-02", category: "Кафе и рестораны"),
            op("pay", "expense", 1_000, "2026-10-02", category: "Транспорт"),
            op("sal", "income", 300_000, "2026-10-01", category: "Зарплата"),
            rent,
        ])
        var paid = op("rentpay", "expense", 120_000, "2026-10-01", category: "Переводы")
        paid.obligationId = "rent"
        state.records.append(paid)
        let limits = FinanceBudgeting.suggestedLimits(state, today: "2026-11-10")
        // (30 500 + 41 000) / 2 = 35 750 → 36 000; August is before the start, November is not whole yet.
        XCTAssertEqual(limits, ["Кафе и рестораны": 36_000_00, "Транспорт": 1_000_00])
    }

    func testPaceRunsOutDayAndOverLimitHintsComeFirst() throws {
        var state = FinanceState(records: [
            op("t1", "expense", 15_000, "2026-11-04", category: "Транспорт"),
            op("c1", "expense", 45_000, "2026-11-05", category: "Кафе и рестораны"),
        ])
        state = try FinanceBudgeting.setLimits(state, ["Транспорт": 30_000_00, "Кафе и рестораны": 40_000_00])
        let statuses = FinanceBudgeting.limitStatuses(state, month: "2026-11", today: "2026-11-10")
        let transport = try XCTUnwrap(statuses.first { $0.category == "Транспорт" })
        XCTAssertEqual(transport.projectedMinor, 45_000_00)
        XCTAssertEqual(transport.runsOutDay, 20)

        let hints = FinanceBudgeting.hints(state, today: "2026-11-10")
        XCTAssertEqual(hints.first?.kind, .overLimit)
        XCTAssertTrue(hints[0].text.contains("5 000 ₸"))
        XCTAssertTrue(hints.contains { $0.kind == .pace && $0.text.contains("20-го") })
    }

    func testEarlyRunOutsAreOneHintAndLateOnesAreQuiet() throws {
        var state = FinanceState(records: [
            op("t1", "expense", 15_000, "2026-11-04", category: "Транспорт"),   // runs out on the 20th
            op("p1", "expense", 8_000, "2026-11-05", category: "Продукты"),     // on the 25th: five days early
            op("f1", "expense", 7_500, "2026-11-05", category: "Развлечения"),  // on the 27th: close enough
        ])
        state = try FinanceBudgeting.setLimits(state, ["Транспорт": 30_000_00, "Продукты": 20_000_00, "Развлечения": 20_000_00])
        let pace = FinanceBudgeting.hints(state, today: "2026-11-10").filter { $0.kind == .pace }
        XCTAssertEqual(pace.count, 1)
        XCTAssertEqual(pace.first?.text, "При таком темпе раньше срока закончатся: «Транспорт» 20-го, «Продукты» 25-го")
    }

    func testGrowthAgainstTheUsualMonth() {
        let state = FinanceState(records: [
            op("s", "expense", 30_000, "2026-09-10", category: "Доставка еды"),
            op("o", "expense", 30_000, "2026-10-10", category: "Доставка еды"),
            op("n", "expense", 30_000, "2026-11-12", category: "Доставка еды"),
        ])
        let growth = FinanceBudgeting.hints(state, today: "2026-11-15").filter { $0.kind == .growth }
        XCTAssertEqual(growth.map(\.subject), ["Доставка еды"])
        XCTAssertTrue(growth[0].text.contains("+100%"))
        XCTAssertTrue(FinanceBudgeting.hints(state, today: "2026-11-05").filter { $0.kind == .growth }.isEmpty, "too early in the month")
    }

    // MARK: Hints about merchants and the cushion

    func testRecurringSmallFrequentAndRunway() {
        var records = [
            op("n1", "expense", 4_990, "2026-10-07", category: "Подписки", merchant: "Netflix"),
            op("n2", "expense", 4_990, "2026-11-07", category: "Подписки", merchant: "NETFLIX"),
            op("p1", "expense", 10_000, "2026-10-02", category: "Покупки", merchant: "Иван И."),
            op("p2", "expense", 10_000, "2026-11-02", category: "Покупки", merchant: "Иван И."),
            op("m1", "expense", 8_000, "2026-11-03", category: "Продукты", merchant: "Magnum"),
            op("m2", "expense", 9_000, "2026-11-06", category: "Продукты", merchant: "Magnum"),
            cushion,
            rent,
        ]
        for i in 1...9 { records.append(op("cof\(i)", "expense", 2_000, "2026-11-0\(i)", category: "Кафе и рестораны", merchant: "Coffee Point")) }
        let hints = FinanceBudgeting.hints(FinanceState(records: records), today: "2026-11-10")

        XCTAssertEqual(hints.filter { $0.kind == .recurring }.map(\.subject), ["Netflix"], "a person and a twice-a-month shop are not subscriptions")
        XCTAssertEqual(hints.filter { $0.kind == .smallFrequent }.map(\.subject), ["Coffee Point"])
        let runway = hints.first { $0.kind == .runway }
        XCTAssertEqual(runway?.text, "Отложенного хватит на 0,4 мес. обязательных трат")
        XCTAssertEqual(runway?.priority, 75)
    }

    // MARK: «Подписки и долги»

    /// Unpaid: this month's day, even one already past. Paid: the next one, never past the month's end.
    func testNextCharge() throws {
        var state = november()
        let next = { (state: FinanceState, ob: FinanceRecord, today: String) in FinanceBudgeting.nextCharge(state, obligation: ob, today: today) }
        XCTAssertNil(next(state, rent, "2026-11-10"), "nobody said when")
        state = try FinanceBudgeting.updateBudget(state) { $0.paymentDays = ["rent": 31] }
        XCTAssertEqual(next(state, rent, "2026-11-10"), "2026-11-30")
        XCTAssertEqual(next(state, rent, "2027-02-10"), "2027-02-28")
        state = try FinanceBudgeting.updateBudget(state) { $0.paymentDays = ["rent": 5] }
        XCTAssertEqual(next(state, rent, "2026-11-10"), "2026-11-05", "missed, not moved to December")
        state = try FinanceBudgeting.togglePaidByHand(state, obligationId: "rent", today: "2026-11-10")
        XCTAssertEqual(next(state, rent, "2026-11-10"), "2026-12-05")

        let later = FinanceRecord(id: "rent", kind: "obligation", title: "Аренда", amountMinor: 120_000_00, date: "2027-01-01", frequency: "monthly")
        XCTAssertEqual(next(state, later, "2026-11-10"), "2027-01-05", "it has not started yet")

        let gym = FinanceRecord(id: "gym", kind: "obligation", title: "Зал", amountMinor: 10_000_00, date: "2026-11-02", frequency: "weekly")
        state.records.append(gym)
        XCTAssertEqual(next(state, gym, "2026-11-10"), "2026-11-16")
        XCTAssertEqual(next(state, gym, "2026-11-16"), "2026-11-16")
        state = try FinanceBudgeting.togglePaidByHand(state, obligationId: "gym", today: "2026-11-16")
        XCTAssertEqual(next(state, gym, "2026-11-16"), "2026-11-23")
        XCTAssertEqual(FinanceBudgeting.monthlyPayments(state), 120_000_00 + 10_000_00 * 52 / 12)
    }

    /// One tap puts a found subscription into the plan with its sum and day; «нет» is remembered.
    func testAFoundSubscriptionGoesIntoThePlanOrIsNotOfferedAgain() throws {
        let today = "2026-11-10"
        let state = FinanceState(records: [
            op("n1", "expense", 4_990, "2026-10-07", category: "Подписки", merchant: "Netflix"),
            op("n2", "expense", 4_990, "2026-11-07", category: "Подписки", merchant: "NETFLIX"),
            op("c1", "expense", 990, "2026-09-14", category: "Подписки", merchant: "Cloud"),
            op("c2", "expense", 990, "2026-10-14", category: "Подписки", merchant: "Cloud"),
        ])
        let found = FinanceBudgeting.recurringCharges(state, today: today)
        XCTAssertEqual(found.map(\.id), ["netflix", "cloud"], "the dearest first")
        XCTAssertEqual(found.map(\.lastRecordId), ["n2", "c2"])

        var planned = try FinanceBudgeting.planRecurring(state, found[0], today: today)
        let netflix = try XCTUnwrap(planned.records.first { $0.kind == "obligation" })
        XCTAssertEqual(netflix.amountMinor, 4_990_00)
        XCTAssertEqual(netflix.frequency, "monthly")
        XCTAssertEqual(planned.records.first { $0.id == "n2" }?.obligationId, netflix.id, "November is already paid by it")
        XCTAssertEqual(FinanceBudgeting.nextCharge(planned, obligation: netflix, today: today), "2026-12-07")
        XCTAssertEqual(FinanceBudgeting.recurringCharges(planned, today: today).map(\.id), ["cloud"])

        // Last charged in October: nothing pays November yet.
        planned = try FinanceBudgeting.planRecurring(planned, found[1], today: today)
        let cloud = try XCTUnwrap(planned.records.first { $0.kind == "obligation" && $0.id != netflix.id })
        XCTAssertNil(planned.records.first { $0.id == "c2" }?.obligationId)
        XCTAssertEqual(FinanceBudgeting.nextCharge(planned, obligation: cloud, today: today), "2026-11-14")
        XCTAssertTrue(FinanceBudgeting.recurringCharges(planned, today: today).isEmpty)

        let refused = try FinanceBudgeting.dismissRecurring(state, found[1])
        XCTAssertEqual(FinanceBudgeting.recurringCharges(refused, today: today).map(\.id), ["netflix"])
        XCTAssertEqual(refused.records, state.records)
    }

    func testDebtsAreKeptApartFromFreeMoneyAndSurviveClearing() throws {
        let free = try FinanceBudgeting.snapshot(november(), today: "2026-11-10").freeMinor
        var debt = FinanceDebt(id: "d1", person: " Коллега ", amountMinor: 15_000_00, owedToMe: true, date: "2026-11-01", dueDate: "2026-12-01")
        var state = try FinanceBudgeting.saveDebt(november(), debt)
        XCTAssertEqual(state.budget?.debts?.map(\.person), ["Коллега"])
        XCTAssertEqual(state.budget?.limits, november().budget?.limits)
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").freeMinor, free)
        XCTAssertFalse(FinanceBudgeting.exportText(state, today: "2026-11-10").contains("Коллега"), "a name never leaves with the export")

        debt.person = "Коллега"
        debt.amountMinor = 10_000_00
        state = try FinanceBudgeting.saveDebt(state, debt)
        XCTAssertEqual(state.budget?.debts, [debt], "an edit does not add a second one")
        XCTAssertEqual(try FinanceLedger.cleared(state).budget?.debts, [debt])

        // Broken ones are dropped, the money still loads.
        state = try FinanceBudgeting.updateBudget(state) {
            $0.debts?.append(FinanceDebt(id: "d2", person: "  ", amountMinor: 1_00, owedToMe: false, date: "2026-11-01"))
            $0.debts?.append(FinanceDebt(id: "d3", person: "Сосед", amountMinor: 0, owedToMe: false, date: "2026-11-01"))
            $0.debts?.append(FinanceDebt(id: "d4", person: "Сосед", amountMinor: 5_000_00, owedToMe: false, date: "2026-11-01", dueDate: "скоро"))
        }
        XCTAssertEqual(state.budget?.debts?.map(\.id), ["d1", "d4"])
        XCTAssertNil(state.budget?.debts?.last?.dueDate)

        state = try FinanceBudgeting.removeDebt(FinanceBudgeting.removeDebt(state, id: "d1"), id: "d4")
        XCTAssertNil(state.budget?.debts)
    }

    // MARK: Envelopes

    func testSetAsideOffersAPercentOfEachIncomeOnce() throws {
        var state = FinanceState(records: [op("sal", "income", 250_000, "2026-11-05", category: "Зарплата", merchant: "ТОО Пример"), cushion])
        let offers = FinanceBudgeting.setAsideOffers(state, today: "2026-11-10")
        XCTAssertEqual(offers.map(\.suggestedMinor), [25_000_00])

        state = try FinanceBudgeting.setAside(state, amountMinor: 25_000_00, goalId: "cushion", incomeId: "sal")
        XCTAssertEqual(state.records.first { $0.id == "cushion" }?.savedMinor, 75_000_00)
        XCTAssertEqual(state.budget?.savingsGoalId, "cushion")
        XCTAssertTrue(FinanceBudgeting.setAsideOffers(state, today: "2026-11-10").isEmpty)

        XCTAssertThrowsError(try FinanceBudgeting.setAside(state, amountMinor: 500_000_00, goalId: "cushion"))
        state = try FinanceBudgeting.withdraw(state, amountMinor: 5_000_00, goalId: "cushion")
        XCTAssertEqual(state.records.first { $0.id == "cushion" }?.savedMinor, 70_000_00)
        XCTAssertThrowsError(try FinanceBudgeting.withdraw(state, amountMinor: 70_001_00, goalId: "cushion"))

        state = try FinanceBudgeting.updateBudget(state) { $0.savePercent = 0 }
        state.records.append(op("sal2", "income", 100_000, "2026-11-09"))
        XCTAssertTrue(FinanceBudgeting.setAsideOffers(state, today: "2026-11-10").isEmpty)
    }

    // MARK: Operations feed

    private func feed() -> FinanceState {
        var own = op("d", "expense", 50_000, "2026-11-05", category: "Переводы", merchant: "Halyk Bank", importId: "k")
        own.excluded = true
        own.pairedWith = "e"
        var other = op("e", "income", 50_000, "2026-11-05", category: "Переводы", merchant: "Kaspi Gold", importId: "h")
        other.excluded = true
        other.pairedWith = "d"
        var state = FinanceState(records: [
            op("a", "expense", 3_000, "2026-11-03", category: "Доставка еды", merchant: "Glovo", importId: "k"),
            op("b", "expense", 10_000, "2026-11-05", category: "Продукты", merchant: "Magnum", importId: "h"),
            op("c", "income", 250_000, "2026-11-01", category: "Зарплата"),
            own,
            other,
            op("f", "expense", 2_000, "2026-10-30", category: "Продукты"),
        ])
        state.imports = [
            FinanceImport(id: "k", bank: "Kaspi", fileName: "k.pdf", periodStart: nil, periodEnd: nil, importedAt: "2026-11-06", count: 2, account: "7781"),
            FinanceImport(id: "h", bank: "Halyk", fileName: "h.pdf", periodStart: nil, periodEnd: nil, importedAt: "2026-11-06", count: 2),
        ]
        return state
    }

    func testFeedIsChronologicalAcrossBanksAndGroupedByDay() {
        let days = FinanceBudgeting.ledger(feed())
        XCTAssertEqual(days.map(\.date), ["2026-11-05", "2026-11-03", "2026-11-01", "2026-10-30"])
        XCTAssertEqual(days[0].entries.map(\.id), ["e", "d", "b"])
        XCTAssertEqual(days[0].entries.map(\.source), ["Halyk", "Kaspi", "Halyk"])
        XCTAssertEqual(days[0].entries.map(\.isOwnTransfer), [true, true, false])
        XCTAssertEqual(days[0].netMinor, -10_000_00, "own transfers stay out of the day total")
        XCTAssertEqual(days[2].entries.first?.source, FinanceBudgeting.manualSource)
        XCTAssertEqual(FinanceBudgeting.ledgerSources(feed()), ["Halyk", "Kaspi", "Вручную"])
    }

    func testFeedFilters() {
        let state = feed()
        func ids(_ filter: LedgerFilter) -> [String] { FinanceBudgeting.ledger(state, filter: filter).flatMap(\.entries).map(\.id) }
        XCTAssertEqual(ids(LedgerFilter(source: "Kaspi")), ["d", "a"])
        XCTAssertEqual(ids(LedgerFilter(kind: .expense)), ["b", "a", "f"])
        XCTAssertEqual(ids(LedgerFilter(kind: .income)), ["c"])
        XCTAssertEqual(ids(LedgerFilter(kind: .transfer)), ["e", "d"])
        XCTAssertEqual(ids(LedgerFilter(month: "2026-10")), ["f"])
        XCTAssertEqual(ids(LedgerFilter(category: "Продукты")), ["b", "f"])
        XCTAssertEqual(ids(LedgerFilter(query: "  GLOVO ")), ["a"])
        let totals = FinanceBudgeting.ledgerTotals(FinanceBudgeting.ledger(state, filter: LedgerFilter(month: "2026-11")))
        XCTAssertEqual(totals.count, 5)
        XCTAssertEqual(totals.incomeMinor, 250_000_00)
        XCTAssertEqual(totals.expenseMinor, 13_000_00)
    }

    // MARK: Month review

    func testReviewOfLastMonthAndItsCard() throws {
        var paid = op("rentpay", "expense", 120_000, "2026-10-01", category: "Переводы")
        paid.obligationId = "rent"
        var state = FinanceState(
            records: [
                op("cafe", "expense", 50_000, "2026-10-12", category: "Кафе и рестораны"),
                op("sal", "income", 300_000, "2026-10-05", category: "Зарплата"),
                rent,
                FinanceRecord(id: "phone", kind: "obligation", title: "Связь", amountMinor: 5_000_00, date: "2026-09-01", frequency: "monthly"),
                paid,
            ],
            budget: FinanceBudget(limits: ["Кафе и рестораны": 80_000_00])
        )
        let review = FinanceBudgeting.review(state, month: "2026-10", today: "2026-11-02")
        XCTAssertEqual(review.incomeMinor, 300_000_00)
        XCTAssertEqual(review.expenseMinor, 170_000_00)
        XCTAssertEqual(review.savedOnLimitsMinor, 30_000_00)
        XCTAssertEqual(review.paidPayments, ["Аренда"])
        XCTAssertEqual(review.unpaidPayments, ["Связь"])

        XCTAssertEqual(FinanceBudgeting.pendingReviewMonth(state, today: "2026-11-02"), "2026-10")
        state = try FinanceBudgeting.markReviewed(state, month: "2026-10")
        XCTAssertNil(FinanceBudgeting.pendingReviewMonth(state, today: "2026-11-02"))
    }

    // MARK: Export

    func testExportHasThePromptAndNoNamesOrAccountNumbers() {
        var state = feed()
        state.records.append(op("p", "expense", 15_000, "2026-11-04", category: "Переводы", merchant: "Айгерим К.", importId: "k"))
        state.records.append(op("q", "expense", 6_000, "2026-11-04", category: "Покупки", merchant: "Ержан Б.", importId: "k"))
        state.records.append(rent)
        let text = FinanceBudgeting.exportText(state, today: "2026-11-10")
        XCTAssertTrue(text.hasPrefix(FinanceBudgeting.exportPrompt))
        XCTAssertTrue(text.contains("Переводы людям за период: 15 000 ₸"))
        XCTAssertTrue(text.contains("Magnum"))
        XCTAssertTrue(text.contains("Аренда: 120 000 ₸ в месяц"))
        XCTAssertFalse(text.contains("Айгерим"))
        XCTAssertFalse(text.contains("Ержан"))
        XCTAssertFalse(text.contains("7781"))
        XCTAssertFalse(text.contains("Halyk Bank"), "own transfers are not spending")
    }

    // MARK: Storage

    func testBudgetSurvivesEncodingAndDropsAnswersAboutDeletedRecords() throws {
        var state = november()
        state.budget?.savePercent = 15
        state.budget?.savingsGoalId = "cushion"
        state.budget?.obligationMerchants = ["иванов а.": "rent", "старый": "gone"]
        state.budget?.handledIncomes = ["missing"]
        let decoded = try JSONDecoder().decode(FinanceState.self, from: JSONEncoder().encode(state))
        let clean = try validateFinance(decoded)
        XCTAssertEqual(clean.budget?.savePercent, 15)
        XCTAssertEqual(clean.budget?.limits, ["Кафе и рестораны": 80_000_00])
        XCTAssertEqual(clean.budget?.obligationMerchants, ["иванов а.": "rent"])
        XCTAssertNil(clean.budget?.handledIncomes)

        let withoutGoal = try removeFinanceRecord(state: clean, id: "cushion")
        XCTAssertNil(withoutGoal.budget?.savingsGoalId)
        XCTAssertEqual(withoutGoal.budget?.savePercent, 15, "deleting a record keeps the plan")

        state.budget?.savePercent = 150
        XCTAssertThrowsError(try validateFinance(state))
    }

    func testOlderStateWithoutABudgetStillLoads() throws {
        let json = #"{"version":1,"records":[],"committedBatches":[]}"#
        let state = try JSONDecoder().decode(FinanceState.self, from: Data(json.utf8))
        XCTAssertNil(try validateFinance(state).budget)
    }

    func testMoneyFormatting() {
        XCTAssertEqual(FinanceBudgeting.money(1_240_000), "12 400 ₸")
        XCTAssertEqual(FinanceBudgeting.money(-300_000), "-3 000 ₸")
        XCTAssertEqual(FinanceBudgeting.money(0), "0 ₸")
        XCTAssertEqual(FinanceBudgeting.money(123_456_789_00), "123 456 789 ₸")
    }

    // MARK: Review fixes

    func testRealPaymentReplacesAMarkByHand() throws {
        var state = try FinanceBudgeting.togglePaidByHand(november(), obligationId: "rent", today: "2026-11-03")
        state.records.append(op("pay1", "expense", 120_000, "2026-11-06", merchant: "Иванов А."))
        state = try FinanceBudgeting.linkPayment(state, recordId: "pay1", obligationId: "rent")
        XCTAssertNil(state.budget?.manualPaid)
        XCTAssertNotNil(state.budget?.obligationMerchants)
        XCTAssertTrue(FinanceBudgeting.paymentStatus(state, obligation: rent, today: "2026-11-10").isPaid)
    }

    /// Marked by hand before the statement came: the imported rent is still offered, so it leaves flexible spending.
    func testAMarkByHandStillOffersTheImportedPayment() throws {
        var state = try FinanceBudgeting.togglePaidByHand(november(), obligationId: "rent", today: "2026-11-03")
        state.records.append(op("pay1", "expense", 118_000, "2026-11-06", merchant: "Аренда квартиры", importId: "k"))
        let match = try XCTUnwrap(FinanceBudgeting.paymentMatches(state, today: "2026-11-10").first { $0.obligationId == "rent" })
        XCTAssertEqual(match.recordId, "pay1")

        state = try FinanceBudgeting.linkPayment(state, recordId: match.recordId, obligationId: "rent")
        XCTAssertNil(state.budget?.manualPaid)
        XCTAssertTrue(FinanceBudgeting.paymentMatches(state, today: "2026-11-10").allSatisfy { $0.obligationId != "rent" },
                      "paid by the operation, nothing more to offer")
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").unpaidPaymentsMinor, 0)
    }

    /// Mondays of November 2026: 2, 9, 16, 23, 30. Charges already past are in the balance; only the ones ahead stay.
    func testWeeklyPaymentKeepsOnlyTheChargesAhead() throws {
        let gym = FinanceRecord(id: "gym", kind: "obligation", title: "Зал", amountMinor: 10_000_00, date: "2026-11-02", frequency: "weekly")
        var state = FinanceState(records: [FinanceRecord(id: "b", kind: "balance", title: "Остаток", amountMinor: 300_000_00, date: "2026-11-01"), gym])

        var status = FinanceBudgeting.paymentStatus(state, obligation: gym, today: "2026-11-10")
        XCTAssertEqual(status.chargesLeft, 3)
        XCTAssertEqual(status.unpaidMinor, 30_000_00)
        XCTAssertFalse(status.isDue)
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").unpaidPaymentsMinor, 30_000_00)

        state.records.append(op("g16", "expense", 10_000, "2026-11-16", category: "Развлечения"))
        state = try FinanceBudgeting.linkPayment(state, recordId: "g16", obligationId: "gym")
        status = FinanceBudgeting.paymentStatus(state, obligation: gym, today: "2026-11-16")
        XCTAssertTrue(status.isDue && status.isPaid)
        XCTAssertEqual(status.unpaidMinor, 20_000_00)

        state = try FinanceBudgeting.togglePaidByHand(state, obligationId: "gym", today: "2026-11-23")
        status = FinanceBudgeting.paymentStatus(state, obligation: gym, today: "2026-11-23")
        XCTAssertTrue(status.markedByHand)
        XCTAssertEqual(status.unpaidMinor, 10_000_00)
    }

    func testPaymentMarkedPaidByHandAndUnmarked() throws {
        var state = try FinanceBudgeting.togglePaidByHand(november(), obligationId: "rent", today: "2026-11-10")
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").unpaidPaymentsMinor, 0)
        XCTAssertTrue(FinanceBudgeting.paymentStatus(state, obligation: rent, today: "2026-11-10").markedByHand)
        XCTAssertEqual(FinanceBudgeting.review(state, month: "2026-11", today: "2026-11-30").paidPayments, ["Аренда"])
        XCTAssertFalse(FinanceBudgeting.paymentStatus(state, obligation: rent, today: "2026-12-03").isPaid, "the mark is for one month")

        state = try FinanceBudgeting.togglePaidByHand(state, obligationId: "rent", today: "2026-11-10")
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").unpaidPaymentsMinor, 120_000_00)
    }

    func testAPaymentIsNeverClosedTwiceAndAnOperationPaysOnlyOne() throws {
        var state = november()
        state.records.append(FinanceRecord(id: "phone", kind: "obligation", title: "Связь", amountMinor: 5_000_00, date: "2026-09-01", frequency: "monthly"))
        state.records.append(op("pay1", "expense", 120_000, "2026-11-06", merchant: "Иванов А."))
        state.records.append(op("pay2", "expense", 118_000, "2026-11-07", merchant: "Иванов А."))
        state = try FinanceBudgeting.linkPayment(state, recordId: "pay1", obligationId: "rent")
        XCTAssertThrowsError(try FinanceBudgeting.linkPayment(state, recordId: "pay2", obligationId: "rent"))
        XCTAssertThrowsError(try FinanceBudgeting.linkPayment(state, recordId: "pay1", obligationId: "phone"))
        XCTAssertTrue(FinanceBudgeting.paymentMatches(state, today: "2026-11-10").allSatisfy { $0.obligationId != "rent" })

        let candidates = FinanceBudgeting.paymentCandidates(state, obligation: state.records.first { $0.id == "phone" }!, today: "2026-11-10")
        XCTAssertEqual(candidates.first?.id, "cafe1", "the closest amount first, linked operations left out")
        XCTAssertFalse(candidates.contains { $0.id == "pay1" })
    }

    func testSetAsideGrowsTheTargetOnlyWhenAskedAndOncePerIncome() throws {
        var state = FinanceState(records: [op("sal", "income", 250_000, "2026-11-05", category: "Зарплата"), cushion])
        XCTAssertThrowsError(try FinanceBudgeting.setAside(state, amountMinor: 460_000_00, goalId: "cushion"))
        let grown = try FinanceBudgeting.setAside(state, amountMinor: 460_000_00, goalId: "cushion", raiseTarget: true)
        XCTAssertEqual(grown.records.first { $0.id == "cushion" }?.savedMinor, 510_000_00)
        XCTAssertEqual(grown.records.first { $0.id == "cushion" }?.amountMinor, 510_000_00)

        state = try FinanceBudgeting.setAside(state, amountMinor: 25_000_00, goalId: "cushion", incomeId: "sal")
        XCTAssertThrowsError(try FinanceBudgeting.setAside(state, amountMinor: 25_000_00, goalId: "cushion", incomeId: "sal"))
        XCTAssertThrowsError(try FinanceBudgeting.setAside(state, amountMinor: 0, goalId: "cushion")) {
            XCTAssertFalse(($0 as? FinanceError)?.errorDescription?.contains("Nothing") ?? true)
        }
    }

    func testNoSetAsideOfferForOwnTransfersOrTopUps() {
        var own = op("own", "income", 50_000, "2026-11-05", category: "Переводы", merchant: "Kaspi Gold")
        own.note = StatementImport.ownTransferNote
        let state = FinanceState(records: [own, op("top", "income", 40_000, "2026-11-06", category: "Пополнения"), cushion])
        XCTAssertTrue(FinanceBudgeting.setAsideOffers(state, today: "2026-11-10").isEmpty)
    }

    func testPeopleAndCardNumbersStayOutOfHintsAndTheExport() {
        for name in ["Айгерим К.", "Иванов А.А.", "А. Иванов", "ИП Сейткали", "ИВАНОВ АЛЕКСЕЙ", "Айгерим Кайратовна", "AIGERIM K."] {
            XCTAssertTrue(FinanceBudgeting.looksLikePerson(name), name)
        }
        for name in ["Magnum", "ТОО ПРИМЕР", "MAGNUM CASH&CARRY", "Coffee Point", "Kaspi Gold", "Apple TV", "Beeline KZ",
                     "АПТЕКА ПЛЮС", "ЯНДЕКС ТАКСИ", "КАФЕ ДАСТАРХАН"] {
            XCTAssertFalse(FinanceBudgeting.looksLikePerson(name), name)
        }
        XCTAssertEqual(FinanceBudgeting.safeName("Halyk 4400 43** **** 1234"), "Halyk …")
        XCTAssertNil(FinanceBudgeting.safeName("ИП Сейткали"))

        var state = feed()
        state.records.append(op("ip", "expense", 9_000, "2026-11-04", category: "Покупки", merchant: "ИП Сейткали", importId: "k"))
        state.records.append(op("card", "expense", 7_000, "2026-11-04", category: "Покупки", merchant: "Halyk 4400 43** **** 1234", importId: "h"))
        let text = FinanceBudgeting.exportText(state, today: "2026-11-10")
        XCTAssertFalse(text.contains("Сейткали"))
        XCTAssertFalse(text.contains("1234"))
        XCTAssertTrue(text.contains("Halyk …"))
    }

    func testTypedCategoriesMatchStatementsAndOldOnesAreRead() throws {
        XCTAssertEqual(try parseFinanceText("Купил продукты на 8000", today: "2026-11-10").first?.category, "Продукты")
        XCTAssertEqual(try parseFinanceText("Оплатил интернет 5000", today: "2026-11-10").first?.category, "Связь и интернет")

        let state = FinanceState(records: [
            FinanceRecord(id: "a", kind: "expense", title: "Обед", amountMinor: 2_500_00, date: "2026-05-01", category: "Еда"),
            FinanceRecord(id: "b", kind: "expense", title: "Магнум", amountMinor: 8_000_00, date: "2026-05-01", category: "Еда"),
            FinanceRecord(id: "c", kind: "expense", title: "Тариф", amountMinor: 5_000_00, date: "2026-05-01", category: "Связь"),
        ])
        let clean = try validateFinance(state)
        XCTAssertEqual(clean.records.map(\.category), ["Кафе и рестораны", "Продукты", "Связь и интернет"])
        XCTAssertEqual(try validateFinance(clean), clean, "reading again changes nothing")
    }

    func testNoRunOutForecastInTheFirstDays() throws {
        var state = FinanceState(records: [op("t1", "expense", 15_000, "2026-11-02", category: "Транспорт")])
        state = try FinanceBudgeting.setLimits(state, ["Транспорт": 30_000_00])
        let early = FinanceBudgeting.limitStatuses(state, month: "2026-11", today: "2026-11-03")
        XCTAssertNil(early.first?.runsOutDay, "one purchase on the 2nd sets no pace")
    }

    func testTypedAmountsAreBounded() {
        XCTAssertEqual(FinanceText.tenge("25 000"), 25_000)
        XCTAssertNil(FinanceText.tenge(""))
        XCTAssertNil(FinanceText.tenge("999999999999"), "twelve digits would overflow minor units in a sum")
        XCTAssertNil(FinanceText.tenge("99999999999999999999"))
    }

    /// Cash or a deposit no statement shows: it fills the envelope but never comes out of «Свободно».
    func testMoneyOutsideTheAccountsFillsTheEnvelopeButNotTheBalance() throws {
        var state = november()
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").freeMinor, 250_000_00)

        state = try FinanceBudgeting.setAside(state, amountMinor: 30_000_00, goalId: "cushion", place: .outside)
        var snap = try FinanceBudgeting.snapshot(state, today: "2026-11-10")
        XCTAssertEqual(snap.freeMinor, 250_000_00, "outside money leaves «Свободно» alone")
        XCTAssertEqual(snap.setAside.reservedMinor, 50_000_00)
        XCTAssertEqual(snap.setAside.outsideMinor, 30_000_00)
        XCTAssertEqual(state.records.first { $0.id == "cushion" }?.savedMinor, 80_000_00)

        state = try FinanceBudgeting.setAside(state, amountMinor: 10_000_00, goalId: "cushion")
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").freeMinor, 240_000_00)

        XCTAssertThrowsError(try FinanceBudgeting.withdraw(state, amountMinor: 40_000_00, goalId: "cushion", place: .outside))
        state = try FinanceBudgeting.withdraw(state, amountMinor: 20_000_00, goalId: "cushion", place: .outside)
        snap = try FinanceBudgeting.snapshot(state, today: "2026-11-10")
        XCTAssertEqual(snap.freeMinor, 240_000_00, "taking outside money back changes nothing on the accounts")
        XCTAssertEqual(snap.setAside.outsideMinor, 10_000_00)

        XCTAssertThrowsError(try FinanceBudgeting.withdraw(state, amountMinor: 61_000_00, goalId: "cushion"),
                             "only 60 000 of the envelope is on the accounts")
        state = try FinanceBudgeting.withdraw(state, amountMinor: 10_000_00, goalId: "cushion")
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").freeMinor, 250_000_00)
        XCTAssertTrue(FinanceBudgeting.exportText(state, today: "2026-11-10").contains("вне счетов"))

        // Lowering what is saved by hand lowers the outside part with it.
        let i = try XCTUnwrap(state.records.firstIndex { $0.id == "cushion" })
        state.records[i].savedMinor = 4_000_00
        XCTAssertEqual(try validateFinance(state).records[i].outsideMinor, 4_000_00)
    }

    // MARK: Hand-entered history

    func testManualHistoryListsWhatWasTypedLastFirstWithoutStatementsOrReconciliations() {
        var state = november()
        state.records.append(op("imported", "expense", 5_000, "2026-11-06", importId: "kaspi-1"))
        state.records.append(FinanceRecord(id: StatementImport.balanceRecordId, kind: "balance", title: "Остаток по выпискам", amountMinor: 1_00, date: "2026-11-06"))
        state.records.append(FinanceRecord(id: "rec", kind: "balance", title: FinanceBudgeting.reconcileTitle, amountMinor: 1_00, date: "2026-11-07"))
        XCTAssertEqual(FinanceBudgeting.manualEntries(state).map(\.id), ["rent", "cushion", "cafe1", "b1"])
    }

    func testEditingAHandEnteredRecordRecountsTheBalanceAndClean() throws {
        var state = november()
        state = try FinanceBudgeting.editManual(state, id: "cafe1", .init(kind: "expense", title: "Кофе", amountMinor: 30_000_00, date: "2026-11-05", category: "Кафе и рестораны"))
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").onAccountsMinor, 290_000_00)
        XCTAssertEqual(state.records.first { $0.id == "cafe1" }?.title, "Кофе")

        state.records[1].obligationId = "rent"
        state = try FinanceBudgeting.editManual(state, id: "cafe1", .init(kind: "income", title: "Возврат", amountMinor: 30_000_00, date: "2026-11-05", category: "Пополнения", note: " вернули "))
        let fixed = try XCTUnwrap(state.records.first { $0.id == "cafe1" })
        XCTAssertEqual(fixed.kind, "income")
        XCTAssertNil(fixed.obligationId, "income never pays a planned payment")
        XCTAssertEqual(fixed.note, "вернули")
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").onAccountsMinor, 350_000_00)

        state = try removeFinanceRecord(state: state, id: "cafe1")
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").onAccountsMinor, 320_000_00)
    }

    func testEditingKeepsKindsAndRefusesWhatCannotBeRight() throws {
        var state = november()
        state.records.append(op("imported", "expense", 5_000, "2026-11-06", importId: "kaspi-1"))
        XCTAssertThrowsError(try FinanceBudgeting.editManual(state, id: "imported", .init(kind: "expense", title: "x", amountMinor: 1_00, date: "2026-11-06")))
        XCTAssertThrowsError(try FinanceBudgeting.editManual(state, id: "cushion", .init(kind: "goal", title: "Подушка", amountMinor: 40_000_00)),
                             "a target below what is already saved")
        XCTAssertThrowsError(try FinanceBudgeting.editManual(state, id: "cafe1", .init(kind: "expense", title: "  ", amountMinor: 1_00, date: "2026-11-05")))
        XCTAssertThrowsError(try FinanceBudgeting.editManual(state, id: "cafe1", .init(kind: "expense", title: "Кофе", amountMinor: 0, date: "2026-11-05")))

        state = try FinanceBudgeting.editManual(state, id: "rent", .init(kind: "income", title: "Аренда", amountMinor: 130_000_00, frequency: "weekly"))
        let rent = try XCTUnwrap(state.records.first { $0.id == "rent" })
        XCTAssertEqual(rent.kind, "obligation", "only spending and income swap")
        XCTAssertEqual(rent.frequency, "weekly")
        XCTAssertEqual(rent.amountMinor, 130_000_00)

        state = try FinanceBudgeting.editManual(state, id: "b1", .init(kind: "balance", title: "Остаток", amountMinor: 0, date: "2026-11-02"))
        XCTAssertEqual(state.records.first { $0.id == "b1" }?.date, "2026-11-02")
    }

    func testAHandEnteredRecordCanLeaveTheTotalsAndComeBack() throws {
        var state = november()
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").onAccountsMinor, 300_000_00)
        state = try FinanceBudgeting.editManual(state, id: "cafe1", .init(kind: "expense", title: "Кофе", amountMinor: 20_000_00, date: "2026-11-05", excluded: true))
        XCTAssertEqual(state.records.first { $0.id == "cafe1" }?.excluded, true)
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").onAccountsMinor, 320_000_00)
        state = try FinanceBudgeting.editManual(state, id: "cafe1", .init(kind: "expense", title: "Кофе", amountMinor: 20_000_00, date: "2026-11-05", excluded: false))
        XCTAssertNil(state.records.first { $0.id == "cafe1" }?.excluded)
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").onAccountsMinor, 300_000_00)
    }

    /// «Коплю на подушку 600к» about an envelope that already exists keeps its outside part and note.
    func testAPhraseAboutAnExistingEnvelopeKeepsWhatItDidNotSay() throws {
        var state = try FinanceBudgeting.setAside(november(), amountMinor: 30_000_00, goalId: "cushion", place: .outside)
        let i = try XCTUnwrap(state.records.firstIndex { $0.id == "cushion" })
        state.records[i].note = "наличные дома"
        state.records[i].items = [EnvelopeItem(id: "i1", title: "Билеты", amountMinor: 50_000_00)]
        let draft = FinanceDraft(kind: "goal", title: "подушка", amountMinor: 600_000_00, savedMinor: 80_000_00)
        state = try commitFinance(state: state, drafts: [draft], batchId: "phrase", nowDate: "2026-11-10")
        let cushion = try XCTUnwrap(state.records.first { $0.id == "cushion" })
        XCTAssertEqual(state.records.filter { $0.kind == "goal" }.count, 1)
        XCTAssertEqual(cushion.amountMinor, 600_000_00)
        XCTAssertEqual(cushion.outsideMinor, 30_000_00)
        XCTAssertEqual(cushion.note, "наличные дома")
        XCTAssertEqual(cushion.items?.map(\.title), ["Билеты"])
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").freeMinor, 250_000_00)
    }

    // MARK: Envelope history

    /// The owner's phone, 17 November: the free money dropped by the set-aside but no envelope showed it. Every move now
    /// lands in the chosen envelope and in its history, and taking the line back restores «Свободно» exactly.
    func testSetAsideGoesIntoTheChosenEnvelopeAndItsHistoryCanBeUndone() throws {
        var start = november()
        start.records.append(FinanceRecord(id: "trip", kind: "goal", title: "Поездка", amountMinor: 100_000_00, savedMinor: 0))
        let freeBefore = try XCTUnwrap(FinanceBudgeting.snapshot(start, today: "2026-11-10").freeMinor)

        var state = try FinanceBudgeting.setAside(start, amountMinor: 30_000_00, goalId: "trip", date: "2026-11-10")
        XCTAssertEqual(state.records.first { $0.id == "trip" }?.savedMinor, 30_000_00, "the money is in the envelope the owner chose")
        XCTAssertEqual(state.records.first { $0.id == "cushion" }?.savedMinor, 50_000_00, "the other envelope is untouched")
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").freeMinor, freeBefore - 30_000_00)
        let history = FinanceBudgeting.envelopeHistory(state, goalId: "trip")
        XCTAssertEqual(history.map(\.amountMinor), [30_000_00])
        XCTAssertEqual(history.first?.date, "2026-11-10")

        state = try FinanceBudgeting.withdraw(state, amountMinor: 10_000_00, goalId: "trip", date: "2026-11-11")
        XCTAssertEqual(FinanceBudgeting.envelopeHistory(state, goalId: "trip").map(\.amountMinor), [-10_000_00, 30_000_00], "newest first")

        let withdrawal = try XCTUnwrap(FinanceBudgeting.envelopeHistory(state, goalId: "trip").first)
        state = try FinanceBudgeting.undoEnvelopeLine(state, lineId: withdrawal.id)
        XCTAssertEqual(state.records.first { $0.id == "trip" }?.savedMinor, 30_000_00)
        let setAside = try XCTUnwrap(FinanceBudgeting.envelopeHistory(state, goalId: "trip").first)
        state = try FinanceBudgeting.undoEnvelopeLine(state, lineId: setAside.id)
        XCTAssertEqual(state.records.first { $0.id == "trip" }?.savedMinor, 0)
        XCTAssertEqual(try FinanceBudgeting.snapshot(state, today: "2026-11-10").freeMinor, freeBefore)
        XCTAssertTrue(FinanceBudgeting.envelopeHistory(state, goalId: "trip").isEmpty)
    }

    func testUndoingASetAsideThatGrewTheTargetShrinksItBack() throws {
        var state = try FinanceBudgeting.setAside(november(), amountMinor: 460_000_00, goalId: "cushion", raiseTarget: true, date: "2026-11-10")
        XCTAssertEqual(state.records.first { $0.id == "cushion" }?.amountMinor, 510_000_00)
        let line = try XCTUnwrap(FinanceBudgeting.envelopeHistory(state, goalId: "cushion").first)
        XCTAssertEqual(line.raisedTargetMinor, 10_000_00)
        state = try FinanceBudgeting.undoEnvelopeLine(state, lineId: line.id)
        let cushion = try XCTUnwrap(state.records.first { $0.id == "cushion" })
        XCTAssertEqual(cushion.savedMinor, 50_000_00)
        XCTAssertEqual(cushion.amountMinor, 500_000_00)
    }

    func testUndoRefusesWhenTheMoneyIsAlreadyTakenOutAndChangesNothing() throws {
        var state = try FinanceBudgeting.setAside(november(), amountMinor: 20_000_00, goalId: "cushion", place: .outside, date: "2026-11-10")
        let line = try XCTUnwrap(FinanceBudgeting.envelopeHistory(state, goalId: "cushion").first)
        state = try FinanceBudgeting.withdraw(state, amountMinor: 15_000_00, goalId: "cushion", place: .outside, date: "2026-11-11")
        XCTAssertThrowsError(try FinanceBudgeting.undoEnvelopeLine(state, lineId: line.id))
        XCTAssertThrowsError(try FinanceBudgeting.undoEnvelopeLine(state, lineId: "env-missing"))
    }

    func testHistoryOfADeletedEnvelopeGoesAwayAndSurvivesTheCloud() throws {
        var start = november()
        start.records.append(FinanceRecord(id: "trip", kind: "goal", title: "Поездка", amountMinor: 100_000_00, savedMinor: 0))
        var state = try FinanceBudgeting.setAside(start, amountMinor: 5_000_00, goalId: "trip", date: "2026-11-10")
        state = try FinanceBudgeting.setAside(state, amountMinor: 5_000_00, goalId: "cushion", date: "2026-11-10")

        let entries = FinanceCloud.plan(existing: [:], state: state).puts
        let back = FinanceCloud.state(from: entries.map { VaultItem(id: $0.id, updatedAt: 1, data: $0.data) })
        XCTAssertEqual(back.budget?.envelopeLog, state.budget?.envelopeLog, "the history travels with the money")

        state.records.removeAll { $0.id == "trip" }
        let clean = try validateFinance(state)
        XCTAssertEqual(clean.budget?.envelopeLog?.map(\.goalId), ["cushion"])
    }
}
