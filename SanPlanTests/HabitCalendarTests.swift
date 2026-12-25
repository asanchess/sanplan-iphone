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

    @MainActor
    private func makeStore(done days: [String]) -> HabitStore {
        let store = HabitStore(defaults: UserDefaults(suiteName: "habit-calendar-\(UUID().uuidString)")!, keyPrefix: "t", owner: .device)
        store.add(reading)
        for day in days { store.complete(reading, on: day) }
        return store
    }

    @MainActor
    func testStreakComesBackForOneMissAndForTwo() {
        let one = makeStore(done: ["2026-11-24", "2026-11-25", "2026-11-26"])
        XCTAssertEqual(one.restoreOffer(reading, on: "2026-11-27", today: "2026-11-28")?.streak, 4)
        XCTAssertNil(one.restoreOffer(reading, on: "2026-11-26", today: "2026-11-28"), "that day is done")
        one.restoreStreak(reading, on: "2026-11-27", today: "2026-11-28")
        XCTAssertEqual(one.streak(for: reading, today: "2026-11-28").count, 4)
        one.cancelRestore(reading, on: "2026-11-27", today: "2026-11-28")
        XCTAssertEqual(one.streak(for: reading, today: "2026-11-28").count, 0)
        XCTAssertEqual(one.restoresLeft(reading, month: "2026-11"), 3, "taken back")

        let two = makeStore(done: ["2026-11-23", "2026-11-24", "2026-11-25"])
        XCTAssertEqual(two.restoreOffer(reading, on: "2026-11-27", today: "2026-11-28")?.days.count, 2)
        two.restoreStreak(reading, on: "2026-11-27", today: "2026-11-28")
        XCTAssertEqual(two.streak(for: reading, today: "2026-11-28").count, 5)
        XCTAssertEqual(two.restoresLeft(reading, month: "2026-11"), 1)
        for day in ["2026-11-26", "2026-11-27"] {
            two.cancelRestore(reading, on: day, today: "2026-11-28")
            XCTAssertEqual(two.restoresLeft(reading, month: "2026-11"), 3, "one tap gave both days, one tap takes both back")
            XCTAssertEqual(two.streak(for: reading, today: "2026-11-28").count, 0)
            two.restoreStreak(reading, on: day, today: "2026-11-28")
            XCTAssertEqual(two.streak(for: reading, today: "2026-11-28").count, 5)
        }

        XCTAssertNil(makeStore(done: ["2026-11-20"]).restoreOffer(reading, on: "2026-11-27", today: "2026-11-28"), "no streak to bring back")
    }

    @MainActor
    func testDeletedHabitComesBackWithItsRestores() {
        let store = makeStore(done: ["2026-11-25", "2026-11-26"])
        store.restoreStreak(reading, on: "2026-11-27", today: "2026-11-28")
        store.deleteKeepingTrash(id: reading.id)
        XCTAssertFalse(store.isFrozen(reading, on: "2026-11-27"))
        store.restoreDeleted(id: "habit:" + reading.id)
        XCTAssertTrue(store.isFrozen(reading, on: "2026-11-27"))
    }
}

/// «Календарь»: what a day shows in the month and in the block under it.
@MainActor
final class CalendarScreenTests: XCTestCase {
    private let today = "2026-11-28" // Saturday
    private let reading = Habit(id: "read12345", title: "Чтение", createdDay: "2026-11-01")
    private let weekly = Habit(id: "gym123456", title: "Зал", schedule: .timesPerWeek(2), createdDay: "2026-11-01")

    private func data(plansOn: Bool = true) -> CalendarData {
        let habits = HabitStore(defaults: UserDefaults(suiteName: "calendar-\(UUID().uuidString)")!, keyPrefix: "t", owner: .device)
        habits.add(reading)
        habits.add(weekly)
        for day in ["2026-11-24", "2026-11-25", "2026-11-26"] { habits.complete(reading, on: day) }
        // Noon in Almaty.
        let start = Int64(HabitCalendar.date("2026-11-26")!.timeIntervalSince1970 * 1000) + 7 * 3_600_000
        let record = WorkoutRecord(id: "w1", startedAt: start, endedAt: start + 48 * 60_000, title: "Спина",
                                   exercises: [WorkoutRecordExercise(name: "Тяга", sets: [WorkoutRecordSet(weightKg: 40, reps: 8)])])
        let program = WorkoutTrainingPlan(version: 2, days: [
            WorkoutDayPlan(weekday: 1, exercises: [WorkoutExercisePlan(name: "Приседания", sets: 3, reps: 8, id: "squat")], title: "Ноги")
        ])
        return CalendarData(today: today, plans: [
            PlanItem(id: "a", kind: "task", title: "Письмо", date: "2026-11-26", completed: true),
            PlanItem(id: "b", kind: "task", title: "Посылка", date: "2026-11-27"),
            PlanItem(id: "c", kind: "task", title: "Оплата", date: "2026-11-27", completed: true),
            PlanItem(id: "d", kind: "event", title: "Врач", date: "2026-11-30", time: "10:00"),
            PlanItem(id: "e", kind: "task", title: "Удалён", date: "2026-11-30", alarmDeleted: true),
        ], records: [record], program: program, habits: habits, plansOn: plansOn)
    }

