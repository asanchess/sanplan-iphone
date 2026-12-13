import XCTest
@testable import SanPlan

/// Shared by both test classes in this file.
private func state(_ records: [FinanceRecord], limits: [String: Int64]? = nil) -> FinanceState {
    FinanceState(records: records, budget: limits.map { FinanceBudget(limits: $0.mapValues { $0 * 100 }) })
}

final class FinanceSummaryTests: XCTestCase {

    // Выдуманные данные, суммы в тенге.
    private func op(_ id: String, _ kind: String, _ tenge: Int64, _ date: String, category: String? = nil) -> FinanceRecord {
        FinanceRecord(id: id, kind: kind, title: id, amountMinor: tenge * 100, date: date, category: category)
    }


    // MARK: Day, period, activity, goals

    func testDayAndPeriodCountOnlyRealSpending() {
        var transfer = op("t", "expense", 9_000, "2026-11-10", category: "Переводы")
        transfer.excluded = true
        var own = op("o", "expense", 7_000, "2026-11-10", category: "Переводы")
        own.pairedWith = "x"
        let s = state([
            op("a", "expense", 1_500, "2026-11-10", category: "Кафе"),
            op("b", "expense", 2_500, "2026-11-10", category: "Такси"),
            op("c", "expense", 1_000, "2026-11-11", category: "Кафе"),
            op("i", "income", 50_000, "2026-11-10"),
            transfer, own,
        ])
        let d = FinanceSummaries.day(s, "2026-11-10")
        XCTAssertEqual(d.spent, 4_000)
        XCTAssertEqual(d.byCategory, ["Кафе": 1_500, "Такси": 2_500])
        XCTAssertEqual(d.currency, "KZT")
        let p = FinanceSummaries.period(s, from: "2026-11-01", to: "2026-11-30")
        XCTAssertEqual(p.spent, 5_000)
        XCTAssertEqual(p.count, 3)
        XCTAssertEqual(FinanceSummaries.period(s, from: "2026-11-01", to: "2026-11-30", category: "Кафе").spent, 2_500)
        XCTAssertEqual(FinanceSummaries.period(s, from: "2026-11-11", to: "2026-11-11").count, 1)
        XCTAssertEqual(FinanceSummaries.day(s, "2026-11-12").spent, 0)
    }

    func testActivityDaysAreSortedUniqueAndInRange() {
        let s = state([
            op("a", "expense", 100, "2026-11-10"), op("b", "income", 100, "2026-11-10"),
            op("c", "expense", 100, "2026-11-03"), op("d", "expense", 100, "2026-10-30"),
        ])
        XCTAssertEqual(FinanceSummaries.activityDays(s, from: "2026-11-01", to: "2026-11-30"), ["2026-11-03", "2026-11-10"])
    }

    func testSavingsGoalsInTenge() {
        let s = state([FinanceRecord(id: "g", kind: "goal", title: "Подушка", amountMinor: 500_000_00, savedMinor: 50_000_00)])
        XCTAssertEqual(FinanceSummaries.savingsGoals(s), [SavingsGoalSummary(id: "g", title: "Подушка", saved: 50_000, target: 500_000)])
    }

    // MARK: Можно потратить сегодня

    func testNoLimitsGivesNil() {
        XCTAssertNil(FinanceSummaries.canSpendToday(state([]), on: "2026-11-12"))
    }

    func testSplitsRemainingLimitOverDaysLeftIncludingToday() throws {
        // Лимит 30 000, до сегодняшнего дня потрачено 3 000, 19 дней (12–30 ноября).
        let s = state([op("a", "expense", 3_000, "2026-11-05", category: "Кафе")], limits: ["Кафе": 30_000])
        let r = try XCTUnwrap(FinanceSummaries.canSpendToday(s, on: "2026-11-12"))
        XCTAssertEqual(r.amount, 27_000 / 19)
        XCTAssertTrue(r.basis.contains("19 дней"))
    }

    func testTodaySpendingReducesTodayButNotTomorrowsShare() throws {
        let s = state([op("a", "expense", 600, "2026-11-12", category: "Кафе")], limits: ["Кафе": 30_000])
        let r = try XCTUnwrap(FinanceSummaries.canSpendToday(s, on: "2026-11-12"))
        XCTAssertEqual(r.amount, 30_000 / 19 - 600)
        XCTAssertTrue(r.basis.contains("сегодня уже потрачено"))
    }

    func testLastDayOfMonthGivesWholeRemainder() throws {
        let s = state([op("a", "expense", 10_000, "2026-11-05", category: "Кафе")], limits: ["Кафе": 30_000])
        let r = try XCTUnwrap(FinanceSummaries.canSpendToday(s, on: "2026-11-30"))
        XCTAssertEqual(r.amount, 20_000)
        XCTAssertTrue(r.basis.contains("1 день"))
    }

