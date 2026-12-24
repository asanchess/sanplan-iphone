import SwiftUI

// «Календарь» (owner 24.12, sketch art/raw/ideas/1-calendar.png): the month with what was done in every section,
// the chosen day under it, and «Вернуть серию» for a habit missed yesterday or the day before.

enum CalendarFilter: Hashable { case all, plans, habits, workouts }

/// One day of the month, already counted.
struct CalendarDay: Equatable {
    /// A filled dot: something is done. A ring: something is planned ahead.
    struct Dot: Equatable {
        let section: CalendarFilter
        let isDone: Bool
    }

    let day: String
    var tasksDone = 0
    var tasks = 0
    var events = 0
    var habits: HabitDayMark = .free
    var workouts = 0
    var workoutPlanned = false
    /// A missed habit whose streak can still be brought back.
    var canRestore = false

    func dots(_ filter: CalendarFilter, today: String) -> [Dot] {
        var dots: [Dot] = []
        // A past event has happened: it counts like a task that is done, as in «Готово».
        if tasksDone > 0 || (events > 0 && day < today) {
            dots.append(Dot(section: .plans, isDone: true))
        } else if day >= today, tasks + events > 0 {
            dots.append(Dot(section: .plans, isDone: false))
        }
        if habits != .free, habits != .missed { dots.append(Dot(section: .habits, isDone: true)) }
        if workouts > 0 {
            dots.append(Dot(section: .workouts, isDone: true))
        } else if day >= today, workoutPlanned {
            dots.append(Dot(section: .workouts, isDone: false))
        }
        return filter == .all ? dots : dots.filter { $0.section == filter }
    }

    /// The star: everything the day asked for is done. A workout has no «всё»: its dot says enough.
    func isClosed(_ filter: CalendarFilter) -> Bool {
        let tasksClosed = tasks > 0 && tasksDone == tasks
        let habitsClosed = habits == .done || habits == .restored
        switch filter {
        case .all: return (tasksClosed || habitsClosed) && (tasksClosed || tasks == 0) && (habitsClosed || habits == .free)
        case .plans: return tasksClosed
        case .habits: return habitsClosed
        case .workouts: return false
        }
    }
}

/// The block under the month: a line for each section and the habits whose streak can be brought back.
struct CalendarCard: Equatable {
    struct Row: Equatable, Identifiable {
        let id: String
        let section: CalendarFilter
        let title: String
        let detail: String
        var value = ""
        /// Nil: the line has nowhere to lead.
        let link: DeepLink?
    }

    struct Missed: Equatable, Identifiable {
        let id: String
        let title: String
        let detail: String
        let isRestored: Bool
        /// While the day can still be restored again, a slip of the finger can be taken back.
        var canChange = true
    }

    var rows: [Row] = []
    var missed: [Missed] = []
}

/// Counts the month and the day from the sections' own data.
@MainActor
struct CalendarData {
    let today: String
    let plans: [PlanItem]
    let records: [WorkoutRecord]
    let program: WorkoutTrainingPlan
    let habits: HabitStore
    var plansOn = true
    var workoutsOn = true

    func month(_ days: [String]) -> [CalendarDay] {
        let items = plansOn ? Dictionary(grouping: visiblePlans, by: { $0.date ?? "" }) : [:]
        let sessions = workoutsOn ? Dictionary(grouping: WorkoutSummary.counted(records), by: { WorkoutSummary.dayKey($0.startedAt) }) : [:]
        return days.map { day in
            var info = CalendarDay(day: day)
            let tasks = (items[day] ?? []).filter { $0.kind == "task" }
            info.tasks = tasks.count
            info.tasksDone = tasks.filter { $0.completed == true }.count
            info.events = (items[day]?.count ?? 0) - tasks.count
            if plansOn, day <= today {
                info.habits = HabitEngine.dayMark(habits: asked(on: day), day: day, marks: habits.marks,
                                                  freezes: habits.freezes, context: habits.context)
                info.canRestore = habits.habits.contains { habits.restoreOffer($0, on: day, today: today) != nil }
            }
            info.workouts = sessions[day]?.count ?? 0
            info.workoutPlanned = workoutsOn && planned(on: day) != nil
            return info
        }
    }