    func testMonthCountsEverySection() {
        let days = data().month(CalendarText.days(ofMonth: "2026-11"))
        XCTAssertEqual(days.count, 30)
        func day(_ n: Int) -> CalendarDay { days[n - 1] }

        XCTAssertEqual(day(26).dots(.all, today: today).map(\.section), [.plans, .habits, .workouts])
        XCTAssertTrue(day(26).isClosed(.all), "a habit without a set day does not spoil the star")
        XCTAssertEqual(day(26).dots(.workouts, today: today).map(\.section), [.workouts])

        XCTAssertEqual(day(27).tasksDone, 1)
        XCTAssertFalse(day(27).isClosed(.plans))
        XCTAssertEqual(day(27).habits, .missed)
        XCTAssertTrue(day(27).canRestore)
        XCTAssertFalse(day(28).canRestore)

        // Ahead: rings only, no habits; the Monday has the program's day and the event, not the deleted plan.
        XCTAssertEqual(day(30).dots(.all, today: today), [.init(section: .plans, isDone: false), .init(section: .workouts, isDone: false)])
        XCTAssertEqual(day(30).habits, .free)
        XCTAssertFalse(day(30).isClosed(.all))
    }

    func testSectionThatIsOffLeavesNothing() {
        let off = data(plansOn: false)
        XCTAssertEqual(off.month(["2026-11-26"])[0].dots(.all, today: today).map(\.section), [.workouts])
        XCTAssertEqual(off.card("2026-11-26", filter: .all).rows.map(\.id), ["w1"])
    }

    func testDayCard() {
        let done = data().card("2026-11-26", filter: .all)
        XCTAssertEqual(done.rows.map(\.value), ["1 из 1", "48 мин", "1 из 1"])
        XCTAssertEqual(done.missed, [])

        let missed = data().card("2026-11-27", filter: .all)
        XCTAssertEqual(missed.rows.first?.detail, "Не сделано: Посылка")
        XCTAssertEqual(missed.missed.map(\.title), ["Чтение"])
        XCTAssertEqual(missed.missed.first?.detail, "Снова 4 дня подряд. Осталось 3 из 3 в этом месяце")

        let ahead = data().card("2026-11-30", filter: .all)
        XCTAssertEqual(ahead.rows.map(\.title), ["Планы", "Ноги", "Привычки"])
        XCTAssertEqual(ahead.rows.first?.value, "1 событие")
        XCTAssertEqual([done, ahead, data().card(today, filter: .habits)].map { $0.rows.first { $0.id == "habits" }?.link }, [nil, nil, .habits],
                       "«Привычки» shows today only")
        XCTAssertEqual(data().card("2026-11-30", filter: .workouts).rows.map(\.link), [.workout])
    }

    func testWords() {
        XCTAssertEqual(CalendarText.month("2026-12"), "Декабрь 2026")
        XCTAssertEqual(CalendarText.title("2026-11-27", today: today), "Вчера, 27 ноября")
        XCTAssertEqual(CalendarText.title("2026-11-25", today: today), "Среда, 25 ноября")
        XCTAssertEqual(CalendarText.nextMonth("2026-12"), "2027-01")
        XCTAssertEqual(CalendarText.previousMonth("2026-01"), "2025-12")
        XCTAssertEqual(CalendarData.offer(streak: 5, cost: 2, left: 3), "Снова 5 дней подряд за 2 возврата. Осталось 3 из 3 в этом месяце")
    }

    func testLinkOfTheLiveActivity() {
        XCTAssertEqual(DeepLinks.link(for: URL(string: "arna://workout")!), .workout)
        XCTAssertNil(DeepLinks.link(for: URL(string: "arna://auth?code=1")!))
        XCTAssertNil(DeepLinks.link(for: URL(string: "https://workout")!))
    }
}