    func testOverspentLimitGivesZeroAndSaysSo() throws {
        let s = state([op("a", "expense", 35_000, "2026-11-05", category: "Кафе")], limits: ["Кафе": 30_000])
        let r = try XCTUnwrap(FinanceSummaries.canSpendToday(s, on: "2026-11-12"))
        XCTAssertEqual(r.amount, 0)
        XCTAssertEqual(r.basis, "Лимиты месяца исчерпаны")
    }

    func testOverspentCategoryDoesNotEatOtherCategories() throws {
        let s = state([op("a", "expense", 35_000, "2026-11-05", category: "Кафе")], limits: ["Кафе": 30_000, "Такси": 19_000])
        let r = try XCTUnwrap(FinanceSummaries.canSpendToday(s, on: "2026-11-12"))
        XCTAssertEqual(r.amount, 1_000)
    }

    func testCappedByMoneyLeftAfterPaymentsAndEnvelopes() throws {
        // На счетах 100 000, накопления 50 000 и аренда 40 000 не оплачена: свободно 10 000, доля лимитов 20 000 больше.
        let s = state([
            FinanceRecord(id: "b", kind: "balance", title: "Остаток", amountMinor: 100_000_00, date: "2026-11-01"),
            FinanceRecord(id: "g", kind: "goal", title: "Подушка", amountMinor: 500_000_00, savedMinor: 50_000_00),
            FinanceRecord(id: "rent", kind: "obligation", title: "Аренда", amountMinor: 40_000_00, date: "2026-09-01", frequency: "monthly"),
        ], limits: ["Кафе": 380_000])
        let r = try XCTUnwrap(FinanceSummaries.canSpendToday(s, on: "2026-11-12"))
        XCTAssertEqual(r.amount, 10_000)
        XCTAssertTrue(r.basis.hasPrefix("Ограничено свободными деньгами"))
    }

    func testNegativeFreeMoneyGivesZero() throws {
        let s = state([
            FinanceRecord(id: "b", kind: "balance", title: "Остаток", amountMinor: 10_000_00, date: "2026-11-01"),
            FinanceRecord(id: "rent", kind: "obligation", title: "Аренда", amountMinor: 40_000_00, date: "2026-09-01", frequency: "monthly"),
        ], limits: ["Кафе": 30_000])
        XCTAssertEqual(FinanceSummaries.canSpendToday(s, on: "2026-11-12")?.amount, 0)
    }

    @MainActor
    func testStoreForwardsToSummaries() {
        let store = FinanceStore(owner: .none)
        XCTAssertEqual(store.daySummary(for: "2026-11-12").spent, 0)
        XCTAssertNil(store.canSpendToday(on: "2026-11-12"))
        XCTAssertTrue(store.savingsGoals.isEmpty)
    }
}

final class FinanceSwipeTests: XCTestCase {
    func testRecategorizeChangesOnlyTheCategory() throws {
        var r = FinanceRecord(id: "a", kind: "expense", title: "Кофе", amountMinor: 150_000, date: "2026-11-10", category: "Без категории")
        r.note = "утром"
        let state = FinanceState(records: [r])
        let next = try StatementImport.recategorize("a", to: "Кафе и рестораны", in: state)
        let changed = try XCTUnwrap(next.records.first)
        XCTAssertEqual(changed.category, "Кафе и рестораны")
        XCTAssertEqual(changed.amountMinor, 150_000)
        XCTAssertEqual(changed.title, "Кофе")
        XCTAssertEqual(changed.note, "утром")
        XCTAssertEqual(changed.date, "2026-11-10")
    }

    func testCanSpendGapNamesMissingLimits() {
        XCTAssertNotNil(FinanceSummaries.canSpendGap(FinanceState(records: []), on: "2026-11-12"))
        let withLimit = FinanceState(records: [], budget: FinanceBudget(limits: ["Кафе": 30_000_00]))
        XCTAssertNil(FinanceSummaries.canSpendGap(withLimit, on: "2026-11-12"))
    }

    func testRecategorizeUnknownRecordThrows() {
        XCTAssertThrowsError(try StatementImport.recategorize("zzz", to: "Кафе", in: FinanceState(records: [])))
    }

    func testLegendShareShowsPercentAndAmount() {
        XCTAssertEqual(MoneyFormat.legendShare(amountMinor: 48_000_00, totalMinor: 240_000_00), "20% · 48 000 ₸")
        XCTAssertEqual(MoneyFormat.legendShare(amountMinor: 1_250_00, totalMinor: 5_000_00), "25% · 1 250 ₸")
        XCTAssertEqual(MoneyFormat.legendShare(amountMinor: 100, totalMinor: 0), "0% · 1 ₸")
    }

