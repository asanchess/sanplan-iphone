import XCTest
@testable import SanPlan

@MainActor
final class MascotAgentTests: XCTestCase {
    func testQuietHoursAndDailyLimit() {
        XCTAssertTrue(MascotAgentRules.allowed(enabled: true, shownToday: 0, hour: 10))
        XCTAssertFalse(MascotAgentRules.allowed(enabled: true, shownToday: 0, hour: 23), "night is quiet")
        XCTAssertFalse(MascotAgentRules.allowed(enabled: true, shownToday: 0, hour: 3), "night is quiet")
        XCTAssertFalse(MascotAgentRules.allowed(enabled: false, shownToday: 0, hour: 10), "switched off")
        XCTAssertTrue(MascotAgentRules.allowed(enabled: true, shownToday: 4, hour: 10))
        XCTAssertFalse(MascotAgentRules.allowed(enabled: true, shownToday: 5, hour: 10), "five a day")
    }

    func testCounterStartsAgainEachDay() {
        let suite = "mascot-agent-tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        var day = "2026-12-03"
        let agent = MascotAgent(defaults: defaults, dayString: { day })
        XCTAssertEqual(agent.shownToday, 0)
        agent.noteShown(); agent.noteShown()
        XCTAssertEqual(agent.shownToday, 2)
        day = "2026-12-04"
        XCTAssertEqual(agent.shownToday, 0)
        agent.noteShown()
        XCTAssertEqual(agent.shownToday, 1)
    }

    func testOnlyRealShortLinesAreShown() {
        XCTAssertEqual(MascotAgentRules.usable("  Готово.  "), "Готово.")
        XCTAssertNil(MascotAgentRules.usable(nil))
        XCTAssertNil(MascotAgentRules.usable("   "))
        XCTAssertNil(MascotAgentRules.usable(String(repeating: "я", count: 161)))
    }

    func testTabsMapToServerScreens() {
        XCTAssertEqual(MainTab.allCases.map(MascotAgentRules.screen), ["today", "money", "plans", "training", "notes"])
    }

    func testRequestCarriesOnlyTheWhitelistedFields() throws {
        let request = MascotSayRequest(skin: "tanjiro", screen: "today", event: "idle", hour: 9, open: 3, streak: 2)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        XCTAssertEqual(Set(json?.keys.map { $0 } ?? []), ["skin", "screen", "event", "hour", "open", "streak"])
    }
}
