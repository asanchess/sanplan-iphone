import XCTest
@testable import SanPlan

/// Calendar marks of a day and «Восстановить серию».
final class HabitCalendarTests: XCTestCase {
    private let water = Habit(id: "water1234", title: "Вода", createdDay: "2026-11-01")
    private let reading = Habit(id: "read12345", title: "Чтение", createdDay: "2026-11-01")
    private let weekly = Habit(id: "gym123456", title: "Зал", schedule: .timesPerWeek(2), createdDay: "2026-11-01")

    func testDayMark() {
        let marks = ["water1234": ["2026-11-27": 1, "2026-11-26": 1], "read12345": ["2026-11-26": 1]]
        func mark(_ day: String, _ habits: [Habit], freezes: [String: Set<String>] = [:]) -> HabitDayMark {
            HabitEngine.dayMark(habits: habits, day: day, marks: marks, freezes: freezes, context: .empty)
        }
        XCTAssertEqual(mark("2026-11-26", [water, reading]), .done)
        XCTAssertEqual(mark("2026-11-27", [water, reading]), .part)
        XCTAssertEqual(mark("2026-11-25", [water, reading]), .missed)
        XCTAssertEqual(mark("2026-11-27", [water, reading], freezes: ["read12345": ["2026-11-27"]]), .restored)
        XCTAssertEqual(mark("2026-10-20", [water, reading]), .free, "before the habits existed")
        XCTAssertEqual(mark("2026-11-27", [reading]), .missed, "filter on one habit")
        XCTAssertEqual(mark("2026-11-27", [water]), .done)
    }

    func testRestoreOnlyYesterdayOrTheDayBeforeAndThreeAMonth() {
        let today = "2026-11-28"
        func can(_ day: String, marks: [String: Int] = [:], frozen: Set<String> = [], habit: Habit? = nil) -> Bool {
            HabitEngine.canRestore(habit ?? reading, day: day, today: today, marks: marks, frozen: frozen, context: .empty)
        }
        XCTAssertTrue(can("2026-11-27"))
        XCTAssertTrue(can("2026-11-26"))
        XCTAssertFalse(can("2026-11-25"), "too old")
        XCTAssertFalse(can(today), "today can still be done")
        XCTAssertFalse(can("2026-11-27", marks: ["2026-11-27": 1]), "already done")
        XCTAssertFalse(can("2026-11-27", frozen: ["2026-11-27"]), "already restored")
        XCTAssertFalse(can("2026-11-27", frozen: ["2026-11-03", "2026-11-10", "2026-11-17"]), "three in November")
        XCTAssertTrue(can("2026-11-27", frozen: ["2026-10-03", "2026-10-10", "2026-10-17"]), "October does not count")
        XCTAssertFalse(can("2026-11-27", habit: weekly), "weekly habits count weeks")
        XCTAssertEqual(HabitEngine.restoresLeft(month: "2026-11", frozen: ["2026-11-03", "2026-10-30"]), 2)
    }

    func testRestoredDayKeepsTheStreak() {
        let marks = ["2026-11-25": 1, "2026-11-26": 1, "2026-11-28": 1]
        XCTAssertEqual(HabitEngine.streak(reading, today: "2026-11-28", marks: marks, context: .empty).count, 1)
        XCTAssertEqual(HabitEngine.streak(reading, today: "2026-11-28", marks: marks, context: .empty,
                                          frozen: ["2026-11-27"]).count, 4)
    }

    func testFreezesRoundTripThroughRecords() throws {
        let records = HabitCloud.records(habits: [reading], marks: [:],
                                         freezes: ["read12345": ["2026-11-27", "2026-10-30", "2026-11-26"]], streak: .standard)
        let frozen = records.filter { $0.id.hasPrefix("f-") }
        XCTAssertEqual(Set(frozen.map(\.id)), ["f-read12345-202611", "f-read12345-202610"])
        XCTAssertEqual(frozen.first { $0.id == "f-read12345-202611" }?.payload.days, ["2026-11-26", "2026-11-27"])
        // The web writes the same shape: {kind:'freezes', habitId, month, days}.
        let web = #"{"kind":"freezes","habitId":"read12345","month":"2026-11","days":["2026-11-26"]}"#
        let decoded = try JSONDecoder().decode(HabitPayload.self, from: Data(web.utf8))
        XCTAssertEqual(decoded.kind, .freezes)
        XCTAssertEqual(decoded.days, ["2026-11-26"])
    }

    @MainActor
    func testStoreRestoresAndKeepsItLocally() {
        let defaults = UserDefaults(suiteName: "habit-calendar-\(UUID().uuidString)")!
        let store = HabitStore(defaults: defaults, keyPrefix: "t", owner: .device)
        store.add(reading)
        XCTAssertTrue(store.restore(reading, on: "2026-11-27", today: "2026-11-28"))
        XCTAssertFalse(store.restore(reading, on: "2026-11-27", today: "2026-11-28"), "once")
        XCTAssertTrue(store.isFrozen(reading, on: "2026-11-27"))
        XCTAssertEqual(store.dayMark("2026-11-27"), .restored)
        XCTAssertEqual(store.activityDays(from: "2026-11-01", to: "2026-11-30"), [], "a restore is not activity")
        let reloaded = HabitStore(defaults: defaults, keyPrefix: "t", owner: .device)
        XCTAssertTrue(reloaded.isFrozen(reading, on: "2026-11-27"))
        XCTAssertFalse(HabitStore(defaults: defaults, keyPrefix: "t", owner: .none).restore(reading, on: "2026-11-26", today: "2026-11-28"))
    }
}
