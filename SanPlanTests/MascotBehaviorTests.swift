import XCTest
@testable import SanPlan

/// The walking mascot's rules: feet follow the distance, perching covers no buttons, one morning greeting,
/// voices per skin, the owner's agent limit and the new weekly-streak reaction.
@MainActor
final class MascotBehaviorTests: XCTestCase {
    private let size = CGSize(width: 64, height: 84)
    private let bounds = CGRect(x: 0, y: 40, width: 390, height: 660)

    func testWalkFramesFollowTheDistance() {
        XCTAssertEqual(MascotStride.frame(distance: 0), 1)
        XCTAssertEqual(MascotStride.frame(distance: 4.9), 1)
        XCTAssertEqual(MascotStride.frame(distance: 5), 2)
        XCTAssertEqual(MascotStride.frame(distance: 59), 12)
        XCTAssertEqual(MascotStride.frame(distance: 60), 1)
        XCTAssertEqual(MascotStride.frame(distance: -3), 1)
    }

    func testStandsOnTheTopEdgeOfAnElement() {
        let card = CGRect(x: 16, y: 300, width: 358, height: 120)
        let spot = MascotPerch.spot(target: card, size: size, bounds: bounds, avoid: [])
        XCTAssertEqual(spot, CGPoint(x: card.maxX - 64 - 8, y: 300 - 84 + 8))
    }

    func testNeverStandsOverAButton() {
        let card = CGRect(x: 16, y: 300, width: 358, height: 120)
        let button = CGRect(x: 290, y: 240, width: 80, height: 44)
        let spot = MascotPerch.spot(target: card, size: size, bounds: bounds, avoid: [button])
        XCTAssertEqual(spot, CGPoint(x: card.minX + 8, y: 224), "takes the other end of the card")
        let row = CGRect(x: 0, y: 200, width: 390, height: 100)
        XCTAssertEqual(MascotPerch.spot(target: card, size: size, bounds: bounds, avoid: [row])?.y, card.maxY - 8,
                       "goes under the card when the whole row above is taken")
    }

    /// «Сегодня» as it really is: the next-plans block under the card with its «Вернуться» button on the right.
    func testStandsBesideTheCardButtonNotOnIt() {
        let next = CGRect(x: 20, y: 300, width: 350, height: 200)
        let button = CGRect(x: 250, y: 226, width: 100, height: 44)
        let spot = MascotPerch.spot(target: next, size: size, bounds: bounds, avoid: [button])
        XCTAssertNotNil(spot)
        XCTAssertFalse(CGRect(origin: spot!, size: size).insetBy(dx: 4, dy: 9).intersects(button))
    }

    func testNoPlaceMeansNoVisit() {
        XCTAssertNil(MascotPerch.spot(target: bounds, size: size, bounds: bounds, avoid: []))
        XCTAssertNil(MascotPerch.spot(target: CGRect(x: 16, y: 900, width: 300, height: 80), size: size, bounds: bounds, avoid: []),
                     "scrolled off screen")
    }

    func testOneGreetingInTheMorning() {
        XCTAssertTrue(MascotMorning.due(hour: 7, today: "2026-12-03", last: nil))
        XCTAssertTrue(MascotMorning.due(hour: 10, today: "2026-12-03", last: "2026-12-02"))
        XCTAssertFalse(MascotMorning.due(hour: 8, today: "2026-12-03", last: "2026-12-03"))
        XCTAssertFalse(MascotMorning.due(hour: 6, today: "2026-12-03", last: nil))
        XCTAssertFalse(MascotMorning.due(hour: 11, today: "2026-12-03", last: nil))
    }

    func testEveryVoiceHasShortLinesForEveryEvent() {
        for voice in [MascotVoice.neutral, "base", "naruto", "luffy", "ichigo", "tanjiro"] {
            for event in MascotEvent.allCases {
                let pool = MascotVoice.pool(event, voice: voice)
                XCTAssertGreaterThanOrEqual(pool.count, 2, "\(voice) \(event)")
                XCTAssertTrue(pool.allSatisfy { !$0.isEmpty && $0.count <= 40 }, "\(voice) \(event)")
            }
            XCTAssertLessThanOrEqual(MascotVoice.greeting(voice: voice).count, 40)
        }
        for skin in ["naruto", "luffy", "ichigo", "tanjiro"] {
            for event in MascotEvent.allCases {
                XCTAssertNotEqual(MascotVoice.pool(event, voice: skin), event.lines, "\(skin) talks in its own voice: \(event)")
            }
        }
        XCTAssertNotEqual(MascotVoice.pool(.planDone, voice: "luffy"), MascotVoice.pool(.planDone, voice: "ichigo"))
    }

