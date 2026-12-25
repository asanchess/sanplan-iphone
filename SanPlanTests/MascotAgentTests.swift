import CryptoKit
import XCTest
@testable import SanPlan

/// The mascot's cards: what of the server's reply is shown, what is saved and undone, and what leaves the phone.
@MainActor
final class MascotAgentTests: XCTestCase {
    private func day(_ shift: Int) -> String { PlanDomain.addDays(dateStr: PlanDomain.today(), days: shift) }

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func makeClient() -> APIClient {
        PlanStubURLProtocol.reset()
        addTeardownBlock { PlanStubURLProtocol.reset() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PlanStubURLProtocol.self]
        return APIClient(baseURL: URL(string: "https://example.test")!, session: URLSession(configuration: configuration))
    }

    private func makeStores(_ client: APIClient) -> MascotStores {
        let plans = PlanStore(client: client, onUnauthorized: {})
        plans.plans = [
            PlanItem(id: "demo-gym", kind: "event", title: "Тренировка", date: day(1), time: "19:00"),
            PlanItem(id: "call", kind: "event", title: "Созвон", date: day(1), time: "10:00"),
            PlanItem(id: "shop", kind: "task", title: "Купить подарок", date: day(2)),
        ]
        let notes = NotesStore(baseDirectory: folder())
        notes.attach(account: "a@example.com", key: SymmetricKey(size: .bits256), transport: nil)
        let settings = VaultCollection<SettingsPayload>(collection: "settings", policy: .newest, idPrefix: "s", baseDirectory: folder())
        settings.attach(account: "a@example.com", key: SymmetricKey(size: .bits256), transport: nil)
        let icons = IconStore()
        icons.attach(collection: settings)
        return MascotStores(
            ask: { AskData(today: PlanDomain.today()) },
            plans: plans,
            workouts: WorkoutStore(restAlarm: RestAlarmCoordinator(service: FakeRestAlarmService()), baseDirectory: folder(), owner: .device),
            notes: notes,
            habits: HabitStore(defaults: UserDefaults(suiteName: "mascot-habits-\(UUID().uuidString)")!, owner: .device),
            goals: GoalStore(defaults: UserDefaults(suiteName: "mascot-goals-\(UUID().uuidString)")!, owner: .device),
            icons: icons
        )
    }

