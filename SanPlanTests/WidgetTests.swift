import SwiftUI
import XCTest
@testable import SanPlan

/// The Home Screen widgets: what the app leaves for them, the marks that come back, the words, and pictures of the three.
@MainActor
final class WidgetTests: XCTestCase {
    private let today = "2026-12-24"
    private var shelf: WidgetShelf!
    private var now: Date { at("09:00") }

    override func setUp() async throws {
        shelf = WidgetShelf(folder: FileManager.default.temporaryDirectory.appendingPathComponent("widget-\(UUID().uuidString)", isDirectory: true))
    }

    override func tearDown() async throws { shelf.clear() }

    private func at(_ time: String, day: String = "2026-12-24") -> Date {
        Date(timeIntervalSince1970: Double(PlanDomain.zonedEpoch(dateStr: day, timeStr: time, timeZone: PlanDomain.defaultTimeZone)!) / 1000)
    }

    private func habit(_ id: String, _ title: String, amount: Int = 0, target: Int = 1, isAuto: Bool = false) -> WidgetDay.Habit {
        .init(id: id, title: title, symbol: "repeat", tint: "violet", amount: amount, target: target, isAuto: isAuto)
    }

    private func day(plans: [WidgetDay.Plan] = [], total: Int = 0, habits: [WidgetDay.Habit] = []) -> WidgetDay {
        WidgetDay(day: today, start: at("00:00"), end: at("00:00", day: "2026-12-25"), plansDone: 0, plansTotal: total, plans: plans, habits: habits)
    }

    private func habitStore(_ habits: [Habit]) -> HabitStore {
        let store = HabitStore(defaults: UserDefaults(suiteName: "widget-\(UUID().uuidString)")!, owner: .device)
        habits.forEach { store.add($0) }
        return store
    }

    private func planStore(_ plans: [PlanItem]) -> PlanStore {
        let store = PlanStore(client: APIClient(baseURL: URL(string: "https://example.test")!), onUnauthorized: {})
        store.plans = plans
        return store
    }

    // MARK: Слова и порядок

    func testNearest() {
        let call = WidgetDay.Plan(title: "Созвон", start: at("08:30"), end: at("09:30"), isTask: false)
        let doctor = WidgetDay.Plan(title: "Врач", start: at("12:00"), end: at("13:00"), isTask: false)
        let bill = WidgetDay.Plan(title: "Счёт", start: at("08:00"), end: nil, isTask: true)
        let bread = WidgetDay.Plan(title: "Хлеб", start: nil, end: nil, isTask: true)
        let all = day(plans: [bill, call, doctor, bread])
        XCTAssertEqual(all.nearest(at: now)?.title, "Созвон", "still on")
        XCTAssertEqual(all.nearest(at: at("09:30"))?.title, "Врач")
        XCTAssertEqual(all.nearest(at: at("13:00"))?.title, "Хлеб")
        XCTAssertEqual(day(plans: [bill, doctor]).nearest(at: at("13:00"))?.title, "Счёт", "a task stays open")
        XCTAssertNil(day(plans: [doctor]).nearest(at: at("13:00")))
    }

    func testPhrase() {
        let soon = WidgetDay.Plan(title: "Созвон", start: at("09:40"), end: at("10:00"), isTask: false)
        let later = WidgetDay.Plan(title: "Врач", start: at("12:00"), end: at("13:00"), isTask: false)
        let gym = habit("a", "Зарядка"), read = habit("b", "Чтение"), water = habit("c", "ЛФК"), done = habit("d", "Вода", amount: 1)
        func said(_ day: WidgetDay) -> String { day.phrase(at: now).text }
        XCTAssertEqual(said(day(plans: [soon], habits: [gym])), "Скоро: Созвон")
        XCTAssertEqual(said(day(plans: [later], habits: [gym, done])), "Осталось: зарядка")
        XCTAssertEqual(said(day(habits: [gym, water])), "Осталось: зарядка, ЛФК")
        XCTAssertEqual(said(day(habits: [gym, read, water])), "Осталось привычек: 3")
        XCTAssertEqual(said(day(plans: [later], habits: [done])), "Дальше: Врач")
        XCTAssertEqual(said(day(habits: [done])), "На сегодня всё")
        XCTAssertTrue(day(habits: [done]).phrase(at: now).isDone)
        XCTAssertEqual(said(day()), "На сегодня пусто")
        XCTAssertEqual(DeepLinks.link(for: URL(string: day(plans: [later]).phrase(at: now).link)!), .plansDay(today))
    }

