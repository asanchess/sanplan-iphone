import Foundation

/// One thing the mascot offers to do. The server (cloud/mascot-agent.mjs) fills the fields, the phone checks them once
/// more and shows a card; only the owner's tap saves it (MascotSaving.swift), through the stores the usual editors use.
enum MascotCard: Equatable {
    struct Icon: Codable, Equatable {
        var name: String
        var symbol: String
    }

    struct NewPlan: Codable, Equatable {
        var title: String
        /// «event» or «task», like `PlanItem.kind`.
        var kind: String
        var date: String
        var time: String?
        var durationMinutes: Int?
        /// Minutes before the start; empty: no reminders.
        var reminders: [Int]?
        var icons: [Icon]
        var warning: String?
    }

    struct NewHabit: Codable, Equatable {
        var title: String
        /// Weekdays 1…7, or `timesPerWeek` on any days.
        var days: [Int]?
        var timesPerWeek: Int?
        var amount: Int
        var unit: String
        var sphere: String?
        var icons: [Icon]
    }

    struct NewGoal: Codable, Equatable {
        var title: String
        var sphere: String?
        var due: String?
        /// «steps», «workouts» or «weight».
        var progress: String
        var steps: [String]?
        var target: Double?
        var exercise: String?
        var icons: [Icon]
    }

    struct NewNote: Codable, Equatable {
        var text: String
    }

    struct NewExercise: Codable, Equatable {
        var exercise: String
        var main: [String]
        var also: [String]
        var how: [String]
        var wrong: [String]
        var weekday: Int
        var sets: Int
        var reps: Int
        var rest: Int
        /// The exercise is held or run, not repeated: `reps` are seconds or minutes.
        var seconds: Bool?
        var minutes: Bool?
        var bodyweight: Bool?
        var disputed: String?
    }

    struct NewProgram: Codable, Equatable {
        struct Exercise: Codable, Equatable {
            var name: String
            var main: [String]
            var sets: Int
            var reps: Int
            var rest: Int
            var seconds: Bool?
            var minutes: Bool?
            var bodyweight: Bool?
        }
        struct Day: Codable, Equatable {
            var weekday: Int
            var title: String
            var exercises: [Exercise]
        }
        var days: [Day]
        var balance: [Muscle]
    }

    /// A record of the person's own, by the id the phone has sent.
    struct Target: Codable, Equatable {
        enum Kind: String, Codable { case plan, habit, goal, note, exercise }
        var type: Kind
        var id: String
        var title: String
        var date: String?
        var time: String?
        var weekday: Int?
        /// Filled in by the phone: the reps of this exercise are seconds or minutes.
        var seconds: Bool?
        var minutes: Bool?
    }

    struct Fields: Codable, Equatable {
        var title: String?
        var date: String?
        var time: String?
        var durationMinutes: Int?
        var reminders: [Int]?
        var days: [Int]?
        var timesPerWeek: Int?
        var amount: Int?
        var due: String?
        var text: String?
        var weekday: Int?
        var sets: Int?
        var reps: Int?
        var rest: Int?
    }

    struct Change: Codable, Equatable {
        var record: Target
        var before: Fields
        var after: Fields
        var warning: String?
    }

    struct Removal: Codable, Equatable {
        var record: Target
    }

    struct Swap: Codable, Equatable {
        struct Option: Codable, Equatable {
            var name: String
            var muscles: [String]
            var needs: [String]
        }
        var from: String
        var main: [String]
        var options: [Option]
        /// What the exercise is called in the running workout.
        var inWorkout: String?
    }

    struct Muscle: Codable, Equatable {
        var muscle: String
        var group: String
        /// Halves: a helping muscle gets half a set.
        var sets: Double
        /// «мало», «средне» or «хорошо».
        var level: String
    }

    struct Balance: Codable, Equatable {
        var muscles: [Muscle]
        /// Exercises of one's own that the base does not know.
        var uncounted: [String]?
    }

    struct Choice: Codable, Equatable {
        var records: [Target]
    }

    case plan(NewPlan), habit(NewHabit), goal(NewGoal), note(NewNote)
    case exercise(NewExercise), program(NewProgram)
    case change(Change), delete(Removal)
    case swap(Swap), balance(Balance), choose(Choice)
}

// MARK: - The server's JSON: the fields of the action and its name in «do»

extension MascotCard: Codable {
    private enum Key: String, CodingKey { case action = "do" }

