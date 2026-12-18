import XCTest
@testable import SanPlan

@MainActor
final class ShellAndTodayTests: XCTestCase {
    func testFingerOnTheBarPicksTheSectionUnderIt() {
        let tabs = MainTab.allCases
        XCTAssertEqual(ArnaTabBar.tab(at: 10, width: 300, tabs: tabs), tabs.first)
        XCTAssertEqual(ArnaTabBar.tab(at: 70, width: 300, tabs: tabs), tabs[1])
        XCTAssertEqual(ArnaTabBar.tab(at: -40, width: 300, tabs: tabs), tabs.first, "past the left end")
        XCTAssertEqual(ArnaTabBar.tab(at: 900, width: 300, tabs: tabs), tabs.last, "past the right end")
        XCTAssertNil(ArnaTabBar.tab(at: 10, width: 0, tabs: tabs))
        XCTAssertNil(ArnaTabBar.tab(at: 10, width: 300, tabs: []))
    }

    func testTimeLeftIsSaidInHoursAndMinutes() {
        XCTAssertEqual(TodayFormat.until(660, now: 620), "через 40 мин")
        XCTAssertEqual(TodayFormat.until(660, now: 530), "через 2 ч 10 мин")
        XCTAssertEqual(TodayFormat.until(660, now: 540), "через 2 ч")
        XCTAssertEqual(TodayFormat.until(660, now: 661), "сейчас")
    }

    func testPictureComesFromTheWordsOfTheTitle() {
        XCTAssertEqual(TitleIcon.symbol("Позвонить маме"), "phone.fill")
        XCTAssertEqual(TitleIcon.symbol("Купить продукты"), "cart.fill")
        XCTAssertEqual(TitleIcon.symbol("Вода"), "drop.fill")
        XCTAssertNil(TitleIcon.symbol("Водитель приедет"))
        XCTAssertNil(TitleIcon.symbol(""))
    }
}
