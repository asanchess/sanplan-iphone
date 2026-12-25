import XCTest
@testable import SanPlan

/// The numbers behind «Деньги»: the pace of an envelope, the top categories, the sketches' own numbers.
final class MoneyVisualsTests: XCTestCase {
    private func goal(_ id: String, saved: Int64, target: Int64 = 100_000, made: String? = nil, due: String? = nil) -> FinanceRecord {
        FinanceRecord(id: id, kind: "goal", title: id, amountMinor: target * 100, date: made, savedMinor: saved * 100, dueDate: due)
    }

    private func state(_ records: [FinanceRecord], log: [EnvelopeLogEntry] = []) -> FinanceState {
        FinanceState(records: records, imports: [], budget: FinanceBudget(envelopeLog: log))
    }

    // MARK: Pace

    func testPaceIsTheShareOfTimeGoneBetweenTheDayMadeAndTheDate() {
        let g = goal("trip", saved: 30_000, made: "2026-01-01", due: "2026-01-11")
        XCTAssertEqual(MoneyVisuals.paceFraction(goal: g, today: "2026-01-06") ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(MoneyVisuals.paceFraction(goal: g, today: "2026-02-01"), 1, "past the date the whole target is due")
        XCTAssertEqual(MoneyVisuals.paceFraction(goal: g, today: "2025-12-25"), 0)
        // Half the time gone, 30 000 of 100 000 saved: 20 000 behind.
        XCTAssertEqual(MoneyVisuals.paceGap(goal: g, today: "2026-01-06"), -20_000 * 100)
    }

    func testNoDateMeansNoMark() {
        XCTAssertNil(MoneyVisuals.paceFraction(goal: goal("a", saved: 1, made: "2026-01-01"), today: "2026-01-06"))
        XCTAssertNil(MoneyVisuals.paceFraction(goal: goal("b", saved: 1, due: "2026-02-01"), today: "2026-01-06"))
        XCTAssertNil(MoneyVisuals.paceFraction(goal: goal("c", saved: 1, made: "2026-02-01", due: "2026-01-01"), today: "2026-01-06"))
        XCTAssertNil(MoneyVisuals.paceGap(goal: goal("d", saved: 1), today: "2026-01-06"))
    }

    // MARK: Tiles

    func testTopThreeCategoriesOfThisCalendarMonth() {
        func spend(_ id: String, _ category: String, _ tenge: Int64, _ date: String) -> FinanceRecord {
            FinanceRecord(id: id, kind: "expense", title: id, amountMinor: tenge * 100, date: date, category: category)
        }
        let s = state([
            spend("1", "Продукты", 30_000, "2026-11-03"),
            spend("2", "Кафе", 12_000, "2026-11-04"),
            spend("3", "Транспорт", 8_000, "2026-11-05"),
            spend("4", "Кино", 2_000, "2026-11-06"),
            spend("5", "Покупки", 90_000, "2026-10-30"),
        ])
        let top = MoneyVisuals.topCategories(s, today: "2026-11-19")
        XCTAssertEqual(top.map(\.name), ["Продукты", "Кафе", "Транспорт"], "October and the fourth category stay out")
        XCTAssertEqual(top.first?.tenge, 30_000)
    }

    func testShortSumsForTheNarrowTile() {
        XCTAssertEqual(MoneyVisuals.short(48_400), "48 тыс.")
        XCTAssertEqual(MoneyVisuals.short(999_900), "999 тыс.")
        XCTAssertEqual(MoneyVisuals.short(1_250_000), "1,2 млн")
        XCTAssertEqual(MoneyVisuals.short(2_000_000), "2 млн")
    }

    #if DEBUG
    /// The demo carries the sketches' numbers, so one calculation is checked from the accounts to the sum for a day.
    func testTheSketchNumbers() throws {
        let today = "2026-12-18"
        let demo = MoneyDemo.state(today: today)
        let s = try FinanceBudgeting.snapshot(demo, today: today)
        XCTAssertEqual(s.freeMinor, 186_400_00)
        XCTAssertEqual(s.unpaidPaymentsMinor, 5_990_00)
        XCTAssertEqual(s.daysLeft, 14)
        XCTAssertEqual(s.perDayMinor.map { ($0 + 50) / 100 }, 12_886)
        XCTAssertEqual(s.setAside.totalMinor, 320_000_00)
        XCTAssertEqual(s.setAside.waiting.map(\.minor), [20_000_00])
        let sums = FinanceBudgeting.ledgerTotals(FinanceBudgeting.ledger(demo, filter: LedgerFilter(month: "2026-12")))
        XCTAssertEqual(sums.incomeMinor, 90_850_00)
        XCTAssertEqual(sums.expenseMinor, 62_670_00)
    }
    #endif
}