    func card(_ day: String, filter: CalendarFilter) -> CalendarCard {
        var card = CalendarCard()
        if plansOn, filter == .all || filter == .plans, let row = plansRow(day) { card.rows.append(row) }
        if workoutsOn, filter == .all || filter == .workouts { card.rows += workoutRows(day) }
        if plansOn, filter == .all || filter == .habits {
            card.missed = missed(on: day)
            if let row = habitsRow(day, besides: Set(card.missed.map(\.id))) { card.rows.append(row) }
        }
        return card
    }

    private var visiblePlans: [PlanItem] { PlanDomain.visibleItems(plans).filter { $0.alarmDeleted != true } }

    /// «2 раза в неделю» asks for no particular day, so an empty day of such a habit is not a miss.
    private func asked(on day: String) -> [Habit] {
        habits.dueHabits(on: day).filter { $0.schedule.kind == .weekdays || habits.isDone($0, on: day) }
    }

    private func planned(on day: String) -> WorkoutDayPlan? {
        guard day >= today else { return nil }
        let weekday = HabitCalendar.isoWeekday(day)
        return program.days.first { $0.weekday == weekday && !$0.exercises.isEmpty }
    }

    private func plansRow(_ day: String) -> CalendarCard.Row? {
        let items = visiblePlans.filter { $0.date == day }.sorted { ($0.time ?? "99:99", $0.title) < ($1.time ?? "99:99", $1.title) }
        guard !items.isEmpty else { return nil }
        let tasks = items.filter { $0.kind == "task" }
        let events = items.filter { $0.kind != "task" }.map(\.title)
        let open = tasks.filter { $0.completed != true }.map(\.title)
        let detail: String
        if day < today {
            detail = !open.isEmpty ? "Не сделано: " + open.joined(separator: ", ") : events.isEmpty ? "Всё сделано" : events.joined(separator: ", ")
        } else {
            let ahead = items.filter { $0.kind != "task" || $0.completed != true }.map(\.title)
            detail = ahead.isEmpty ? "Всё сделано" : ahead.joined(separator: ", ")
        }
        let value: String
        if tasks.isEmpty {
            value = ReviewFormat.plural(events.count, "событие", "события", "событий")
        } else if day > today {
            value = ReviewFormat.plural(items.count, "дело", "дела", "дел")
        } else {
            value = "\(tasks.count - open.count) из \(tasks.count)"
        }
        return CalendarCard.Row(id: "plans", section: .plans, title: "Планы", detail: detail, value: value, link: .plansDay(day))
    }

    private func workoutRows(_ day: String) -> [CalendarCard.Row] {
        let sessions = SummaryFacts.sessionsOf(records, from: day, to: day)
        if sessions.isEmpty, let plan = planned(on: day) {
            return [CalendarCard.Row(id: "planned", section: .workouts, title: WorkoutDayNames.title(plan), detail: "Тренировка по программе", link: .workout)]
        }
        return sessions.map { record in
            let sets = ReviewFormat.plural(record.doneSetCount, "подход", "подхода", "подходов")
            return CalendarCard.Row(id: record.id, section: .workouts, title: WorkoutDayNames.title(record), detail: sets,
                                    value: record.durationSeconds >= 60 ? SummaryFacts.duration(record.durationSeconds) : "",
                                    link: .workoutSession(record.id))
        }
    }

