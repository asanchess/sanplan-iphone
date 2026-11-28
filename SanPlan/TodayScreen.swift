import SwiftUI

/// Home, ported 1:1 from docs/design/canvas-r5/Main.html (round 6):
/// header · «Главное сейчас» · three rings · «Дальше сегодня» · habits · goals · pinned notes · «Прогресс недели» · «Итоги дня».
/// Habits, goals and notes are not on the canvas; they keep their phone-5 function in the same style and hide while empty.
/// Every card that points into another section opens the exact place through `DeepLinks`.
public struct TodayScreen: View {
    @ObservedObject var plans: PlanStore
    @ObservedObject var finance: FinanceStore
    @ObservedObject var workouts: WorkoutStore
    @Binding var selectedTab: MainTab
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
    /// Owned by AppModel so Plans (spheres) sees the same week ratings.
    @ObservedObject var review: ReviewStore
    @ObservedObject private var goals = GoalStore.shared
    @ObservedObject private var habitStore = HabitStore.shared
    /// A section that is off leaves no tile, ring or line here (its data stays).
    @ObservedObject private var sections = SectionSettings.shared
    @Environment(\.headerShortcuts) private var shortcuts
    /// Read so the whole screen is drawn again at midnight: date line, rings, «Дальше сегодня», the program day.
    @Environment(\.dayKey) private var dayKey
    @State private var summaryOpen = false
    @State private var calendarRoute: CalendarRoute?
    @State private var summaryMode: SummaryScreen.Mode = .day
    /// «Настройки → Общие → Сегодня»: cards the owner switched off.
    @AppStorage(SectionPrefs.Key.todayHidden) private var hiddenCards = ""

    private func show(_ card: SectionPrefs.TodayCard) -> Bool { !SectionPrefs.hiddenCards(hiddenCards).contains(card.rawValue) }

