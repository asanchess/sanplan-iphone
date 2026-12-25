import Foundation

/// What the Home Screen shows of one day. The app writes it and the widgets only read it; money never gets here.
struct WidgetDay: Codable, Equatable {
    struct Plan: Codable, Equatable {
        var title: String
        /// Nil: a plan without a time.
        var start: Date?
        var end: Date?
        /// A task stays open after its time; an event is over.
        var isTask: Bool
    }

    struct Habit: Codable, Equatable, Identifiable {
        var id: String
        var title: String
        var symbol: String
        /// `IconTint` raw value.
        var tint: String
        var amount: Int
        var target: Int
        /// Marked by its rule (a workout, the day's spending): there is nothing to tap.
        var isAuto: Bool
        /// When it was last marked in a widget.
        var tappedAt: Date?

        var isDone: Bool { isAuto || amount >= target }
        /// A tap: one more up to the goal; at the goal it takes the last one back. A widget has no «Отменить», so nothing is wiped.
        var step: Int { amount >= target ? -1 : 1 }
    }

    var day: String
    var start: Date
    var end: Date
    /// Tasks only, as in the ring of «Сегодня»: an event has no «сделано».
    var plansDone: Int
    var plansTotal: Int
    /// Still open, by time; the ones without a time are last.
    var plans: [Plan]
    var habits: [Habit]

    var habitsDone: Int { habits.filter(\.isDone).count }

    /// What is on or ahead, then a plan without a time, then a task whose time has passed.
    func nearest(at now: Date) -> Plan? {
        plans.first { plan in (plan.end ?? plan.start).map { $0 > now } ?? false }
            ?? plans.first { $0.start == nil }
            ?? plans.first { $0.isTask }
    }

    /// Three habits fit: the first three with something left to do. The three with a fresh mark wait a little,
    /// so a second tap finds the same row under the finger.
    func shownHabits(at now: Date) -> [Habit] {
        let pages = stride(from: 0, to: habits.count, by: 3).map { Array(habits[$0..<min($0 + 3, habits.count)]) }
        func waits(_ habit: Habit) -> Bool { habit.tappedAt.map { now < $0.addingTimeInterval(Self.hold) } ?? false }
        return pages.first { $0.contains(where: waits) } ?? pages.first { $0.contains { !$0.isDone } } ?? pages.first ?? []
    }

    static let hold: TimeInterval = 15

    /// The mascot's line and the place it is about.
    func phrase(at now: Date) -> (text: String, link: String, isDone: Bool) {
        let next = nearest(at: now)
        let plansLink = "arna://plans?day=\(day)"
        if let next, let start = next.start, start > now, start.timeIntervalSince(now) <= 3600 {
            return ("Скоро: \(next.title)", plansLink, false)
        }
        let left = habits.filter { !$0.isDone }
        if left.count > 2 { return ("Осталось привычек: \(left.count)", "arna://habits", false) }
        if !left.isEmpty {
            return ("Осталось: " + left.map { Self.lowered($0.title) }.joined(separator: ", "), "arna://habits", false)
        }
        if let next { return ("Дальше: \(next.title)", plansLink, false) }
        return habits.isEmpty && plansTotal == 0 && plans.isEmpty ? ("На сегодня пусто", "arna://today", false) : ("На сегодня всё", "arna://today", true)
    }

    /// «Зарядка» → «зарядка», but «ЛФК» stays.
    private static func lowered(_ title: String) -> String {
        guard let first = title.first, title.dropFirst().first?.isUppercase != true else { return title }
        return first.lowercased() + title.dropFirst()
    }
}

/// Today and the next days, so the widgets turn the day over on their own.
struct WidgetSnapshot: Codable, Equatable {
    var days: [WidgetDay]
    /// The mascot's costume: its pictures lie next to the snapshot.
    var skin: String

    func day(at date: Date) -> WidgetDay? { days.first { $0.start <= date && date < $0.end } }

