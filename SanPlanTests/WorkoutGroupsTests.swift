import XCTest
@testable import SanPlan

/// Several exercises in one set: the plan, the workout and the history.
final class WorkoutGroupsTests: XCTestCase {
    /// «a» alone, «b» and «c» in one set, «d» alone.
    private func plan() throws -> WorkoutTrainingPlan {
        var plan = WorkoutProgram.empty()
        for name in ["a", "b", "c", "d"] { plan = try WorkoutProgram.addExercise(plan, weekday: 2, name: name, id: name) }
        plan = try WorkoutProgram.updateExercise(plan, weekday: 2, id: "b") { $0.sets = 4; $0.reps = 12; $0.restSeconds = 60 }
        return try WorkoutProgram.setJoined(plan, weekday: 2, id: "b", true)
    }

    private func rounds(_ plan: WorkoutTrainingPlan) -> [[String]] {
        let exercises = plan.days.first?.exercises ?? []
        return WorkoutGroups.rounds(exercises).map { $0.map { exercises[$0].name } }
    }

    private func session() throws -> WorkoutSessionState {
        try WorkoutDomain.createWorkout(exercises: [
            SessionExercise(name: "Бицепс", rests: [60, 60], reps: 12, weightKg: 10, groupId: "g"),
            SessionExercise(name: "Плечи", rests: [60, 60], reps: 8, weightKg: 10, groupId: "g"),
            SessionExercise(name: "Пресс", rests: [60], reps: 20),
        ], now: 0)
    }

    // MARK: - Plan

    func testJoiningSharesSetsAndRestsButNotReps() throws {
        let joined = try plan()
        XCTAssertEqual(rounds(joined), [["a"], ["b", "c"], ["d"]])
        let c = try XCTUnwrap(joined.days[0].exercises.first { $0.name == "c" })
        XCTAssertEqual(c.sets, 4)
        XCTAssertEqual(c.restSeconds, 60)
        XCTAssertEqual(c.reps, WorkoutProgram.defaultReps)

        let four = try WorkoutProgram.updateExercise(joined, weekday: 2, id: "c") { $0.sets = 5; $0.reps = 6 }
        XCTAssertEqual(four.days[0].exercises.map(\.sets)[1...2], [5, 5], "The set is common to both")
        XCTAssertEqual(four.days[0].exercises[1].reps, 12)
    }

    func testThreeInOneSetAndParting() throws {
        var plan = try plan()
        plan = try WorkoutProgram.setJoined(plan, weekday: 2, id: "c", true)
        XCTAssertEqual(rounds(plan), [["a"], ["b", "c", "d"]])
        plan = try WorkoutProgram.setJoined(plan, weekday: 2, id: "b", false)
        XCTAssertEqual(rounds(plan), [["a"], ["b"], ["c", "d"]])
        XCTAssertNil(plan.days[0].exercises[1].groupId, "Alone again")
        plan = try WorkoutProgram.setJoined(plan, weekday: 2, id: "d", true)
        XCTAssertEqual(rounds(plan), [["a"], ["b"], ["c", "d"]], "Nothing below the last one")
    }

    func testMovingJoinsLeavesAndStepsOverAGroup() throws {
        let start = try plan()
        XCTAssertEqual(rounds(try WorkoutProgram.moveExercise(start, weekday: 2, id: "a", by: 1)), [["b", "a", "c"], ["d"]], "Dropped inside")
        XCTAssertEqual(rounds(try WorkoutProgram.moveExercise(start, weekday: 2, id: "c", by: 1)), [["a"], ["b"], ["d"], ["c"]], "Carried away")
        let exercises = start.days[0].exercises
        XCTAssertEqual(WorkoutGroups.step(exercises, from: 0, by: 1), 2, "«Ниже» passes the whole set")
        XCTAssertEqual(WorkoutGroups.step(exercises, from: 3, by: -1), -2)
        XCTAssertEqual(WorkoutGroups.step(exercises, from: 1, by: 1), 1, "Inside its own set it goes one by one")
    }

