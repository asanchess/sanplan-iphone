import SwiftUI

// MARK: - «Сцена»: the running workout without cards

/// The exercise at hand: its name (a tap opens today's target), one bar per set and «Подход 2 из 4».
struct WorkoutSceneHeader: View {
    let session: WorkoutSessionState
    let onEditTarget: () -> Void
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let exercise = session.exercises[session.exerciseIndex]
        VStack(spacing: DS.Metrics.spacing8) {
            Button(action: onEditTarget) {
                Text(exercise.baseName)
                    .font(DS.Fonts.text(26, .heavy, relativeTo: .title))
                    .foregroundColor(DS.Colors.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Изменить цель упражнения")
            .accessibilityIdentifier("scene-exercise-name")

            HStack(spacing: 6) {
                ForEach(exercise.rests.indices, id: \.self) { set in
                    Capsule()
                        .fill(barColor(exercise, set))
                        .frame(width: 28, height: 6)
                }
            }
            .accessibilityHidden(true)

            Text(subtitle(exercise))
                .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                .monospacedDigit()
                .foregroundColor(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
        }
    }

    private func barColor(_ exercise: SessionExercise, _ set: Int) -> Color {
        if exercise.sets[set].done { return DS.Colors.positive }
        return set == session.setIndex ? accent : TrainingPalette.track
    }

    /// «Подход 2 из 3 · цель 1:00»; after the rest has run out, the set that comes next.
    private func subtitle(_ exercise: SessionExercise) -> String {
        if session.phase == .alerting, let next = WorkoutDomain.nextSet(session), next.exercise != session.exerciseIndex {
            return "Далее: \(session.exercises[next.exercise].baseName)"
        }
        var set = session.setIndex
        if session.phase == .alerting, let next = WorkoutDomain.nextSet(session) { set = next.set }
        var text = "Подход \(set + 1) из \(exercise.rests.count)"
        if exercise.isTimed { text += " · цель \(WorkoutFormat.clock(exercise.target))" }
        return text
    }
}

/// The middle of the screen: huge «60 × 8» before a set, a ring for a timed set, the rest or warm-up countdown.
/// Ticks the store when a countdown runs out while the screen is open.
struct WorkoutSceneHero: View {
    @ObservedObject var store: WorkoutStore
    let session: WorkoutSessionState
    let onEditSet: () -> Void
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let now = max(session.lastNow, Int64(context.date.timeIntervalSince1970 * 1000))
            content(now: now)
                .frame(maxWidth: .infinity)
                .onChange(of: context.date) { _, _ in
                    if session.phase == .preparing || session.phase == .resting,
                       let deadline = session.deadline, now >= deadline {
                        store.dispatch(command: .tick(), now: now)
                    }
                }
        }
    }

    @ViewBuilder
    private func content(now: Int64) -> some View {
        let exercise = session.exercises[session.exerciseIndex]
        switch session.phase {
        case .preparing, .resting, .paused, .alerting:
            countdown(exercise, now: now)
        default:
            if exercise.isTimed {
                timedSet(exercise, now: now)
            } else {
                values(exercise)
            }
        }
    }

    // MARK: Reps × weight