    private func habitsRow(_ day: String, besides shown: Set<String>) -> CalendarCard.Row? {
        // Today and later «2 раза в неделю» still waits for its day.
        let due = day < today ? asked(on: day) : habits.dueHabits(on: day)
        guard !due.isEmpty else { return nil }
        let done = due.filter { habits.isDone($0, on: day) }
        let left = due.filter { !habits.isDone($0, on: day) && !shown.contains($0.id) }.map(\.title).joined(separator: ", ")
        let detail: String
        if day > today {
            detail = left
        } else if !left.isEmpty {
            detail = (day < today ? "Пропущено: " : "Осталось: ") + left
        } else {
            detail = done.count == due.count ? "Всё сделано" : done.isEmpty ? "" : "Сделано: " + done.map(\.title).joined(separator: ", ")
        }
        let value = day > today ? ReviewFormat.plural(due.count, "привычка", "привычки", "привычек") : "\(done.count) из \(due.count)"
        // «Привычки» always shows today, so only today's line opens it.
        return CalendarCard.Row(id: "habits", section: .habits, title: "Привычки", detail: detail, value: value, link: day == today ? .habits : nil)
    }

    private func missed(on day: String) -> [CalendarCard.Missed] {
        habits.habits.compactMap { habit in
            if habits.isFrozen(habit, on: day) {
                return CalendarCard.Missed(id: habit.id, title: habit.title, detail: "Серия возвращена", isRestored: true,
                                           canChange: day >= PlanDomain.addDays(dateStr: today, days: -2))
            }
            guard let offer = habits.restoreOffer(habit, on: day, today: today) else { return nil }
            let left = habits.restoresLeft(habit, month: String(day.prefix(7)))
            return CalendarCard.Missed(id: habit.id, title: habit.title, detail: Self.offer(streak: offer.streak, cost: offer.days.count, left: left), isRestored: false)
        }
    }

    nonisolated static func offer(streak: Int, cost: Int, left: Int) -> String {
        "Снова \(ReviewFormat.plural(streak, "день", "дня", "дней")) подряд" + (cost > 1 ? " за \(cost) возврата" : "")
            + ". Осталось \(left) из \(HabitEngine.restoresPerMonth) в этом месяце"
    }
}

/// Counting a month reads every section, so a tap on a day must not count it again.
@MainActor
private final class CalendarCount {
    private struct Key: Equatable {
        let days: [String]
        let today: String
        let sections: [Bool]
        let plans: [PlanItem]
        let records: [WorkoutRecord]
        let program: WorkoutTrainingPlan
        let habits: [Habit]
        let marks: [String: [String: Int]]
        let freezes: [String: Set<String>]
    }

    private var key: Key?
    private var month: [CalendarDay] = []

    func month(_ days: [String], _ data: CalendarData) -> [CalendarDay] {
        let new = Key(days: days, today: data.today, sections: [data.plansOn, data.workoutsOn], plans: data.plans, records: data.records,
                      program: data.program, habits: data.habits.habits, marks: data.habits.marks, freezes: data.habits.freezes)
        if new != key {
            key = new
            month = data.month(days)
        }
        return month
    }
}

enum CalendarText {
    static let letters = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]

    private static func format(_ day: String, _ pattern: String) -> String {
        guard let date = HabitCalendar.date(day) else { return day }
        return FormatterCache.date(pattern, locale: "ru_RU", timeZone: TimeZone(secondsFromGMT: 0)).string(from: date)
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// «Декабрь 2026».
    static func month(_ month: String) -> String { capitalized(format(month + "-01", "LLLL yyyy")) }

    /// «Вчера, 23 декабря», «Суббота, 19 декабря».
    static func title(_ day: String, today: String) -> String {
        let near = [HabitCalendar.previous(today): "Вчера", today: "Сегодня", HabitCalendar.next(today): "Завтра"]
        return near[day].map { "\($0), \(format(day, "d MMMM"))" } ?? capitalized(format(day, "EEEE, d MMMM"))
    }

    static func days(ofMonth month: String) -> [String] {
        HabitCalendar.days(from: month + "-01", to: ReviewCalendar.monthEnd(month + "-01"))
    }

    static func nextMonth(_ month: String) -> String { String(HabitCalendar.next(ReviewCalendar.monthEnd(month + "-01")).prefix(7)) }
    static func previousMonth(_ month: String) -> String { String(HabitCalendar.previous(month + "-01").prefix(7)) }

    static func words(_ day: CalendarDay, filter: CalendarFilter, today: String, stamp: Int?) -> String {
        var words = [format(day.day, "d MMMM, EEEE")]
        words += day.dots(filter, today: today).map { dot in
            let name = [CalendarFilter.plans: "планы", .habits: "привычки", .workouts: "тренировка"][dot.section] ?? ""
            return dot.isDone ? name : name + " впереди"
        }
        if day.isClosed(filter) { words.append("всё сделано") }
        if day.canRestore { words.append("можно вернуть серию") }
        if let stamp { words.append("серия \(ReviewFormat.plural(stamp, "день", "дня", "дней"))") }
        return words.joined(separator: ", ")
    }
}