    public var body: some View {
        NavigationStack {
            ZStack {
                DS.Colors.canvas.ignoresSafeArea()
                TodayBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        ScreenHeader("Сегодня", kicker: Self.dateLine(Date(), timeZone: plans.timeZone)) {}
                        if show(.calendar), sections.isOn(.plans) {
                            CalendarWeekCard(habits: habitStore, workouts: workouts, plans: plans, today: reviewDay,
                                             streakDays: appStreak?(reviewDay).days ?? 0) { calendarRoute = $0 }
                        }
                        // Dashboard order (owner 19.11, D-A): rings first, then «Сейчас», then the day line.
                        if show(.rings), sections.isOn(.plans) || sections.isOn(.money) {
                            ringsRow
                                .tourTarget("today.rings")
                        }
                        if show(.now), sections.isOn(.plans) || sections.isOn(.workout) { heroCard }
                        if sections.isOn(.plans) {
                            if show(.next) {
                                nextSection
                                    .tourTarget("today.next")
                            }
                            if show(.habits) {
                                habitsSection
                                    .tourTarget("today.habits")
                            }
                            if show(.goals) { goalsSection }
                        }
                        if show(.notes), sections.isOn(.notes) { pinnedNotesSection }
                        if show(.progress) {
                            progressCard
                                .tourTarget("today.progress")
                        }
                        if show(.review) {
                            reviewButton
                                .tourTarget("today.review")
                        }
                    }
                    .padding(.horizontal, DS.Metrics.screenGutter)
                    .padding(.top, 18)
                    .padding(.bottom, 24)
                }
                .tourScrollHost()
                .refreshable { await plans.reload() }
            }
            // «ДОН!» when the last task of the day is ticked.
            .donStamp(on: AnimeWin.allDone(todayItems.filter { $0.item.kind == "task" && $0.item.date == reviewDay }.map { $0.item.completed == true }))
            .shellCaptureButton()
            .toolbar(.hidden, for: .navigationBar)
        }
        .onChange(of: reviewRequest) { _, _ in openSummary(.day) }
        .sheet(item: $calendarRoute) { route in
            CalendarSheet(habits: habitStore, workouts: workouts, plans: plans, today: reviewDay,
                          streakDays: appStreak?(reviewDay).days ?? 0, route: route)
        }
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
            if let screen = ScreenshotRoute.screen, screen.hasPrefix("calendar") {
                seedScreenshotHabits()
                calendarRoute = screen == "calendar-day" ? .day(HabitCalendar.previous(reviewDay)) : .month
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

    /// Debug screenshots only: three habits with a month of marks; yesterday «Чтение» is missed (restore button),
    /// the day before it is missed and restored (ice). Fixed ids, so a rerun adds nothing.
    private func seedScreenshotHabits() {
        #if DEBUG
        let store = HabitStore.shared
        let start = PlanDomain.addDays(dateStr: reviewDay, days: -40)
        let water = Habit(id: "screenshot-water", title: "Вода", target: HabitTarget(amount: 8, unit: "стаканов"), createdDay: start)
        let reading = Habit(id: "screenshot-read", title: "Чтение", createdDay: start)
        let sweet = Habit(id: "screenshot-sweet", title: "Без сладкого", createdDay: start)
        for habit in [water, reading, sweet] where !store.habits.contains(where: { $0.id == habit.id }) { store.add(habit) }
        for offset in 1...40 {
            let day = PlanDomain.addDays(dateStr: reviewDay, days: -offset)
            if offset % 9 != 4 { store.setAmount(water, on: day, amount: 8) }
            if offset > 2 && offset % 6 != 0 { store.setAmount(reading, on: day, amount: 1) }
            if offset % 7 != 5 { store.setAmount(sweet, on: day, amount: 1) }
        }
        store.setAmount(water, on: reviewDay, amount: 3)
        store.restore(reading, on: PlanDomain.addDays(dateStr: reviewDay, days: -2), today: reviewDay)
        #endif
    }

    private func openSummary(_ mode: SummaryScreen.Mode) {
        summaryMode = mode
        summaryOpen = true
    }

    private func open(_ link: DeepLink) { DeepLinks.shared.open(link) }

    private var reviewDay: String { PlanDomain.today(timeZone: plans.timeZone) }

    private static func minuteNow(in zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: Date())
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    // MARK: Главное сейчас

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
        let name = session.map { $0.exercises.indices.contains($0.exerciseIndex) ? $0.exercises[$0.exerciseIndex].name : "" } ?? ""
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

    /// Without «Планы» an empty hero would only point at a section that is off: then there is no hero.
    @ViewBuilder
    private var heroCard: some View {
        let hero = self.hero
        if hero.kind != .empty || sections.isOn(.plans) {
            TodayHeroCard(hero: hero, open: { heroOpen(hero) }, primary: { heroPrimary(hero) })
                .tourTarget("today.hero")
        }
    }

    private func heroOpen(_ hero: TodayHero) {
        switch hero.kind {
        case .activeWorkout, .workout, .nextWorkout: selectedTab = .workout
        case .plan, .empty: if sections.isOn(.plans) { open(.plansAll) }
        }
    }

    private func heroPrimary(_ hero: TodayHero) {
        if hero.kind == .workout, activeSession == nil, let day = programDay(today: true) {
            workouts.startWorkout(day: day)
        }
        heroOpen(hero)
    }

    // MARK: Три круга

    private var ringsRow: some View {
        let planDay = plans.daySummary(for: reviewDay)
        let habitDay = habitStore.daySummary(for: reviewDay)
        return HStack(spacing: 10) {
            if sections.isOn(.plans) {
            TodayRing(
                name: "Планы",
                value: planDay.total > 0 ? "\(planDay.done)/\(planDay.total)" : "—",
                fraction: planDay.total > 0 ? Double(planDay.done) / Double(planDay.total) : 0,
                color: DS.Colors.plans,
                spoken: planDay.total > 0 ? "Планы: \(planDay.done) из \(planDay.total)" : "Задач на сегодня нет",
                action: { open(.plansAll) }
            )
            TodayRing(
                name: "Привычки",
                value: habitDay.total > 0 ? "\(habitDay.done)/\(habitDay.total)" : "—",
                fraction: habitDay.total > 0 ? Double(habitDay.done) / Double(habitDay.total) : 0,
                color: DS.Colors.today,
                spoken: habitDay.total > 0 ? "Привычки: \(habitDay.done) из \(habitDay.total)" : "Привычек на сегодня нет",
                action: { open(.habits) }
            )
            }
            if sections.isOn(.money), show(.moneyRing) { moneyRing }
        }
    }

    /// «Можно потратить сегодня» against the day's share of the limits; without limits, the balance; else a dash.
    private var moneyRing: some View {
        let spend = finance.canSpendToday(on: reviewDay)
        let fallback = finance.summary?.spendableMinor ?? finance.summary?.balanceMinor
        let value: String
        let fraction: Double
        let name: String
        let spoken: String
        if let spend {
            value = TodayFormat.short(spend.amount)
            let limit = spend.dayLimit ?? 0
            fraction = limit > 0 ? min(max(Double(spend.amount) / Double(limit), 0), 1) : 0
            name = "Осталось, ₸"
            spoken = "\(CanSpendLine.title(amount: spend.amount)). \(spend.basis)"
        } else if let fallback {
            value = TodayFormat.short(fallback / 100)
            fraction = 0
            name = "Баланс, ₸"
            spoken = "Баланс \(ReviewFormat.tenge(fallback)). \(finance.canSpendGap(on: reviewDay) ?? "")"
        } else {
            value = "—"
            fraction = 0
            name = "Осталось, ₸"
            spoken = "Учёт денег не начат"
        }
        return TodayRing(name: name, value: value, fraction: fraction, color: DS.Colors.money, spoken: spoken,
                         action: { open(.moneyOverview(.week)) })
    }

    // MARK: Дальше сегодня

    /// Today's plans (done ones stay, struck through); drafts that were never saved are not shown.
    private var todayItems: [AgendaItem] {
        let saved = Set(plans.plans.map(\.id))
        let drafts = Set(plans.draftPlans.map(\.id))
        return plans.agenda(for: reviewDay).filter { agenda in
            if drafts.contains(agenda.id) && !saved.contains(agenda.id) { return false }
            return agenda.item.date == reviewDay || agenda.item.completed != true
        }
    }

    private var nextSection: some View {
        let items = todayItems
        let later = items.isEmpty ? Array(plans.upcomingAgenda.filter { $0.displayDate != reviewDay }.prefix(3)) : []
        let saved = Set(plans.plans.map(\.id))
        let zone = TimeZone(identifier: plans.timeZone) ?? .current
        let now = Self.minuteNow(in: zone)
        let workoutRows = DayTimeline.marks(agenda: [], day: reviewDay,
                                            workouts: sections.isOn(.workout) ? workouts.records : [], timeZone: zone)
            .map { DayTimelineRow(id: $0.id, minute: $0.minute, title: $0.title, done: true, agenda: nil) }
        let planRows = items.map {
            DayTimelineRow(id: "plan-\($0.id)", minute: $0.item.allDay == true ? nil : $0.startMin,
                           title: $0.item.title, done: $0.item.completed == true, agenda: $0)
        }
        let rows = (planRows + workoutRows).sorted { ($0.minute ?? Int.max) < ($1.minute ?? Int.max) }
        let nowIndex = rows.firstIndex { ($0.minute ?? Int.max) > now } ?? rows.count
        return VStack(alignment: .leading, spacing: 10) {
            TodaySectionTitle(
                title: items.isEmpty && !later.isEmpty ? "Дальше" : "Дальше сегодня",
                link: "Все планы",
                linkAction: { open(.plansAll) },
                icon: (name: "alarm", label: "Будильники", action: { open(.alarms) })
            )
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                if index == nowIndex { nowLine(now) }
                timeRow(row, past: (row.minute ?? Int.max) < now, saved: saved)
            }
            if !rows.isEmpty && nowIndex == rows.count { nowLine(now) }
            ForEach(later) { agenda in
                TodayCheckRow(title: agenda.item.title, trailing: Self.when(agenda), done: false, checkable: false) {
                    open(.plansAll)
                }
            }
            if rows.isEmpty && later.isEmpty {
                TodayInfoRow(title: "Ближайших планов нет", caption: "Добавить план — в разделе «Планы»", icon: "plus",
                             iconColor: DS.Colors.plans, hint: "Открыть планы") { open(.plansAll) }
                    .accessibilityLabel("Добавить план")
            }
        }
    }

    /// «09:00  Тренировка»: time column, then the row; past rows are dimmed. Saved tasks stay checkable.
    private func timeRow(_ row: DayTimelineRow, past: Bool, saved: Set<String>) -> some View {
        let agenda = row.agenda
        let checkable = agenda.map { $0.item.kind == "task" && saved.contains($0.id) } ?? false
        let time = row.minute.map(TodayFormat.clock) ?? ""
        return HStack(spacing: 10) {
            Text(time)
                .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                .monospacedDigit()
                .foregroundColor(past ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                .frame(width: 52, alignment: .leading)
                .accessibilityHidden(true)
            TodayCheckRow(
                title: row.title,
                trailing: "",
                done: agenda != nil && row.done,
                checkable: checkable,
                busy: agenda.map { plans.pendingTaskIds.contains($0.id) } ?? false
            ) {
                if checkable, let agenda {
                    Task { await plans.toggleTaskCompletion(id: agenda.id, completed: !row.done) }
                } else {
                    open(.plansAll)
                }
            }
            .opacity(past ? 0.6 : 1)
            .accessibilityLabel(time.isEmpty ? row.title : "\(time), \(row.title)")
        }
    }

    /// Thin accent line with the current time between the past and the next item.
    private func nowLine(_ minute: Int) -> some View {
        HStack(spacing: 10) {
            Text(TodayFormat.clock(minute))
                .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                .monospacedDigit()
                .foregroundColor(DS.Colors.accent)
                .frame(width: 52, alignment: .leading)
            Rectangle().fill(DS.Colors.accent).frame(height: 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Сейчас \(TodayFormat.clock(minute))")
    }

    // MARK: Привычки · цели · заметки (phone-5, в стиле холста)

    @ViewBuilder
    private var habitsSection: some View {
        if let block = TodayHabitsSummary.make(habits: habitStore.habits, marks: habitStore.marks, day: reviewDay, context: habitStore.context) {
            VStack(alignment: .leading, spacing: 10) {
                TodaySectionTitle(title: "Привычки · \(block.done) из \(block.total)", link: "Все привычки", linkAction: { open(.habits) })
                ForEach(block.rows) { row in
                    TodayCheckRow(
                        title: row.title,
                        trailing: row.auto ? "авто" : "",
                        done: row.done,
                        checkable: !row.auto,
                        caption: row.detail
                    ) {
                        if row.auto {
                            open(.habits)
                        } else if let habit = habitStore.habits.first(where: { $0.id == row.id }) {
                            habitStore.tapUndoable(habit, on: reviewDay)
                        }
                    }
                }
                TodayMoreLine(count: block.more)
            }
        }
    }

    /// Two or three active goals; the week goal comes first.
    @ViewBuilder
    private var goalsSection: some View {
        let weekId = goals.weekGoal(today: reviewDay)?.goal.id
        if let block = GoalsSummary.make(goals: goals.goals, weekGoalId: weekId, progressOf: { goals.progress(for: $0, today: reviewDay) }) {
            VStack(alignment: .leading, spacing: 10) {
                TodaySectionTitle(title: "Цели", link: "Все цели", linkAction: { open(.goals) })
                ForEach(block.rows) { row in
                    TodayInfoRow(
                        title: row.isWeek ? "Цель недели · \(row.title)" : row.title,
                        caption: row.text,
                        fraction: row.fraction,
                        hint: "Открыть цели"
                    ) { open(.goals) }
                }
                TodayMoreLine(count: block.more)
            }
        }
    }

    /// Pinned notes are the favourites: no separate star.
    @ViewBuilder
    private var pinnedNotesSection: some View {
        if let block = PinnedNotesSummary.make(notes: notes?.notes ?? []) {
            VStack(alignment: .leading, spacing: 10) {
                TodaySectionTitle(title: "Закреплённые заметки", link: "Все заметки", linkAction: { open(.notes) })
                ForEach(block.rows) { row in
                    TodayInfoRow(title: row.title, icon: "pin.fill", iconColor: DS.Colors.notes, hint: "Открыть заметки") { open(.notes) }
                }
                TodayMoreLine(count: block.more)
            }
        }
    }

    // MARK: Прогресс недели

    private var weekMarks: [TodayWeekStrip.Mark] {
        let start = ReviewCalendar.weekStart(reviewDay)
        let end = ReviewCalendar.addDays(start, 6)
        var active = Set<String>()
        active.formUnion(plans.activityDays(from: start, to: end))
        active.formUnion(finance.activityDays(from: start, to: end))
        active.formUnion(workouts.activityDays(from: start, to: end))
        active.formUnion(notes?.activityDays(from: start, to: end) ?? [])
        active.formUnion(habitStore.activityDays(from: start, to: end))
        active.formUnion(review.activityDays(from: start, to: end))
        return ReviewCalendar.weekDays(startingAt: start).map { day in
            if day == reviewDay { return active.contains(day) ? .todayActive : .today }
            return day < reviewDay && active.contains(day) ? .active : .idle
        }
    }

    /// This week up to today against the same days of the previous week.
    private var weekSentence: String {
        let start = ReviewCalendar.weekStart(reviewDay)
        let beforeStart = ReviewCalendar.addDays(start, -7)
        let beforeEnd = ReviewCalendar.addDays(reviewDay, -7)
        return TodayWeekBrief.sentence(
            spentNow: sections.isOn(.money) ? ReviewSummaries.financePeriod(finance.state, from: start, to: reviewDay).spentMinor : 0,
            spentBefore: sections.isOn(.money) ? ReviewSummaries.financePeriod(finance.state, from: beforeStart, to: beforeEnd).spentMinor : 0,
            workoutsNow: sections.isOn(.workout) ? workouts.periodSummary(from: start, to: reviewDay).completed : 0,
            workoutsBefore: sections.isOn(.workout) ? workouts.periodSummary(from: beforeStart, to: beforeEnd).completed : 0
        )
    }

    private var progressCard: some View {
        let sentence = weekSentence
        let streak = StreakLine.text(appStreak?(reviewDay))
        return Button { shortcuts?.openProgress() } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionHeader("Прогресс недели")
                    Text("Открыть")
                        .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                        .foregroundColor(DS.Colors.today)
                }
                Text(sentence)
                    .font(DS.Fonts.text(17, .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let streak {
                    Text(streak)
                        .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                TodayWeekStrip(marks: weekMarks)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Colors.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(["Прогресс недели", sentence, streak ?? ""].filter { !$0.isEmpty }.joined(separator: ". "))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Открыть прогресс")
        .accessibilityAction { shortcuts?.openProgress() }
    }

    // MARK: Итоги дня

    private var reviewButton: some View {
        let entry = review.day(reviewDay)
        return Button { openSummary(.day) } label: {
            HStack(spacing: 8) {
                Text("Итоги дня")
                if entry != nil {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .heavy))
                        .foregroundColor(DS.Colors.today)
                }
            }
            .font(DS.Fonts.text(17, .bold))
            .foregroundColor(DS.Colors.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(DS.Colors.hairline, lineWidth: 1.5))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityValue(entry == nil ? "" : "сохранены")
        .accessibilityHint("День и неделя: сводка, оценка, заметка")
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

    /// «вторник, 17 ноября» for the skewed tag.
    /// In the plans' zone, like the week card under it: otherwise near midnight the header and the week name different days.
    static func dateLine(_ date: Date, timeZone: String = PlanDomain.defaultTimeZone) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "ru_RU"))
        style.timeZone = TimeZone(identifier: timeZone) ?? .current
        return date.formatted(style)
    }

    /// "Сегодня, 10:00–11:00", or the short date for later days.
    static func when(_ agenda: AgendaItem) -> String {
        guard !agenda.displayDate.isEmpty else { return agenda.displayTime }
        if agenda.displayDate == PlanDomain.today() { return "Сегодня, \(agenda.displayTime)" }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.timeZone = TimeZone(identifier: PlanDomain.defaultTimeZone)
        parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: agenda.displayDate) else { return agenda.displayTime }
        parser.locale = Locale(identifier: "ru_RU")
        parser.dateFormat = "d MMMM"
        return "\(parser.string(from: date)), \(agenda.displayTime)"
    }

    /// Amounts are stored in tiyn; whole tenge are enough for a summary.
    static func kzt(_ minor: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.maximumFractionDigits = 0
        let value = formatter.string(from: NSNumber(value: Double(minor) / 100)) ?? "\(minor / 100)"
        return "\(value) ₸"
    }
}
