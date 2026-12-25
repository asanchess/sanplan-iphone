import SwiftUI

/// «Тренировка»: the switcher «Тренировка / История» under the header. Before the start the plan of the day is folded
/// («5 упражнений · ~50 мин») and opens on tap, and each day has a pencil of its own; a workout in progress or its summary takes the place of the plan.
public struct WorkoutScreen: View {
    @Binding var showSettings: Bool
    @ObservedObject private var store: WorkoutStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.sectionAccent) private var accent
    /// Read so the day's plan and «Ритм недели» follow the real day after midnight.
    @Environment(\.dayKey) private var dayKey

    @State private var isEditingPlan: Bool = false
    /// The day under the pencil; nil in the editor means a new one.
    @State private var editedDay: Int?
    @State private var section: Part = WorkoutScreen.initialSection
    @State private var historyPeriod: WorkoutHistoryView.Period = .week
    @State private var openRecordId: String? = nil
    /// Weekdays whose exercises are unfolded.
    @State private var openDays: Set<Int> = []
    @State private var isDemoApplied = false

    enum Part: String, CaseIterable, Identifiable {
        case plan = "Тренировка"
        case history = "История"
        var id: String { rawValue }
    }

    public init(store: WorkoutStore, showSettings: Binding<Bool>) {
        self.store = store
        self._showSettings = showSettings
    }

    /// Debug screenshots can open on the history.
    private static var initialSection: Part {
        #if DEBUG
        if ScreenshotRoute.is("workout-history") { return .history }
        return ProcessInfo.processInfo.arguments.contains("--screenshot-workout-history") ? .history : .plan
        #else
        return .plan
        #endif
    }

    /// «РИТМ НЕДЕЛИ · 2 ИЗ 3»: workouts done since Monday out of the days in the program.
    private var rhythmKicker: String? {
        let planned = store.program.days.filter { !$0.exercises.isEmpty }.count
        guard planned > 0 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = WorkoutSummary.zone
        guard let monday = calendar.dateInterval(of: .weekOfYear, for: Date())?.start else { return nil }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let done = WorkoutSummary.period(store.records, from: WorkoutSummary.dayKey(Int64(monday.timeIntervalSince1970 * 1000)), to: WorkoutSummary.dayKey(nowMs)).completed
        return "Ритм недели · \(done) из \(planned)"
    }

    public var body: some View {
        #if DEBUG
        let _ = RedrawCount.body("WorkoutScreen") { Self._printChanges() }
        #endif
        NavigationStack {
            ZStack(alignment: .bottom) {
                SectionBackdrop()

                VStack(spacing: 0) {
                    ScreenHeader("Тренировка", kicker: rhythmKicker) {
                    }
                    .padding(.horizontal, DS.Metrics.screenGutter)
                    .padding(.top, 8)

                    ArnaSegmented("Раздел тренировки", selection: $section, options: Part.allCases.map { ($0, $0.rawValue) })
                        .padding(.horizontal, DS.Metrics.screenGutter)
                        .padding(.vertical, DS.Metrics.spacing8)
                        .tourTarget("workout.sections")

                    ZStack(alignment: .bottom) {
                        Group {
                            switch section {
                            case .history:
                                WorkoutHistoryView(store: store, period: $historyPeriod, openRecordId: $openRecordId)
                            case .plan:
                                planContent
                            }
                        }
                        .transition(DS.Motion.swap)

                        if !hasPinnedButton { WorkoutUndoToast(store: store) }
                    }
                }
                .animation(DS.Motion.page, value: section)
            }
            .shellRoot()
            .toolbar(.hidden, for: .navigationBar)
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    store.reconcileClock()
                }
            }
            .onChange(of: store.activeSession?.recordId) { _, id in
                // A workout started from elsewhere (Today, Plans) shows here even if the history was open.
                if id != nil { section = .plan }
            }
            .onReceive(DeepLinks.shared.$pending) { link in
                open(link)
            }
            .measuredWindows(["builder": { isEditingPlan = $0 }])
            .task {
                applyDemoDataIfAsked()
            }
        }
    }

    // MARK: - Deep links

    /// «.workoutHistory(.month)» opens История on that period; «.workoutSession(id)» opens that workout's editor.
    private func open(_ link: DeepLink?) {
        guard let link else { return }
        switch link {
        case .workout:
            section = .plan
            DeepLinks.shared.consume()
        case .workoutHistory(let period):
            section = .history
            historyPeriod = period == .month ? .month : .week
            DeepLinks.shared.consume()
        case .workoutSession(let id):
            section = .history
            openRecordId = id
            DeepLinks.shared.consume()
        default:
            break
        }
    }

    // MARK: - Screenshot demo data

    /// Screenshots only: a five-exercise day and about six weeks of made-up workouts, in memory, never saved.
    private func applyDemoDataIfAsked() {
        #if DEBUG
        guard ScreenshotRoute.demoData, !isDemoApplied else { return }
        isDemoApplied = true
        store.training = TrainingDemoData.program(now: Date())
        store.showDemoHistory(TrainingDemoData.history(now: Date()))
        #endif
    }

    // MARK: - Plan

    /// A running workout and the open plan keep their main button at the bottom, with «Отменить» right above it.
    private var hasPinnedButton: Bool {
        guard section == .plan else { return false }
        if let session = store.activeSession { return session.phase != .complete }
        return isEditingPlan && !store.program.days.isEmpty
    }

    @ViewBuilder
    private var planContent: some View {
        if let session = store.activeSession {
            if session.phase == .complete {
                WorkoutSummaryView(store: store, session: session)
            } else {
                ActiveWorkoutView(store: store, session: session)
            }
        } else if !store.program.days.isEmpty, !isEditingPlan {
            savedPlanOverview(training: store.program)
        } else {
            // Building from scratch stays in the builder after the first exercise, until «Готово».
            WorkoutBuilderView(store: store, day: editedDay) {
                editedDay = nil
                // The last day has been taken away: the empty program is built in the same editor.
                isEditingPlan = store.program.days.isEmpty
            }
            .onAppear { isEditingPlan = true }
        }
    }

    /// The day the hero card shows: today's workout, or the next one in the week.
    private func featuredDay(_ training: WorkoutTrainingPlan) -> (day: WorkoutDayPlan, label: String)? {
        let today = WorkoutProgram.weekday(of: Date())
        for offset in 0..<7 {
            let weekday = (today - 1 + offset) % 7 + 1
            if let day = WorkoutProgram.day(training, weekday: weekday), !day.exercises.isEmpty {
                let label = offset == 0 ? "Сегодня" : offset == 1 ? "Завтра" : WorkoutFormat.weekdayNames[weekday - 1]
                return (day, label)
            }
        }
        return nil
    }

    /// This week from Monday: a workout done, today, a rest day without a plan, or a planned day.
    private func rhythmDays(_ training: WorkoutTrainingPlan) -> [TrainingRhythmRow.Day] {
        let calendar = WorkoutHistory.calendar()
        let now = Date()
        let monday = WorkoutHistory.weekStart(now, calendar: calendar)
        let doneDays = Set(store.records.map { calendar.startOfDay(for: WorkoutHistory.date($0.startedAt)) })
        return (0..<7).map { index in
            let date = calendar.date(byAdding: .day, value: index, to: monday) ?? monday
            let planned = WorkoutProgram.day(training, weekday: index + 1).map { !$0.exercises.isEmpty } ?? false
            return TrainingRhythmRow.Day(
                id: index,
                label: TrainingWords.shortWeekdays[index],
                isDone: doneDays.contains(calendar.startOfDay(for: date)),
                isToday: calendar.isDate(date, inSameDayAs: now),
                isRestDay: !planned
            )
        }
    }

    private func savedPlanOverview(training: WorkoutTrainingPlan) -> some View {
        let featured = featuredDay(training)
        let others = training.days
            .filter { $0.weekday != featured?.day.weekday && !$0.exercises.isEmpty }
            .sorted { $0.weekday < $1.weekday }
        return ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let warning = store.restAlarm.warningMessage {
                    ErrorBanner(message: warning) { store.restAlarm.closeWarning() }
                }
                if let error = store.errorMessage {
                    ErrorBanner(message: error) {
                        store.errorMessage = nil
                    }
                }

                TrainingRhythmRow(days: rhythmDays(training))
                    .tourTarget("workout.rhythm")

                if let featured {
                    heroCard(featured.day, label: featured.label)
                        .tourTarget("workout.hero")
                }

                VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                    if !others.isEmpty { TrainingKicker(text: "Другие дни") }
                    ForEach(others, id: \.weekday) { day in
                        otherDayRow(day)
                    }
                    if training.days.count < 7 {
                        AddTile(title: "Добавить день") { edit(nil) }
                    }
                }
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .tourScrollHost()
    }

    /// The day's card: the loaded bar, what the day holds, its exercises as pictures (a tap opens the plan) and the start.
    private func heroCard(_ day: WorkoutDayPlan, label: String) -> some View {
        let sets = day.exercises.reduce(0) { $0 + max($1.sets, 1) }
        let isOpen = openDays.contains(day.weekday)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    TrainingKicker(text: label, color: accent)
                    Text(WorkoutDayNames.title(day))
                        .font(DS.Fonts.display(28, relativeTo: .title))
                        .foregroundColor(DS.Colors.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                editButton(day)
                    .tourTarget("workout.plan")
            }
            TrainingBarbell(load: 1)
                .frame(height: 64)
                .frame(maxWidth: 360)
                .frame(maxWidth: .infinity)
            HStack(spacing: 8) {
                dayFact("\(day.exercises.count)", TrainingWords.plural(day.exercises.count, "упражнение", "упражнения", "упражнений"))
                dayFact("\(sets)", TrainingWords.plural(sets, "подход", "подхода", "подходов"))
                dayFact("~\(TrainingWords.estimatedMinutes(day))", "минут")
            }
            Button {
                toggle(day)
            } label: {
                HStack(spacing: 6) {
                    if isOpen {
                        TrainingKicker(text: "Упражнения")
                    } else {
                        ForEach(Array(day.exercises.prefix(6).enumerated()), id: \.offset) { item in
                            ExerciseTile(name: item.element.name)
                        }
                        if day.exercises.count > 6 {
                            Text("+\(day.exercises.count - 6)")
                                .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                .frame(minHeight: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpen ? "Свернуть упражнения" : "Показать упражнения")
            if isOpen { exerciseList(day) }
            TrainingMainButton(title: "Начать тренировку", icon: "play.fill") {
                store.startWorkout(day: day)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block(radius: 24)
    }

    private func dayFact(_ value: String, _ title: String) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return VStack(spacing: 0) {
            Text(value)
                .font(DS.Fonts.display(22, relativeTo: .title3))
                .foregroundColor(DS.Colors.textPrimary)
            Text(title)
                .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                .foregroundColor(DS.Colors.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background(DS.Colors.surfaceRaised, in: shape)
        .overlay(shape.strokeBorder(Color.litEdge, lineWidth: 1))
        .accessibilityElement(children: .combine)
    }

    private func toggle(_ day: WorkoutDayPlan) {
        withAnimation(DS.Motion.quick) { openDays.formSymmetricDifference([day.weekday]) }
    }

    /// Opens the editor on that day alone; nil starts a new day.
    private func edit(_ weekday: Int?) {
        editedDay = weekday
        isEditingPlan = true
    }

    private func editButton(_ day: WorkoutDayPlan) -> some View {
        Button { edit(day.weekday) } label: {
            Image(systemName: "pencil")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                .background(DS.Colors.surfaceRaised, in: Circle())
                .overlay(Circle().strokeBorder(Color.litEdge, lineWidth: 1))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Изменить: \(WorkoutDayNames.title(day)), \(WorkoutFormat.weekdayNames[day.weekday - 1])")
        .accessibilityIdentifier("workout-edit-\(day.weekday)")
    }

    /// The exercises of a day under its title; those done in one set stand together behind a bar.
    private func exerciseList(_ day: WorkoutDayPlan) -> some View {
        VStack(spacing: 0) {
            ForEach(WorkoutGroups.rounds(day.exercises), id: \.lowerBound) { round in
                if round.count > 1 {
                    sharedSet(day, round)
                } else {
                    exerciseRow(day.exercises[round.lowerBound])
                }
            }
        }
    }

    private func sharedSet(_ day: WorkoutDayPlan, _ round: Range<Int>) -> some View {
        let sets = max(day.exercises[round.lowerBound].sets, 1)
        return VStack(alignment: .leading, spacing: 0) {
            Text("В одном подходе · \(sets) \(TrainingWords.plural(sets, "круг", "круга", "кругов"))")
                .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                .foregroundColor(accent)
                .padding(.top, 10)
                .padding(.bottom, 6)
            ForEach(round, id: \.self) { index in
                exerciseRow(day.exercises[index], isShared: true)
            }
        }
        .padding(.leading, 13)
        .overlay(alignment: .leading) {
            Capsule().fill(accent).frame(width: 3).padding(.vertical, 6)
        }
    }

    /// `isShared`: the number of sets already stands above the group.
    private func exerciseRow(_ exercise: WorkoutExercisePlan, isShared: Bool = false) -> some View {
        HStack(spacing: 12) {
            ExerciseTile(name: exercise.name, size: 36)
            Text(exercise.name)
                .font(DS.Fonts.text(17, .semibold, relativeTo: .body))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(2)
            Spacer(minLength: DS.Metrics.spacing8)
            let load = exercise.isTimed ? WorkoutFormat.time(exercise.target) : "\(exercise.reps)"
            Text(isShared ? "× \(load)" : exercise.isTimed && exercise.sets == 1 ? load : "\(exercise.sets) × \(load)")
                .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textSecondary)
        }
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle().fill(DS.Colors.hairline).frame(height: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private func otherDayRow(_ day: WorkoutDayPlan) -> some View {
        let isOpen = openDays.contains(day.weekday)
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { toggle(day) } label: { otherDayTitle(day, isOpen: isOpen) }
                    .buttonStyle(.plain)
                    .accessibilityHint(isOpen ? "Свернуть упражнения" : "Показать упражнения")
                    .accessibilityIdentifier("workout-day-\(day.weekday)")
                editButton(day)
                Button {
                    store.startWorkout(day: day)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(TrainingPalette.onAccent)
                        .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                        .plate(accent, in: Circle(), glow: 5)
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Начать: \(WorkoutDayNames.title(day)), \(WorkoutFormat.weekdayNames[day.weekday - 1])")
            }
            if isOpen { exerciseList(day) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .block(radius: 18)
    }

    private func otherDayTitle(_ day: WorkoutDayPlan, isOpen: Bool) -> some View {
        HStack(spacing: 12) {
            Text(TrainingWords.shortWeekdays[day.weekday - 1])
                .font(DS.Fonts.text(13, .heavy, relativeTo: .caption))
                .foregroundColor(accent)
                .frame(width: 36, height: 30)
                .background(Capsule().fill(TrainingPalette.badge))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(WorkoutDayNames.title(day))
                        .font(DS.Fonts.text(17, .semibold, relativeTo: .body))
                        .foregroundColor(DS.Colors.textPrimary)
                        .multilineTextAlignment(.leading)
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(DS.Colors.textSecondary)
                        .accessibilityHidden(true)
                }
                Text(TrainingWords.daySummary(day))
                    .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: DS.Metrics.minHitTarget)
        .contentShape(Rectangle())
    }
}