extension CalendarFilter {
    var color: Color {
        switch self {
        case .all: return DS.Colors.lilac
        case .plans: return DS.Colors.plans
        case .habits: return DS.Colors.today
        case .workouts: return DS.Colors.workout
        }
    }

    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .plans: return "checklist"
        case .habits: return "repeat"
        case .workouts: return "dumbbell"
        }
    }

    var title: String {
        switch self {
        case .all: return "Всё"
        case .plans: return "Планы"
        case .habits: return "Привычки"
        case .workouts: return "Тренировки"
        }
    }
}

/// The day the calendar opens on; nil is today.
struct CalendarStart: Identifiable {
    var day: String? = nil
    var id: String { day ?? "" }
}

struct CalendarScreen: View {
    /// Read so «сегодня» moves on at midnight.
    @Environment(\.dayKey) private var dayKey
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var plans: PlanStore
    @ObservedObject var workouts: WorkoutStore
    @ObservedObject private var habits = HabitStore.shared
    @ObservedObject private var sections = SectionSettings.shared
    private let streakSources: [StreakEngine.ActivitySource]
    @State private var chosen: String
    @State private var month: String
    @State private var goesForward = true
    @State private var filter = CalendarFilter.all
    /// The app streak and its stamps read every section for a year, so they are counted once, on opening.
    @State private var streakDays = 0
    @State private var stamps: [String: Int] = [:]
    @State private var demoRestored = false
    @State private var counted = CalendarCount()

    init(plans: PlanStore, workouts: WorkoutStore, streakSources: [StreakEngine.ActivitySource], day: String? = nil) {
        _plans = ObservedObject(wrappedValue: plans)
        _workouts = ObservedObject(wrappedValue: workouts)
        self.streakSources = streakSources
        let today = PlanDomain.today(timeZone: plans.timeZone)
        let start = day ?? (ScreenshotRoute.demoData ? HabitCalendar.previous(today) : today)
        _chosen = State(initialValue: start)
        _month = State(initialValue: String(start.prefix(7)))
    }

    private var today: String { PlanDomain.today(timeZone: plans.timeZone) }

    private var data: CalendarData {
        CalendarData(today: today, plans: plans.plans, records: workouts.records, program: workouts.program, habits: habits,
                     plansOn: sections.isOn(.plans), workoutsOn: sections.isOn(.workout))
    }

