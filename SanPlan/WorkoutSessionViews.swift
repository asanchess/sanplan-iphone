import SwiftUI

/// A set addressed by its exercise and place, for the set editor sheet.
struct WorkoutSetRef: Identifiable, Equatable {
    let exercise: Int
    let set: Int
    var id: String { "\(exercise)-\(set)" }
}

struct WorkoutIndexRef: Identifiable, Equatable {
    let index: Int
    var id: Int { index }
}

// MARK: - Running workout

/// The workout in progress. Only the exercise at hand is large: the timer, its name, the main button and its sets.
/// Every other exercise, and editing them, lives in the «Все упражнения» panel. «Завершить» stays at the top;
/// before the first set is ticked it is «Закрыть без сохранения».
struct ActiveWorkoutView: View {
    @ObservedObject var store: WorkoutStore
    let session: WorkoutSessionState

    @State private var isConfirmingFinish = false
    @State private var showsAllExercises = false
    @State private var editingSet: WorkoutSetRef?
    @State private var editingExercise: WorkoutIndexRef?
    @State private var replacingExercise: WorkoutIndexRef?
    @State private var isAddingExercise = false

    private var doneSets: Int { session.exercises.reduce(0) { $0 + $1.doneCount } }
    private var plannedSets: Int { session.exercises.reduce(0) { $0 + $1.rests.count } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                topBar

                if let warning = store.restAlarm.warningMessage {
                    ErrorBanner(message: warning) { store.restAlarm.closeWarning() }
                }
                if let error = store.errorMessage {
                    ErrorBanner(message: error) { store.errorMessage = nil }
                }

                WorkoutTimerCard(store: store, session: session)
                    .tourTarget("workout.sessionTimer")

                CurrentSetCard(store: store, session: session)

                ForEach(session.round, id: \.self) { index in
                    ExerciseSetsCard(
                        store: store,
                        session: session,
                        index: index,
                        onEditSet: { editingSet = WorkoutSetRef(exercise: index, set: $0) },
                        onEditTarget: { editingExercise = WorkoutIndexRef(index: index) },
                        onReplace: { replacingExercise = WorkoutIndexRef(index: index) },
                        showsName: session.round.count > 1,
                        startsExpanded: session.round.count == 1
                    )
                }

                allExercisesPanel
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.top, DS.Metrics.spacing8)
            .padding(.bottom, 24)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if session.phase != .complete {
                VStack(spacing: 0) {
                    WorkoutUndoToast(store: store)
                    WorkoutPrimaryButtons(store: store, session: session)
                        .tourTarget("workout.sessionPrimary")
                        .padding(.horizontal, DS.Metrics.screenGutter)
                        .padding(.vertical, DS.Metrics.spacing8)
                        .frame(maxWidth: .infinity)
                        .background(DS.Colors.canvas)
                }
            }
        }
        .sensoryFeedback(trigger: session.phase) { old, new in
            WorkoutHaptics.feedback(from: old, to: new)
        }
        .confirmationDialog(
            "Завершить тренировку?",
            isPresented: $isConfirmingFinish,
            titleVisibility: .visible
        ) {
            Button("Завершить и сохранить") {
                store.dispatch(command: .finish())
            }
            Button("Продолжить тренировку", role: .cancel) {}
        } message: {
            Text("Отмеченные подходы сохранятся в истории, остальные — нет.")
        }
        .sheet(item: $editingSet) { ref in
            SetEditorSheet(store: store, ref: ref)
                .presentationDetents([.medium])
        }
        .sheet(item: $editingExercise) { ref in
            ExerciseTargetSheet(store: store, index: ref.index)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $replacingExercise) { ref in
            ExerciseLibrarySheet { name in
                guard let exercise = newSessionExercise(name) else { return }
                store.editSession("Упражнение заменено") { try WorkoutSessionEdit.replaceExercise($0, index: ref.index, with: exercise) }
            }
        }
        .sheet(isPresented: $isAddingExercise) {
            ExerciseLibrarySheet { name in
                guard let exercise = newSessionExercise(name) else { return }
                store.editSession("Упражнение добавлено") { try WorkoutSessionEdit.addExercise($0, exercise) }
            }
        }
    }

    /// «Вся тренировка: 12:40» and the finish button, always on top.
    private var topBar: some View {
        HStack(spacing: DS.Metrics.spacing12) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = max(session.lastNow, Int64(context.date.timeIntervalSince1970 * 1000))
                let total = WorkoutDomain.totalElapsedSeconds(state: session, now: now)
                Text("Вся тренировка: \(total.map(WorkoutFormat.clock) ?? "—")")
                    .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                    .monospacedDigit()
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .accessibilityLabel("Идёт тренировка: \(total.map(WorkoutFormat.duration) ?? "—")")
            }
            Spacer(minLength: 0)
            finishButton
        }
        // As high as with the two-line button: the timer does not jump after the first set, and the mascot fits above it.
        .frame(minHeight: 50)
    }

    /// Nothing ticked yet: closing keeps nothing, and «Отменить» at the bottom brings it back.
    /// Something ticked: finishing asks first and saves the ticked sets.
    private var finishButton: some View {
        let title = doneSets == 0 ? "Закрыть без сохранения" : "Завершить"
        return Button {
            if doneSets == 0 {
                store.discardWorkout()
            } else {
                isConfirmingFinish = true
            }
        } label: {
            Text(title)
                .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                // «Закрыть без сохранения» wraps to two lines instead of being cut at 390 pt.
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .frame(minHeight: DS.Metrics.minHitTarget)
                .block(radius: 14)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(title)
        .accessibilityIdentifier("workout-finish")
    }

    /// The other exercises, folded by default: each opens to its sets and its menu (target, replace, move, delete, go to it).
    private var allExercisesPanel: some View {
        VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
            Button {
                withAnimation(DS.Motion.quick) { showsAllExercises.toggle() }
            } label: {
                HStack {
                    TrainingKicker(text: "Все упражнения")
                    Text("\(doneSets)/\(plannedSets)")
                        .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                        .foregroundColor(DS.Colors.textSecondary)
                    Spacer()
                    Image(systemName: showsAllExercises ? "chevron.up" : "chevron.down")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                .frame(minHeight: DS.Metrics.minHitTarget)
                .padding(.horizontal, 16)
                .block(radius: 18)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Все упражнения: \(session.exercises.count), подходов сделано \(doneSets) из \(plannedSets)")
            .accessibilityHint(showsAllExercises ? "Свернуть" : "Развернуть")

            if showsAllExercises {
                ForEach(session.exercises.indices, id: \.self) { index in
                    if !session.round.contains(index) {
                        ExerciseSetsCard(
                            store: store,
                            session: session,
                            index: index,
                            onEditSet: { editingSet = WorkoutSetRef(exercise: index, set: $0) },
                            onEditTarget: { editingExercise = WorkoutIndexRef(index: index) },
                            onReplace: { replacingExercise = WorkoutIndexRef(index: index) },
                            startsExpanded: false
                        )
                    }
                }
                PillButton("Добавить упражнение", icon: "plus", style: .secondary) {
                    isAddingExercise = true
                }
            }
        }
    }

    /// A new exercise with the builder's defaults and last time's results from the history.
    private func newSessionExercise(_ name: String) -> SessionExercise? {
        let defaults = WorkoutProgram.defaults(of: store.program)
        guard let exercise = try? WorkoutSessionEdit.newExercise(
            name: name,
            sets: defaults.sets,
            reps: WorkoutProgram.defaultReps,
            restSeconds: defaults.restBetweenSets,
            restAfterExercise: defaults.restBetweenExercises
        ) else { return nil }
        return WorkoutHistory.prepared([exercise], history: store.records).first
    }
}

/// The exercise at hand, large: its name, last time, the progression hint and the weight and reps of the current set.
/// Today's target before the set, what was done during the rest after it. The steppers correct it.
/// Exercises done in one set stand here together, in their order.
struct CurrentSetCard: View {
    @ObservedObject var store: WorkoutStore
    let session: WorkoutSessionState

    /// The set is behind: its numbers are what was done, not the goal.
    private var after: Bool { session.phase == .resting || session.phase == .paused || session.phase == .alerting }

    private var setTitle: String {
        after ? "Подход \(session.setIndex + 1): сколько сделали" : "Подход \(session.setIndex + 1): цель"
    }

    var body: some View {
        let round = session.round
        VStack(alignment: .leading, spacing: 12) {
            TrainingKicker(text: setTitle)
            ForEach(round, id: \.self) { index in
                if index > round.lowerBound {
                    Rectangle().fill(DS.Colors.hairline).frame(height: 1)
                }
                exerciseBlock(index, number: round.count > 1 ? index - round.lowerBound + 1 : nil)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block(radius: DS.Metrics.cardRadius)
    }

    /// `number` is its turn within the set; nil when the exercise has the set to itself.
    private func exerciseBlock(_ index: Int, number: Int?) -> some View {
        let exercise = session.exercises[index]
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ExerciseTile(name: exercise.baseName, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(number.map { "\($0). \(exercise.baseName)" } ?? exercise.baseName)
                        .font(DS.Fonts.text(number == nil ? 20 : 17, .heavy, relativeTo: .title3))
                        .foregroundColor(DS.Colors.textPrimary)
                    hints(exercise, short: number != nil)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if exercise.isTimed && !after {
                TimeStepperRow(title: exercise.perSide == true ? "На сторону" : "Время", seconds: index == session.timedIndex ? session.timerTarget ?? exercise.target : exercise.target,
                               inMinutes: exercise.kind == .cardio, compact: true) { value in
                    store.editSession(nil) { try WorkoutSessionEdit.updateExercise($0, index: index, targetSec: value) }
                }
            } else {
                SetValueSteppers(store: store, exercise: index, set: session.setIndex)
            }
        }
    }

    /// Last time and the raised target; `short` keeps one line, so that a shared set fits above the main button.
    @ViewBuilder
    private func hints(_ exercise: SessionExercise, short: Bool) -> some View {
        let progressed = exercise.progressed == true
        if let last = lastTimeText(exercise), !short || !progressed {
            Text("В прошлый раз: \(last)")
                .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                .foregroundColor(DS.Colors.textSecondary)
        }
        if progressed {
            Label(progressionText(exercise), systemImage: "arrow.up.right")
                .font(DS.Fonts.text(13, .semibold, relativeTo: .footnote))
                .foregroundColor(DS.Colors.positive)
        }
    }

    private func lastTimeText(_ exercise: SessionExercise) -> String? {
        guard let last = exercise.lastTime?.filter(\.done), !last.isEmpty else { return nil }
        return WorkoutFormat.sets(last, of: exercise)
    }

    private func progressionText(_ exercise: SessionExercise) -> String {
        if exercise.bodyweight == true && (exercise.weightKg ?? 0) == 0 {
            return "Все подходы сделаны: ещё +1 повтор"
        }
        let step = exercise.weightStepKg ?? WorkoutSessionEdit.defaultStepKg
        return "Все подходы сделаны: +\(WorkoutFormat.kilograms(step))"
    }
}

/// «Вес» and «Повторы» of one logged set (or «Время» and «Дистанция»), side by side; one under the other when the text is large.
/// Weight moves by the exercise's step.
struct SetValueSteppers: View {
    @ObservedObject var store: WorkoutStore
    let exercise: Int
    let set: Int

    var body: some View {
        if let session = store.activeSession,
           session.exercises.indices.contains(exercise),
           session.exercises[exercise].rests.indices.contains(set) {
            let item = session.exercises[exercise]
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Metrics.spacing8) { values(item) }
                VStack(spacing: DS.Metrics.spacing8) { values(item) }
            }
        }
    }

    @ViewBuilder
    private func values(_ item: SessionExercise) -> some View {
        if item.isTimed {
            TimeStepperRow(title: "Время", seconds: item.sets[set].durationSec ?? item.target, inMinutes: item.kind == .cardio, compact: true) { value in
                store.editSession(nil) { try WorkoutSessionEdit.setValues($0, exercise: exercise, set: set, durationSec: value) }
            }
            if item.kind == .cardio { distance(item) }
        } else {
            weight(item)
            reps(item)
        }
    }

    private func distance(_ item: SessionExercise) -> some View {
        let known = item.sets[set].distanceM
        let top = WorkoutSessionEdit.distanceRange.upperBound
        return ValueStepperRow(
            title: "Дистанция",
            value: known.map(WorkoutFormat.distance) ?? "—",
            canDecrease: known != nil,
            canIncrease: (known ?? 0) < top,
            onDecrease: { setDistance((known ?? 0) - 100) },
            onIncrease: { setDistance(min(top, (known ?? 0) + 100)) },
            onEnter: { text in
                guard let value = ValueStepperRow.number(text), (0...Double(top) / 1000).contains(value) else { return false }
                setDistance(Int((value * 1000).rounded()))
                return true
            },
            allowsDecimal: true,
            entryHint: "км, например 3,2",
            compact: true
        )
    }

    /// Nothing covered clears it.
    private func setDistance(_ metres: Int) {
        store.editSession(nil) { try WorkoutSessionEdit.setValues($0, exercise: exercise, set: set, distanceM: .some(metres > 0 ? metres : nil)) }
    }

    private func weight(_ item: SessionExercise) -> some View {
        let known = item.sets[set].weightKg ?? item.suggestedValues(for: set).weightKg
        let bodyweight = item.bodyweight ?? false
        let step = item.weightStepKg ?? WorkoutSessionEdit.defaultStepKg
        let top = WorkoutSessionEdit.weightRange.upperBound
        return ValueStepperRow(
            title: bodyweight ? "Доп. вес" : "Вес",
            value: WorkoutFormat.weight(known, bodyweight: bodyweight),
            canDecrease: (known ?? 0) > 0,
            canIncrease: (known ?? 0) < top,
            onDecrease: { setWeight(max(0, (known ?? 0) - step)) },
            onIncrease: { setWeight(min(top, (known ?? 0) + step)) },
            onEnter: { text in
                guard let value = ValueStepperRow.number(text), WorkoutSessionEdit.weightRange.contains(value) else { return false }
                setWeight(value)
                return true
            },
            allowsDecimal: true,
            compact: true
        )
    }

    private func reps(_ item: SessionExercise) -> some View {
        let known = item.sets[set].reps ?? item.suggestedValues(for: set).reps
        return ValueStepperRow(
            title: item.perSide == true ? "На сторону" : "Повторы",
            value: known.map(String.init) ?? "—",
            canDecrease: (known ?? 0) > 0,
            canIncrease: (known ?? 0) < WorkoutSessionEdit.repsRange.upperBound,
            onDecrease: { setReps((known ?? 0) - 1) },
            onIncrease: { setReps((known ?? 0) + 1) },
            onEnter: { text in
                guard let value = Int(text.trimmingCharacters(in: .whitespaces)), WorkoutSessionEdit.repsRange.contains(value) else { return false }
                setReps(value)
                return true
            },
            compact: true
        )
    }

    private func setWeight(_ value: Double) {
        store.editSession(nil) { try WorkoutSessionEdit.setValues($0, exercise: exercise, set: set, weightKg: value) }
    }

    private func setReps(_ value: Int) {
        store.editSession(nil) { try WorkoutSessionEdit.setValues($0, exercise: exercise, set: set, reps: value) }
    }
}

/// The rest's own controls, inside the timer card; for a timed set, its goal and the pause.
struct WorkoutActionButtons: View {
    @ObservedObject var store: WorkoutStore
    let session: WorkoutSessionState

    var body: some View {
        HStack(spacing: DS.Metrics.spacing8) {
            if session.phase == .working, let index = session.timedIndex {
                let minutes = session.exercises[index].kind == .cardio
                TrainingOutlineButton(title: minutes ? "−1 мин" : "−15 с", accessibilityTitle: minutes ? "Убрать минуту" : "Убрать 15 секунд") {
                    store.dispatch(command: .adjust(seconds: minutes ? -60 : -15))
                }
                if session.isTimerStarted {
                    let isHeld = session.timer?.heldMs != nil
                    TrainingOutlineButton(title: isHeld ? "Дальше" : "Пауза", icon: isHeld ? "play.fill" : "pause.fill",
                                          accessibilityTitle: isHeld ? "Продолжить отсчёт" : "Поставить отсчёт на паузу") {
                        store.dispatch(command: isHeld ? .resume() : .pause())
                    }
                }
                TrainingOutlineButton(title: minutes ? "+1 мин" : "+15 с", accessibilityTitle: minutes ? "Добавить минуту" : "Добавить 15 секунд") {
                    store.dispatch(command: .adjust(seconds: minutes ? 60 : 15))
                }
            } else if session.phase == .resting {
                less
                TrainingOutlineButton(title: "Пауза") {
                    store.dispatch(command: .pause())
                }
                more(15)
                more(60)
            } else if session.phase == .paused {
                less
                more(15)
                TrainingOutlineButton(title: "Пропустить", icon: "forward.end.fill", accessibilityTitle: "Пропустить отдых") {
                    store.dispatch(command: .skipRest())
                }
            } else if session.phase == .alerting {
                TrainingOutlineButton(title: "Ещё отдых", icon: "arrow.counterclockwise", accessibilityTitle: "Повторить отдых") {
                    store.dispatch(command: .repeatRest())
                }
            }
        }
    }

    private var less: some View {
        TrainingOutlineButton(title: "−15 с", accessibilityTitle: "Убрать 15 секунд") {
            store.dispatch(command: .adjust(seconds: -15))
        }
    }

    private func more(_ seconds: Int) -> some View {
        TrainingOutlineButton(title: "+\(seconds) с", accessibilityTitle: "Добавить \(seconds) секунд") {
            store.dispatch(command: .adjust(seconds: seconds))
        }
    }
}

/// The phase's main button, pinned above the bottom bar so it is never scrolled away or covered by the «+» (which sits below it).
struct WorkoutPrimaryButtons: View {
    @ObservedObject var store: WorkoutStore
    let session: WorkoutSessionState

    var body: some View {
        // The buttons change right above the bar, where the mascot may be sitting.
        primary.onChange(of: session.phase, initial: true) { _, _ in MascotLedges.shared.stir() }
    }

    /// Starts the countdown of a timed set, and the set with it when it has not begun.
    private var countdownButton: some View {
        TrainingMainButton(title: "Начать отсчёт", icon: "timer") {
            store.dispatch(command: .startTimer())
        }
    }

    @ViewBuilder
    private var primary: some View {
        let last = WorkoutDomain.isLastSet(session)
        switch session.phase {
        case .preparing:
            VStack(spacing: DS.Metrics.spacing12) {
                if session.exercises[session.round.lowerBound].isTimed {
                    countdownButton
                } else {
                    TrainingMainButton(title: "Начать сейчас", icon: "play.fill") {
                        store.dispatch(command: .startNow())
                    }
                }
                if !last {
                    PillButton("Подход сделан, отдых", icon: "bed.double.fill", style: .secondary) {
                        store.dispatch(command: .startRest())
                    }
                }
            }
        case .working where session.timedIndex != nil && !session.isTimerStarted:
            VStack(spacing: DS.Metrics.spacing12) {
                countdownButton
                PillButton(last ? "Подход сделан, завершить" : "Подход сделан, отдых", icon: last ? "checkmark" : "bed.double.fill", style: .secondary) {
                    store.dispatch(command: last ? .finishSet() : .startRest())
                }
            }
        case .working:
            if last {
                finishButton
            } else {
                TrainingMainButton(title: session.isTimerStarted ? "Готово, отдых" : "Подход сделан, отдых", icon: "bed.double.fill") {
                    store.dispatch(command: .startRest())
                }
            }
        case .resting:
            PillButton("Пропустить отдых", icon: "forward.fill", style: .secondary) {
                store.dispatch(command: .skipRest())
            }
        case .paused:
            TrainingMainButton(title: "Продолжить", icon: "play.fill") {
                store.dispatch(command: .resume())
            }
        case .alerting:
            if last {
                finishButton
            } else {
                VStack(spacing: DS.Metrics.spacing12) {
                    if let next = WorkoutDomain.nextSet(session), session.exercises[next.exercise].isTimed {
                        countdownButton
                    } else {
                        TrainingMainButton(title: "Начать подход", icon: "play.fill") {
                            store.dispatch(command: .acknowledge())
                        }
                    }
                    // For a set already done while the alert was showing. After the workout's last set nothing is left to rest for.
                    if WorkoutDomain.nextIsLastSet(session) {
                        PillButton("Подход сделан, завершить", icon: "checkmark", style: .secondary) {
                            store.dispatch(command: .finishSet())
                        }
                    } else {
                        PillButton("Подход сделан, отдых", icon: "bed.double.fill", style: .secondary) {
                            store.dispatch(command: .startRest())
                        }
                    }
                }
            }
        case .complete:
            EmptyView()
        }
    }

    /// The last set: nothing follows it, so the button says the workout ends and counts the set as done.
    private var finishButton: some View {
        TrainingMainButton(title: "Подход сделан, завершить", icon: "checkmark") {
            store.dispatch(command: .finishSet())
        }
    }
}

/// One exercise and its sets. A tap on the circle ticks a set or takes the tick back; a tap on the row opens it.
/// Folded (in «Все упражнения») it shows the name, the target and the count; a tap on the head opens the sets.
struct ExerciseSetsCard: View {
    @ObservedObject var store: WorkoutStore
    let session: WorkoutSessionState
    let index: Int
    let onEditSet: (Int) -> Void
    let onEditTarget: () -> Void
    var onReplace: () -> Void = {}
    /// False for the exercise at hand, whose name is already large above.
    var showsName: Bool = true
    var startsExpanded: Bool = true

    @State private var expandedOverride: Bool? = nil
    /// The set being dragged by its ≡ handle, how far, and the height of one row with the gap.
    @State private var draggingSet: Int? = nil
    @State private var dragY: CGFloat = 0
    @State private var rowPitch: CGFloat = 48
    @Environment(\.sectionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var exercise: SessionExercise { session.exercises[index] }

    /// Where the dragged set would land now.
    private var dropIndex: Int? {
        guard let from = draggingSet, rowPitch > 0 else { return nil }
        let steps = Int((dragY / rowPitch).rounded())
        return min(max(from + steps, 0), exercise.rests.count - 1)
    }

    /// The dragged row follows the finger; the rows it passes step aside by one row.
    private func shift(of set: Int) -> CGFloat {
        guard let from = draggingSet, let to = dropIndex else { return 0 }
        if set == from { return dragY }
        if from < set && set <= to { return -rowPitch }
        if to <= set && set < from { return rowPitch }
        return 0
    }

    private func moveSet(from: Int, to: Int) {
        guard from != to, exercise.rests.indices.contains(to) else { return }
        store.editSession("Подход перемещён") { try WorkoutSessionEdit.moveSet($0, exercise: index, from: from, to: to) }
    }

    /// ≡: drag a set up or down. VoiceOver gets «Выше» and «Ниже» instead.
    private func handle(_ set: Int) -> some View {
        Image(systemName: "line.3.horizontal")
            .font(DS.Fonts.text(17, .semibold, relativeTo: .body))
            .foregroundColor(draggingSet == set ? accent : DS.Colors.textSecondary.opacity(0.7))
            .frame(width: 30, height: DS.Metrics.minHitTarget)
            .contentShape(Rectangle())
            .highPriorityGesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .global)
                    .onChanged { value in
                        if draggingSet == nil {
                            draggingSet = set
                            UISelectionFeedbackGenerator().selectionChanged()
                        }
                        let before = dropIndex
                        dragY = value.translation.height
                        if dropIndex != before { UISelectionFeedbackGenerator().selectionChanged() }
                    }
                    .onEnded { _ in
                        let from = draggingSet
                        let to = dropIndex
                        var still = Transaction()
                        still.disablesAnimations = true
                        withTransaction(still) {
                            if let from, let to { moveSet(from: from, to: to) }
                            draggingSet = nil
                            dragY = 0
                        }
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("Переместить подход \(set + 1)")
            .accessibilityAction(named: "Выше") { moveSet(from: set, to: set - 1) }
            .accessibilityAction(named: "Ниже") { moveSet(from: set, to: set + 1) }
    }

    /// «…» of a set: only edit and delete.
    private func setMenu(_ set: Int) -> some View {
        Menu {
            Button { onEditSet(set) } label: { Label("Редактировать", systemImage: "pencil") }
            if exercise.rests.count > 1 {
                Button(role: .destructive) {
                    store.editSession("Подход удалён") { try WorkoutSessionEdit.removeSet($0, exercise: index, set: set) }
                } label: { Label("Удалить подход", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(width: 36, height: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("Действия с подходом \(set + 1)")
        .accessibilityIdentifier("set-menu-\(index)-\(set)")
    }
    private var isRunning: Bool { session.phase != .complete }
    private var isExpanded: Bool { expandedOverride ?? startsExpanded }

    var body: some View {
        let isCurrent = isRunning && session.round.contains(index)
        VStack(alignment: .leading, spacing: DS.Metrics.spacing4) {
            HStack(alignment: .center, spacing: DS.Metrics.spacing12) {
                // The exercise at hand has its picture in the card above; here its number in the workout is enough.
                if showsName {
                    ExerciseTile(name: exercise.baseName)
                } else {
                    Text("\(index + 1)")
                        .font(DS.Fonts.text(15, .heavy, relativeTo: .subheadline))
                        .foregroundColor(accent)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(TrainingPalette.badge))
                        .accessibilityHidden(true)
                }
                Button {
                    withAnimation(DS.Motion.quick) { expandedOverride = !isExpanded }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        if showsName {
                            Text(exercise.baseName)
                                .font(DS.Fonts.text(17, .semibold, relativeTo: .headline))
                                .foregroundColor(isCurrent ? accent : DS.Colors.textPrimary)
                                .multilineTextAlignment(.leading)
                        } else {
                            TrainingKicker(text: "Подходы")
                        }
                        Text(targetText)
                            .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                            .foregroundColor(DS.Colors.textSecondary)
                            .multilineTextAlignment(.leading)
                        if let best = store.recordText(exercise) {
                            Text("Рекорд: \(best)")
                                .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                                .foregroundColor(DS.Colors.textSecondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isExpanded ? "Свернуть подходы" : "Показать подходы")
                Text("\(exercise.doneCount)/\(exercise.rests.count)")
                    .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
                menu
            }
            if isExpanded {
                ForEach(exercise.rests.indices, id: \.self) { set in
                    setRow(set, isCurrent: isCurrent && set == session.setIndex)
                        .offset(y: shift(of: set))
                        .zIndex(draggingSet == set ? 1 : 0)
                        .background {
                            if draggingSet == set {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(DS.Colors.surfaceRaised)
                                    .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                                    .offset(y: dragY)
                            }
                        }
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                            if set == 0 { rowPitch = height + DS.Metrics.spacing4 }
                        }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: dropIndex)
                Button {
                    store.editSession("Подход добавлен") { try WorkoutSessionEdit.addSet($0, exercise: index) }
                } label: {
                    Label("Подход", systemImage: "plus")
                        .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                        .frame(minHeight: DS.Metrics.minHitTarget)
                }
                .accessibilityLabel("Добавить подход: \(exercise.baseName)")
                .foregroundColor(accent)
                .disabled(exercise.rests.count >= 100)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        .block(radius: 18)
    }

    private var targetText: String {
        let bodyweight = exercise.bodyweight ?? false
        var parts: [String] = []
        if exercise.isTimed {
            parts.append("\(WorkoutFormat.time(exercise.target))\(exercise.perSide == true ? " на сторону" : "")")
        } else if let reps = exercise.reps {
            parts.append("\(reps) повт.\(exercise.perSide == true ? " на сторону" : "")")
        }
        if !exercise.isTimed && (!bodyweight || (exercise.weightKg ?? 0) > 0) {
            parts.append(WorkoutFormat.weight(exercise.weightKg, bodyweight: bodyweight))
        }
        if let rest = exercise.rests.first {
            parts.append("отдых \(WorkoutFormat.rest(rest))")
        }
        return parts.joined(separator: " · ")
    }

    private var menu: some View {
        Menu {
            if isRunning {
                Button {
                    store.editSession("Переход к упражнению") {
                        try WorkoutSessionEdit.jump($0, exercise: index, set: WorkoutSessionEdit.firstOpenSet($0, at: index), now: WorkoutStore.nowMs())
                    }
                } label: { Label("Перейти сюда", systemImage: "arrow.right.circle") }
            }
            Button(action: onEditTarget) { Label("Изменить цель", systemImage: "slider.horizontal.3") }
            // Replacing starts the sets over: after the finish that would erase what was done.
            if isRunning {
                Button(action: onReplace) { Label("Заменить", systemImage: "arrow.left.arrow.right") }
            }
            if index > 0 {
                Button {
                    store.editSession("Упражнение перемещено") { try WorkoutSessionEdit.moveExercise($0, from: index, to: index + WorkoutGroups.step($0.exercises, from: index, by: -1)) }
                } label: { Label("Выше", systemImage: "arrow.up") }
            }
            if index < session.exercises.count - 1 {
                Button {
                    store.editSession("Упражнение перемещено") { try WorkoutSessionEdit.moveExercise($0, from: index, to: index + WorkoutGroups.step($0.exercises, from: index, by: 1)) }
                } label: { Label("Ниже", systemImage: "arrow.down") }
            }
            if session.exercises.count > 1 {
                Button(role: .destructive) {
                    store.editSession("Упражнение удалено") { try WorkoutSessionEdit.removeExercise($0, index: index, now: WorkoutStore.nowMs()) }
                } label: { Label("Удалить", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(DS.Fonts.text(17, .semibold, relativeTo: .body))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
        }
        .accessibilityLabel("Действия с упражнением \(exercise.baseName)")
    }

    private func setRow(_ set: Int, isCurrent: Bool) -> some View {
        let entry = exercise.sets[set]
        var shown = entry
        let suggested = exercise.suggestedValues(for: set)
        shown.weightKg = entry.weightKg ?? suggested.weightKg
        shown.reps = entry.reps ?? suggested.reps
        shown.durationSec = entry.durationSec ?? exercise.target
        let text = WorkoutFormat.set(shown, of: exercise)
        return HStack(spacing: DS.Metrics.spacing4) {
            if exercise.rests.count > 1 { handle(set) }
            Button {
                let done = !entry.done
                store.editSession(done ? "Подход отмечен" : "Отметка снята") {
                    try WorkoutSessionEdit.setDone($0, exercise: index, set: set, done: done, now: WorkoutStore.nowMs())
                }
            } label: {
                Image(systemName: entry.done ? "checkmark.circle.fill" : "circle")
                    .font(DS.Fonts.text(20, .regular, relativeTo: .title3))
                    .foregroundColor(entry.done ? DS.Colors.positive : DS.Colors.textSecondary)
                    .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(trigger: entry.done) { _, isDone in
                let tap: SensoryFeedback = isDone ? .impact(weight: .light, intensity: 0.8) : .selection
                return tap
            }
            .speedLines(on: entry.done)
            .accessibilityLabel(entry.done ? "Подход \(set + 1) сделан, снять отметку" : "Отметить подход \(set + 1)")

            Button {
                onEditSet(set)
            } label: {
                HStack {
                    Text("Подход \(set + 1)")
                        .font(DS.Fonts.text(15, isCurrent ? .semibold : .regular, relativeTo: .subheadline))
                        .foregroundColor(isCurrent ? accent : DS.Colors.textPrimary)
                    Spacer()
                    Text(text)
                        .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                        .foregroundColor(entry.done ? DS.Colors.textPrimary : DS.Colors.textSecondary)
                }
                .frame(minHeight: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Подход \(set + 1): \(text)\(isCurrent ? ", сейчас" : "")")
            setMenu(set)
        }
    }
}

/// One set: its weight and reps, the tick, going to it, and removing it.
struct SetEditorSheet: View {
    @ObservedObject var store: WorkoutStore
    let ref: WorkoutSetRef
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let session = store.activeSession,
                   session.exercises.indices.contains(ref.exercise),
                   session.exercises[ref.exercise].rests.indices.contains(ref.set) {
                    let exercise = session.exercises[ref.exercise]
                    let entry = exercise.sets[ref.set]
                    ScrollView {
                        VStack(alignment: .leading, spacing: DS.Metrics.spacing16) {
                            SetValueSteppers(store: store, exercise: ref.exercise, set: ref.set)
                            Toggle("Подход сделан", isOn: Binding(
                                get: { entry.done },
                                set: { done in
                                    store.editSession(done ? "Подход отмечен" : "Отметка снята") {
                                        try WorkoutSessionEdit.setDone($0, exercise: ref.exercise, set: ref.set, done: done, now: WorkoutStore.nowMs())
                                    }
                                }
                            ))
                            .tint(DS.Colors.workout)
                            if session.phase != .complete {
                                PillButton("Перейти к этому подходу", icon: "arrow.right.circle", style: .secondary) {
                                    store.editSession("Переход к подходу") {
                                        try WorkoutSessionEdit.jump($0, exercise: ref.exercise, set: ref.set, now: WorkoutStore.nowMs())
                                    }
                                    dismiss()
                                }
                            }
                            if exercise.rests.count > 1 {
                                PillButton("Удалить подход", icon: "trash", style: .destructive) {
                                    store.editSession("Подход удалён") {
                                        try WorkoutSessionEdit.removeSet($0, exercise: ref.exercise, set: ref.set)
                                    }
                                    dismiss()
                                }
                            }
                        }
                        .padding(DS.Metrics.screenGutter)
                    }
                    .navigationTitle("\(exercise.baseName) · подход \(ref.set + 1)")
                } else {
                    Text("Подход уже удалён.")
                        .foregroundColor(DS.Colors.textSecondary)
                }
            }
            .background(DS.Colors.canvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }
}

/// Today's targets of one exercise. They apply to this workout only; the summary offers to put them in the plan.
struct ExerciseTargetSheet: View {
    @ObservedObject var store: WorkoutStore
    let index: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let session = store.activeSession, session.exercises.indices.contains(index) {
                    let exercise = session.exercises[index]
                    let bodyweight = exercise.bodyweight ?? false
                    let step = exercise.weightStepKg ?? WorkoutSessionEdit.defaultStepKg
                    let weight = exercise.weightKg
                    let reps = exercise.reps ?? WorkoutProgram.defaultReps
                    let rest = exercise.rests.count > 1 ? exercise.rests[0] : exercise.rests[exercise.rests.count - 1]
                    ScrollView {
                        VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                            if exercise.isTimed {
                                TimeStepperRow(title: "Время", seconds: exercise.target, inMinutes: exercise.kind == .cardio) { value in
                                    store.editSession(nil) { try WorkoutSessionEdit.updateExercise($0, index: index, targetSec: value) }
                                }
                            } else {
                                ValueStepperRow(
                                    title: "Повторы",
                                    value: "\(reps)",
                                    canDecrease: reps > WorkoutProgram.repsRange.lowerBound,
                                    canIncrease: reps < WorkoutProgram.repsRange.upperBound,
                                    onDecrease: { update(reps: reps - 1) },
                                    onIncrease: { update(reps: reps + 1) }
                                )
                                ValueStepperRow(
                                    title: bodyweight ? "Доп. вес" : "Вес",
                                    value: WorkoutFormat.weight(weight, bodyweight: bodyweight),
                                    canDecrease: (weight ?? 0) > 0,
                                    canIncrease: (weight ?? 0) < WorkoutSessionEdit.weightRange.upperBound,
                                    onDecrease: {
                                        let next = (weight ?? 0) - step
                                        let value: Double? = next > 0 ? next : (bodyweight ? nil : 0)
                                        update(weight: .some(value))
                                    },
                                    onIncrease: { update(weight: .some((weight ?? 0) + step)) }
                                )
                            }
                            ValueStepperRow(
                                title: "Отдых между подходами",
                                value: WorkoutFormat.rest(rest),
                                canDecrease: rest > WorkoutProgram.restRange.lowerBound,
                                canIncrease: rest < WorkoutProgram.restRange.upperBound,
                                onDecrease: { update(rest: rest - WorkoutProgram.restStep) },
                                onIncrease: { update(rest: rest + WorkoutProgram.restStep) }
                            )
                            if !exercise.isTimed {
                                ValueStepperRow(
                                    title: "Шаг прибавки",
                                    value: WorkoutFormat.kilograms(step),
                                    canDecrease: step > (WorkoutFormat.steps.first ?? step),
                                    canIncrease: step < (WorkoutFormat.steps.last ?? step),
                                    onDecrease: { update(step: WorkoutFormat.steps.last(where: { $0 < step })) },
                                    onIncrease: { update(step: WorkoutFormat.steps.first(where: { $0 > step })) }
                                )
                                Toggle("Свой вес", isOn: Binding(
                                    get: { bodyweight },
                                    set: { value in
                                        store.editSession(nil) { try WorkoutSessionEdit.updateExercise($0, index: index, bodyweight: value) }
                                    }
                                ))
                                .tint(DS.Colors.workout)
                            }
                            Text("Меняется только эта тренировка. В конце можно сохранить изменения в план.")
                                .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                                .foregroundColor(DS.Colors.textSecondary)
                        }
                        .padding(DS.Metrics.screenGutter)
                    }
                    .navigationTitle(exercise.baseName)
                } else {
                    Text("Упражнение уже удалено.")
                        .foregroundColor(DS.Colors.textSecondary)
                }
            }
            .background(DS.Colors.canvas.ignoresSafeArea())
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
    }

    private func update(reps: Int? = nil, weight: Double?? = nil, rest: Int? = nil, step: Double? = nil) {
        store.editSession(nil) {
            try WorkoutSessionEdit.updateExercise($0, index: index, reps: reps, weightKg: weight, restSeconds: rest, weightStepKg: step)
        }
    }
}

// MARK: - Finished workout

/// What was done, how long it took, the sets for last corrections, and «Сохранить изменения в план» when it differed.
struct WorkoutSummaryView: View {
    @State private var confirmingPlanReplace = false
    /// The plates slide onto the bar when the summary opens.
    @State private var loaded = false
    @ObservedObject var store: WorkoutStore
    let session: WorkoutSessionState

    @State private var editingSet: WorkoutSetRef?
    @State private var editingExercise: WorkoutIndexRef?

    var body: some View {
        let done = session.exercises.reduce(0) { $0 + $1.doneCount }
        let planned = session.exercises.reduce(0) { $0 + $1.rests.count }
        let seconds = WorkoutDomain.totalElapsedSeconds(state: session, now: session.endedAt ?? session.lastNow) ?? 0
        let record = WorkoutHistory.record(from: session, now: session.endedAt ?? session.lastNow)
        let tonnage = record?.tonnageKg ?? 0
        let against = record.map { WorkoutSummary.comparison($0, in: store.records) }

        ScrollView {
            VStack(alignment: .leading, spacing: DS.Metrics.spacing16) {
                if let error = store.errorMessage {
                    ErrorBanner(message: error) { store.errorMessage = nil }
                }
                VStack(spacing: DS.Metrics.spacing12) {
                    TrainingBarbell(load: loaded ? Double(done) / Double(max(planned, 1)) : 0, pace: 0.7)
                        .frame(height: 70)
                        .frame(maxWidth: 340)
                        .padding(.top, 4)
                        .onAppear { loaded = true }
                    if tonnage > 0 {
                        VStack(spacing: 0) {
                            Text(WorkoutFormat.tonnage(tonnage))
                                .font(DS.Fonts.display(54, relativeTo: .largeTitle))
                                .foregroundColor(DS.Colors.workout)
                                .lineLimit(1)
                                .minimumScaleFactor(0.6)
                            Text("поднято за тренировку")
                                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text("Тренировка завершена")
                        .font(DS.Fonts.display(26, relativeTo: .title))
                        .foregroundColor(DS.Colors.textPrimary)
                        .shadow(color: DS.Colors.drop, radius: 3, y: 2)
                        .multilineTextAlignment(.center)
                    Text(done == planned ? "Все подходы сделаны." : "\(done) из \(planned) подходов.")
                        .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .block(radius: 24)

                HStack(spacing: DS.Metrics.spacing8) {
                    WorkoutStatTile(title: "Время", value: WorkoutFormat.duration(seconds))
                    WorkoutStatTile(title: "Подходы", value: "\(done)/\(planned)")
                    if let last = against?.lastTonnageKg, last > 0, tonnage > 0 {
                        WorkoutStatTile(title: "К прошлой", value: (tonnage < last ? "−" : "+") + WorkoutFormat.tonnage(abs(tonnage - last)))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)

                ForEach(against?.bests ?? [], id: \.name) { best in
                    HStack(spacing: 12) {
                        IconTile(icon: "trophy", color: DS.Colors.notes, size: 42)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Новый рекорд: \(best.value)")
                                .font(DS.Fonts.text(17, .bold))
                                .foregroundColor(DS.Colors.textPrimary)
                            Text("\(best.name) · было \(best.previous)")
                                .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                                .foregroundColor(DS.Colors.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14)
                    .block(radius: 18)
                    .accessibilityElement(children: .combine)
                }

                if done == 0 {
                    Card {
                        Text("Ни один подход не отмечен, поэтому в историю тренировка не попадёт. Отметьте сделанные подходы ниже или закройте её.")
                            .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.textSecondary)
                    }
                }

                if store.pendingPlanChanges != nil {
                    Card {
                        VStack(alignment: .leading, spacing: DS.Metrics.spacing8) {
                            Text("Тренировка отличалась от плана")
                                .font(DS.Fonts.text(17, .semibold, relativeTo: .headline))
                                .foregroundColor(DS.Colors.textPrimary)
                            Text("Упражнения, подходы, повторы, вес или отдых менялись по ходу. Без сохранения план останется прежним.")
                                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.textSecondary)
                            PillButton("Сохранить изменения в план", icon: "square.and.arrow.down", style: .secondary) {
                                // Разовая тренировка («Повторить») не заменяет день плана молча.
                                if store.planDayToReplace != nil { confirmingPlanReplace = true }
                                else { store.saveSessionChangesToPlan() }
                            }
                        }
                    }
                }

                SectionHeader("Упражнения")
                ForEach(session.exercises.indices, id: \.self) { index in
                    ExerciseSetsCard(
                        store: store,
                        session: session,
                        index: index,
                        onEditSet: { editingSet = WorkoutSetRef(exercise: index, set: $0) },
                        onEditTarget: { editingExercise = WorkoutIndexRef(index: index) }
                    )
                }

                PillButton(done == 0 ? "Закрыть без сохранения" : "Готово", icon: "checkmark") {
                    store.discardWorkout()
                }
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.vertical, DS.Metrics.spacing16)
            .padding(.bottom, 8)
        }
        .confirmationDialog(
            "Заменить в плане тренировку «\(store.planDayToReplace.map { WorkoutDayNames.title($0) } ?? "этого дня")»?",
            isPresented: $confirmingPlanReplace,
            titleVisibility: .visible
        ) {
            Button("Заменить", role: .destructive) { store.saveSessionChangesToPlan() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("В плане уже есть другая тренировка на этот день недели. Она будет заменена этой.")
        }
        .sheet(item: $editingSet) { ref in
            SetEditorSheet(store: store, ref: ref)
                .presentationDetents([.medium])
        }
        .sheet(item: $editingExercise) { ref in
            ExerciseTargetSheet(store: store, index: ref.index)
                .presentationDetents([.medium, .large])
        }
    }
}

struct WorkoutStatTile: View {
    let title: String
    let value: String
    var detail: String? = nil
    var detailColor: Color = DS.Colors.textSecondary
    @Environment(\.sectionAccent) private var accent

    /// The canvas stat tile: accent kicker, value, a short note.
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                .tracking(0.8)
                .foregroundColor(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(value)
                .font(DS.Fonts.display(24, relativeTo: .title2))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let detail {
                Text(detail)
                    .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                    .foregroundColor(detailColor)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .frame(maxHeight: .infinity, alignment: .top)
        .block(radius: DS.Metrics.cardRadius)
        .accessibilityElement(children: .combine)
    }
}

/// «Отменить» for the last change, for five seconds: at the bottom of the workout section, above the main button if one is pinned there.
struct WorkoutUndoToast: View {
    @ObservedObject var store: WorkoutStore
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        ZStack {
            if let offer = store.undoOffer {
                HStack(spacing: DS.Metrics.spacing12) {
                    Text(offer.label)
                        .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                        .foregroundColor(DS.Colors.textPrimary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Отменить") {
                        store.undoLast()
                    }
                    .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                    .foregroundColor(accent)
                    .frame(minHeight: DS.Metrics.minHitTarget)
                }
                .padding(.horizontal, DS.Metrics.spacing16)
                .background(
                    RoundedRectangle(cornerRadius: DS.Metrics.innerRadius)
                        .fill(DS.Colors.surfaceRaised)
                        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
                )
                .padding(.horizontal, DS.Metrics.screenGutter)
                .padding(.bottom, DS.Metrics.spacing8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .task(id: offer.id) {
                    try? await Task.sleep(for: .seconds(5))
                    store.dismissUndo(offer.id)
                }
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isStaticText)
            }
        }
        .animation(DS.Motion.quick, value: store.undoOffer)
    }
}
