import XCTest
@testable import SanPlan

/// Timed exercises (plank, treadmill): the set countdown, what gets recorded, the alarm and the lock screen.
final class WorkoutTimedTests: XCTestCase {
    private func plankWorking(sets: Int = 2, target: Int = 60) -> WorkoutSessionState {
        WorkoutSessionState(
            phase: .working,
            exercises: [
                SessionExercise(name: "Планка · 1:00", rests: Array(repeating: 30, count: sets), title: "Планка", kind: .time, targetSec: target),
                SessionExercise(name: "Бег", rests: [60], title: "Бег", kind: .cardio, targetSec: 1200)
            ],
            exerciseIndex: 0, setIndex: 0, lastNow: 1_000_000, workStartedAt: 1_000_000
        )
    }

    func testStartTimerOnlyDuringATimedSetAndOnce() throws {
        let state = plankWorking()
        let running = try WorkoutDomain.workoutCommand(state: state, command: .startTimer(), now: 1_005_000)
        XCTAssertEqual(running.setTimerStartedAt, 1_005_000)
        let again = try WorkoutDomain.workoutCommand(state: running, command: .startTimer(), now: 1_009_000)
        XCTAssertEqual(again.setTimerStartedAt, 1_005_000, "a second start keeps the first")

        let reps = WorkoutSessionState(phase: .working, exercises: [SessionExercise(name: "Жим", rests: [60])],
                                       exerciseIndex: 0, setIndex: 0, lastNow: 0)
        XCTAssertThrowsError(try WorkoutDomain.workoutCommand(state: reps, command: .startTimer(), now: 1))
        var resting = state
        resting.phase = .resting
        XCTAssertThrowsError(try WorkoutDomain.workoutCommand(state: resting, command: .startTimer(), now: 1))
    }

    func testRemainingGoesNegativePastTheTarget() throws {
        let running = try WorkoutDomain.workoutCommand(state: plankWorking(), command: .startTimer(), now: 1_000_000)
        XCTAssertEqual(WorkoutDomain.setTimerRemaining(state: running, now: 1_045_000), 15)
        XCTAssertEqual(WorkoutDomain.setTimerRemaining(state: running, now: 1_070_000), -10)
        XCTAssertNil(WorkoutDomain.setTimerRemaining(state: plankWorking(), now: 1_070_000), "not started")
    }

    func testStartRestRecordsTheMeasuredTimeAndClearsTheTimer() throws {
        let running = try WorkoutDomain.workoutCommand(state: plankWorking(), command: .startTimer(), now: 1_000_000)
        let resting = try WorkoutDomain.workoutCommand(state: running, command: .startRest(), now: 1_072_000)
        XCTAssertEqual(resting.phase, .resting)
        XCTAssertNil(resting.setTimerStartedAt)
        let set = resting.exercises[0].sets[0]
        XCTAssertTrue(set.done)
        XCTAssertEqual(set.durationSec, 72, "over the target is kept")
        XCTAssertNil(set.reps)
        XCTAssertNil(set.weightKg)
    }

    func testWithoutTheTimerTheTargetIsRecorded() throws {
        let resting = try WorkoutDomain.workoutCommand(state: plankWorking(), command: .startRest(), now: 1_010_000)
        XCTAssertEqual(resting.exercises[0].sets[0].durationSec, 60)
    }

    func testFinishSetRecordsTimeAndFinishClearsTimer() throws {
        var running = try WorkoutDomain.workoutCommand(state: plankWorking(sets: 1), command: .startTimer(), now: 1_000_000)
        running = try WorkoutDomain.workoutCommand(state: running, command: .finishSet(), now: 1_040_000)
        XCTAssertEqual(running.exercises[0].sets[0].durationSec, 40, "finished early")

        let timed = try WorkoutDomain.workoutCommand(state: plankWorking(), command: .startTimer(), now: 1_000_000)
        let done = try WorkoutDomain.workoutCommand(state: timed, command: .finish(), now: 1_020_000)
        XCTAssertNil(done.setTimerStartedAt)
    }

    func testAlarmRingsAtTheTargetThenIsLeftAlone() throws {
        XCTAssertEqual(WorkoutStore.restAlarmAction(for: plankWorking(), now: 1_000_000), .cancel, "not started")
        let running = try WorkoutDomain.workoutCommand(state: plankWorking(), command: .startTimer(), now: 1_000_000)
        XCTAssertEqual(WorkoutStore.restAlarmAction(for: running, now: 1_010_000),
                       .schedule(Date(timeIntervalSince1970: 1_060), LiveRestAlarmService.timeUpPrefix + "Планка"))
        XCTAssertEqual(WorkoutStore.restAlarmAction(for: running, now: 1_060_000), .keep)
    }

    func testLibraryKindsAndTargets() {
        XCTAssertEqual(ExerciseLibrary.kind(of: "Планка"), .time)
        XCTAssertEqual(ExerciseLibrary.kind(of: "Жим лёжа"), .repsWeight)
        XCTAssertEqual(ExerciseLibrary.kind(of: "Бёрпи"), .repsWeight, "reps-based cardio stays reps")
        XCTAssertEqual(ExerciseLibrary.defaultTarget(.time), 60)
        XCTAssertEqual(ExerciseLibrary.defaultTarget(.cardio), 1200)
        XCTAssertNil(ExerciseLibrary.defaultTarget(.repsWeight))
    }

    func testTimeFormatting() {
        XCTAssertEqual(WorkoutFormat.seconds("90"), 90)
        XCTAssertEqual(WorkoutFormat.seconds("1:30"), 90)
        XCTAssertEqual(WorkoutFormat.seconds("1:00:00"), 3600)
        XCTAssertNil(WorkoutFormat.seconds("1:75"))
        XCTAssertNil(WorkoutFormat.seconds("abc"))
        XCTAssertEqual(WorkoutFormat.timed(60), "1:00")
        XCTAssertEqual(WorkoutFormat.timed(1200, distanceM: 3200), "20:00 · 3,2 км")
        XCTAssertEqual(WorkoutFormat.distance(800), "800 м")
    }

    func testLockScreenCountsDownTheTimedSet() throws {
        let running = try WorkoutDomain.workoutCommand(state: plankWorking(), command: .startTimer(), now: 1_000_000)
        let live = try XCTUnwrap(WorkoutLiveState.content(for: running))
        XCTAssertEqual(live.exerciseName, "Планка")
        XCTAssertEqual(live.countdownStart, Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(live.countdownEnd, Date(timeIntervalSince1970: 1_060))
        XCTAssertNil(live.stopwatchStart)
        XCTAssertEqual(live.targetSeconds, 60)
        XCTAssertEqual(live.status, "Подход 1 из 2 · цель 1:00")
    }

    func testLockScreenNamesTheNextExercise() throws {
        var last = plankWorking(sets: 1)
        last.phase = .resting
        last.deadline = 1_030_000
        let live = try XCTUnwrap(WorkoutLiveState.content(for: last))
        XCTAssertEqual(live.nextName, "Бег")
        XCTAssertEqual(live.status, "Отдых · дальше Бег")
    }

    @MainActor
    func testWorkoutLink() {
        XCTAssertEqual(DeepLinks.link(for: DeepLinks.workoutURL), .workout)
        XCTAssertNil(DeepLinks.link(for: URL(string: "arna://other")!))
        XCTAssertNil(DeepLinks.link(for: URL(string: "https://workout")!))
    }
}