    private func values(_ exercise: SessionExercise) -> some View {
        let set = session.setIndex
        let entry = exercise.sets[set]
        let suggested = exercise.suggestedValues(for: set)
        let weight = entry.weightKg ?? suggested.weightKg
        let reps = entry.reps ?? suggested.reps
        let bodyweight = exercise.bodyweight ?? false
        let showsWeight = bodyweight ? (weight ?? 0) > 0 : true
        let weightText = weight.map { (bodyweight ? "+" : "") + WorkoutFormat.number($0) } ?? "—"
        return VStack(spacing: DS.Metrics.spacing12) {
            Button(action: onEditSet) {
                HStack(alignment: .top, spacing: 14) {
                    if showsWeight {
                        bigNumber(weightText, unit: "кг")
                        Text("×")
                            .font(DS.Fonts.display(40, relativeTo: .largeTitle))
                            .foregroundColor(DS.Colors.textSecondary)
                            .padding(.top, 14)
                    }
                    bigNumber(reps.map(String.init) ?? "—", unit: "повторов")
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Подход \(set + 1): \(WorkoutFormat.set(weight: weight, reps: reps, bodyweight: bodyweight))")
            .accessibilityHint("Поправить вес и повторы")
            .accessibilityIdentifier("scene-values")

            Text(hint(exercise))
                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                .monospacedDigit()
                .foregroundColor(DS.Colors.textSecondary)
                .multilineTextAlignment(.center)
            if exercise.progressed == true {
                Label(progressionText(exercise), systemImage: "arrow.up.right")
                    .font(DS.Fonts.text(14, .semibold, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.positive)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private func bigNumber(_ text: String, unit: String) -> some View {
        VStack(spacing: 0) {
            Text(text)
                .font(DS.Fonts.display(84, relativeTo: .largeTitle))
                .monospacedDigit()
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
            Text(unit)
                .font(DS.Fonts.text(14, .semibold, relativeTo: .caption))
                .foregroundColor(DS.Colors.textSecondary)
        }
    }

    private func hint(_ exercise: SessionExercise) -> String {
        var text = "Нажмите на число, чтобы поправить"
        if let last = Self.lastTimeText(exercise) { text += " · в прошлый раз \(last)" }
        return text
    }

    private func progressionText(_ exercise: SessionExercise) -> String {
        if exercise.bodyweight == true && (exercise.weightKg ?? 0) == 0 {
            return "В прошлый раз все подходы сделаны: попробуйте +1 повтор"
        }
        let step = exercise.weightStepKg ?? WorkoutSessionEdit.defaultStepKg
        return "В прошлый раз все подходы сделаны: +\(WorkoutFormat.kilograms(step))"
    }

    /// Last time's done sets in one line: «4 × 8 · 60 кг» or «1:00 · 1:10 · 0:55».
    static func lastTimeText(_ exercise: SessionExercise) -> String? {
        guard let last = exercise.lastTime?.filter(\.done), !last.isEmpty else { return nil }
        if exercise.isTimed {
            return last.map { WorkoutFormat.timed($0.durationSec, distanceM: $0.distanceM) }.joined(separator: " · ")
        }
        return WorkoutFormat.sets(last.map { ($0.weightKg, $0.reps) }, bodyweight: exercise.bodyweight ?? false)
    }

    // MARK: Timed set

    private func timedSet(_ exercise: SessionExercise, now: Int64) -> some View {
        let remaining = WorkoutDomain.setTimerRemaining(state: session, now: now)
        let target = max(1, exercise.target)
        let over = (remaining ?? 0) < 0
        let progress: Double = remaining.map { max(0, Double($0) / Double(target)) } ?? 1
        let clock: String = {
            guard let remaining else { return WorkoutFormat.clock(exercise.target) }
            return over ? "+" + WorkoutFormat.clock(-remaining) : WorkoutFormat.clock(remaining)
        }()
        let caption = remaining == nil ? "Цель" : over ? "Сверх цели" : "Осталось"
        return VStack(spacing: DS.Metrics.spacing12) {
            Button(action: onEditSet) {
                SceneRing(progress: over ? 1 : progress, color: over ? DS.Colors.positive : accent, dimmed: remaining == nil) {
                    Text(clock)
                        .font(DS.Fonts.display(64, relativeTo: .largeTitle))
                        .monospacedDigit()
                        .foregroundColor(DS.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .contentTransition(.numericText(countsDown: !over))
                    Text(caption)
                        .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                        .foregroundColor(over ? DS.Colors.positive : DS.Colors.textSecondary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(caption): \(WorkoutFormat.clock(abs(remaining ?? exercise.target)))")
            .accessibilityHint("Поправить время подхода")
            .accessibilityIdentifier("scene-timer")
            .sensoryFeedback(.warning, trigger: over) { _, isOver in isOver }

            if let last = Self.lastTimeText(exercise) {
                Text("В прошлый раз \(last)")
                    .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                    .monospacedDigit()
                    .foregroundColor(DS.Colors.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    // MARK: Rest and warm-up

    private func countdown(_ exercise: SessionExercise, now: Int64) -> some View {
        let remaining = (try? WorkoutDomain.remainingSeconds(state: session, now: now)) ?? 0
        let elapsed = WorkoutDomain.elapsedWorkSeconds(state: session, now: now)
        let alerting = session.phase == .alerting
        let left = alerting ? 0 : 1 - WorkoutProgress.fraction(session, remainingSeconds: remaining)
        let caption: String = {
            switch session.phase {
            case .preparing: return "Разминка"
            case .paused: return "Отдых на паузе"
            case .alerting: return "Отдых окончен"
            default: return "Отдых"
            }
        }()
        let entry = exercise.sets[session.setIndex]
        return VStack(spacing: DS.Metrics.spacing12) {
            SceneRing(progress: left, color: session.phase == .paused ? DS.Colors.warning : accent, dimmed: false) {
                Text(alerting ? "+" + WorkoutFormat.clock(elapsed ?? 0) : WorkoutFormat.clock(remaining))
                    .font(DS.Fonts.display(64, relativeTo: .largeTitle))
                    .monospacedDigit()
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText(countsDown: !alerting))
                Text(caption)
                    .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                    .foregroundColor(alerting ? accent : DS.Colors.textSecondary)
            }
            if alerting { TrainingDzyn() }
            // After a set: what was done, one tap from a correction.
            if session.phase != .preparing {
                Button(action: onEditSet) {
                    Text("Сделано: \(doneText(exercise, entry)) · поправить")
                        .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                        .monospacedDigit()
                        .foregroundColor(DS.Colors.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(minHeight: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("scene-done-values")
            }
        }
    }

    private func doneText(_ exercise: SessionExercise, _ entry: SetLog) -> String {
        if exercise.isTimed { return WorkoutFormat.timed(entry.durationSec ?? exercise.target, distanceM: entry.distanceM) }
        let suggested = exercise.suggestedValues(for: session.setIndex)
        return WorkoutFormat.set(weight: entry.weightKg ?? suggested.weightKg, reps: entry.reps ?? suggested.reps, bodyweight: exercise.bodyweight ?? false)
    }
}

/// A countdown ring: the coloured arc is what is left.
struct SceneRing<Center: View>: View {
    let progress: Double
    let color: Color
    let dimmed: Bool
    @ViewBuilder let center: () -> Center
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(TrainingPalette.track, lineWidth: 14)
            Circle()
                .trim(from: 0, to: min(1, max(0, progress)))
                .stroke(color.opacity(dimmed ? 0.35 : 1), style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .linear(duration: 0.5), value: progress)
            VStack(spacing: 2, content: center)
                .padding(28)
        }
        .frame(width: 240, height: 240)
    }
}

// MARK: - The exercises sheet

/// «Упражнения»: every exercise in plan order, folded except the one at hand, with all the editing it had before.
struct WorkoutExercisesPanel: View {
    @ObservedObject var store: WorkoutStore
    @Environment(\.dismiss) private var dismiss

    @State private var editingSet: WorkoutSetRef?
    @State private var editingExercise: WorkoutIndexRef?
    @State private var replacingExercise: WorkoutIndexRef?
    @State private var isAddingExercise = false

    var body: some View {
        NavigationStack {
            Group {
                if let session = store.activeSession, session.phase != .complete {
                    ScrollView {
                        VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                            ForEach(session.exercises.indices, id: \.self) { index in
                                ExerciseSetsCard(
                                    store: store,
                                    session: session,
                                    index: index,
                                    onEditSet: { editingSet = WorkoutSetRef(exercise: index, set: $0) },
                                    onEditTarget: { editingExercise = WorkoutIndexRef(index: index) },
                                    onReplace: { replacingExercise = WorkoutIndexRef(index: index) },
                                    startsExpanded: index == session.exerciseIndex
                                )
                                .id("\(index)-\(session.exercises[index].exerciseId ?? "")")
                            }
                            PillButton("Добавить упражнение", icon: "plus", style: .secondary) {
                                isAddingExercise = true
                            }
                        }
                        .padding(DS.Metrics.screenGutter)
                    }
                    .navigationTitle("Упражнения · \(Self.done(session))/\(Self.planned(session))")
                } else {
                    Color.clear.onAppear { dismiss() }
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
                guard let exercise = Self.newSessionExercise(name, store: store) else { return }
                store.editSession("Упражнение заменено") { try WorkoutSessionEdit.replaceExercise($0, index: ref.index, with: exercise) }
            }
        }
        .sheet(isPresented: $isAddingExercise) {
            ExerciseLibrarySheet { name in
                guard let exercise = Self.newSessionExercise(name, store: store) else { return }
                store.editSession("Упражнение добавлено") { try WorkoutSessionEdit.addExercise($0, exercise) }
            }
        }
    }

    static func done(_ session: WorkoutSessionState) -> Int { session.exercises.reduce(0) { $0 + $1.doneCount } }
    static func planned(_ session: WorkoutSessionState) -> Int { session.exercises.reduce(0) { $0 + $1.rests.count } }

    /// A new exercise with the builder's defaults, its kind from the library and last time's results from the history.
    static func newSessionExercise(_ name: String, store: WorkoutStore) -> SessionExercise? {
        let defaults = WorkoutProgram.defaults(of: store.program)
        let kind = ExerciseLibrary.kind(of: name)
        guard let exercise = try? WorkoutSessionEdit.newExercise(
            name: name,
            sets: kind == .cardio ? 1 : defaults.sets,
            reps: WorkoutProgram.defaultReps,
            restSeconds: defaults.restBetweenSets,
            restAfterExercise: defaults.restBetweenExercises,
            kind: kind,
            targetSec: ExerciseLibrary.defaultTarget(kind)
        ) else { return nil }
        return WorkoutHistory.prepared([exercise], history: store.records).first
    }
}
