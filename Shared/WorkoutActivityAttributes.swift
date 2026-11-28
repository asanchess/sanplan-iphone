import ActivityKit
import Foundation

/// The workout on the lock screen and in the Dynamic Island. Shared by the app and the widget extension.
public struct WorkoutActivityAttributes: ActivityAttributes {
    public enum Phase: String, Codable, Hashable {
        case preparing, working, resting, paused, alerting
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
        /// The target of a timed set («цель 1:00»); nil for reps × weight.
        public var targetSeconds: Int?
        /// The exercise that comes after this rest, when it is another one.
        public var nextName: String?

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
            targetSeconds: Int? = nil,
            nextName: String? = nil
        ) {
            self.exerciseName = exerciseName
            self.setNumber = setNumber
            self.setTotal = setTotal
            self.phase = phase
            self.countdownEnd = countdownEnd
            self.countdownStart = countdownStart
            self.stopwatchStart = stopwatchStart
            self.pausedRemainingSeconds = pausedRemainingSeconds
            self.isLastSet = isLastSet
            self.targetSeconds = targetSeconds
            self.nextName = nextName
        }

        public var setLabel: String { "Подход \(setNumber) из \(setTotal)" }

        /// The line under the name: what is going on and what comes next.
        public var status: String {
            let next = nextName ?? "подход \(setNumber + 1) из \(setTotal)"
            switch phase {
            case .preparing: return "Разминка · затем подход \(setNumber) из \(setTotal)"
            case .working:
                guard let target = targetSeconds else { return setLabel }
                return "\(setLabel) · цель \(target / 60):\(String(format: "%02d", target % 60))"
            case .resting: return isLastSet ? "Отдых" : "Отдых · дальше \(next)"
            case .paused: return "Отдых на паузе"
            case .alerting: return isLastSet ? "Можно завершать" : "Пора: \(next)"
            }
        }

        public var phaseTitle: String {
            switch phase {
            case .preparing: return "Разминка"
            case .working: return "Подход"
            case .resting: return "Отдых"
            case .paused: return "Пауза"
            case .alerting: return "Отдых окончен"
            }
        }
    }

    public init() {}
}
