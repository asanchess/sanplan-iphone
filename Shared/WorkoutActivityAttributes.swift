import ActivityKit
import Foundation

/// The workout on the lock screen and in the Dynamic Island. Shared by the app and the widget extension.
public struct WorkoutActivityAttributes: ActivityAttributes {
    public enum Phase: String, Codable, Hashable {
        case preparing, working, resting, paused, alerting
    }

    /// The countdown of a timed set (a plank, a run).
    public enum Countdown: String, Codable, Hashable {
        case ready, running, paused
    }

    public struct ContentState: Codable, Hashable {
        public var exerciseName: String
        public var setNumber: Int
        public var setTotal: Int
        public var phase: Phase
        /// Counts down to this moment during the warm-up and rest.
        public var countdownEnd: Date?
        /// When the rest started, so the ring can drain from here to `countdownEnd`.
        public var countdownStart: Date?
        /// Counts up from this moment during a set.
        public var stopwatchStart: Date?
        /// Frozen rest time while paused.
        public var pausedRemainingSeconds: Int?
        public var isLastSet: Bool
        /// Nil: the set in progress is not a timed one.
        public var countdown: Countdown?

        public init(
            exerciseName: String,
            setNumber: Int,
            setTotal: Int,
            phase: Phase,
            countdownEnd: Date? = nil,
            countdownStart: Date? = nil,
            stopwatchStart: Date? = nil,
            pausedRemainingSeconds: Int? = nil,
            isLastSet: Bool = false,
            countdown: Countdown? = nil
        ) {
            self.countdown = countdown
            self.exerciseName = exerciseName
            self.setNumber = setNumber
            self.setTotal = setTotal
            self.phase = phase
            self.countdownEnd = countdownEnd
            self.countdownStart = countdownStart
            self.stopwatchStart = stopwatchStart
            self.pausedRemainingSeconds = pausedRemainingSeconds
            self.isLastSet = isLastSet
        }

        public var setLabel: String { "Подход \(setNumber) из \(setTotal)" }

        public var phaseTitle: String {
            switch phase {
            case .preparing: return "Разминка"
            case .working: return countdown == .running ? "Отсчёт" : countdown == .paused ? "Пауза" : "Подход"
            case .resting: return "Отдых"
            case .paused: return "Пауза"
            case .alerting: return "Отдых окончен"
            }
        }
    }

    public init() {}
}