    func testRemovingAndCopyingKeepTheRestTidy() throws {
        let start = try plan()
        let removed = try WorkoutProgram.deleteExercise(start, weekday: 2, id: "c")
        XCTAssertEqual(rounds(removed), [["a"], ["b"], ["d"]])
        XCTAssertNil(removed.days[0].exercises[1].groupId)
        let copied = try WorkoutProgram.duplicateExercise(start, weekday: 2, id: "b", newId: "copy")
        XCTAssertEqual(rounds(copied), [["a"], ["b", "c"], ["b"], ["d"]])
    }

    func testMovingADaySwapsWithTheTakenOne() throws {
        var plan = try plan()
        plan = try WorkoutProgram.addExercise(plan, weekday: 4, name: "x", id: "x")
        let moved = WorkoutProgram.moveDay(plan, from: 2, to: 4)
        XCTAssertEqual(moved.days.map(\.weekday), [2, 4])
        XCTAssertEqual(moved.days[0].exercises.map(\.name), ["x"])
        XCTAssertEqual(WorkoutProgram.moveDay(plan, from: 2, to: 6).days.map(\.weekday), [4, 6])
        XCTAssertEqual(WorkoutProgram.moveDay(plan, from: 2, to: 9), plan)
    }

    func testPlanSavedBeforeGroupsStillLoads() throws {
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(try plan().days[0].exercises[1])) as? [String: Any]
        old?["groupId"] = nil
        let data = try JSONSerialization.data(withJSONObject: XCTUnwrap(old))
        XCTAssertNil(try JSONDecoder().decode(WorkoutExercisePlan.self, from: data).groupId)
    }

    // MARK: - Workout

    func testOneTapDoesTheWholeSetAndRestsAfterIt() throws {
        var state = try session()
        state = try WorkoutDomain.workoutCommand(state: state, command: .startNow(), now: 1_000)
        XCTAssertEqual(state.round, 0..<2)
        XCTAssertEqual(state.title(at: 0), "Бицепс + Плечи")
        state = try WorkoutDomain.workoutCommand(state: state, command: .startRest(), now: 30_000)
        XCTAssertEqual(state.phase, .resting)
        XCTAssertEqual(state.exercises.map(\.doneCount), [1, 1, 0], "Both are done, no rest between them")

        state = try WorkoutDomain.workoutCommand(state: state, command: .skipRest(), now: 40_000)
        XCTAssertEqual(state.setIndex, 1)
        XCTAssertEqual(state.round, 0..<2, "The second set is again both")
        state = try WorkoutDomain.workoutCommand(state: state, command: .startRest(), now: 60_000)
        state = try WorkoutDomain.workoutCommand(state: state, command: .skipRest(), now: 70_000)
        XCTAssertEqual(state.exerciseIndex, 2)
        XCTAssertTrue(WorkoutDomain.isLastSet(state))
        state = try WorkoutDomain.workoutCommand(state: state, command: .finishSet(), now: 90_000)
        XCTAssertEqual(state.phase, .complete)
        XCTAssertEqual(state.exercises.map(\.doneCount), [2, 2, 1])
    }

    func testRemovingOneOfTheSetLeavesTheOtherInProgress() throws {
        var state = try WorkoutDomain.workoutCommand(state: try session(), command: .startNow(), now: 1_000)
        state = try WorkoutSessionEdit.removeExercise(state, index: 0, now: 2_000)
        XCTAssertEqual(state.phase, .working)
        XCTAssertEqual(state.exercises[state.exerciseIndex].name, "Плечи")
        XCTAssertEqual(state.round.count, 1)
    }

    func testRepeatingARecordKeepsTheSharedSet() throws {
        var state = try WorkoutDomain.workoutCommand(state: try session(), command: .startNow(), now: 1_000)
        state = try WorkoutDomain.workoutCommand(state: state, command: .startRest(), now: 30_000)
        let record = try XCTUnwrap(WorkoutHistory.record(from: state, now: 40_000))
        let day = try XCTUnwrap(WorkoutStore.dayPlan(repeating: record, defaults: .standard, today: 3))
        XCTAssertEqual(WorkoutGroups.rounds(day.exercises).map(\.count).first, 2)
        XCTAssertEqual(day.exercises.map(\.reps).prefix(2), [12, 8])
    }
}