    /// The moments when a widget has something else to show.
    func changes(after now: Date) -> [Date] {
        var moments = Set(days.flatMap { [$0.start, $0.end] + $0.habits.compactMap { $0.tappedAt?.addingTimeInterval(WidgetDay.hold) } })
        for plan in days.flatMap(\.plans) {
            if let start = plan.start { moments.formUnion([start.addingTimeInterval(-Self.soon), start.addingTimeInterval(-3600), start]) }
            if let end = plan.end { moments.insert(end) }
        }
        return Array(moments.filter { $0 > now }.sorted().prefix(60))
    }

    /// Closer than this the widget says «через 40 мин», further away «в 18:30».
    static let soon: TimeInterval = 7200

    func applying(_ taps: [WidgetTap]) -> WidgetSnapshot {
        var next = self
        for tap in taps {
            guard let d = next.days.firstIndex(where: { $0.day == tap.day }),
                  let h = next.days[d].habits.firstIndex(where: { $0.id == tap.habit }) else { continue }
            next.days[d].habits[h].amount = tap.amount
            next.days[d].habits[h].tappedAt = tap.time
        }
        return next
    }
}

/// A habit marked on the Home Screen; the app takes it in the next time it is open.
struct WidgetTap: Codable, Equatable {
    var habit: String
    var day: String
    /// What the widget shows after the tap.
    var amount: Int
    /// One more or one less: what the app does with its own number, which may have changed since.
    var step: Int
    var time: Date
}

/// The folder the app and its widgets share. Each tap is its own file: one made while the app takes the others in is not lost.
struct WidgetShelf {
    enum Pose: String { case think, cheer }

    let folder: URL
    private var dayURL: URL { folder.appendingPathComponent("day.json") }
    private var tapsURL: URL { folder.appendingPathComponent("taps", isDirectory: true) }
    /// Readable after the first unlock: a widget is drawn while the phone is locked too.
    private static let writing: Data.WritingOptions = [.atomic, .completeFileProtectionUntilFirstUserAuthentication]

    /// Nil: this copy was signed without a shared folder. Installing renames the app and gives the group the app's
    /// new name, so the name is only known here.
    static func shared() -> WidgetShelf? {
        var id = Bundle.main.bundleIdentifier ?? ""
        #if WIDGET_EXTENSION
        id = id.components(separatedBy: ".").dropLast().joined(separator: ".")
        #endif
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.\(id)")
            .map { WidgetShelf(folder: $0.appendingPathComponent("widgets", isDirectory: true)) }
    }

    /// The day as the app left it.
    func read() -> WidgetSnapshot? {
        (try? Data(contentsOf: dayURL)).flatMap { try? JSONDecoder().decode(WidgetSnapshot.self, from: $0) }
    }

    /// The day with the marks that still wait for the app.
    func current() -> WidgetSnapshot? { read()?.applying(taps().map(\.tap)) }

    func write(_ snapshot: WidgetSnapshot) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: dayURL, options: Self.writing)
    }

    func tap(habit id: String, day: String, now: Date = Date()) throws {
        guard let habit = current()?.days.first(where: { $0.day == day })?.habits.first(where: { $0.id == id }), !habit.isAuto else { return }
        try FileManager.default.createDirectory(at: tapsURL, withIntermediateDirectories: true)
        try JSONEncoder().encode(WidgetTap(habit: id, day: day, amount: min(habit.amount, habit.target) + habit.step, step: habit.step, time: now))
            .write(to: tapsURL.appendingPathComponent(UUID().uuidString + ".json"), options: Self.writing)
    }

    /// Waiting marks, oldest first.
    func taps() -> [(url: URL, tap: WidgetTap)] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: tapsURL, includingPropertiesForKeys: nil)) ?? []
        return urls.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(WidgetTap.self, from: $0) }.map { (url: url, tap: $0) }
        }
        .sorted { $0.tap.time < $1.tap.time }
    }

    func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    func petURL(_ pose: Pose) -> URL { folder.appendingPathComponent("pet-\(pose.rawValue).png") }

    func savePet(_ png: Data, _ pose: Pose) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: petURL(pose), options: Self.writing)
    }

    func clear() { try? FileManager.default.removeItem(at: folder) }
}