    func testTappedRowStaysOnItsPlace() throws {
        let four = [habit("a", "1", amount: 1), habit("b", "2"), habit("c", "3", amount: 1), habit("d", "4")]
        func shown(_ after: TimeInterval) -> [String]? { shelf.current()?.days[0].shownHabits(at: now.addingTimeInterval(after)).map(\.id) }
        try shelf.write(WidgetSnapshot(days: [day(habits: four)], skin: "base"))
        XCTAssertEqual(shown(0), ["a", "b", "c"])
        try shelf.tap(habit: "b", day: today, now: now)
        XCTAssertEqual(shown(1), ["a", "b", "c"], "a second tap must find the same row")
        XCTAssertEqual(shelf.current()?.changes(after: now).first, now.addingTimeInterval(WidgetDay.hold))
        XCTAssertEqual(shown(WidgetDay.hold), ["d"])
        try shelf.tap(habit: "d", day: today, now: now.addingTimeInterval(20))
        XCTAssertEqual(shown(21), ["d"])
        XCTAssertEqual(shown(60), ["a", "b", "c"], "all done")
        XCTAssertEqual(day().shownHabits(at: now), [])
    }

    func testEntriesTurnOverPlansAndDays() {
        let plan = WidgetDay.Plan(title: "Врач", start: at("12:00"), end: at("13:00"), isTask: false)
        let snapshot = WidgetSnapshot(days: [day(plans: [plan])], skin: "base")
        XCTAssertEqual(snapshot.changes(after: now), [at("10:00"), at("11:00"), at("12:00"), at("13:00"), at("00:00", day: "2026-12-25")])
        XCTAssertNotNil(snapshot.day(at: now))
        XCTAssertNil(snapshot.day(at: at("00:00", day: "2026-12-25")), "the days have run out")
    }

    // MARK: Отметки

    func testTapsAreShownAtOnceAndWaitForTheApp() throws {
        try shelf.write(WidgetSnapshot(days: [day(habits: [habit("water", "Вода", amount: 1, target: 3), habit("gym", "Зал", isAuto: true)])], skin: "base"))
        for step in 0..<3 { try shelf.tap(habit: "water", day: today, now: now.addingTimeInterval(Double(step))) }
        XCTAssertEqual(shelf.taps().map(\.tap.amount), [2, 3, 2], "to the goal, then the last one back")
        try shelf.tap(habit: "gym", day: today)
        try shelf.tap(habit: "nobody", day: today)
        XCTAssertEqual(shelf.taps().count, 3, "a mark by rule and a deleted habit take no taps")
        XCTAssertEqual(shelf.current()?.days[0].habits[0].amount, 2)
        XCTAssertEqual(shelf.read()?.days[0].habits[0].amount, 1, "the app's own copy is untouched")
    }

    func testTheAppTakesTapsIn() throws {
        let water = Habit(id: "water1234", title: "Вода", target: HabitTarget(amount: 3), createdDay: "2026-11-01")
        let reading = Habit(id: "read12345", title: "Чтение", createdDay: "2026-11-01")
        try shelf.write(WidgetSnapshot(days: [day(habits: [habit(water.id, "Вода", target: 3), habit(reading.id, "Чтение"), habit("gone", "Старая")])], skin: "base"))
        for (step, id) in [water.id, reading.id, "gone"].enumerated() { try shelf.tap(habit: id, day: today, now: now.addingTimeInterval(Double(step))) }

        WidgetBridge.takeTaps(into: habitStore([]), from: shelf)
        XCTAssertEqual(shelf.taps().count, 3, "the habits are still being read: the marks wait")

        let store = habitStore([water, reading])
        store.setAmount(water, on: today, amount: 1)
        WidgetBridge.takeTaps(into: store, from: shelf)
        XCTAssertEqual(store.amount(water, on: today), 2, "one more glass, whatever the widget knew")
        XCTAssertEqual(store.amount(reading, on: today), 1)
        XCTAssertEqual(shelf.taps().count, 0)
        XCTAssertEqual(shelf.current()?.days[0].habits.map(\.amount), [1, 1, 1], "the widget does not go back")

        WidgetBridge.takeTaps(into: store, from: shelf)
        XCTAssertEqual(store.amount(water, on: today), 2, "once")

        // Taken back, marked again and taken back before the app was opened.
        for step in 3..<6 { try shelf.tap(habit: reading.id, day: today, now: now.addingTimeInterval(Double(step))) }
        WidgetBridge.takeTaps(into: store, from: shelf)
        XCTAssertEqual(store.amount(reading, on: today), 0)
        XCTAssertEqual(shelf.current()?.days[0].habits[1].amount, 0)
    }

    // MARK: Снимок дня