    // Предложение отложить со свободного (зеркало freeBalanceOffer в src/finance-summary.mjs).
    func testFreeOfferAmountThresholdAndRounding() {
        XCTAssertEqual(FinanceBudgeting.freeOfferAmount(freeMinor: 9_999_00), 0)
        XCTAssertEqual(FinanceBudgeting.freeOfferAmount(freeMinor: 10_000_00 - 1), 0)
        XCTAssertEqual(FinanceBudgeting.freeOfferAmount(freeMinor: 10_000_00), 3_000_00)
        XCTAssertEqual(FinanceBudgeting.freeOfferAmount(freeMinor: 17_999_00), 5_000_00)
        XCTAssertEqual(FinanceBudgeting.freeOfferAmount(freeMinor: 30_000_00), 10_000_00)
        XCTAssertEqual(FinanceBudgeting.freeOfferAmount(freeMinor: -5_000_00), 0)
    }

    func testFreeOfferSubtractsPlanAndEnvelopes() throws {
        let rent = FinanceRecord(id: "rent", kind: "obligation", title: "Аренда", amountMinor: 40_000_00, date: "2026-09-01", frequency: "monthly")
        let bal = FinanceRecord(id: "b", kind: "balance", title: "Остаток", amountMinor: 60_000_00, date: "2026-11-01")
        let offer = try XCTUnwrap(FinanceBudgeting.freeBalanceOffer(state([bal, rent]), today: "2026-11-10"))
        XCTAssertEqual(offer.freeMinor, 20_000_00)
        XCTAssertEqual(offer.suggestedMinor, 6_000_00)
        let goal = FinanceRecord(id: "g", kind: "goal", title: "Цель", amountMinor: 100_000_00, savedMinor: 45_000_00)
        XCTAssertEqual(FinanceBudgeting.freeBalanceOffer(state([bal, goal]), today: "2026-11-10")?.suggestedMinor, 5_000_00)
        XCTAssertNil(FinanceBudgeting.freeBalanceOffer(state([FinanceRecord(id: "b", kind: "balance", title: "Остаток", amountMinor: 30_000_00, date: "2026-11-01"), rent]), today: "2026-11-10"))
        XCTAssertNil(FinanceBudgeting.freeBalanceOffer(state([]), today: "2026-11-10"))
    }

    func testFreeOfferIgnoresEnvelopeMoneyKeptOutsideAccounts() throws {
        let bal = FinanceRecord(id: "b", kind: "balance", title: "Остаток", amountMinor: 60_000_00, date: "2026-11-01")
        var goal = FinanceRecord(id: "g", kind: "goal", title: "Цель", amountMinor: 100_000_00, savedMinor: 45_000_00)
        goal.outsideMinor = 30_000_00
        let offer = try XCTUnwrap(FinanceBudgeting.freeBalanceOffer(state([bal, goal]), today: "2026-11-10"))
        XCTAssertEqual(offer.freeMinor, 45_000_00)
        XCTAssertEqual(offer.suggestedMinor, 15_000_00)
    }

    func testFreeOfferWeeklyPaymentsAndMonthEnd() throws {
        let bal = FinanceRecord(id: "b", kind: "balance", title: "Остаток", amountMinor: 60_000_00, date: "2026-11-01")
        let gym = FinanceRecord(id: "gym", kind: "obligation", title: "Зал", amountMinor: 1_000_00, date: "2026-11-02", frequency: "weekly")
        XCTAssertEqual(FinanceBudgeting.freeBalanceOffer(state([bal, gym]), today: "2026-11-10")?.freeMinor, 57_000_00)
        XCTAssertEqual(FinanceBudgeting.freeBalanceOffer(state([bal, gym]), today: "2026-11-30")?.freeMinor, 59_000_00)
    }

    func testMonthlyPaymentDatedNextMonthNotCountedBeforeItsMonth() throws {
        let rent = FinanceRecord(id: "rent", kind: "obligation", title: "Аренда", amountMinor: 1_000_00, date: "2026-12-05", frequency: "monthly")
        let s = state([rent])
        let before = FinanceBudgeting.paymentStatus(s, obligation: rent, today: "2026-11-20")
        XCTAssertEqual(before.unpaidMinor, 0)
        XCTAssertFalse(before.isDue)
        XCTAssertEqual(FinanceBudgeting.paymentStatus(s, obligation: rent, today: "2026-12-01").unpaidMinor, 1_000_00)
        XCTAssertEqual(FinanceBudgeting.paymentStatus(s, obligation: rent, today: "2027-01-10").unpaidMinor, 1_000_00)
    }

    func testFreeOfferAnsweredOncePerMonth() throws {
        let bal = FinanceRecord(id: "b", kind: "balance", title: "Остаток", amountMinor: 60_000_00, date: "2026-11-01")
        let s = state([bal])
        XCTAssertNotNil(FinanceBudgeting.freeBalanceOffer(s, today: "2026-11-10"))
        let answered = try FinanceBudgeting.answerFreeOffer(s, month: "2026-11")
        XCTAssertNil(FinanceBudgeting.freeBalanceOffer(answered, today: "2026-11-20"))
        XCTAssertNotNil(FinanceBudgeting.freeBalanceOffer(answered, today: "2026-12-01"))
    }
}
