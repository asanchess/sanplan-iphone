import Foundation

/// An exercise that can share its sets with its neighbours.
public protocol WorkoutGrouped {
    var groupId: String? { get set }
}

extension WorkoutExercisePlan: WorkoutGrouped {}
extension SessionExercise: WorkoutGrouped {}

/// Several exercises in one set: neighbours with the same `groupId`, done one after another with no rest between them.
/// The number of sets and the rests belong to the whole group; reps and weight are each exercise's own.
public enum WorkoutGroups {
    /// The exercises done in one set with the one at `index`, itself included.
    public static func round<E: WorkoutGrouped>(_ exercises: [E], at index: Int) -> Range<Int> {
        guard exercises.indices.contains(index), let id = exercises[index].groupId else { return index..<(index + 1) }
        var low = index
        var high = index + 1
        while low > 0, exercises[low - 1].groupId == id { low -= 1 }
        while high < exercises.count, exercises[high].groupId == id { high += 1 }
        return low..<high
    }

    /// The day as it is done: each exercise alone or with those it shares a set with.
    public static func rounds<E: WorkoutGrouped>(_ exercises: [E]) -> [Range<Int>] {
        var result: [Range<Int>] = []
        while (result.last?.upperBound ?? 0) < exercises.count {
            result.append(round(exercises, at: result.last?.upperBound ?? 0))
        }
        return result
    }

    /// After a move or a removal: an exercise left alone leaves its group, and a group torn in two becomes two.
    public static func tidy<E: WorkoutGrouped>(_ exercises: [E]) -> [E] {
        var next = exercises
        var seen: Set<String> = []
        for round in rounds(exercises) {
            guard let id = exercises[round.lowerBound].groupId else { continue }
            let kept = seen.insert(id).inserted ? id : UUID().uuidString
            for index in round { next[index].groupId = round.count > 1 ? kept : nil }
        }
        return next
    }

    /// Gives the whole group the number of sets and the rests of its exercise at `source`.
    static func share(_ exercises: inout [WorkoutExercisePlan], from source: Int) {
        let one = exercises[source]
        for index in round(exercises, at: source) {
            exercises[index].sets = one.sets
            exercises[index].restSeconds = one.restSeconds
            exercises[index].restAfterSets = one.restAfterSets
            exercises[index].restAfterExercise = one.restAfterExercise
        }
    }

    /// A day whose groups hold together: neighbours only, with the sets and rests of the first exercise.
    static func settled(_ exercises: [WorkoutExercisePlan]) -> [WorkoutExercisePlan] {
        var next = tidy(exercises)
        for round in rounds(next) { share(&next, from: round.lowerBound) }
        return next
    }

    /// How far «Выше» (-1) and «Ниже» (+1) go: over a whole group at once, so nothing ends up inside it by accident.
    public static func step<E: WorkoutGrouped>(_ exercises: [E], from index: Int, by offset: Int) -> Int {
        let next = index + offset
        guard exercises.indices.contains(next), !round(exercises, at: index).contains(next) else { return offset }
        return offset * round(exercises, at: next).count
    }
}

extension WorkoutSessionState {
    /// The exercises of the set in progress.
    public var round: Range<Int> { WorkoutGroups.round(exercises, at: exerciseIndex) }

    /// What a set is called in one line: the exercise with its reps, or all that share the set.
    public func title(at index: Int) -> String {
        let shared = WorkoutGroups.round(exercises, at: index)
        return shared.count == 1 ? exercises[index].name : shared.map { exercises[$0].baseName }.joined(separator: " + ")
    }
}