    var action: String {
        switch self {
        case .plan: return "create_plan"
        case .habit: return "create_habit"
        case .goal: return "create_goal"
        case .note: return "create_note"
        case .exercise: return "add_exercise"
        case .program: return "make_program"
        case .change: return "change"
        case .delete: return "delete"
        case .swap: return "swap"
        case .balance: return "balance"
        case .choose: return "choose"
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        switch try container.decode(String.self, forKey: .action) {
        case "create_plan": self = .plan(try NewPlan(from: decoder))
        case "create_habit": self = .habit(try NewHabit(from: decoder))
        case "create_goal": self = .goal(try NewGoal(from: decoder))
        case "create_note": self = .note(try NewNote(from: decoder))
        case "add_exercise": self = .exercise(try NewExercise(from: decoder))
        case "make_program": self = .program(try NewProgram(from: decoder))
        case "change": self = .change(try Change(from: decoder))
        case "delete": self = .delete(try Removal(from: decoder))
        case "swap": self = .swap(try Swap(from: decoder))
        case "balance": self = .balance(try Balance(from: decoder))
        case "choose": self = .choose(try Choice(from: decoder))
        default: throw DecodingError.dataCorruptedError(forKey: .action, in: container, debugDescription: "unknown action")
        }
    }

    func encode(to encoder: Encoder) throws {
        switch self {
        case .plan(let card): try card.encode(to: encoder)
        case .habit(let card): try card.encode(to: encoder)
        case .goal(let card): try card.encode(to: encoder)
        case .note(let card): try card.encode(to: encoder)
        case .exercise(let card): try card.encode(to: encoder)
        case .program(let card): try card.encode(to: encoder)
        case .change(let card): try card.encode(to: encoder)
        case .delete(let card): try card.encode(to: encoder)
        case .swap(let card): try card.encode(to: encoder)
        case .balance(let card): try card.encode(to: encoder)
        case .choose(let card): try card.encode(to: encoder)
        }
        // The same object: a second keyed container adds to it.
        var container = encoder.container(keyedBy: Key.self)
        try container.encode(action, forKey: .action)
    }
}

/// A paper behind the advice.
struct MascotSource: Codable, Equatable {
    var title: String
    var year: Int?
    var kind: String
    /// «высокая», «средняя» or «низкая».
    var strength: String
    var finding: String
    var url: String
}

/// What the server answers. A card this version does not know, or a broken one, is left out; the words still show.
struct MascotReply: Decodable {
    struct Exercise: Decodable, Equatable {
        var name: String
        var main: [String]
        var how: [String]
        var wrong: [String]
    }

    private struct Lossy<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    private enum Key: String, CodingKey { case text, cards, choices, sources, exercises, disputed }

    let text: String
    let cards: [MascotCard]
    /// Some of the cards could not be read.
    let lostCards: Bool
    let choices: [String]
    let sources: [MascotSource]
    let exercises: [Exercise]
    /// What the papers do not agree on.
    let disputed: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        func list<Value: Decodable>(_ type: Value.Type, _ key: Key) -> [Value?] {
            guard let read = try? container.decode([Lossy<Value>].self, forKey: key) else { return [] }
            return read.map(\.value)
        }
        text = try container.decode(String.self, forKey: .text)
        let read = list(MascotCard.self, .cards)
        let known = read.compactMap { $0 }
        cards = known
        lostCards = known.count < read.count
        choices = list(String.self, .choices).compactMap { $0 }
        sources = list(MascotSource.self, .sources).compactMap { $0 }
        exercises = list(Exercise.self, .exercises).compactMap { $0 }
        disputed = try? container.decode(String.self, forKey: .disputed)
    }
}

/// Everything the mascot may read and change. Money is not here: `ask` answers questions about it on the phone, and
/// nothing of that leaves it.
@MainActor
struct MascotStores {
    let ask: () -> AskData
    let plans: PlanStore
    let workouts: WorkoutStore
    let notes: NotesStore
    let habits: HabitStore
    let goals: GoalStore
    let icons: IconStore

    var today: String { PlanDomain.today(timeZone: plans.timeZone) }

    func exercise(_ id: String) -> (weekday: Int, plan: WorkoutExercisePlan)? {
        for day in workouts.program.days {
            if let found = day.exercises.first(where: { $0.id == id }) { return (day.weekday, found) }
        }
        return nil
    }