    func testPublish() {
        let plans = planStore([
            PlanItem(id: "call", title: "Созвон", date: today, time: "10:00", durationMinutes: 30),
            PlanItem(id: "bread", kind: "task", title: "Хлеб", date: today, durationMinutes: nil),
            PlanItem(id: "bill", kind: "task", title: "Счёт", date: today, time: "08:00", durationMinutes: nil, completed: true),
            PlanItem(id: "someday", kind: "task", title: "Когда-нибудь", durationMinutes: nil),
            PlanItem(id: "doctor", title: "Врач", date: "2026-12-25", time: "10:00", durationMinutes: 60),
        ])
        let reading = Habit(id: "read12345", title: "Чтение", createdDay: "2026-11-01")
        let store = habitStore([reading])
        store.setAmount(reading, on: today, amount: 1)
        WidgetBridge.publish(plans: plans, habits: store, showsPlans: true, skin: "base", to: shelf, now: now)

        let days = shelf.read()?.days ?? []
        XCTAssertEqual(days.map(\.day), [today, "2026-12-25", "2026-12-26"])
        XCTAssertEqual(days.first?.plans, [.init(title: "Созвон", start: at("10:00"), end: at("10:30"), isTask: false),
                                           .init(title: "Хлеб", start: nil, end: nil, isTask: true)])
        XCTAssertEqual(days.first.map { [$0.plansDone, $0.plansTotal, $0.habitsDone, $0.habits.count] }, [1, 2, 1, 1])
        XCTAssertEqual(days.dropFirst().first?.plans.map(\.title), ["Врач"])
        XCTAssertEqual(days.dropFirst().first?.habitsDone, 0)
        XCTAssertNotNil(UIImage(contentsOfFile: shelf.petURL(.think).path))
        XCTAssertNotNil(UIImage(contentsOfFile: shelf.petURL(.cheer).path))

        // Siri starts the app without the habits: the widget keeps the ones it had.
        WidgetBridge.publish(plans: plans, habits: habitStore([]), showsPlans: true, skin: "base", to: shelf, now: now)
        XCTAssertEqual(shelf.read()?.days.first?.habits.map(\.title), ["Чтение"])

        WidgetBridge.publish(plans: planStore([]), habits: store, showsPlans: true, skin: "base", to: shelf, now: now)
        XCTAssertEqual(shelf.read()?.days.first?.plans.count, 2, "plans that were not read yet are not an empty day")

        WidgetBridge.publish(plans: plans, habits: store, showsPlans: false, skin: "base", to: shelf, now: now)
        XCTAssertEqual(shelf.read()?.days.first?.plans, [], "the section is off")
    }

    func testLinks() {
        func link(_ text: String) -> DeepLink? { DeepLinks.link(for: URL(string: text)!) }
        XCTAssertEqual(link("arna://today"), .today)
        XCTAssertEqual(link("arna://habits"), .habits)
        XCTAssertEqual(link("arna://plans?day=2026-12-24"), .plansDay("2026-12-24"))
        XCTAssertEqual(link("arna://plans?day=2026-99-99"), .plansAll)
        XCTAssertEqual(link("arna://plans"), .plansAll)
        XCTAssertNil(link("arna://money"))
    }

    func testSiriNamesTheDay() {
        func when(_ date: String?, _ time: String?) -> String { PlanVoice.when(PlanItem(title: "Врач", date: date, time: time), today: today) }
        XCTAssertEqual(when("2026-12-25", "10:00"), "завтра, 10:00")
        XCTAssertEqual(when(today, nil), "сегодня")
        XCTAssertEqual(when("2026-12-31", "18:30"), "31 декабря, 18:30")
        XCTAssertEqual(when(nil, nil), "без даты")
    }

    // MARK: Снимки

    /// The three widgets and Siri's card at the sizes of the owner's phone; looked at in the build's attachments.
    func testPictures() throws {
        let sample = WidgetDay.sample()
        var busy = sample
        busy.habits[0] = .init(id: "1", title: "Вода", symbol: "drop", tint: "blue", amount: 5, target: 8, isAuto: false)
        busy.habits.append(.init(id: "4", title: "Лечь до полуночи", symbol: "moon", tint: "rose", amount: 0, target: 1, isAuto: false))
        busy.plans = [.init(title: "Стоматолог на Абая, взять снимки", start: Date().addingTimeInterval(4 * 3600), end: nil, isTask: true)]
        busy.plansTotal = 12
        busy.plansDone = 10
        for skin in ["base", "naruto", "ichigo"] {
            shelf.clear()
            WidgetBridge.publish(plans: planStore([PlanItem(title: "Врач", date: today, time: "10:00")]), habits: habitStore([]), showsPlans: true,
                                 skin: skin, to: shelf, now: now)
            let pet = try XCTUnwrap(UIImage(contentsOfFile: shelf.petURL(skin == "naruto" ? .cheer : .think).path))
            try keep(PetWidgetView(phrase: skin == "base" ? "Осталось: зарядка" : skin == "naruto" ? "На сегодня всё" : "Скоро: Стоматолог на Абая, взять снимки",
                                   pet: Image(uiImage: pet)), 170, "pet-\(skin)")
        }
        try keep(TodayWidgetView(day: sample, now: Date()), 364, "today")
        try keep(TodayWidgetView(day: busy, now: Date()), 364, "today-busy")
        try keep(HabitsWidgetView(day: sample, now: Date()), 170, "habits")
        try keep(HabitsWidgetView(day: busy, now: Date()), 170, "habits-busy")
        try keep(WidgetNote(text: "Откройте A-san: здесь появится ваш день"), 170, "note")
        try keep(PlanAddedCard(title: "Врач", when: "завтра, 10:00", day: today), 364, "siri", height: 90)
    }

    private func keep(_ view: some View, _ width: CGFloat, _ name: String, height: CGFloat = 170) throws {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height).background(WidgetGlass())
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous)).environment(\.colorScheme, .dark))
        renderer.scale = 3
        let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        attachment.name = "widget-\(name)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
