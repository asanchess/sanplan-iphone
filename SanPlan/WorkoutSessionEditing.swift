import Foundation

/// Changes to a running workout: logged sets, its exercises and where the user is. Pure, so each step can be undone
/// by keeping the state before it. Every edit keeps the session valid and never touches the rest countdown.
public enum WorkoutSessionEdit {
    public static let weightRange: ClosedRange<Double> = 0...1000
    public static let repsRange: ClosedRange<Int> = 0...1000
    public static let defaultStepKg = 2.5
    public static let distanceRange: ClosedRange<Int> = 1...200_000

    static func checkTimed(durationSec: Int?, distanceM: Int?) throws {
        if let durationSec, !(1...SessionExercise.targetRange.upperBound).contains(durationSec) { throw WorkoutDomainError("Время — от 1 секунды до 4 часов") }
        if let distanceM, !distanceRange.contains(distanceM) { throw WorkoutDomainError("Дистанция — до 200 км") }
    }

    /// Sets the weight and reps logged for one set, or its time and distance. Nil leaves that value as it is; `.some(nil)` clears the distance.
    public static func setValues(
        _ state: WorkoutSessionState,
        exercise: Int,
        set: Int,
        weightKg: Double? = nil,
        reps: Int? = nil,
        durationSec: Int? = nil,
        distanceM: Int?? = nil
    ) throws -> WorkoutSessionState {
        var next = try editable(state)
        try check(next, exercise: exercise, set: set)
        var entries = next.exercises[exercise].sets
        try checkTimed(durationSec: durationSec, distanceM: distanceM ?? nil)
        if let durationSec { entries[set].durationSec = durationSec }
        if let distanceM { entries[set].distanceM = distanceM }
        if entries[set].weightKg == nil || entries[set].reps == nil {
            let suggested = next.exercises[exercise].suggestedValues(for: set)
            if entries[set].weightKg == nil { entries[set].weightKg = suggested.weightKg }
            if entries[set].reps == nil { entries[set].reps = suggested.reps }
        }
        if let weightKg {
            entries[set].weightKg = weightRange.contains(weightKg) ? roundWeight(weightKg) : nil
        }
        if let reps {
            guard repsRange.contains(reps) else { throw WorkoutDomainError("Повторы — от 0 до 1000") }
            entries[set].reps = reps
        }
        next.exercises[exercise].log = entries
        return finish(next, from: state)
    }

    /// Marks a set done or not done, for a set ticked by mistake or one done without pressing the button.
    public static func setDone(_ state: WorkoutSessionState, exercise: Int, set: Int, done: Bool, now: Int64) throws -> WorkoutSessionState {
        var next = try editable(state)
        try check(next, exercise: exercise, set: set)
        if done {
            next.exercises[exercise].markDone(set, at: now)
        } else {
            var entries = next.exercises[exercise].sets
            entries[set].done = false
            entries[set].at = nil
            next.exercises[exercise].log = entries
        }
        return finish(next, from: state)
    }

    /// Adds a set at the end of an exercise with the same rest as its last set.
    public static func addSet(_ state: WorkoutSessionState, exercise: Int) throws -> WorkoutSessionState {
        var next = try editable(state)
        guard next.exercises.indices.contains(exercise) else { throw WorkoutDomainError("Упражнение не найдено") }
        guard next.exercises[exercise].rests.count < 100 else { throw WorkoutDomainError("Не больше 100 подходов") }
        for index in WorkoutGroups.round(next.exercises, at: exercise) {
            var entries = next.exercises[index].sets
            var rests = next.exercises[index].rests
            // The new set takes the rest between sets; the last rest (before the next exercise) stays last.
            let between = rests.count > 1 ? rests[rests.count - 2] : rests[rests.count - 1]
            rests.insert(between, at: rests.count - 1)
            entries.append(SetLog())
            next.exercises[index].rests = rests
            next.exercises[index].log = entries
        }
        return finish(next, from: state)
    }

