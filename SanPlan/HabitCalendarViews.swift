import SwiftUI

// Calendar of habits, workouts and plans (owner 28.11, concept docs/design/calendar-concept.html):
// the week on «Сегодня», the month with a habit filter, and a day with «Восстановить серию».

enum CalendarStyle {
    static let fire = LinearGradient(colors: [DS.Colors.hex(0xFFB36B), DS.Colors.hex(0xFF6A3D)], startPoint: .top, endPoint: .bottom)
    static let fireEdge = DS.Colors.hex(0xFF8A4C)
    static let onFire = DS.Colors.hex(0x2A0D00)
    static let ice = DS.Colors.dyn(0x2E86C1, 0x8FD3FF)
    static let iceFill = DS.Colors.dyn(0xDDF1FF, 0x1F3A55)
    static let letters = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]
}

enum CalendarText {
    private static func format(_ day: String, _ pattern: String) -> String {
        guard let date = HabitCalendar.date(day) else { return day }
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = pattern
        return f.string(from: date)
    }

    private static func capitalized(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// «Ноябрь 2026» for another year, «Ноябрь» for this one.
    static func month(_ month: String, today: String) -> String {
        let name = capitalized(format(month + "-01", "LLLL"))
        return month.prefix(4) == today.prefix(4) ? name : "\(name) \(month.prefix(4))"
    }

    /// «Чт, 27 ноября».
    static func dayTitle(_ day: String) -> String { capitalized(format(day, "EEEEEE, d MMMM")) }

    static func dayNumber(_ day: String) -> String { String(Int(day.suffix(2)) ?? 0) }

    static func relative(_ day: String, today: String) -> String? {
        if day == today { return "сегодня" }
        if day == HabitCalendar.previous(today) { return "вчера" }
        if day == PlanDomain.addDays(dateStr: today, days: -2) { return "позавчера" }
        return nil
    }

    /// Every day of «ГГГГ-ММ».
    static func days(ofMonth month: String) -> [String] {
        var days: [String] = []
        var day = month + "-01"
        while day.hasPrefix(month) && days.count < 31 {
            days.append(day)
            day = HabitCalendar.next(day)
        }
        return days
    }

    static func shift(_ month: String, by n: Int) -> String {
        let parts = month.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 2 else { return month }
        let total = parts[0] * 12 + (parts[1] - 1) + n
        return String(format: "%04d-%02d", total / 12, total % 12 + 1)
    }

    static func markWords(_ mark: HabitDayMark) -> String? {
        switch mark {
        case .free: return nil
        case .missed: return "привычки не отмечены"
        case .part: return "часть привычек"
        case .done: return "все привычки"
        case .restored: return "серия восстановлена"
        }
    }
}

/// What the calendar shows for one day: the habit mark and the two dots.
struct CalendarDayInfo {
    let day: String
    let mark: HabitDayMark
    let workout: Bool
    let plansDone: Bool
}

@MainActor
enum CalendarData {
    static func info(_ days: [String], habit: Habit?, habits: HabitStore, workouts: WorkoutStore, plans: PlanStore) -> [CalendarDayInfo] {
        guard let first = days.first, let last = days.last else { return [] }
        let trained = Set(workouts.activityDays(from: first, to: last))
        return days.map { day in
            let p = plans.daySummary(for: day)
            return CalendarDayInfo(day: day, mark: habits.dayMark(day, habit: habit), workout: trained.contains(day),
                                   plansDone: p.total > 0 && p.done == p.total)
        }
    }
}

struct CalendarDayCell: View {
    let info: CalendarDayInfo
    let today: String
    var size: CGFloat = 40

    private var isFuture: Bool { info.day > today }
    /// Today undone is not a miss yet; the future has no mark.
    private var mark: HabitDayMark {
        if isFuture || (info.day == today && info.mark == .missed) { return .free }
        return info.mark
    }

