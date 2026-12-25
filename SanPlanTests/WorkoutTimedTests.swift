import SwiftUI
import XCTest
@testable import SanPlan

/// Exercises held or run by time: the countdown of a set, what is written down, the signal, the lock screen and the plan.
final class WorkoutTimedTests: XCTestCase {
    /// A plank of `sets` minutes, then a run of twenty; the first plank began at 1 000 s.
    private func plank(sets: Int = 2) -> WorkoutSessionState {
        WorkoutSessionState(
            phase: .working,
            exercises: [
                SessionExercise(name: "Планка · 1:00", rests: Array(repeating: 30, count: sets), title: "Планка", kind: .time, targetSec: 60),
                SessionExercise(name: "Бег · 20:00", rests: [60], title: "Бег", kind: .cardio, targetSec: 1200),
            ],
            exerciseIndex: 0, setIndex: 0, lastNow: 1_000_000, workStartedAt: 1_000_000
        )
    }

    private func run(_ state: WorkoutSessionState, _ command: WorkoutCommand, _ now: Int64) throws -> WorkoutSessionState {
        try WorkoutDomain.workoutCommand(state: state, command: command, now: now)
    }

    // MARK: - The countdown

    func testTheCountdownRunsOnceAndOnlyInATimedSet() throws {
        let running = try run(plank(), .startTimer(), 1_005_000)
        XCTAssertEqual(running.timer?.startedAt, 1_005_000)
        XCTAssertThrowsError(try run(running, .startTimer(), 1_009_000), "It is already running")

        let reps = WorkoutSessionState(phase: .working, exercises: [SessionExercise(name: "Жим", rests: [60])], exerciseIndex: 0, setIndex: 0, lastNow: 0)
        XCTAssertThrowsError(try run(reps, .startTimer(), 1))
        var resting = plank()
        resting.phase = .resting
        XCTAssertThrowsError(try run(resting, .startTimer(), 1_000_001))
    }

    func testTheCountdownStartsTheSetFromTheWarmUpAndTheRestSignal() throws {
        let warmUp = try WorkoutDomain.createWorkout(exercises: plank().exercises, now: 1_000_000)
        let first = try run(warmUp, .startTimer(), 1_010_000)
        XCTAssertEqual(first.phase, .working)
        XCTAssertEqual(first.setIndex, 0)
        XCTAssertEqual(first.timer?.startedAt, 1_010_000)

        let rest = try run(first, .startRest(), 1_070_000)
        let signal = try run(rest, .tick(), 1_101_000)
        XCTAssertEqual(signal.phase, .alerting)
        let second = try run(signal, .startTimer(), 1_105_000)
        XCTAssertEqual(second.phase, .working)
        XCTAssertEqual(second.setIndex, 1)
        XCTAssertEqual(second.timer?.startedAt, 1_105_000)
    }

    func testPauseKeepsTheSecondsHeld() throws {
        let running = try run(plank(), .startTimer(), 1_000_000)
        let held = try run(running, .pause(), 1_020_000)
        XCTAssertEqual(held.phase, .working, "The set is on pause, not the rest")
        XCTAssertEqual(WorkoutDomain.setTimerRemaining(state: held, now: 1_090_000), 40)
        let again = try run(held, .resume(), 1_090_000)
        XCTAssertEqual(WorkoutDomain.setTimerRemaining(state: again, now: 1_100_000), 30)
        let done = try run(again, .startRest(), 1_105_000)
        XCTAssertEqual(done.exercises[0].sets[0].durationSec, 35)
    }

    func testTheClockGoesOnPastTheGoal() throws {
        let running = try run(plank(), .startTimer(), 1_000_000)
        XCTAssertEqual(WorkoutDomain.setTimerRemaining(state: running, now: 1_045_000), 15)
        XCTAssertEqual(WorkoutDomain.setTimerRemaining(state: running, now: 1_070_000), -10)
        XCTAssertNil(WorkoutDomain.setTimerRemaining(state: plank(), now: 1_070_000), "Not started")
    }