    private var filters: [CalendarFilter] {
        [.all] + (sections.isOn(.plans) ? [.plans, .habits] : []) + (sections.isOn(.workout) ? [.workouts] : [])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Metrics.blockGap) {
                ProfileHeader(kicker: streakDays > 0 ? "Серия \(ReviewFormat.plural(streakDays, "день", "дня", "дней"))" : "Ваши дни",
                              title: "Календарь", backLabel: "Назад") { dismiss() }
                    .padding(.bottom, 4)
                if filters.count > 2 {
                    ArnaSegmented("Что показать", selection: $filter, options: filters.map { ($0, $0.title) }, icons: filters.map(\.icon))
                }
                monthBlock
                dayBlock
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.top, 8)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .background { SectionBackdrop() }
        .environment(\.sectionAccent, DS.Colors.lilac)
        .task {
            guard !ScreenshotRoute.demoData else {
                streakDays = 12
                stamps = [PlanDomain.addDays(dateStr: today, days: -5): 7]
                return
            }
            streakDays = habits.appStreak(today: today, sources: streakSources).days
            stamps = habits.streakMilestones(today: today, sources: streakSources)
        }
    }

    // MARK: Month

    private var monthBlock: some View {
        let today = today
        let days = CalendarText.days(ofMonth: month)
        let infos = ScreenshotRoute.demoData ? CalendarDemo.month(days, today: today, restored: demoRestored) : counted.month(days, data)
        let blanks = HabitCalendar.isoWeekday(month + "-01") - 1
        let cells: [CalendarDay?] = Array(repeating: nil, count: max(0, blanks)) + infos
        return VStack(spacing: 6) {
            monthHeader(today: today)
            HStack(spacing: 5) {
                ForEach(CalendarText.letters, id: \.self) { letter in
                    Text(letter)
                        .font(DS.Fonts.text(12, .semibold, relativeTo: .caption))
                        .foregroundColor(DS.Colors.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
            VStack(spacing: 7) {
                ForEach(Array(stride(from: 0, to: cells.count, by: 7)), id: \.self) { start in
                    HStack(spacing: 5) {
                        ForEach(start..<(start + 7), id: \.self) { index in
                            if index < cells.count, let info = cells[index] {
                                CalendarCell(info: info, filter: filter, today: today, isChosen: info.day == chosen, stamp: stamps[info.day]) {
                                    withAnimation(DS.Motion.quick) { chosen = info.day }
                                }
                            } else {
                                Color.clear.frame(maxWidth: .infinity).frame(height: 1)
                            }
                        }
                    }
                }
            }
            .id(month)
            .transition(monthChange)
        }
        .padding(10)
        .padding(.bottom, 4)
        .clipped()
        .block()
        .gesture(HorizontalSwipe(onChanged: { _ in }, onEnded: { _, across in
            guard abs(across) > 60 else { return }
            show(across < 0 ? CalendarText.nextMonth(month) : CalendarText.previousMonth(month))
        }))
    }

    private var monthChange: AnyTransition {
        guard !UIAccessibility.isReduceMotionEnabled else { return .opacity }
        return .asymmetric(insertion: .opacity.combined(with: .offset(x: goesForward ? 40 : -40)),
                           removal: .opacity.animation(DS.Motion.leave))
    }

    private func monthHeader(today: String) -> some View {
        HStack(spacing: DS.Metrics.spacing4) {
            Text(CalendarText.month(month))
                .font(DS.Fonts.text(17, .bold, relativeTo: .headline))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !today.hasPrefix(month) {
                Button("Сегодня") { show(String(today.prefix(7))) }
                    .font(DS.Fonts.text(14, .bold, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.lilac)
                    .frame(minHeight: DS.Metrics.minHitTarget)
            }
            monthButton("chevron.left", "Предыдущий месяц") { show(CalendarText.previousMonth(month)) }
            monthButton("chevron.right", "Следующий месяц") { show(CalendarText.nextMonth(month)) }
        }
        .padding(.leading, 6)
        // The buttons keep 44 pt for the finger; the row itself stays low.
        .padding(.vertical, -4)
    }

    private func monthButton(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
        }
        .accessibilityLabel(label)
    }

    /// Another month opens on today or on its first day, so the block below always belongs to the month above it.
    private func show(_ next: String) {
        goesForward = next > month
        withAnimation(DS.Motion.page) {
            month = next
            chosen = today.hasPrefix(next) ? today : next + "-01"
        }
    }

    // MARK: Day

    private var dayBlock: some View {
        let today = today
        let card = ScreenshotRoute.demoData
            ? CalendarDemo.card(chosen, today: today, filter: filter, restored: demoRestored)
            : data.card(chosen, filter: filter)
        return VStack(alignment: .leading, spacing: 4) {
            BlockTitle(CalendarText.title(chosen, today: today))
                .padding(.bottom, 2)
            if card.rows.isEmpty, card.missed.isEmpty {
                Text(chosen > today ? "На этот день пока ничего нет" : "В этот день записей нет")
                    .font(DS.Fonts.text(14, .regular, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
                    .padding(.vertical, 6)
            }
            ForEach(card.rows) { row in
                if let link = row.link {
                    Button {
                        DeepLinks.shared.open(link)
                        dismiss()
                    } label: { CalendarRow(row: row) }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityElement(children: .combine)
                        .accessibilityHint("Открыть")
                } else {
                    CalendarRow(row: row).accessibilityElement(children: .combine)
                }
            }
            ForEach(card.missed) { item in
                CalendarMissedRow(item: item) { change(item) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block()
    }

    private func change(_ item: CalendarCard.Missed) {
        withAnimation(DS.Motion.quick) {
            if ScreenshotRoute.demoData { demoRestored.toggle(); return }
            guard let habit = habits.habits.first(where: { $0.id == item.id }) else { return }
            if item.isRestored { habits.cancelRestore(habit, on: chosen, today: today) } else { habits.restoreStreak(habit, on: chosen, today: today) }
        }
    }
}

private struct CalendarCell: View {
    let info: CalendarDay
    let filter: CalendarFilter
    let today: String
    let isChosen: Bool
    let stamp: Int?
    let action: () -> Void

    private var isToday: Bool { info.day == today }
    private var showsHabits: Bool { filter == .all || filter == .habits }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        Button(action: action) {
            VStack(spacing: 3) {
                Text(String(Int(info.day.suffix(2)) ?? 0))
                    .font(DS.Fonts.text(15, isToday ? .bold : .semibold, relativeTo: .subheadline))
                    .foregroundColor(isToday ? DS.Colors.ink : info.day > today ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                dots
            }
            .frame(maxWidth: .infinity, minHeight: 46)
            .background {
                if isToday {
                    Plate(color: DS.Colors.lilac, shape: shape, glow: 6)
                } else {
                    shape.fill(DS.Colors.surfaceRaised.opacity(info.day > today ? 0.35 : 0.75))
                }
            }
            .overlay(alignment: .topTrailing) { corner }
            .overlay {
                if isChosen {
                    shape.strokeBorder(isToday ? DS.Colors.textPrimary : DS.Colors.lilac, lineWidth: 2)
                } else if info.canRestore, showsHabits {
                    shape.strokeBorder(DS.Colors.lilac, style: StrokeStyle(lineWidth: 1.4, dash: [4, 3]))
                }
            }
            .overlay(alignment: .bottom) {
                if let stamp {
                    SkewTag(ReviewFormat.plural(stamp, "день", "дня", "дней"), color: DS.Colors.notes, size: 8).offset(y: 7)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(CalendarText.words(info, filter: filter, today: today, stamp: stamp))
        .accessibilityAddTraits(isChosen ? [.isSelected] : [])
        .accessibilityIdentifier("calendar-\(info.day)")
    }

    private var dots: some View {
        HStack(spacing: 3) {
            ForEach(info.dots(filter, today: today), id: \.section) { dot in
                if dot.isDone {
                    Circle().fill(isToday ? dot.section.color.vivid : dot.section.color).frame(width: 6, height: 6)
                } else {
                    Circle().strokeBorder(isToday ? dot.section.color.vivid : dot.section.color, lineWidth: 1.4).frame(width: 6, height: 6)
                }
            }
        }
        .frame(height: 6)
        // On the lit plate of today the colours need a dark bed.
        .padding(.horizontal, isToday ? 4 : 0)
        .padding(.vertical, isToday ? 2 : 0)
        .background {
            if isToday, !info.dots(filter, today: today).isEmpty { Capsule().fill(DS.Colors.ink.opacity(0.8)) }
        }
        .padding(.vertical, isToday ? -2 : 0)
    }

    @ViewBuilder
    private var corner: some View {
        if info.habits == .restored, showsHabits {
            mark("snowflake", DS.Colors.plans)
        } else if info.isClosed(filter) {
            mark("star.fill", DS.Colors.notes)
        }
    }

    private func mark(_ icon: String, _ color: Color) -> some View {
        Image(systemName: icon)
            .font(.system(size: 9, weight: .bold))
            .foregroundColor(isToday ? DS.Colors.ink : color)
            .padding(4)
    }
}

private struct CalendarRow: View {
    let row: CalendarCard.Row

    var body: some View {
        HStack(spacing: 10) {
            IconTile(icon: row.section.icon, color: row.section.color, size: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title)
                    .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                if !row.detail.isEmpty {
                    Text(row.detail)
                        .font(DS.Fonts.text(13, .regular, relativeTo: .footnote))
                        .foregroundColor(DS.Colors.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !row.value.isEmpty {
                Text(row.value)
                    .font(DS.Fonts.text(14, .bold, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
            }
            // Keeps its place without a link, so the numbers stay in one column.
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(DS.Colors.textSecondary)
                .opacity(row.link == nil ? 0 : 1)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

private struct CalendarMissedRow: View {
    let item: CalendarCard.Missed
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            IconTile(icon: TitleIcon.symbol(item.title) ?? "repeat", color: DS.Colors.today, size: 36, owner: .habit(item.id))
            VStack(alignment: .leading, spacing: 1) {
                Text(item.isRestored ? item.title : "\(item.title): пропуск")
                    .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                Text(item.detail)
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if item.canChange { button }
        }
        .frame(minHeight: 48)
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if !item.isRestored { Image(systemName: "snowflake").font(.system(size: 12, weight: .bold)) }
                Text(item.isRestored ? "Отменить" : "Вернуть серию")
                    .font(DS.Fonts.text(13, .bold, relativeTo: .footnote))
                    .lineLimit(1)
            }
            .foregroundColor(item.isRestored ? DS.Colors.textPrimary : DS.Colors.ink)
            .padding(.horizontal, 12)
            .frame(minHeight: 36)
            .background {
                if item.isRestored { Capsule().fill(DS.Colors.surfaceRaised) } else { Plate(color: DS.Colors.plans, shape: Capsule(), glow: 5) }
            }
            .frame(minHeight: DS.Metrics.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel(item.isRestored ? "Отменить возврат серии: \(item.title)" : "Вернуть серию: \(item.title)")
    }
}

/// Made-up days for the cloud pictures and UI tests; nothing is saved.
enum CalendarDemo {
    static func month(_ days: [String], today: String, restored: Bool) -> [CalendarDay] {
        let missedDay = HabitCalendar.previous(today)
        return days.map { day in
            var info = CalendarDay(day: day)
            let n = Int(day.suffix(2)) ?? 0
            if day == missedDay {
                info.tasks = 4; info.tasksDone = 3; info.workouts = 1
                info.habits = restored ? .restored : .part
                info.canRestore = !restored
            } else if day <= today {
                info.tasks = [3, 2, 0, 4, 1][n % 5]
                info.tasksDone = day == today ? min(info.tasks, 1) : n % 4 == 1 ? max(0, info.tasks - 1) : info.tasks
                info.habits = day == today ? .part : n % 6 == 2 ? .part : .done
                info.workouts = n % 3 == 0 ? 1 : 0
            } else {
                info.tasks = n % 4 == 0 ? 2 : 0
                info.workoutPlanned = n % 3 == 0
            }
            return info
        }
    }

    static func card(_ day: String, today: String, filter: CalendarFilter, restored: Bool) -> CalendarCard {
        let rows = [
            CalendarCard.Row(id: "plans", section: .plans, title: "Планы", detail: "Не сделано: Забрать посылку", value: "3 из 4", link: .plansDay(day)),
            CalendarCard.Row(id: "demo", section: .workouts, title: "Спина и бицепс", detail: "16 подходов", value: "48 мин", link: .workoutHistory(.month)),
            CalendarCard.Row(id: "habits", section: .habits, title: "Привычки", detail: "Сделано: Чтение, Без сладкого", value: "2 из 3", link: day == today ? .habits : nil),
        ]
        let missed = day == HabitCalendar.previous(today) && (filter == .all || filter == .habits)
        return CalendarCard(
            rows: rows.filter { filter == .all || $0.section == filter },
            missed: missed ? [CalendarCard.Missed(id: "demo-water", title: "Вода", detail: restored ? "Серия возвращена" : CalendarData.offer(streak: 9, cost: 1, left: 2),
                                                  isRestored: restored)] : []
        )
    }
}