    var body: some View {
        VStack(spacing: 4) {
            Text(CalendarText.dayNumber(info.day))
                .font(DS.Fonts.text(16, .bold, relativeTo: .callout))
                .foregroundColor(textColor)
                .frame(width: size, height: size)
                .background(cellBackground)
                .overlay {
                    if info.day == today {
                        Circle().stroke(DS.Colors.accent, lineWidth: 3).padding(-4)
                    }
                }
            HStack(spacing: 4) {
                if info.workout && !isFuture { Circle().fill(DS.Colors.workout).frame(width: 7, height: 7) }
                if info.plansDone && !isFuture { Circle().fill(DS.Colors.plans).frame(width: 7, height: 7) }
            }
            .frame(height: 7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var textColor: Color {
        switch mark {
        case .done: return CalendarStyle.onFire
        case .restored: return CalendarStyle.ice
        case .missed: return DS.Colors.textSecondary
        case .part, .free: return isFuture ? DS.Colors.textMuted : DS.Colors.textPrimary
        }
    }

    @ViewBuilder private var cellBackground: some View {
        switch mark {
        case .done: Circle().fill(CalendarStyle.fire)
        case .part:
            ZStack {
                Circle().stroke(DS.Colors.hairline, lineWidth: 3)
                Circle().trim(from: 0, to: 0.5).stroke(CalendarStyle.fireEdge, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .padding(1.5)
        case .restored: Circle().fill(CalendarStyle.iceFill).overlay(Circle().strokeBorder(CalendarStyle.ice, lineWidth: 2))
        case .missed: Circle().strokeBorder(DS.Colors.hairline, lineWidth: 2)
        case .free: Color.clear
        }
    }

    private var spoken: String {
        var parts = [CalendarText.dayTitle(info.day)]
        if let words = CalendarText.markWords(mark) { parts.append(words) }
        if info.workout && !isFuture { parts.append("тренировка") }
        if info.plansDone && !isFuture { parts.append("планы выполнены") }
        return parts.joined(separator: ", ")
    }
}

/// Where the calendar sheet opens: the month, or straight on one day.
enum CalendarRoute: Identifiable {
    case month
    case day(String)
    var id: String {
        switch self {
        case .month: return "month"
        case .day(let d): return d
        }
    }
}

/// «Сегодня»: the current week. A day opens that day; «Месяц» opens the month.
struct CalendarWeekCard: View {
    @ObservedObject var habits: HabitStore
    @ObservedObject var workouts: WorkoutStore
    @ObservedObject var plans: PlanStore
    let today: String
    let streakDays: Int
    let open: (CalendarRoute) -> Void

    var body: some View {
        let days = (0..<7).map { PlanDomain.addDays(dateStr: HabitCalendar.weekStart(today), days: $0) }
        let infos = CalendarData.info(days, habit: nil, habits: habits, workouts: workouts, plans: plans)
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionHeader(headline)
                Button { open(.month) } label: {
                    Text("Месяц")
                        .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                        .foregroundColor(DS.Colors.today)
                        .frame(minHeight: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Открыть календарь месяца")
            }
            HStack(spacing: 2) {
                ForEach(Array(infos.enumerated()), id: \.offset) { index, info in
                    VStack(spacing: 6) {
                        Text(CalendarStyle.letters[index])
                            .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                            .foregroundColor(DS.Colors.textMuted)
                            .accessibilityHidden(true)
                        Button { open(.day(info.day)) } label: { CalendarDayCell(info: info, today: today) }
                            .buttonStyle(.plain)
                            .disabled(info.day > today)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Colors.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .accessibilityIdentifier("today.calendar")
    }

    private var headline: String {
        let month = CalendarText.month(String(today.prefix(7)), today: today)
        guard streakDays > 0 else { return month }
        return "\(month) · серия " + ReviewFormat.plural(streakDays, "день", "дня", "дней")
    }
}

/// The month with the habit filter and the legend; a past day opens its details.
struct CalendarSheet: View {
    @ObservedObject var habits: HabitStore
    @ObservedObject var workouts: WorkoutStore
    @ObservedObject var plans: PlanStore
    let today: String
    let streakDays: Int
    @State private var month: String
    @State private var filterId: String?
    @State private var path: [String]
    @Environment(\.dismiss) private var dismiss

    init(habits: HabitStore, workouts: WorkoutStore, plans: PlanStore, today: String, streakDays: Int, route: CalendarRoute) {
        self.habits = habits
        self.workouts = workouts
        self.plans = plans
        self.today = today
        self.streakDays = streakDays
        if case .day(let day) = route {
            _month = State(initialValue: String(day.prefix(7)))
            _path = State(initialValue: [day])
        } else {
            _month = State(initialValue: String(today.prefix(7)))
            _path = State(initialValue: [])
        }
    }

    private var filter: Habit? { habits.activeHabits.first { $0.id == filterId } }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Text(CalendarText.month(month, today: today))
                            .font(DS.Fonts.display(28, relativeTo: .largeTitle))
                            .foregroundColor(DS.Colors.textPrimary)
                        Spacer()
                        monthButton("chevron.left", "Предыдущий месяц", -1)
                        monthButton("chevron.right", "Следующий месяц", 1)
                            .disabled(month >= String(today.prefix(7)))
                    }
                    if let streak = streakLine {
                        Text(streak)
                            .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.textSecondary)
                    }
                    if !habits.activeHabits.isEmpty { chips }
                    grid
                    legend
                }
                .padding(.horizontal, DS.Metrics.screenGutter)
                .padding(.vertical, 18)
            }
            .background(DS.Colors.canvas.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .navigationDestination(for: String.self) { day in
                CalendarDayView(habits: habits, workouts: workouts, plans: plans, day: day, today: today) { dismiss() }
            }
        }
        .presentationDetents([.large])
    }

    private var streakLine: String? {
        if let filter { return HabitText.streak(habits.streak(for: filter, today: today)).map { "«\(filter.title)»: \($0)" } }
        return streakDays > 0 ? "Серия: " + ReviewFormat.plural(streakDays, "день", "дня", "дней") : nil
    }

    private func monthButton(_ icon: String, _ label: String, _ step: Int) -> some View {
        Button { month = CalendarText.shift(month, by: step) } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(DS.Colors.accent)
                .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Все привычки", nil)
                ForEach(habits.activeHabits) { chip($0.title, $0.id) }
            }
        }
    }

    private func chip(_ title: String, _ id: String?) -> some View {
        Button { filterId = id } label: { FilterChip(title: title, isActive: filterId == id, showsChevron: false) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(filterId == id ? .isSelected : [])
    }

    private var grid: some View {
        let days = CalendarText.days(ofMonth: month)
        let infos = CalendarData.info(days, habit: filter, habits: habits, workouts: workouts, plans: plans)
        let blanks = max(0, HabitCalendar.isoWeekday(days.first ?? "") - 1)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(CalendarStyle.letters, id: \.self) { letter in
                Text(letter)
                    .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textMuted)
                    .accessibilityHidden(true)
            }
            ForEach(0..<blanks, id: \.self) { _ in Color.clear.frame(height: 1) }
            ForEach(infos, id: \.day) { info in
                Button { path.append(info.day) } label: { CalendarDayCell(info: info, today: today) }
                    .buttonStyle(.plain)
                    .disabled(info.day > today)
            }
        }
        .padding(12)
        .background(DS.Colors.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private var legend: some View {
        let items: [(AnyView, String)] = [
            (AnyView(Circle().fill(CalendarStyle.fire)), filter == nil ? "все" : "сделано"),
            (AnyView(Circle().stroke(CalendarStyle.fireEdge, lineWidth: 2.5)), "часть"),
            (AnyView(Circle().fill(CalendarStyle.iceFill).overlay(Circle().strokeBorder(CalendarStyle.ice, lineWidth: 2))), "восстановлен"),
            (AnyView(Circle().fill(DS.Colors.workout)), "тренировка"),
            (AnyView(Circle().fill(DS.Colors.plans)), "планы")
        ]
        return FlowLegend(items: filter == nil ? items : items.enumerated().filter { $0.offset != 1 }.map { $0.element })
    }
}

private struct FlowLegend: View {
    let items: [(AnyView, String)]
    var body: some View {
        let rows = [Array(items.prefix(3)), Array(items.dropFirst(3))]
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<rows.count, id: \.self) { r in
                HStack(spacing: 14) {
                    ForEach(0..<rows[r].count, id: \.self) { i in
                        HStack(spacing: 6) {
                            rows[r][i].0.frame(width: 14, height: 14)
                            Text(rows[r][i].1)
                                .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                                .foregroundColor(DS.Colors.textSecondary)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// One day: its habits (with «Восстановить серию» on a missed one), its workouts and its tasks.
struct CalendarDayView: View {
    @ObservedObject var habits: HabitStore
    @ObservedObject var workouts: WorkoutStore
    @ObservedObject var plans: PlanStore
    let day: String
    let today: String
    let close: () -> Void

    var body: some View {
        let due = habits.habits.filter { HabitEngine.isDue($0, day: day, marks: habits.marks[$0.id] ?? [:], context: habits.context) }
        let restorable = due.filter { habits.canRestore($0, on: day, today: today) }
        let sessions = WorkoutSummary.counted(workouts.records)
            .filter { WorkoutSummary.dayKey($0.startedAt) == day }
            .sorted { $0.startedAt < $1.startedAt }
        let tasks = PlanDomain.visibleItems(plans.plans)
            .filter { $0.kind == "task" && $0.date == day && $0.alarmDeleted != true }
            .sorted { ($0.time ?? "99:99", $0.title) < ($1.time ?? "99:99", $1.title) }
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text(CalendarText.dayTitle(day))
                        .font(DS.Fonts.display(26, relativeTo: .title))
                        .foregroundColor(DS.Colors.textPrimary)
                    Spacer()
                    if let rel = CalendarText.relative(day, today: today) {
                        Text(rel)
                            .font(DS.Fonts.text(14, .bold, relativeTo: .footnote))
                            .foregroundColor(CalendarStyle.ice)
                    }
                }
                card {
                    let doneCount = due.filter { habits.isDone($0, on: day) }.count
                    SectionHeader(due.isEmpty ? "Привычки" : "Привычки · \(doneCount) из \(due.count)")
                    if due.isEmpty { muted("Привычек на этот день не было") }
                    ForEach(due) { habit in habitRow(habit) }
                }
                ForEach(restorable) { habit in restoreBlock(habit) }
                card {
                    SectionHeader("Тренировка")
                    if sessions.isEmpty { muted("Тренировок не было") }
                    ForEach(sessions, id: \.id) { record in
                        Button {
                            close()
                            DeepLinks.shared.open(.workoutSession(record.id))
                        } label: {
                            row(nil, sessionLine(record))
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Открыть в истории")
                    }
                }
                card {
                    let done = tasks.filter { $0.completed == true }.count
                    SectionHeader(tasks.isEmpty ? "Планы" : "Планы · \(done) из \(tasks.count) выполнены")
                    if tasks.isEmpty { muted("Задач не было") }
                    ForEach(tasks, id: \.id) { task in row(task.completed == true ? .done : .open, task.title) }
                }
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.vertical, 18)
        }
        .background(DS.Colors.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }

    private enum Status { case done, frozen, open }

    private func habitRow(_ habit: Habit) -> some View {
        let status: Status = habits.isDone(habit, on: day) ? .done : habits.isFrozen(habit, on: day) ? .frozen : .open
        let amount = habits.amount(habit, on: day)
        var title = habit.title
        if habit.target.isCountable { title += " · \(amount) из \(habit.target.amount)" }
        return row(status, title)
    }

    private func restoreBlock(_ habit: Habit) -> some View {
        let left = habits.restoresLeft(habit, month: String(day.prefix(7)))
        let until = day == HabitCalendar.previous(today) ? "можно до конца завтрашнего дня" : "можно до конца сегодняшнего дня"
        let inMonth = day.prefix(7) == today.prefix(7) ? "в этом месяце" : "в прошлом месяце"
        return VStack(spacing: 8) {
            Button {
                if habits.restore(habit, on: day, today: today) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                }
            } label: {
                Label("Восстановить серию «\(habit.title)»", systemImage: "snowflake")
                    .font(DS.Fonts.text(17, .bold))
                    .foregroundColor(DS.Colors.onAccent)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(DS.Colors.accent, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(PressScaleStyle())
            Text("Осталось \(left) из \(HabitEngine.restoresPerMonth) \(inMonth) · \(until)")
                .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                .foregroundColor(DS.Colors.textMuted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
    }

    private func sessionLine(_ record: WorkoutRecord) -> String {
        var parts = [record.title ?? "Тренировка"]
        let minutes = record.durationSeconds / 60
        if minutes > 0 { parts.append("\(minutes) мин") }
        parts.append(ReviewFormat.plural(record.doneSetCount, "подход", "подхода", "подходов"))
        return parts.joined(separator: " · ")
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) { content() }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Colors.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func muted(_ text: String) -> some View {
        Text(text)
            .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
            .foregroundColor(DS.Colors.textMuted)
            .padding(.vertical, 6)
    }

    private func row(_ status: Status?, _ title: String) -> some View {
        HStack(spacing: 12) {
            if let status { box(status) }
            Text(title)
                .font(DS.Fonts.text(17, .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .frame(minHeight: DS.Metrics.minHitTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + (status == .done ? ", выполнено" : status == .frozen ? ", серия восстановлена" : status == .open ? ", не выполнено" : ""))
    }

    @ViewBuilder private func box(_ status: Status) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        switch status {
        case .done:
            Image(systemName: "checkmark").font(.system(size: 14, weight: .heavy)).foregroundColor(DS.Colors.canvas)
                .frame(width: 28, height: 28).background(DS.Colors.positive, in: shape)
        case .frozen:
            Image(systemName: "snowflake").font(.system(size: 13, weight: .bold)).foregroundColor(CalendarStyle.ice)
                .frame(width: 28, height: 28).background(CalendarStyle.iceFill, in: shape).overlay(shape.strokeBorder(CalendarStyle.ice, lineWidth: 2))
        case .open:
            shape.strokeBorder(DS.Colors.hairline, lineWidth: 2).frame(width: 28, height: 28)
        }
    }
}