    func testMoreTimeIsForThisSetOnly() throws {
        var state = try run(plank(), .adjust(seconds: 15), 1_001_000)
        XCTAssertEqual(state.timerTarget, 75)
        state = try run(state, .startTimer(), 1_002_000)
        XCTAssertEqual(state.timerTarget, 75, "Starting keeps the changed goal")
        state = try run(state, .startRest(), 1_077_000)
        XCTAssertNil(state.setTimer)
        state = try run(state, .skipRest(), 1_080_000)
        XCTAssertEqual(state.timerTarget, 60)
        state = try run(state, .adjust(seconds: -3600), 1_081_000)
        XCTAssertEqual(state.timerTarget, SessionExercise.targetRange.lowerBound)
        state = try WorkoutSessionEdit.updateExercise(state, index: 0, targetSec: 90)
        XCTAssertEqual(state.timerTarget, 90, "The field sets the goal of the set in progress too")
    }

    // MARK: - What is written down

    func testTheMeasuredTimeIsWrittenDown() throws {
        func seconds(after held: Int64) throws -> Int? {
            let running = try run(plank(), .startTimer(), 1_000_000)
            return try run(running, .startRest(), 1_000_000 + held * 1000).exercises[0].sets[0].durationSec
        }
        XCTAssertEqual(try seconds(after: 41), 41, "Stopped early")
        XCTAssertEqual(try seconds(after: 63), 60, "A few seconds are the way to the phone")
        XCTAssertEqual(try seconds(after: 72), 72, "More than the goal counts")

        let untimed = try run(plank(), .startRest(), 1_010_000).exercises[0].sets[0]
        XCTAssertEqual(untimed.durationSec, 60, "Without the countdown the goal is taken")
        XCTAssertNil(untimed.reps)
        XCTAssertNil(untimed.weightKg)
    }

