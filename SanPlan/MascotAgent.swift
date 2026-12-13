import Foundation

// The mascot's own short lines from the server agent (POST /api/mascot/say, Gemini behind the server's key).
//
// Owner decisions 03.12.2026 (docs/design/MASCOT-ALIVE-BRIEF.md):
// - at most 5 agent lines a day, never at night, off when «Реплики маскота» is off;
// - the server sees only: skin, tab, event, hour, how many of today's tasks are open, weeks of the streak.
//   No sums, note texts, task titles or names ever leave the phone;
// - the agent only says things; it cannot change any data.
// When the server is unreachable or answers with its own rule-based line, the caller falls back to the local lines.

struct MascotSayRequest: Encodable, Equatable {
    let skin: String
    let screen: String
    let event: String
    let hour: Int
    let open: Int
    let streak: Int
}

struct MascotSayResponse: Decodable {
    let text: String?
    let source: String?
}

enum MascotAgentRules {
    static let dailyLimit = 5
    /// «Подсказки агента» in the settings: how many a day, 0 switches the agent off.
    static let limitKey = "mascot.agent.limit"
    static let limitChoices = [5, 2, 0]

    /// The tab name the server knows.
    static func screen(_ tab: MainTab) -> String {
        switch tab {
        case .today: return "today"
        case .money: return "money"
        case .plans: return "plans"
        case .workout: return "training"
        case .notes: return "notes"
        }
    }

    /// Whether another agent line may be asked for now.
    static func allowed(enabled: Bool, shownToday: Int, hour: Int, limit: Int = dailyLimit) -> Bool {
        enabled && shownToday < min(limit, dailyLimit) && !MascotClock.isNight(hour: hour)
    }

    /// A line is worth showing only when it is a real, short sentence.
    static func usable(_ text: String?) -> String? {
        guard let line = text?.trimmingCharacters(in: .whitespacesAndNewlines), !line.isEmpty, line.count <= 160 else { return nil }
        return line
    }
}

@MainActor
final class MascotAgent {
    static let shared = MascotAgent()
    static let dayKey = "mascot.agent.day.v1"
    static let countKey = "mascot.agent.count.v1"

    private let defaults: UserDefaults
    private let dayString: () -> String

    init(defaults: UserDefaults = .standard, dayString: @escaping () -> String = { MascotAgent.today() }) {
        self.defaults = defaults
        self.dayString = dayString
    }

    nonisolated static func today() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    /// Lines the agent has shown today (the counter starts again each day).
    var shownToday: Int {
        defaults.string(forKey: Self.dayKey) == dayString() ? defaults.integer(forKey: Self.countKey) : 0
    }

    /// Whether the mascot may speak on its own now (its own hints and the server agent share one daily number).
    func canSpeak(hour: Int) -> Bool {
        MascotAgentRules.allowed(enabled: SectionPrefs.mascotLines(), shownToday: shownToday, hour: hour,
                                 limit: defaults.object(forKey: MascotAgentRules.limitKey) as? Int ?? MascotAgentRules.dailyLimit)
    }

    /// Call when an unprompted line was actually shown, so only shown lines count against the day.
    func noteShown() {
        let today = dayString()
        let count = defaults.string(forKey: Self.dayKey) == today ? defaults.integer(forKey: Self.countKey) : 0
        defaults.set(today, forKey: Self.dayKey)
        defaults.set(count + 1, forKey: Self.countKey)
    }

    /// One line from the server agent, or nil (no network, no session, rule-based answer, bad text).
    func line(client: APIClient, request: MascotSayRequest) async -> String? {
        do {
            let response: MascotSayResponse = try await client.post(path: "/api/mascot/say", body: request)
            guard response.source == "gemini" else { return nil }
            return MascotAgentRules.usable(response.text)
        } catch {
            return nil
        }
    }
}