    /// Removes one set. The last set of an exercise is removed by removing the exercise.
    public static func removeSet(
        _ state: WorkoutSessionState,
        exercise: Int,
        set: Int,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> WorkoutSessionState {
        var next = try editable(state)
        try check(next, exercise: exercise, set: set)
        guard next.exercises[exercise].rests.count > 1 else { throw WorkoutDomainError("Это единственный подход: удалите упражнение") }
        let round = WorkoutGroups.round(next.exercises, at: exercise)
        for index in round {
            var entries = next.exercises[index].sets
            var rests = next.exercises[index].rests
            let lastRest = rests[rests.count - 1]
            entries.remove(at: set)
            rests.remove(at: set)
            rests[rests.count - 1] = lastRest
            next.exercises[index].rests = rests
            next.exercises[index].log = entries
        }
        if round.contains(next.exerciseIndex) {
            if set == next.setIndex && isResting(next.phase) {
                startFirstOpenSet(&next, now: now)
            } else {
                if set < next.setIndex {
                    next.setIndex -= 1
                }
                // The set being timed is gone, and its countdown with it.
                if set == next.setIndex { next.setTimer = nil }
                next.setIndex = min(next.setIndex, next.exercises[exercise].rests.count - 1)
            }
        }
        return finish(next, from: state)
    }

    /// Moves a set inside its exercise (the ≡ handle). Its weight, reps and tick go with it; the rests keep
    /// their places, so the rest before the next exercise stays last. The set in progress stays current.
    public static func moveSet(_ state: WorkoutSessionState, exercise: Int, from: Int, to: Int) throws -> WorkoutSessionState {
        var next = try editable(state)
        try check(next, exercise: exercise, set: from)
        try check(next, exercise: exercise, set: to)
        guard from != to else { return state }
        let round = WorkoutGroups.round(next.exercises, at: exercise)
        for index in round {
            var entries = next.exercises[index].sets
            let moved = entries.remove(at: from)
            entries.insert(moved, at: to)
            next.exercises[index].log = entries
        }
        if round.contains(next.exerciseIndex) {
            let current = next.setIndex
            if current == from {
                next.setIndex = to
            } else if from < current && to >= current {
                next.setIndex -= 1
            } else if from > current && to <= current {
                next.setIndex += 1
            }
        }
        return finish(next, from: state)
    }

    /// Adds an exercise after the others, or at `index`.
    public static func addExercise(_ state: WorkoutSessionState, _ exercise: SessionExercise, at index: Int? = nil) throws -> WorkoutSessionState {
        var next = try editable(state)
        try validate(exercise)
        let position = min(max(index ?? next.exercises.count, 0), next.exercises.count)
        next.exercises.insert(exercise, at: position)
        if position <= next.exerciseIndex && index != nil {
            next.exerciseIndex += 1
        }
        return finish(next, from: state)
    }

    /// Removes an exercise. The one in progress hands over to the next one, or the previous at the end.
    public static func removeExercise(_ state: WorkoutSessionState, index: Int, now: Int64) throws -> WorkoutSessionState {
        var next = try editable(state)
        guard next.exercises.indices.contains(index) else { throw WorkoutDomainError("Упражнение не найдено") }
        guard next.exercises.count > 1 else { throw WorkoutDomainError("В тренировке должно остаться хотя бы одно упражнение") }
        // The others of its set carry on with it, rest and all.
        let isShared = next.round.count > 1
        if index == next.timedIndex { next.setTimer = nil }
        next.exercises.remove(at: index)
        if index < next.exerciseIndex {
            next.exerciseIndex -= 1
        } else if index == next.exerciseIndex, !isShared {
            next.exerciseIndex = min(index, next.exercises.count - 1)
            next.setIndex = firstOpenSet(next, at: next.exerciseIndex)
            if next.phase == .working || isResting(next.phase) {
                startFirstOpenSet(&next, now: now)
            }
        }
        return finish(next, from: state)
    }

    /// Moves an exercise to another place; the one in progress stays current.
    public static func moveExercise(_ state: WorkoutSessionState, from: Int, to: Int) throws -> WorkoutSessionState {
        var next = try editable(state)
        guard next.exercises.indices.contains(from), next.exercises.indices.contains(to) else {
            throw WorkoutDomainError("Упражнение не найдено")
        }
        guard from != to else { return state }
        let current = next.exerciseIndex
        let moved = next.exercises.remove(at: from)
        next.exercises.insert(moved, at: to)
        if current == from {
            next.exerciseIndex = to
        } else if from < current && to >= current {
            next.exerciseIndex -= 1
        } else if from > current && to <= current {
            next.exerciseIndex += 1
        }
        return finish(next, from: state)
    }

    /// Swaps an exercise for another one with the same number of sets and rests. Logged sets start over.
    public static func replaceExercise(
        _ state: WorkoutSessionState,
        index: Int,
        with replacement: SessionExercise,
        now: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) throws -> WorkoutSessionState {
        var next = try editable(state)
        guard next.exercises.indices.contains(index) else { throw WorkoutDomainError("Упражнение не найдено") }
        var swapped = replacement
        swapped.rests = next.exercises[index].rests
        swapped.reps = replacement.reps ?? next.exercises[index].reps
        swapped.perSide = replacement.perSide ?? next.exercises[index].perSide
        swapped.log = nil
        swapped.groupId = next.exercises[index].groupId
        swapped.refreshName()
        try validate(swapped)
        if index == next.timedIndex { next.setTimer = nil }
        next.exercises[index] = swapped
        if index == next.exerciseIndex, next.round.count == 1 {
            // Its sets start over, so the current one does too.
            next.setIndex = 0
            if isResting(next.phase) { startFirstOpenSet(&next, now: now) }
        }
        return finish(next, from: state)
    }

    /// Today's targets of one exercise. Logged sets keep their values; sets not done yet follow the new targets.
    public static func updateExercise(
        _ state: WorkoutSessionState,
        index: Int,
        reps: Int? = nil,
        weightKg: Double?? = nil,
        restSeconds: Int? = nil,
        bodyweight: Bool? = nil,
        weightStepKg: Double? = nil,
        targetSec: Int? = nil
    ) throws -> WorkoutSessionState {
        var next = try editable(state)
        guard next.exercises.indices.contains(index) else { throw WorkoutDomainError("Упражнение не найдено") }
        var exercise = next.exercises[index]
        if let reps {
            guard WorkoutProgram.repsRange.contains(reps) else { throw WorkoutDomainError("Повторы — от 1 до 100") }
            // Reps changed by hand are no longer today's progression, so «в план» keeps them.
            if reps != exercise.reps { exercise.progressed = false }
            exercise.reps = reps
        }
        if let weightKg {
            let value = weightKg.map { roundWeight(min(max($0, weightRange.lowerBound), weightRange.upperBound)) }
            exercise.weightKg = value
            exercise.planWeightKg = value
            exercise.progressed = false
        }
        if let restSeconds {
            guard (1...WorkoutDomain.maxRestSeconds).contains(restSeconds) else { throw WorkoutDomainError("Отдых вне допустимых границ") }
            for i in exercise.rests.indices.dropLast() { exercise.rests[i] = restSeconds }
            if exercise.rests.count == 1 { exercise.rests[0] = restSeconds }
            for i in WorkoutGroups.round(next.exercises, at: index) { next.exercises[i].rests = exercise.rests }
        }
        if let targetSec {
            guard SessionExercise.targetRange.contains(targetSec) else { throw WorkoutDomainError("Цель — от 5 секунд до 4 часов") }
            exercise.targetSec = targetSec
            // The goal set here is the one of the set in progress as well.
            if index == next.timedIndex { next.setTimer?.targetSec = nil }
        }
        if let bodyweight { exercise.bodyweight = bodyweight }
        if let weightStepKg {
            guard weightStepKg > 0, weightStepKg <= 50 else { throw WorkoutDomainError("Шаг веса — до 50 кг") }
            exercise.weightStepKg = weightStepKg
        }
        exercise.refreshName()
        next.exercises[index] = exercise
        return finish(next, from: state)
    }

    /// Goes to any set: it becomes the set in progress and its stopwatch starts now. A rest in progress ends.
    public static func jump(_ state: WorkoutSessionState, exercise: Int, set: Int, now: Int64) throws -> WorkoutSessionState {
        var next = try editable(state)
        try check(next, exercise: exercise, set: set)
        try WorkoutDomain.assertValidNow(now, minNow: 0)
        guard next.phase != .complete else { throw WorkoutDomainError("Тренировка уже завершена") }
        next.exerciseIndex = exercise
        next.setIndex = set
        next.phase = .working
        next.deadline = nil
        next.pausedRemainingMs = nil
        next.workStartedAt = now
        next.lastNow = max(next.lastNow, now)
        return finish(next, from: state)
    }

    /// The first set not done yet, or the last set when all are done.
    public static func firstOpenSet(_ exercise: SessionExercise) -> Int {
        exercise.sets.firstIndex(where: { !$0.done }) ?? max(0, exercise.rests.count - 1)
    }

    /// The same for everything done in one set with the exercise at `index`.
    public static func firstOpenSet(_ state: WorkoutSessionState, at index: Int) -> Int {
        WorkoutGroups.round(state.exercises, at: index).map { firstOpenSet(state.exercises[$0]) }.min() ?? 0
    }

    /// A new exercise for the running workout, from the library or typed by hand.
    public static func newExercise(
        name: String,
        sets: Int,
        reps: Int,
        restSeconds: Int,
        restAfterExercise: Int,
        weightKg: Double? = nil,
        bodyweight: Bool = false,
        id: String = UUID().uuidString
    ) throws -> SessionExercise {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw WorkoutDomainError("Введите название упражнения") }
        let kind = ExerciseLibrary.kind(of: title)
        let count = kind == .cardio ? 1 : min(max(sets, 1), 20)
        var exercise = SessionExercise(
            name: title,
            rests: Array(repeating: restSeconds, count: count - 1) + [restAfterExercise],
            exerciseId: id,
            title: title,
            reps: reps,
            perSide: false,
            weightKg: weightKg,
            planWeightKg: weightKg,
            bodyweight: bodyweight,
            kind: kind.isTimed ? kind : nil,
            targetSec: ExerciseLibrary.defaultTarget(kind)
        )
        exercise.refreshName()
        try validate(exercise)
        return exercise
    }