    private func reply(_ card: String) -> PlanStubURLProtocol.Reply {
        .json(200, #"{"kind":"act","text":"Вот карточка.","cards":[\#(card)],"choices":[],"sources":[]}"#)
    }

    private func dentist(time: String, reminders: String) -> String {
        #"{"do":"create_plan","title":"Стоматолог","kind":"event","date":"\#(day(2))","time":"\#(time)","durationMinutes":null,"reminders":\#(reminders),"icons":[]}"#
    }

    // MARK: Reading and checking

    /// The demo answers are in the server's own JSON, one for every card.
    func testEveryCardIsReadCheckedAndSentBackTheSame() throws {
        let stores = makeStores(makeClient())
        var seen: Set<String> = []
        for answer in MascotDemo.answers(stores) {
            let reply = try JSONDecoder().decode(MascotReply.self, from: Data(answer.json.utf8))
            XCTAssertFalse(reply.lostCards, answer.word)
            for card in reply.cards {
                seen.insert(card.action)
                XCTAssertNotNil(card.checked(by: stores), answer.word)
                let back = try JSONDecoder().decode(MascotCard.self, from: try JSONEncoder().encode(card))
                XCTAssertEqual(back, card, answer.word)
            }
        }
        XCTAssertEqual(seen, ["create_plan", "create_habit", "create_goal", "create_note", "add_exercise", "make_program",
                              "change", "delete", "swap", "balance", "choose"])
        let advice = try MascotDemo.reply("Какой отдых нужен?", stores: stores)
        XCTAssertEqual(advice.sources.count, 2)
        XCTAssertNotNil(advice.disputed)
    }

    func testAnUnknownOrBrokenCardIsLeftOutAndTheWordsStay() throws {
        let json = #"{"text":"Слова","cards":[{"do":"fly"},{"do":"create_plan","title":"Без дня"},{"do":"create_note","text":"Хлеб"}],"choices":["Да",5]}"#
        let reply = try JSONDecoder().decode(MascotReply.self, from: Data(json.utf8))
        XCTAssertEqual(reply.text, "Слова")
        XCTAssertEqual(reply.cards, [.note(.init(text: "Хлеб"))])
        XCTAssertTrue(reply.lostCards)
        XCTAssertEqual(reply.choices, ["Да"])
        XCTAssertTrue(reply.sources.isEmpty)
    }

    func testThePhoneChecksTheFieldsItself() {
        let stores = makeStores(makeClient())
        let good = MascotCard.NewPlan(title: "Стоматолог", kind: "event", date: day(1), time: "09:00", icons: [.init(name: "Нет такой", symbol: "no.such.picture")])
        guard case .plan(let shown)? = MascotCard.plan(good).checked(by: stores) else { return XCTFail("A good plan is not shown") }
        XCTAssertTrue(shown.icons.isEmpty)
        XCTAssertEqual(shown.reminders, SectionPrefs.newPlanOffsets(), "The card shows the reminders it will save")

        let edits: [(inout MascotCard.NewPlan) -> Void] = [
            { $0.title = "  " }, { $0.date = "2026-02-30" }, { $0.date = "завтра" }, { $0.time = "25:00" }, { $0.durationMinutes = 0 }, { $0.reminders = [-5] },
        ]
        for (index, edit) in edits.enumerated() {
            var bad = good
            edit(&bad)
            XCTAssertNil(MascotCard.plan(bad).checked(by: stores), "\(index)")
        }
        XCTAssertNil(MascotCard.goal(.init(title: "Накопить", sphere: "money", progress: "steps", steps: ["Первый"], icons: [])).checked(by: stores))
        XCTAssertNil(MascotCard.exercise(.init(exercise: "Жим луны", main: [], also: [], how: [], wrong: [], weekday: 1, sets: 3, reps: 10, rest: 90)).checked(by: stores))
        XCTAssertNil(MascotCard.delete(.init(record: .init(type: .plan, id: "nobody", title: "Чужой"))).checked(by: stores))

        // The name on the card is the record's own, whatever the reply calls it.
        guard case .delete(let removal)? = MascotCard.delete(.init(record: .init(type: .plan, id: "call", title: "Другое"))).checked(by: stores) else { return XCTFail("The record is there") }
        XCTAssertEqual(removal.record.title, "Созвон")
    }

    // MARK: What is sent

    func testMoneyAndGoogleEventsAreNotSent() throws {
        let stores = makeStores(makeClient())
        var google = PlanItem(id: "g", kind: "event", title: "Событие Гугла", date: day(1), time: "12:00")
        google.source = "google"
        stores.plans.plans += [google, PlanItem(id: "old", kind: "task", title: "Давний план", date: day(-30))]
        stores.goals.add(Goal(title: "Накопить на машину", createdDay: day(0), kind: .money(target: 5_000_000, savingsGoalId: nil)))
        stores.goals.add(Goal(title: "Закрыть кредит", sphereId: "money", createdDay: day(0), kind: .milestones([GoalMilestone(title: "Первый взнос")])))
        stores.goals.add(Goal(title: "Выучить казахский", sphereId: "growth", createdDay: day(0), kind: .milestones([GoalMilestone(title: "Учебник")])))
        stores.habits.add(Habit(title: "Без кофе навынос", rule: .noSpend(category: "Кафе и рестораны"), createdDay: day(0)))
        stores.habits.add(Habit(title: "Пить воду", createdDay: day(0)))
        XCTAssertNotNil(stores.notes.create(text: "Рецепт плова\nРис"))

        let request = MascotRequest(messages: [.init(role: "user", text: "Привет")], screen: "today", stores: stores)
        let body = String(decoding: try JSONEncoder().encode(request), as: UTF8.self)
        for leak in ["Событие Гугла", "Давний план", "Накопить на машину", "Закрыть кредит", "Без кофе навынос", "5000000"] {
            XCTAssertFalse(body.contains(leak), leak)
        }
        for known in ["Тренировка", "Выучить казахский", "Пить воду", "Рецепт плова"] {
            XCTAssertTrue(body.contains(known), known)
        }
    }

    func testOnlySetsThatWereDoneAreCounted() {
        let squat = WorkoutRecordExercise(name: "Приседания", sets: [WorkoutRecordSet(), WorkoutRecordSet(), WorkoutRecordSet(done: false)])
        let skipped = WorkoutRecordExercise(name: "Планка", sets: [WorkoutRecordSet(done: false)])
        let record = WorkoutRecord(startedAt: 0, endedAt: 1000, exercises: [squat, skipped])
        XCTAssertEqual(MascotRequest.done([record, record]), [.init(title: "Приседания", sets: 4)])
    }

    func testALongNoteKeepsItsEndAndItsPhotos() {
        let photo = NotePhotos.token("0a1b-2c")
        let end = "Последняя строка"
        let old = "Список\n\(photo)\n" + String(repeating: "молоко\n", count: 300) + end
        XCTAssertLessThanOrEqual(MascotRequest.noteStart(old).count, MascotRequest.noteLimit)

        let text = MascotRequest.noteText(old, edited: "Новый список")
        XCTAssertTrue(text.hasPrefix("Новый список\n\(photo)\nмолоко\n"))
        XCTAssertTrue(text.hasSuffix("\n" + end))
        XCTAssertEqual(MascotRequest.noteText(old, edited: text), text, "Checked again before saving")
        XCTAssertEqual(MascotRequest.noteText("Молоко", edited: "Молоко\nХлеб"), "Молоко\nХлеб")
    }

    // MARK: Saving and «Отменить»

    func testNewRecordsAreSavedWithTheirPictureAndTakenBack() async throws {
        let stores = makeStores(makeClient())
        let card = MascotCard.NewHabit(title: "Читать", days: [1, 3], amount: 30, unit: "минут", sphere: "growth", icons: [.init(name: "Книга", symbol: "book")])
        let habit = try await stores.save(.habit(card), id: "habit-new-1")
        let made = try XCTUnwrap(stores.habits.habits.first { $0.id == "habit-new-1" })
        XCTAssertEqual(made.schedule, .onWeekdays([1, 3]))
        XCTAssertEqual(made.target.amount, 30)
        XCTAssertEqual(stores.icons.choice(.habit("habit-new-1"))?.symbol, "book")
        let habitUndone = await habit.undo()
        XCTAssertNil(habitUndone)
        XCTAssertTrue(stores.habits.habits.isEmpty)
        XCTAssertNil(stores.icons.choice(.habit("habit-new-1")))

        let goal = try await stores.save(.goal(.init(title: "Жим 100", progress: "weight", target: 100, exercise: "Жим штанги лёжа", icons: [])), id: "goal-new-1")
        XCTAssertEqual(stores.goals.goals.map(\.kind), [.trainingWeight(exercise: "Жим штанги лёжа", target: 100)])
        let goalUndone = await goal.undo()
        XCTAssertNil(goalUndone)
        XCTAssertTrue(stores.goals.goals.isEmpty)
    }

    func testANoteIsChangedDeletedAndBroughtBack() async throws {
        let stores = makeStores(makeClient())
        let id = try XCTUnwrap(stores.notes.create(text: "Молоко"))
        let record = MascotCard.Target(type: .note, id: id, title: "Молоко")
        let change = MascotCard.Change(record: record, before: .init(text: "Молоко"), after: .init(text: "Молоко\nХлеб"))
        let changed = try await stores.save(.change(change), id: "unused")
        XCTAssertEqual(stores.notes.note(id)?.text, "Молоко\nХлеб")
        let unchanged = await changed.undo()
        XCTAssertNil(unchanged)
        XCTAssertEqual(stores.notes.note(id)?.text, "Молоко")

        let deleted = try await stores.save(.delete(.init(record: record)), id: "unused")
        XCTAssertTrue(stores.notes.notes.isEmpty)
        let restored = await deleted.undo()
        XCTAssertNil(restored)
        XCTAssertEqual(stores.notes.notes.map(\.text), ["Молоко"])
    }

    func testANewProgramKeepsKnownWeightsAndTheOldOneComesBack() async throws {
        let stores = makeStores(makeClient())
        let bench = WorkoutExercisePlan(name: "Жим гантелей лёжа", sets: 3, reps: 8, id: "bench", weightKg: 22)
        stores.workouts.setTrainingPlan(WorkoutTrainingPlan(days: [WorkoutDayPlan(weekday: 2, exercises: [bench], title: "Грудь")]))
        let before = stores.workouts.program.days
        let card = try XCTUnwrap(MascotDemo.reply("Собери мне программу", stores: stores).cards.first)

        let saved = try await stores.save(card, id: "unused")
        let days = stores.workouts.program.days
        XCTAssertEqual(days.map(\.weekday), [1, 3, 5])
        XCTAssertEqual(days.first?.exercises.first?.weightKg, 22)
        let undone = await saved.undo()
        XCTAssertNil(undone)
        XCTAssertEqual(stores.workouts.program.days, before)
    }

    func testASwapInTheGymLeavesTheProgramAlone() async throws {
        let stores = makeStores(makeClient())
        let planned = WorkoutDayPlan(weekday: 1, exercises: [
            WorkoutExercisePlan(name: "Жим штанги лёжа", sets: 3, reps: 8, id: "bench"),
            WorkoutExercisePlan(name: "Приседания", sets: 3, reps: 8, id: "squat"),
        ], title: "Верх")
        stores.workouts.setTrainingPlan(WorkoutTrainingPlan(days: [planned]))
        let program = stores.workouts.program.days
        let option = MascotCard.Swap.Option(name: "Отжимания", muscles: ["грудь"], needs: ["свой вес"])
        let swap = MascotCard.Swap(from: "Жим штанги лёжа", main: ["грудь"], options: [option])
        XCTAssertEqual(stores.place(of: swap), .program)
        func names() -> [String] { stores.workouts.activeSession?.exercises.map { $0.title ?? $0.name } ?? [] }

        stores.workouts.startWorkout(day: planned)
        XCTAssertEqual(stores.place(of: swap), .workout(index: 0))
        let saved = try stores.take(option, for: swap)
        XCTAssertEqual(names(), ["Отжимания", "Приседания"])
        XCTAssertEqual(stores.workouts.program.days, program)
        let undone = await saved.undo()
        XCTAssertNil(undone)
        XCTAssertEqual(names(), ["Жим штанги лёжа", "Приседания"])
    }

    // MARK: The talk

    func testMoneyIsAnsweredOnThePhoneAndNeverSent() async {
        let client = makeClient(), chat = MascotChat(tab: .money, stores: makeStores(client), client: client)
        await chat.send("Сколько у меня денег?")
        XCTAssertEqual(chat.answer?.onPhone, true)
        XCTAssertTrue(PlanStubURLProtocol.requests.isEmpty)
        XCTAssertTrue(chat.messages.isEmpty, "Nor is it told with the next question")
    }

    func testACorrectionStaysTheSameCard() async throws {
        let client = makeClient(), chat = MascotChat(tab: .plans, stores: makeStores(client), client: client)
        PlanStubURLProtocol.stub("POST", "/api/mascot/chat", reply(dentist(time: "09:00", reminders: "[30]")))
        await chat.send("Запиши к стоматологу на 9")
        let first = try XCTUnwrap(chat.items.first)

        PlanStubURLProtocol.stub("POST", "/api/mascot/chat", reply(dentist(time: "12:00", reminders: "null")))
        await chat.send("Нет, в 12")
        XCTAssertEqual(chat.items.map(\.id), [first.id])
        guard case .plan(let plan)? = chat.items.first?.card else { return XCTFail("The card is gone") }
        XCTAssertEqual(plan.time, "12:00")
        XCTAssertEqual(plan.reminders, [30], "The time says nothing about the reminders")

        let talk = PlanStubURLProtocol.calls(to: "/api/mascot/chat").last?.json["messages"] as? [[String: Any]]
        XCTAssertEqual(talk?.map { $0["role"] as? String }, ["user", "mascot", "user"])
        XCTAssertEqual((talk?[1]["cards"] as? [[String: Any]])?.first?["title"] as? String, "Стоматолог")

        chat.close(first.id)
        XCTAssertTrue(chat.items.isEmpty)
        XCTAssertTrue(PlanStubURLProtocol.calls(to: "/api/plans/save").isEmpty, "Nothing is saved without «Создать»")
    }

    func testAnOverlappingPlanIsSavedOnlyByTheSecondTap() async throws {
        let client = makeClient(), stores = makeStores(client), chat = MascotChat(tab: .plans, stores: stores, client: client)
        PlanStubURLProtocol.stub("POST", "/api/mascot/chat", reply(dentist(time: "09:00", reminders: "[30]")))
        await chat.send("Запиши к стоматологу на 9")
        let item = try XCTUnwrap(chat.items.first)

        PlanStubURLProtocol.stub("POST", "/api/plans/save", .json(200, #"{"results":[{"id":"x","status":"refused","message":"Обнаружено пересечение"}]}"#))
        await chat.save(item.id)
        XCTAssertEqual(chat.items.first?.overlaps, true)
        XCTAssertNotNil(chat.items.first?.error)
        XCTAssertNil(stores.plans.errorMessage, "The card says it, «Планы» do not repeat it")

        PlanStubURLProtocol.stub("POST", "/api/plans/save", .json(200, #"{"results":[{"id":"x","status":"saved"}]}"#))
        await chat.save(item.id)
        XCTAssertTrue(chat.items.isEmpty)
        XCTAssertEqual(chat.done.map(\.saved.text), ["План создан"])
        XCTAssertEqual(PlanStubURLProtocol.calls(to: "/api/plans/save").map { $0.json["keepConflicts"] as? Bool }, [false, true])
    }

    func testAFailedQuestionIsNotDraggedAlong() async {
        let client = makeClient(), chat = MascotChat(tab: .plans, stores: makeStores(client), client: client)
        PlanStubURLProtocol.stub("POST", "/api/mascot/chat", .json(429, #"{"message":"На сегодня хватит."}"#))
        await chat.send("Создай план")
        XCTAssertEqual(chat.answer?.text, "На сегодня хватит.")
        XCTAssertTrue(chat.messages.isEmpty)
    }
}