    /// The record as it is on the phone now; nil: there is no such one.
    func current(_ target: MascotCard.Target) -> MascotCard.Target? {
        var found = target
        switch target.type {
        case .plan:
            guard let plan = plans.plans.first(where: { $0.id == target.id }) else { return nil }
            found.title = plan.title
            found.date = plan.date
            found.time = plan.time
        case .habit:
            guard let habit = habits.habits.first(where: { $0.id == target.id }) else { return nil }
            found.title = habit.title
        case .goal:
            guard let goal = goals.goals.first(where: { $0.id == target.id }) else { return nil }
            found.title = goal.title
            found.date = goal.dueDay
        case .note:
            guard let note = notes.note(target.id) else { return nil }
            found.title = note.title
        case .exercise:
            guard let exercise = exercise(target.id) else { return nil }
            found.title = exercise.plan.name
            found.weekday = exercise.weekday
            found.seconds = exercise.plan.kind == .time ? true : nil
            found.minutes = exercise.plan.kind == .cardio ? true : nil
        }
        return found
    }
}

// MARK: - The phone's own check

/// The server has checked the reply, but what the phone saves it checks itself: the fields, the names and the records.
enum MascotCheck {
    /// Not the formatter alone: it turns 30 February into 2 March.
    static func day(_ value: String) -> Bool { ReviewCalendar.isDay(value) }

    static func clock(_ value: String) -> Bool {
        value.range(of: #"^([01]\d|2[0-3]):[0-5]\d$"#, options: .regularExpression) != nil
    }

    static func reminders(_ value: [Int]) -> Bool {
        value.count <= 5 && Set(value).count == value.count && value.allSatisfy { (0...40320).contains($0) }
    }

    static func title(_ value: String) -> Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    static func weekdays(_ value: [Int]) -> Bool { value.allSatisfy { (1...7).contains($0) } }
    static func exercise(_ name: String) -> Bool { ExerciseLibrary.allExercises.contains(name) }

    static func load(sets: Int, reps: Int, rest: Int) -> Bool {
        WorkoutProgram.setsRange.contains(sets) && WorkoutProgram.repsRange.contains(reps) && WorkoutProgram.restRange.contains(rest)
    }

    static func fields(_ value: MascotCard.Fields) -> Bool {
        if let title = value.title, !Self.title(title) { return false }
        if let text = value.text, !Self.title(text) { return false }
        for date in [value.date, value.due].compactMap({ $0 }) where !day(date) { return false }
        if let time = value.time, !clock(time) { return false }
        if let minutes = value.durationMinutes, !(1...1440).contains(minutes) { return false }
        if let offsets = value.reminders, !reminders(offsets) { return false }
        if let days = value.days, days.isEmpty || !weekdays(days) { return false }
        if let times = value.timesPerWeek, !(1...7).contains(times) { return false }
        if let amount = value.amount, amount < 1 { return false }
        if let weekday = value.weekday, !(1...7).contains(weekday) { return false }
        return load(sets: value.sets ?? 1, reps: value.reps ?? 1, rest: value.rest ?? 60)
    }
}

extension MascotCard {
    /// The card as it may be shown, or nil. Names and dates of records come from the phone, not from the reply.
    @MainActor
    func checked(by stores: MascotStores) -> MascotCard? {
        func known(_ icons: [Icon]) -> [Icon] { icons.filter { IconCatalog.entry($0.symbol) != nil } }
        switch self {
        case .plan(var card):
            guard MascotCheck.title(card.title), MascotCheck.day(card.date), card.time.map(MascotCheck.clock) ?? true,
                  card.durationMinutes.map({ (1...1440).contains($0) }) ?? true,
                  card.reminders.map(MascotCheck.reminders) ?? true else { return nil }
            card.icons = known(card.icons)
            // The card shows what will be saved: a new plan gets the reminders chosen in «Настройки».
            if card.time == nil { card.kind = "task"; card.reminders = nil } else if card.reminders == nil { card.reminders = SectionPrefs.newPlanOffsets() }
            return .plan(card)
        case .habit(var card):
            guard MascotCheck.title(card.title), MascotCheck.weekdays(card.days ?? []), card.amount >= 1,
                  card.days?.isEmpty == false || (1...7).contains(card.timesPerWeek ?? 0) else { return nil }
            card.icons = known(card.icons)
            return .habit(card)
        case .goal(var card):
            guard MascotCheck.title(card.title), card.due.map(MascotCheck.day) ?? true, card.sphere != "money" else { return nil }
            switch card.progress {
            case "steps": guard card.steps?.isEmpty == false else { return nil }
            case "workouts": guard let target = card.target, (1...1000).contains(target) else { return nil }
            case "weight": guard let target = card.target, target > 0, target <= 500, let name = card.exercise, MascotCheck.exercise(name) else { return nil }
            default: return nil
            }
            card.icons = known(card.icons)
            return .goal(card)
        case .note(let card):
            return MascotCheck.title(card.text) ? self : nil
        case .exercise(let card):
            return MascotCheck.exercise(card.exercise) && (1...7).contains(card.weekday)
                && MascotCheck.load(sets: card.sets, reps: card.reps, rest: card.rest) ? self : nil
        case .program(let card):
            let days = card.days
            return !days.isEmpty && Set(days.map(\.weekday)).count == days.count && days.allSatisfy { day in
                (1...7).contains(day.weekday) && !day.exercises.isEmpty && day.exercises.allSatisfy {
                    MascotCheck.exercise($0.name) && MascotCheck.load(sets: $0.sets, reps: $0.reps, rest: $0.rest)
                }
            } ? self : nil
        case .change(var card):
            guard let record = stores.current(card.record), MascotCheck.fields(card.after), card.after != Fields() else { return nil }
            card.record = record
            if record.type == .note {
                guard let text = card.after.text, let note = stores.notes.note(record.id) else { return nil }
                card.after.text = MascotRequest.noteText(note.text, edited: text)
                guard card.after.text != note.text else { return nil }
            }
            return .change(card)
        case .delete(let card):
            return stores.current(card.record).map { .delete(Removal(record: $0)) }
        case .swap(var card):
            card.options = card.options.filter { MascotCheck.exercise($0.name) }
            return card.options.isEmpty ? nil : .swap(card)
        case .balance(let card):
            return card.muscles.isEmpty ? nil : self
        case .choose(let card):
            let records = card.records.compactMap { stores.current($0) }
            return records.count < 2 ? nil : .choose(Choice(records: records))
        }
    }
}

// MARK: - What is sent

/// The talk and what the mascot needs to know about the person's things. No money: neither the finance store nor money
/// goals and spending habits. No events read from Google Calendar either: the privacy page promises that.
struct MascotRequest: Encodable {
    struct Message: Encodable, Equatable {
        var role: String
        var text: String
        var cards: [MascotCard]?
    }