    /// Weights are kept to 0.25 kg so 2.5 + 0.1 steps do not pile up floating-point noise.
    public static func roundWeight(_ value: Double) -> Double {
        (value * 4).rounded() / 4
    }

    // MARK: - Helpers

    private static func editable(_ state: WorkoutSessionState) throws -> WorkoutSessionState {
        try WorkoutDomain.validateState(state)
        return state
    }

    private static func check(_ state: WorkoutSessionState, exercise: Int, set: Int) throws {
        guard state.exercises.indices.contains(exercise),
              state.exercises[exercise].rests.indices.contains(set) else {
            throw WorkoutDomainError("Подход не найден")
        }
    }

    /// A rest, running, paused or just rung out.
    private static func isResting(_ phase: WorkoutPhase) -> Bool {
        phase == .resting || phase == .paused || phase == .alerting
    }

    /// The rest belonged to a set or an exercise that is gone: the first set still to do starts now,
    /// otherwise the end of the rest would step over it.
    private static func startFirstOpenSet(_ state: inout WorkoutSessionState, now: Int64) {
        // Nothing left here: on to the next exercise, as the end of the rest would.
        let round = state.round
        if round.allSatisfy({ state.exercises[$0].sets.allSatisfy(\.done) }), round.upperBound < state.exercises.count {
            state.exerciseIndex = round.upperBound
        }
        state.setIndex = firstOpenSet(state, at: state.exerciseIndex)
        state.phase = .working
        state.deadline = nil
        state.pausedRemainingMs = nil
        state.workStartedAt = now
    }

    private static func validate(_ exercise: SessionExercise) throws {
        if exercise.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || exercise.rests.isEmpty
            || exercise.rests.count > 100
            || exercise.rests.contains(where: { $0 <= 0 || $0 > WorkoutDomain.maxRestSeconds }) {
            throw WorkoutDomainError("Проверьте упражнение")
        }
    }

    private static func finish(_ edited: WorkoutSessionState, from original: WorkoutSessionState) -> WorkoutSessionState {
        var next = edited
        next.revision = original.revision + 1
        next.exercises = WorkoutGroups.tidy(next.exercises)
        // A shared set is counted from its first exercise.
        next.exerciseIndex = next.round.lowerBound
        let exercise = next.exercises[next.exerciseIndex]
        next.setIndex = min(max(next.setIndex, 0), exercise.rests.count - 1)
        return next
    }
}