    func testNeutralToneWinsOverTheSkin() {
        let suite = "mascot-voice-tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        XCTAssertEqual(MascotVoice.current(skin: "luffy", defaults: defaults), "luffy")
        defaults.set(true, forKey: MascotVoice.neutralKey)
        XCTAssertEqual(MascotVoice.current(skin: "luffy", defaults: defaults), MascotVoice.neutral)
    }

    func testOwnerMayLowerOrSwitchOffTheAgent() {
        XCTAssertTrue(MascotAgentRules.allowed(enabled: true, shownToday: 1, hour: 12, limit: 2))
        XCTAssertFalse(MascotAgentRules.allowed(enabled: true, shownToday: 2, hour: 12, limit: 2))
        XCTAssertFalse(MascotAgentRules.allowed(enabled: true, shownToday: 0, hour: 12, limit: 0))
        XCTAssertFalse(MascotAgentRules.allowed(enabled: true, shownToday: 5, hour: 12, limit: 50), "never above five")
    }

    func testOnlyOneNewWeekIsCelebrated() {
        let suite = "mascot-week-tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let wardrobe = MascotWardrobe(defaults: defaults)
        let before = MascotCenter.shared.reaction?.id
        wardrobe.update(countedWeeks: 3)
        wardrobe.update(countedWeeks: 9)
        XCTAssertEqual(MascotCenter.shared.reaction?.id, before, "the first count and a jump are data arriving")
        wardrobe.update(countedWeeks: 10)
        XCTAssertEqual(MascotCenter.shared.reaction?.event, .streakWeek)
    }

    func testWalksOnlyToWhatTheLineIsAbout() {
        XCTAssertEqual(MascotTargets.of(line: "Дальше «Посылка» в 17:30, можно потратить 5 591 ₸.", tab: .today), ["today.next"])
        XCTAssertEqual(MascotTargets.of(line: "Лимит на сегодня почти кончился", tab: .today), [], "money is not on Today")
        XCTAssertEqual(MascotTargets.of(line: "Сегодня можно потратить 4 500 ₸.", tab: .money), ["money.canSpend"])
        XCTAssertEqual(MascotTargets.of(line: "Серия «Зарядка» под угрозой", tab: .today), ["today.habits"])
        XCTAssertEqual(MascotTargets.of(line: "Сегодня ещё без тренировки.", tab: .workout).first, "workout.hero")
        XCTAssertEqual(MascotTargets.of(line: "Через 15 мин: Созвон", tab: .money), [], "the plan is not on this screen")
        XCTAssertEqual(MascotTargets.of(line: "Дальше «Тренировка» в 18:00.", tab: .today), ["today.next"])
        XCTAssertEqual(MascotTargets.of(line: "На сегодня осталось 1 план. Ближайший: «Тренировка ног».", tab: .plans).first, "plans.composer")
        XCTAssertEqual(MascotTargets.of(line: "Заметка закреплена: «План лимитов».", tab: .notes).first, "notes.pinned")
        XCTAssertEqual(MascotTargets.of(line: "Привет.", tab: .today), [])
    }

    func testRemindersSoundLikeTheSkinAndKeepTheFacts() {
        let line = "Все планы на сегодня выполнены."
        let spoken = ["naruto", "luffy", "ichigo", "tanjiro"].map { MascotVoice.framed(line, voice: $0) }
        XCTAssertEqual(Set(spoken).count, 4)
        XCTAssertTrue(spoken.allSatisfy { $0.hasSuffix(line) })
        XCTAssertEqual(MascotVoice.framed(line, voice: MascotVoice.neutral), line)
        XCTAssertEqual(MascotVoice.framed(line, voice: "base"), line)
    }

    func testAmountsDoNotWrap() {
        XCTAssertEqual(MascotText.unbroken("можно 5 591 ₸ из 12 000 ₸."), "можно 5\u{00a0}591\u{00a0}₸ из 12\u{00a0}000\u{00a0}₸.")
    }

    func testStreakIsImportant() {
        XCTAssertTrue(MascotEvent.streakWeek.important)
    }
}