    struct Record: Encodable, Equatable {
        var id: String
        var title: String
        var kind: String?
        var date: String?
        var time: String?
        var durationMinutes: Int?
        var reminders: [Int]?
        var days: [Int]?
        var timesPerWeek: Int?
        var amount: Int?
        var unit: String?
        var due: String?
        var progress: String?
        var target: Double?
        var sphere: String?
        var text: String?
        var weekday: Int?
        var sets: Int?
        var reps: Int?
        var rest: Int?
        var weightKg: Double?
    }

    struct Done: Encodable, Equatable {
        var title: String
        var sets: Int
    }

    struct Workout: Encodable, Equatable {
        var now: String
        var exercises: [String]
    }

    var messages: [Message]
    var today: String
    var time: String
    var screen: String
    var records: [String: [Record]]
    /// Sets done in the last seven days, by exercise.
    var done: [Done]
    var workout: Workout?

    @MainActor
    init(messages: [Message], screen: String, stores: MascotStores, now: Date = Date()) {
        let clock = PlanDateTime.parts(now, timeZone: stores.plans.timeZone)
        self.messages = Array(messages.suffix(16))
        self.screen = screen
        today = clock.date
        time = clock.time
        records = [
            "plan": Self.plans(stores.plans.plans, today: clock.date),
            "habit": Self.habits(stores.habits.activeHabits),
            "goal": Self.goals(stores.goals.activeGoals),
            "note": Self.notes(stores.notes.notes),
            "exercise": Self.exercises(stores.workouts.program),
        ].filter { !$0.value.isEmpty }
        let week = Int64(now.timeIntervalSince1970 * 1000) - 7 * 86_400_000
        done = Self.done(stores.workouts.records.filter { $0.endedAt >= week })
        workout = stores.workouts.activeSession.flatMap(Self.workout)
    }

