import SwiftUI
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

    func testTheBarFloatsCloseToTheScreenEdge() {
        XCTAssertEqual(34 + ArnaTabBar.bottomPadding(safeArea: 34), 21, "a phone with the home indicator")
        XCTAssertEqual(ArnaTabBar.bottomPadding(safeArea: 336), -13, "while the keyboard is leaving")
        XCTAssertEqual(ArnaTabBar.bottomPadding(safeArea: 0), 8, "a phone with a button")
    }

    func testTheGlowOfASectionIsPaintedOnceAndFadesOut() throws {
        func glow() -> UIImage { SectionGlow.picture(DS.Colors.plans.vivid, [0.5, 0.14, 0], radius: 40, down: true) }
        XCTAssertTrue(glow() === glow(), "a section change must not paint it again")
        let picture = try XCTUnwrap(glow().cgImage)
        XCTAssertEqual([picture.width, picture.height], [80, 40])
        let context = try XCTUnwrap(CGContext(data: nil, width: 80, height: 40, bitsPerComponent: 8, bytesPerRow: 80,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue))
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 80, height: 40))
        let alpha = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(Double(alpha[40]), 127, accuracy: 12, "half the colour at the upper edge")
        XCTAssertEqual(alpha[39 * 80], 0, "nothing in the lower corner")
    }

    func testTimeLeftIsSaidInHoursAndMinutes() {
        XCTAssertEqual(TodayFormat.until(660, now: 620), "через 40 мин")
        XCTAssertEqual(TodayFormat.until(660, now: 530), "через 2 ч 10 мин")
        XCTAssertEqual(TodayFormat.until(660, now: 540), "через 2 ч")
        XCTAssertEqual(TodayFormat.until(660, now: 661), "сейчас")
    }

    func testVividFillIsTheNightShadeInTheLightThemeToo() {
        let light = UITraitCollection(userInterfaceStyle: .light), dark = UITraitCollection(userInterfaceStyle: .dark)
        for tab in MainTab.allCases {
            let night = UIColor(tab.accent).resolvedColor(with: dark)
            XCTAssertNotEqual(UIColor(tab.accent).resolvedColor(with: light), night, "\(tab) has a day shade")
            XCTAssertEqual(UIColor(tab.accent.vivid).resolvedColor(with: light), night, "\(tab)")
        }
    }

    func testPictureComesFromTheWordsOfTheTitle() {
        XCTAssertEqual(TitleIcon.symbol("Позвонить маме"), "phone")
        XCTAssertEqual(TitleIcon.symbol("Купить продукты"), "cart")
        XCTAssertEqual(TitleIcon.symbol("Вода"), "drop")
        XCTAssertNil(TitleIcon.symbol("Водитель приедет"))
        XCTAssertNil(TitleIcon.symbol(""))
        XCTAssertEqual(TitleIcon.symbol("Купить билеты в кино"), "ticket", "what is bought, not the buying")
        XCTAssertEqual(TitleIcon.symbol("Оплатить интернет"), "wifi")
        XCTAssertEqual(TitleIcon.symbol("Мысли после зала"), "dumbbell")
    }

    func testEveryPictureAndFontIsThere() {
        for icon in MainTab.allCases.map(\.barIcon) {
            XCTAssertNotNil(UIImage(systemName: icon), icon)
        }
        for weight in [Font.Weight.regular, .medium, .semibold, .bold] {
            XCTAssertNotNil(UIFont(name: DS.Fonts.face(weight), size: 17), DS.Fonts.face(weight))
        }
    }

    /// The name under the lit icon stays inside the lens on the narrowest phone and on the owner's.
    func testSectionNamesFitInsideTheLens() throws {
        let font = try XCTUnwrap(UIFont(name: DS.Fonts.face(.semibold), size: 10))
        for screen in [CGFloat(375), 393] {
            // Gutters, the gap before «+», «+» itself.
            let bar = screen - 2 * DS.Metrics.screenGutter - 10 - (ArnaTabBar.height + 10)
            let room = ArnaTabBar.nameWidth(bar: bar, tabs: MainTab.allCases.count)
            for tab in MainTab.allCases {
                let width = (tab.title as NSString).size(withAttributes: [.font: font]).width
                XCTAssertLessThanOrEqual(width * 0.9, room, "\(tab.title) at \(screen)")
            }
        }
    }

    func testTheDateTagIsShortEnoughForTheTitleLine() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        XCTAssertEqual(TodayScreen.dateLine(Date(timeIntervalSince1970: 1_797_552_000), timeZone: zone), "пятница · 18 декабря")
        XCTAssertEqual(TodayScreen.dateLine(Date(timeIntervalSince1970: 1_797_206_400), timeZone: zone), "понедельник · 14 дек")
    }

    func testTheDayGoesDoneStartedAheadUntimed() {
        func it(_ id: String, _ start: Int?, done: Bool = false, allDay: Bool? = nil) -> AgendaItem {
            AgendaItem(item: PlanItem(id: id, title: id, completed: done, allDay: allDay),
                       startMin: start, endMin: nil, displayTime: "", displayDate: "", badge: "")
        }
        let items = [it("утро", 480, done: true), it("созвон", 600), it("врач", 900), it("праздник", 0, allDay: true), it("батарейки", nil)]
        let today = PlansDay(items, now: 600)
        XCTAssertEqual(today.done.map(\.id), ["утро"])
        XCTAssertEqual(today.started.map(\.id), ["созвон"])
        XCTAssertEqual(today.ahead.map(\.id), ["врач"])
        XCTAssertEqual(today.untimed.map(\.id), ["праздник", "батарейки"])
        XCTAssertEqual(PlansDay(items, now: nil).ahead.map(\.id), ["созвон", "врач"], "another day has no «now»")
    }

    func testNoteFilterAndCardText() {
        let photo = Note(text: "Рецепт\n" + NotePhotos.token("ab-12") + "\nРис, морковь", createdAt: 0)
        XCTAssertTrue(NoteFilter.photos.shows(photo))
        XCTAssertFalse(NoteFilter.lists.shows(photo))
        XCTAssertEqual(NoteCardText.body(photo), "Рис, морковь", "the photo mark is not shown as text")
        XCTAssertTrue(NoteFilter.lists.shows(Note(text: "Покупки\n- [ ] рис", createdAt: 0)))
    }
}

final class FrameMeterTests: XCTestCase {
    func testALateFrameIsCountedAsLost() throws {
        // 60 a second; the third frame comes two frames late.
        let step = 1.0 / 60
        let times = [0, 1, 4, 5].map { 10.01 + Double($0) * step }
        let run = try XCTUnwrap(FrameMeter.sum(begun: 10, frames: times.map { (at: $0, next: $0 + step) }))
        XCTAssertEqual(run.first, 10)
        XCTAssertEqual(run.lost, 2)
        XCTAssertEqual(run.longest, 33)
        XCTAssertEqual(run.shown, 4)
        XCTAssertEqual(run.rate, 36)
        XCTAssertNil(FrameMeter.sum(begun: 10, frames: []))
    }
}
