import SwiftUI

/// Home (docs/design/ui-2026-12/02-today.webp), one screen without scrolling on an iPhone 15:
/// header · «Сейчас» with the rings · «Дальше по дню» · habits · the week's goal with the streak.
/// Money, pinned notes, the week's progress and «Итоги дня» live in their own places; the evening reminder still opens «Итоги» here.
public struct TodayScreen: View {
    @ObservedObject var plans: PlanStore
    @ObservedObject var finance: FinanceStore
    @ObservedObject var workouts: WorkoutStore
    /// Not a binding to the open section: that one redrew the whole screen at every section change.
    var onOpenWorkout: () -> Void
    @Binding var showSettings: Bool
    /// Notes feed the week summary and the streak; nil until the root view passes them.
    var notes: NotesStore? = nil
    /// The account's encrypted `reviews` collection; nil while the vault is locked (reviews then stay in a local file).
    var reviewsVault: VaultCollection<ReviewDayRecord>? = nil
    /// Voice input for the review line; nil: typing only.
    var inputs: InputDrafts? = nil
    /// The app-wide streak for a day; nil hides the line.
    var appStreak: ((String) -> StreakState)? = nil
    var dictation: SpeechDictation? = nil
    /// Kept for RootView's call; round 6 opens goals and habits through `DeepLinks` (`.goals`, `.habits`).
    var onOpenGoals: (() -> Void)? = nil
    var onOpenHabits: (() -> Void)? = nil
    /// Grows when the day-review reminder is tapped (ReviewNotifications); opens «Итоги» on the day.
    var reviewRequest: Int = 0
    /// Opens «Планы» with the field for a new plan.
    var onAddPlan: () -> Void = {}
    /// Owned by AppModel so Plans (spheres) sees the same week ratings.
    @ObservedObject var review: ReviewStore
    @ObservedObject private var goals = GoalStore.shared
    @ObservedObject private var habitStore = HabitStore.shared
    /// A section that is off leaves no tile, ring or line here (its data stays).
    @ObservedObject private var sections = SectionSettings.shared
    /// Read so the whole screen is drawn again at midnight: date line, rings, «Дальше сегодня», the program day.
    @Environment(\.dayKey) private var dayKey
    @Environment(\.headerShortcuts) private var shortcuts
    @State private var summaryOpen = false
    @State private var summaryMode: SummaryScreen.Mode = .day
    /// «ещё 4» under the first three rows was pressed.
    @State private var showsWholeDay = false
    @Environment(\.dynamicTypeSize) private var typeSize
    /// «Настройки → Общие → Сегодня»: cards the owner switched off.
    @AppStorage(SectionPrefs.Key.todayHidden) private var hiddenCards = ""

    private func show(_ card: SectionPrefs.TodayCard) -> Bool { !SectionPrefs.hiddenCards(hiddenCards).contains(card.rawValue) }