    static func plans(_ plans: [PlanItem], today: String) -> [Record] {
        let from = PlanDomain.addDays(dateStr: today, days: -7)
        // What is ahead comes first, then things without a day, then the last week.
        func order(_ plan: PlanItem) -> String {
            guard let date = plan.date else { return "1" }
            return (date >= today ? "0" : "2") + date + (plan.time ?? "")
        }
        return PlanDomain.visibleItems(plans)
            .filter { $0.completed != true && $0.source != "google" && ($0.date ?? today) >= from }
            .sorted { order($0) < order($1) }
            .prefix(80)
            .map { plan in
                Record(id: plan.id, title: plan.title, kind: plan.kind, date: plan.date, time: plan.time,
                       durationMinutes: plan.durationMinutes, reminders: (try? PlanDomain.getReminderOffsets(plan: plan)) ?? nil)
            }
    }

    static func habits(_ habits: [Habit]) -> [Record] {
        habits.filter { $0.rule?.kind != .noSpend && $0.rule?.kind != .spendAtMost }.prefix(40).map { habit in
            let byDays = habit.schedule.kind == .weekdays
            return Record(id: habit.id, title: habit.title, days: byDays ? habit.schedule.weekdays.sorted() : nil,
                          timesPerWeek: byDays ? nil : habit.schedule.timesPerWeek, amount: habit.target.amount, unit: habit.target.unit)
        }
    }

    static func goals(_ goals: [Goal]) -> [Record] {
        let found = goals.compactMap { goal -> Record? in
            guard goal.sphereId != "money" else { return nil }
            var record = Record(id: goal.id, title: goal.title, due: goal.dueDay, sphere: goal.sphereId)
            switch goal.kind {
            case .money: return nil
            case .trainingCount(let target): record.progress = "workouts"; record.target = Double(target)
            case .trainingWeight(_, let target): record.progress = "weight"; record.target = target
            case .habit: record.progress = "habit"
            case .milestones: record.progress = "steps"
            }
            return record
        }
        return Array(found.prefix(30))
    }

    static let noteLimit = 1500

    /// The server passes on the text of a note only when it is the one being talked about.
    static func notes(_ notes: [Note]) -> [Record] {
        notes.filter { MascotCheck.title($0.title) }.prefix(40).map { Record(id: $0.id, title: $0.title, text: noteStart($0.text)) }
    }

    /// The beginning of a long note, by whole lines.
    static func noteStart(_ text: String) -> String {
        let start = text.prefix(noteLimit)
        guard start.count < text.count, let end = start.lastIndex(of: "\n") else { return String(start) }
        return String(start[..<end])
    }

    /// The mascot saw only the beginning of a long note, and may drop the lines that stand for photos: both stay.
    /// Run over its own result it changes nothing: a card is checked once more when it is saved.
    static func noteText(_ old: String, edited: String) -> String {
        let rest = String(old.dropFirst(noteStart(old).count))
        var text = !rest.isEmpty && edited.hasSuffix(rest) ? String(edited.dropLast(rest.count)) : edited
        for line in old.components(separatedBy: "\n") where NotePhotos.id(in: line) != nil && !text.contains(line) && !rest.contains(line) { text += "\n" + line }
        return text + rest
    }

    static func exercises(_ program: WorkoutTrainingPlan) -> [Record] {
        var found: [Record] = []
        for day in program.days {
            for exercise in day.exercises {
                guard let id = exercise.id else { continue }
                // Seconds and whole minutes go as reps, the way the mascot counts them; what does not fit its limits goes without a number.
                let load = !exercise.isTimed ? exercise.reps : exercise.kind != .cardio ? exercise.target : exercise.target.isMultiple(of: 60) ? exercise.target / 60 : 0
                found.append(Record(id: id, title: exercise.name, weekday: day.weekday, sets: exercise.sets, reps: WorkoutProgram.repsRange.contains(load) ? load : nil,
                                    rest: exercise.restSeconds, weightKg: exercise.weightKg))
            }
        }
        return Array(found.prefix(90))
    }

    static func done(_ records: [WorkoutRecord]) -> [Done] {
        var sets: [String: Int] = [:]
        for exercise in records.flatMap(\.exercises) { sets[exercise.name, default: 0] += exercise.doneSets.count }
        return sets.filter { $0.value > 0 }.map { Done(title: $0.key, sets: $0.value) }.sorted { $0.title < $1.title }
    }

    static func workout(_ session: WorkoutSessionState) -> Workout? {
        guard session.phase != .complete, session.exercises.indices.contains(session.exerciseIndex) else { return nil }
        let names = session.exercises.map { $0.title ?? $0.name }
        return Workout(now: names[session.exerciseIndex], exercises: Array(names.prefix(30)))
    }
}