    func testTheRecordKeepsTimeAndDistance() throws {
        var state = try run(plank(sets: 1), .startTimer(), 1_000_000)
        state = try run(state, .startRest(), 1_075_000)
        state = try run(state, .skipRest(), 1_080_000)
        state = try run(state, .startTimer(), 1_080_000)
        state = try run(state, .finishSet(), 2_300_000)
        state = try WorkoutSessionEdit.setValues(state, exercise: 1, set: 0, distanceM: .some(3_200))
        let record = try XCTUnwrap(WorkoutHistory.record(from: state, now: 2_300_000))
        XCTAssertEqual(record.exercises[0].kind, .time)
        XCTAssertEqual(record.exercises[0].sets[0].durationSec, 75)
        XCTAssertEqual(record.exercises[1].sets[0].durationSec, 1220)
        XCTAssertEqual(record.exercises[1].sets[0].distanceM, 3_200)
        XCTAssertEqual(record.tonnageKg, 0)
        let opened = try JSONDecoder().decode(WorkoutRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(opened, record)
        XCTAssertEqual(WorkoutSummary.bestTime([record], exercise: "планка"), 75)
        XCTAssertEqual(WorkoutSummary.bestDistance([record], exercise: "Бег"), 3_200)

        let again = try XCTUnwrap(WorkoutStore.dayPlan(repeating: record, defaults: .standard, today: 1))
        XCTAssertEqual(again.exercises.map(\.kind), [.time, .cardio])
        XCTAssertEqual(again.exercises.map(\.targetSec), [60, 1200])
    }

    func testARecordOfAnUnknownKindStillOpens() throws {
        let json = #"{"id":"e","name":"Гребля","bodyweight":false,"perSide":false,"kind":"calories","sets":[{"done":true}]}"#
        let exercise = try JSONDecoder().decode(WorkoutRecordExercise.self, from: Data(json.utf8))
        XCTAssertNil(exercise.kind)
        XCTAssertEqual(exercise.sets.count, 1)
    }

    // MARK: - Signal and lock screen

    func testTheSignalRingsAtTheGoalAndIsThenLeftAlone() throws {
        XCTAssertEqual(WorkoutStore.restAlarmAction(for: plank(), now: 1_000_000), .cancel, "Not started")
        let running = try run(plank(), .startTimer(), 1_000_000)
        XCTAssertEqual(WorkoutStore.restAlarmAction(for: running, now: 1_010_000),
                       .schedule(Date(timeIntervalSince1970: 1_060), LiveRestAlarmService.timeUpPrefix + "Планка"))
        XCTAssertEqual(WorkoutStore.restAlarmAction(for: running, now: 1_060_000), .keep)
        let held = try run(running, .pause(), 1_020_000)
        XCTAssertEqual(WorkoutStore.restAlarmAction(for: held, now: 1_020_000), .cancel)
    }

    func testTheLockScreenCountsDownTheSet() throws {
        var live = try XCTUnwrap(WorkoutLiveState.content(for: plank()))
        XCTAssertEqual(live.countdown, .ready)
        XCTAssertEqual(live.pausedRemainingSeconds, 60, "The goal stands until the start")

        let running = try run(plank(), .startTimer(), 1_000_000)
        live = try XCTUnwrap(WorkoutLiveState.content(for: running))
        XCTAssertEqual(live.countdown, .running)
        XCTAssertEqual(live.countdownStart, Date(timeIntervalSince1970: 1_000))
        XCTAssertEqual(live.countdownEnd, Date(timeIntervalSince1970: 1_060))
        XCTAssertNil(live.stopwatchStart)
        XCTAssertEqual(live.phaseTitle, "Отсчёт")

        live = try XCTUnwrap(WorkoutLiveState.content(for: run(running, .pause(), 1_020_000)))
        XCTAssertEqual(live.countdown, .paused)
        XCTAssertEqual(live.pausedRemainingSeconds, 40)
        XCTAssertNil(live.countdownEnd)
    }

    // MARK: - Plan, library, texts

    func testTheLibraryKnowsHowAnExerciseIsMeasured() {
        XCTAssertEqual(ExerciseLibrary.kind(of: "Планка"), .time)
        XCTAssertEqual(ExerciseLibrary.kind(of: "Бег в парке"), .cardio)
        XCTAssertEqual(ExerciseLibrary.kind(of: "Жим лёжа"), .repsWeight)
        XCTAssertEqual(ExerciseLibrary.kind(of: "Бёрпи"), .repsWeight)
    }

    func testAPlanKeepsAGoalOnlyForATimedExercise() throws {
        var plan = try WorkoutProgram.addExercise(WorkoutTrainingPlan(version: WorkoutProgram.currentVersion, days: []), weekday: 1, name: "Планка", id: "p")
        func exercise() throws -> WorkoutExercisePlan { try XCTUnwrap(WorkoutProgram.day(plan, weekday: 1)?.exercises.first) }
        XCTAssertEqual(try exercise().kind, .time)
        XCTAssertEqual(try exercise().target, 60)
        XCTAssertEqual(TrainingWords.estimatedMinutes(WorkoutDayPlan(weekday: 1, exercises: [
            WorkoutExercisePlan(name: "Бег", sets: 1, reps: 10, restSeconds: 60, kind: .cardio, targetSec: 1200),
        ])), 20)
        plan = try WorkoutProgram.updateExercise(plan, weekday: 1, id: "p") { $0.targetSec = 1 }
        XCTAssertEqual(try exercise().targetSec, SessionExercise.targetRange.lowerBound)
        // The mascot counts a held exercise in seconds.
        plan = try WorkoutProgram.updateExercise(plan, weekday: 1, id: "p") { $0.take(load: 45, seconds: true) }
        XCTAssertEqual(try exercise().targetSec, 45)
        plan = try WorkoutProgram.updateExercise(plan, weekday: 1, id: "p") { $0.take(load: 25, seconds: nil, minutes: true) }
        XCTAssertEqual(try exercise().targetSec, 1500)
        XCTAssertEqual(try exercise().kind, .cardio)
        plan = try WorkoutProgram.updateExercise(plan, weekday: 1, id: "p") { $0.kind = .repsWeight }
        XCTAssertNil(try exercise().kind)
        XCTAssertNil(try exercise().targetSec)
    }

    func testTimeIsReadAndWritten() {
        XCTAssertEqual(WorkoutFormat.seconds("90", inMinutes: false), 90)
        XCTAssertEqual(WorkoutFormat.seconds("20", inMinutes: true), 1200)
        XCTAssertEqual(WorkoutFormat.seconds("1:30", inMinutes: true), 90)
        XCTAssertEqual(WorkoutFormat.seconds("1:00:00", inMinutes: false), 3600)
        XCTAssertNil(WorkoutFormat.seconds("abc", inMinutes: false))
        XCTAssertEqual(WorkoutFormat.time(45), "45 с")
        XCTAssertEqual(WorkoutFormat.time(75), "1:15")
        XCTAssertEqual(WorkoutFormat.time(1200), "20 мин")
        XCTAssertEqual(WorkoutFormat.timed(1200, distanceM: 3_200), "20 мин · 3,2 км")
        XCTAssertEqual(WorkoutFormat.distance(800), "800 м")
        XCTAssertEqual(WorkoutFormat.timeStep(60), 15)
        XCTAssertEqual(WorkoutFormat.timeStep(60, down: true), 5)
    }
}