    public var body: some View {
        #if DEBUG
        let _ = RedrawCount.body("TodayScreen") { Self._printChanges() }
        #endif
        NavigationStack {
            ZStack {
                SectionBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Metrics.blockGap) {
                        ScreenHeader("Сегодня", kicker: Self.dateLine(Date()), openCalendar: { shortcuts?.openCalendar(nil) }) {}
                        if show(.now), sections.isOn(.plans) || sections.isOn(.workout) { nowBlock }
                        if sections.isOn(.plans) {
                            if show(.next), !(show(.now) && dayIsEmpty) {
                                nextBlock
                                    .tourTarget("today.next")
                            }
                            if show(.habits) { habitsBlock }
                            if show(.goals) { goalBlock }
                        }
                    }
                    .padding(.horizontal, DS.Metrics.screenGutter)
                    .padding(.top, 8)
                    .padding(.bottom, 12)
                }
                .tourScrollHost()
                .refreshable { await plans.reload() }
            }
            // «ДОН!» when the last task of the day is ticked.
            .donStamp(on: AnimeWin.allDone(todayItems.filter { $0.item.kind == "task" && $0.item.date == reviewDay }.map { $0.item.completed == true }))
            .shellRoot()
            .toolbar(.hidden, for: .navigationBar)
        }
        .onChange(of: reviewRequest) { _, _ in openSummary(.day) }
        .fullScreenCover(isPresented: $summaryOpen) {
            SummaryScreen(
                review: review,
                day: reviewDay,
                sources: reviewSources,
                moveOpen: { await moveOpenToTomorrow($0) },
                inputs: inputs,
                dictation: dictation,
                spheres: goals.spheres.map { ReviewSphere(id: $0.id, title: $0.title) },
                initialMode: summaryMode,
                onOpen: { link in
                    summaryOpen = false
                    DeepLinks.shared.open(link)
                }
            )
            .environment(\.sectionAccent, DS.Colors.today)
        }
        // A place asked for elsewhere (Progress, the mascot) must not stay hidden under «Итоги».
        .onReceive(DeepLinks.shared.$pending) { link in
            if link != nil, summaryOpen { summaryOpen = false }
        }
        .task {
            syncReviewOwner()
            review.setCollection(reviewsVault)
            finance.refreshSummary(today: PlanDomain.today())
            if ScreenshotRoute.is("summary") { openSummary(.day) }
            if ScreenshotRoute.demoData {
                seedScreenshotDemo()
            } else {
                await plans.reload()
            }
        }
        // Reviews follow the signed-in account: money switches owner on sign-in and sign-out.
        .onChange(of: finance.state) { _, _ in syncReviewOwner() }
        .onChange(of: reviewsVault?.isAvailable) { _, _ in review.setCollection(reviewsVault) }
        .onChange(of: dayKey) { _, day in finance.refreshSummary(today: day) }
    }

    /// Debug screenshots: «Сегодня» opens first, before Plans and Money seed themselves, so it puts the same
    /// made-up plans and money in memory. Nothing is written: plans skip disk/alarm sync, money has no owner.
    private func seedScreenshotDemo() {
        #if DEBUG
        let today = PlanDomain.today(timeZone: plans.timeZone)
        if plans.plans.isEmpty {
            plans.plans = PlansDemo.plans(today: today, timeZone: plans.timeZone)
            plans.selectedDate = today
        }
        let moneyDay = FinanceText.today()
        finance.showScreenshotDemo(MoneyDemo.state(today: moneyDay), today: moneyDay)
        #endif
    }

    private func openSummary(_ mode: SummaryScreen.Mode) {
        summaryMode = mode
        summaryOpen = true
    }

    private func open(_ link: DeepLink) { DeepLinks.shared.open(link) }

    private var reviewDay: String { PlanDomain.today(timeZone: plans.timeZone) }

    private var zone: TimeZone { TimeZone(identifier: plans.timeZone) ?? .current }

    // MARK: Сейчас

    private var activeSession: WorkoutSessionState? {
        workouts.activeSession.flatMap { $0.phase != .complete ? $0 : nil }
    }

    private var weekday: Int {
        WorkoutProgram.weekday(of: Date(), timeZone: TimeZone(identifier: plans.timeZone) ?? .current)
    }

    /// Today's day of the program, else the nearest next one (the same rule as `TodayWorkoutSummary`).
    private func programDay(today: Bool) -> WorkoutDayPlan? {
        let days = (workouts.training?.days ?? []).filter { (1...7).contains($0.weekday) }
        if today { return days.first { $0.weekday == weekday } }
        return days.min { ($0.weekday - weekday + 7) % 7 < ($1.weekday - weekday + 7) % 7 }
    }

    /// Saved, unfinished plans of today that are still ahead, by time.
    private var openToday: [AgendaItem] {
        let saved = Set(plans.plans.map(\.id))
        return plans.upcomingAgenda.filter { $0.displayDate == reviewDay && (saved.contains($0.id) || $0.item.kind == "event") }
    }

    private var hero: TodayHero {
        let showWorkout = sections.isOn(.workout)
        let showPlans = sections.isOn(.plans)
        let session = showWorkout ? activeSession : nil
        let name = session.map { $0.exercises.indices.contains($0.exerciseIndex) ? $0.title(at: $0.exerciseIndex) : "" } ?? ""
        let line = showWorkout
            ? TodayWorkoutSummary.make(active: session != nil, currentName: name, days: workouts.training?.days ?? [], weekday: weekday)
            : nil
        var detail = ""
        if let session {
            detail = session.exercises.isEmpty ? "" : "Упражнение \(min(session.exerciseIndex + 1, session.exercises.count)) из \(session.exercises.count)"
        } else if let line, let day = programDay(today: line.kind == .today) {
            detail = TodayWorkoutSummary.estimate(day)
        }
        let upcoming = showPlans ? openToday : []
        let next = upcoming.first.map { (title: $0.item.title, time: $0.startMin.map(TodayFormat.clock) ?? "") }
        return TodayHeroSummary.make(
            workout: line, workoutDetail: detail,
            workoutDoneToday: showWorkout && workouts.daySummary(for: reviewDay).completed,
            nextPlan: next, openPlans: upcoming.count
        )
    }

    /// The plan the hero shows; it is not repeated in «Дальше по дню».
    private func heroPlan(_ hero: TodayHero) -> AgendaItem? { hero.kind == .plan ? openToday.first : nil }

    /// Without «Планы» an empty hero would only point at a section that is off: then there is no block.
    @ViewBuilder
    private var nowBlock: some View {
        let hero = self.hero
        if hero.kind != .empty || sections.isOn(.plans) {
            let plan = heroPlan(hero)
            let habits = sections.isOn(.plans) ? habitsSummary : nil
            let left = hero.kind == .empty ? (habits?.rows ?? []).filter { !$0.done }.prefix(3).map(\.title) : []
            TimelineView(.everyMinute) { context in
                TodayNowBlock(
                    heading: hero.kind == .activeWorkout || hero.kind == .nextWorkout ? hero.kicker : "Сейчас",
                    title: left.isEmpty ? hero.title : "Осталось отметить",
                    facts: heroFacts(hero, plan: plan, now: TodayFormat.minute(of: context.date, in: zone)),
                    lines: left,
                    rings: show(.rings) && sections.isOn(.plans) ? rings(habits) : [],
                    actionTitle: isTask(plan) ? "Готово" : hero.action,
                    open: { if left.isEmpty { heroOpen(hero) } else { open(.habits) } },
                    primary: { heroPrimary(hero, plan: plan) }
                )
            }
            .tourTarget("today.hero")
        }
    }

    private func heroFacts(_ hero: TodayHero, plan: AgendaItem?, now: Int) -> [TodayFact] {
        guard let plan else {
            return hero.detail.components(separatedBy: " · ").filter { !$0.isEmpty }
                .map { TodayFact(icon: $0.contains("минут") ? "clock" : "dumbbell", text: $0) }
        }
        guard let start = plan.startMin, plan.item.allDay != true else { return [] }
        return [TodayFact(icon: "calendar", text: plan.displayTime), TodayFact(icon: "clock", text: TodayFormat.until(start, now: now))]
    }

    private func rings(_ habits: HabitsSummaryBlock?) -> [TodayRingModel] {
        let day = plans.daySummary(for: reviewDay)
        return [
            TodayRingModel(name: "Планы", icon: "checklist", done: day.done, total: day.total, color: DS.Colors.today,
                           action: { open(.plansAll) }),
            TodayRingModel(name: "Привычки", icon: "repeat", done: habits?.done ?? 0, total: habits?.total ?? 0,
                           color: DS.Colors.rose, action: { open(.habits) }),
        ]
    }

    /// A saved task can be ticked; an event or an unsaved draft cannot.
    private func isTask(_ agenda: AgendaItem?) -> Bool {
        guard let agenda else { return false }
        return agenda.item.kind == "task" && plans.plans.contains { $0.id == agenda.id }
    }

    private func toggle(_ agenda: AgendaItem) {
        Task { await plans.toggleTaskCompletion(id: agenda.id, completed: agenda.item.completed != true) }
    }

    private func heroOpen(_ hero: TodayHero) {
        switch hero.kind {
        case .activeWorkout, .workout, .nextWorkout: onOpenWorkout()
        case .plan: open(.plansAll)
        case .empty: onAddPlan()
        }
    }

    private func heroPrimary(_ hero: TodayHero, plan: AgendaItem?) {
        if let plan, isTask(plan) {
            toggle(plan)
            return
        }
        if hero.kind == .workout, activeSession == nil, let day = programDay(today: true) {
            workouts.startWorkout(day: day)
        }
        heroOpen(hero)
    }

    // MARK: Дальше по дню

    /// Today's plans (done ones stay, struck through); drafts that were never saved are not shown.
    private var todayItems: [AgendaItem] {
        let saved = Set(plans.plans.map(\.id))
        let drafts = Set(plans.draftPlans.map(\.id))
        return plans.agenda(for: reviewDay).filter { agenda in
            if drafts.contains(agenda.id) && !saved.contains(agenda.id) { return false }
            return agenda.item.date == reviewDay || agenda.item.completed != true
        }
    }

    /// Nothing to list: «Сейчас» already says so and offers to plan, a second empty block would only repeat it.
    private var dayIsEmpty: Bool { hero.kind == .empty && todayItems.isEmpty && plans.upcomingAgenda.isEmpty }

    /// What is left today, then what is done; three rows until «ещё» is pressed.
    private var nextBlock: some View {
        let heroID = heroPlan(hero)?.id
        let items = todayItems.filter { $0.id != heroID }
        let left = items.filter { $0.item.completed != true }.map { dayRow($0) }
        let workoutRows = DayTimeline.marks(agenda: [], day: reviewDay,
                                            workouts: sections.isOn(.workout) ? workouts.records : [], timeZone: zone)
            .map { DayTimelineRow(id: $0.id, minute: $0.minute, title: $0.title, done: true, agenda: nil) }
        let done = items.filter { $0.item.completed == true }.map { dayRow($0) } + workoutRows
        let later = todayItems.isEmpty ? Array(plans.upcomingAgenda.filter { $0.displayDate != reviewDay }.prefix(3)) : []
        let first = Array(left.prefix(3))
        let rest = left.count - first.count + done.count
        let shown = showsWholeDay ? left + done : first
        let more = left.count > 3 ? TodaySummary.moreText(rest) : "Готово · \(done.count)"
        return VStack(alignment: .leading, spacing: 0) {
            BlockLink(title: todayItems.isEmpty && !later.isEmpty ? "Дальше" : "Дальше по дню", destination: "Все планы") { open(.plansAll) }
                // In the heading the toggle costs no height; large text gets it as a row of its own, below.
                .overlay(alignment: .trailing) {
                    if rest > 0, !typeSize.isAccessibilitySize { wholeDayToggle(more).padding(.top, -12).padding(.bottom, -4).padding(.trailing, 24) }
                }
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                if index > 0 { rowDivider }
                nextRow(row)
            }
            ForEach(Array(later.enumerated()), id: \.element.id) { index, agenda in
                if index > 0 { rowDivider }
                TodayNextRow(title: agenda.item.title, time: Self.when(agenda), icon: agenda.item.look.icon, color: agenda.item.look.color, owner: .plan(agenda.item.id),
                             done: false, open: { open(.plansAll) }, tick: nil)
            }
            if left.isEmpty && later.isEmpty {
                AddTile(title: "Добавить план", action: onAddPlan)
                    .padding(.top, 4)
            }
            if rest > 0, typeSize.isAccessibilitySize { wholeDayToggle(more).frame(maxWidth: .infinity) }
        }
        .animation(DS.Motion.quick, value: shown.map(\.id) + later.map(\.id))
        .padding(12)
        .block()
    }

    private func wholeDayToggle(_ more: String) -> some View {
        Button { withAnimation(DS.Motion.quick) { showsWholeDay.toggle() } } label: {
            Chip(text: showsWholeDay ? "Свернуть" : more)
                .frame(minHeight: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint(showsWholeDay ? "" : "Показать весь день")
    }

    private var rowDivider: some View {
        Rectangle().fill(DS.Colors.hairline).frame(height: 1).padding(.leading, 44).accessibilityHidden(true)
    }

    private func dayRow(_ agenda: AgendaItem) -> DayTimelineRow {
        DayTimelineRow(id: "plan-\(agenda.id)", minute: agenda.item.allDay == true ? nil : agenda.startMin,
                       title: agenda.item.title, done: agenda.item.completed == true, agenda: agenda)
    }

    private func nextRow(_ row: DayTimelineRow) -> some View {
        var tick: (() -> Void)?
        if let agenda = row.agenda, isTask(agenda) { tick = { toggle(agenda) } }
        return TodayNextRow(
            title: row.title,
            time: row.minute.map(TodayFormat.clock) ?? "",
            icon: row.agenda?.item.look.icon ?? "dumbbell",
            color: row.agenda?.item.look.color ?? DS.Colors.workout,
            owner: row.agenda.map { IconOwner.plan($0.item.id) },
            done: row.done,
            busy: row.agenda.map { plans.pendingTaskIds.contains($0.id) } ?? false,
            open: { open(row.agenda == nil ? .workoutHistory(.week) : .plansAll) },
            tick: tick
        )
    }

    // MARK: Привычки · цель недели

    private var habitsSummary: HabitsSummaryBlock? {
        if ScreenshotRoute.demoData {
            let rows = PlansDemo.habits.map {
                SummaryHabitRow(id: $0.id, title: $0.title, done: $0.count >= $0.goal, auto: $0.isAuto,
                                detail: $0.goal > 1 ? "\($0.count) из \($0.goal)" : "")
            }
            return HabitsSummaryBlock(rows: rows, more: 0, done: rows.filter(\.done).count, total: rows.count)
        }
        return TodayHabitsSummary.make(habits: habitStore.habits, marks: habitStore.marks, day: reviewDay, context: habitStore.context)
    }

    @ViewBuilder
    private var habitsBlock: some View {
        if let block = habitsSummary {
            let colors = [DS.Colors.plans, DS.Colors.today, DS.Colors.rose, DS.Colors.money]
            VStack(alignment: .leading, spacing: 8) {
                BlockLink(title: block.more > 0 ? "Привычки · \(TodaySummary.moreText(block.more))" : "Привычки",
                          destination: "Все привычки") { open(.habits) }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: typeSize.isAccessibilitySize ? 2 : min(max(block.rows.count, 2), 4)), spacing: 6) {
                    ForEach(Array(block.rows.enumerated()), id: \.element.id) { index, row in
                        // The colour belongs to the habit, so ticking (which moves the tile) does not repaint it.
                        let place = habitStore.habits.firstIndex { $0.id == row.id } ?? index
                        TodayHabitTile(row: row, color: colors[place % colors.count]) {
                            if row.auto {
                                open(.habits)
                            } else if let habit = habitStore.habits.first(where: { $0.id == row.id }) {
                                habitStore.tapUndoable(habit, on: reviewDay)
                            }
                        }
                    }
                }
                .animation(DS.Motion.quick, value: block.rows.map(\.id))
            }
            .padding(12)
            .block()
            .tourTarget("today.habits")
        }
    }

    /// The week's goal, else the first active one.
    private var firstGoal: SummaryGoalRow? {
        if ScreenshotRoute.demoData {
            return SummaryGoalRow(id: "demo", title: "3 тренировки", text: "2 из 3", fraction: 2.0 / 3, isWeek: true)
        }
        let weekId = goals.weekGoal(today: reviewDay)?.goal.id
        return GoalsSummary.make(goals: goals.goals, weekGoalId: weekId, progressOf: { goals.progress(for: $0, today: reviewDay) })?.rows.first
    }

    /// The goal and the streak in one block; nothing while there is neither.
    @ViewBuilder
    private var goalBlock: some View {
        let streak = ScreenshotRoute.demoData ? 4 : appStreak?(reviewDay).days ?? 0
        let goal = firstGoal
        if goal != nil || streak > 0 {
            TodayGoalBlock(goal: goal, streakDays: streak, openCalendar: { shortcuts?.openCalendar(nil) }) { open(.goals) }
        }
    }

    // MARK: Helpers

    private func reviewSources() -> ReviewSources {
        ReviewSources.current(plans: plans, finance: finance, workouts: workouts, notes: notes)
    }

    private func syncReviewOwner() {
        let before = review.owner
        review.switchOwner(to: finance.owner)
        guard review.owner != before else { return }
        if review.owner == .none {
            ReviewReminder.cancel()
        } else {
            let settings = review.reminder
            Task { await ReviewReminder.apply(settings) }
        }
    }

    private func moveOpenToTomorrow(_ ids: [String]) async -> Bool {
        await plans.moveOpenToTomorrow(ids)
    }

    /// «пятница · 18 декабря» for the skewed tag; a long weekday takes the short month, so the tag stays on the title's line.
    static func dateLine(_ date: Date, timeZone: TimeZone = .current) -> String {
        func part(_ format: String) -> String {
            FormatterCache.date(format, locale: "ru_RU", timeZone: timeZone).string(from: date)
        }
        let weekday = part("EEEE")
        let day = weekday.count > 8 ? part("d MMM").replacingOccurrences(of: ".", with: "") : part("d MMMM")
        return "\(weekday) · \(day)"
    }

    /// "Сегодня, 10:00–11:00", or the short date for later days.
    static func when(_ agenda: AgendaItem) -> String {
        guard !agenda.displayDate.isEmpty else { return agenda.displayTime }
        if agenda.displayDate == PlanDomain.today() { return "Сегодня, \(agenda.displayTime)" }
        let zone = TimeZone(identifier: PlanDomain.defaultTimeZone)
        guard let date = FormatterCache.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: zone).date(from: agenda.displayDate) else { return agenda.displayTime }
        return "\(FormatterCache.date("d MMMM", locale: "ru_RU", timeZone: zone).string(from: date)), \(agenda.displayTime)"
    }
}
