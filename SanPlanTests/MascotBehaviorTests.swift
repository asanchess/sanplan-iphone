import SwiftUI
import XCTest
@testable import SanPlan

private final class TwoPages: ObservableObject {
    @Published var first = true
}

/// Two sections that change as those of «Деньги» do.
private struct TwoPagesView: View {
    @ObservedObject var pages: TwoPages

    var body: some View {
        VStack {
            Color.clear.frame(width: 200, height: pages.first ? 123 : 77)
                .modifier(MascotLedge())
                .id(pages.first)
                .transition(DS.Motion.swap)
        }
        .animation(DS.Motion.page, value: pages.first)
    }
}

/// The walking mascot's rules: feet follow the distance, it stands on edges only where nothing is written or pressed.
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

    func testStandsOnTheEdgeFromEndToEnd() throws {
        let card = CGRect(x: 16, y: 300, width: 358, height: 120)
        let id = UUID()
        let spots = MascotSpots.find(ledges: [(id: id, frame: card)], size: size, bounds: bounds, avoid: []) { _ in 0 }
        let first = try XCTUnwrap(spots.first)
        XCTAssertEqual(first, MascotSpot(ledge: id, x: 4, busy: 0, tall: true))
        XCTAssertEqual(MascotSpots.origin(on: card, x: first.x, size: size), CGPoint(x: 20, y: 300 + 5 - 84))
        XCTAssertTrue(spots.allSatisfy { card.minX + $0.x + size.width <= card.maxX })
    }

    func testNeverOverAButton() {
        let card = CGRect(x: 16, y: 300, width: 358, height: 120)
        let button = CGRect(x: 200, y: 240, width: 190, height: 44)
        let spots = MascotSpots.find(ledges: [(id: nil, frame: card)], size: size, bounds: bounds, avoid: [button]) { _ in 0 }
        XCTAssertFalse(spots.isEmpty, "the left end is free")
        for spot in spots {
            let corner = MascotSpots.origin(on: card, x: spot.x, size: size)
            XCTAssertFalse(MascotSpots.body(at: corner, size: size, tall: spot.tall).intersects(button))
        }
    }

    func testWithNoRoomItCoversTheLeastOfTheButtons() throws {
        let card = CGRect(x: 16, y: 300, width: 358, height: 120)
        // The whole width is taken; on the right only the hero's hair would touch the button.
        let left = CGRect(x: 0, y: 250, width: 200, height: 44), right = CGRect(x: 200, y: 250, width: 190, height: 4)
        let spots = MascotSpots.find(ledges: [(id: nil, frame: card)], size: size, bounds: bounds, avoid: [left, right]) { _ in 0 }
        XCTAssertTrue(spots.allSatisfy { $0.busy > MascotSpots.free && !$0.tall }, "none of them is a free place")
        let best = try XCTUnwrap(spots.min { $0.busy < $1.busy })
        XCTAssertGreaterThan(card.minX + best.x, 190)
    }

    func testABlockOfAClosedSectionIsNoPlace() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let pages = TwoPages()
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: TwoPagesView(pages: pages).environment(\.sectionTab, MascotLedges.shared.tab))
        window.isHidden = false
        defer { window.isHidden = true }
        func seen(_ height: CGFloat) -> Bool { MascotLedges.shared.frames.values.contains { abs($0.height - height) < 0.5 } }
        try await Task.sleep(for: .seconds(0.7))
        XCTAssertTrue(seen(123))
        pages.first = false
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertTrue(seen(77))
        XCTAssertFalse(seen(123), "the mascot would stand in the air")
    }

    func testNeverInFrontOfALowBlock() {
        let button = CGRect(x: 16, y: 300, width: 358, height: 52), card = CGRect(x: 16, y: 362, width: 358, height: 120)
        let low = UUID(), tall = UUID()
        let spots = MascotSpots.find(ledges: [(id: low, frame: button), (id: tall, frame: card)], size: size, bounds: bounds, avoid: []) { _ in 0 }
        XCTAssertFalse(spots.isEmpty)
        XCTAssertTrue(spots.allSatisfy { $0.ledge == low }, "on the button is fine, over its title is not")
    }

    func testSitsWhereThereIsNoRoomToStand() {
        let card = CGRect(x: 16, y: 300, width: 358, height: 120)
        // A line of text 60 points above the edge: over the head of the sitting hero, across the standing one.
        let text = CGRect(x: 0, y: 225, width: 390, height: 12)
        let spots = MascotSpots.find(ledges: [(id: nil, frame: card)], size: size, bounds: bounds, avoid: []) { $0.intersects(text) ? 1 : 0 }
        XCTAssertFalse(spots.isEmpty)
        XCTAssertTrue(spots.allSatisfy { $0.busy == 0 && !$0.tall })
    }

    func testNoPlaceOffTheScreenOrOnANarrowBlock() {
        func count(_ frame: CGRect) -> Int {
            MascotSpots.find(ledges: [(id: nil, frame: frame)], size: size, bounds: bounds, avoid: []) { _ in 0 }.count
        }
        XCTAssertEqual(count(CGRect(x: 16, y: 60, width: 300, height: 80)), 0, "its head would be under the status bar")
        XCTAssertEqual(count(CGRect(x: 16, y: 900, width: 300, height: 80)), 0, "scrolled off screen")
        XCTAssertEqual(count(CGRect(x: 16, y: 300, width: 60, height: 80)), 0, "narrower than the hero")
    }

    func testEmptyPlacesAreToldFromText() {
        // 100 × 100 points at half scale: a plain block with one bright 20 × 20 letter at (20, 20).
        var gray = [UInt8](repeating: 50, count: 50 * 50)
        for y in 10..<20 { for x in 10..<20 { gray[y * 50 + x] = 230 } }
        let ground = MascotGround(gray: gray, width: 50, height: 50, dark: true)
        XCTAssertEqual(ground.busy(CGRect(x: 60, y: 60, width: 30, height: 30)), 0)
        XCTAssertEqual(ground.busy(CGRect(x: 20, y: 20, width: 20, height: 20)), 1)
        XCTAssertEqual(ground.busy(CGRect(x: 20, y: 20, width: 40, height: 40)), 0.25, accuracy: 0.001)
        XCTAssertEqual(ground.busy(CGRect(x: 90, y: 0, width: 30, height: 30)), 1, "past the screen")
        let light = MascotGround(gray: [224, 255, 60, 255], width: 2, height: 2, dark: false)
        XCTAssertEqual(light.busy(CGRect(x: 0, y: 0, width: 4, height: 4)), 0.25, "only the dark pixel is text")
    }

    func testRidesOnlyWithItsOwnBlock() {
        let ledges = MascotLedges()
        let mine = UUID(), other = UUID()
        ledges.set(mine, in: .today, CGRect(x: 0, y: 100, width: 300, height: 80))
        ledges.watch(mine)
        ledges.set(other, in: .today, CGRect(x: 0, y: 300, width: 300, height: 80))
        XCTAssertEqual(ledges.tick, 0, "another block moving redraws nothing")
        ledges.set(mine, in: .today, CGRect(x: 0, y: 60, width: 300, height: 80))
        XCTAssertEqual(ledges.tick, 1)
        ledges.set(mine, in: .today, nil)
        XCTAssertEqual(ledges.tick, 2)
        XCTAssertEqual(ledges.lastFrame.minY, 60, "the last place is kept, so the hero does not fall at once")
    }

    func testOnlyTheOpenSectionAnswers() {
        XCTAssertTrue(TabIsActive.isOpen(.plans, open: .plans))
        XCTAssertFalse(TabIsActive.isOpen(.plans, open: .today))
        XCTAssertTrue(TabIsActive.isOpen(nil, open: .today), "sheets of the root belong to no section")
        XCTAssertTrue(TabIsActive.isOpen(.today, open: nil), "before the first section is up")
    }

    func testStandsOnlyOnTheOpenSection() {
        let ledges = MascotLedges()
        let day = UUID(), sum = UUID()
        ledges.set(day, in: .today, CGRect(x: 0, y: 100, width: 300, height: 80))
        ledges.set(sum, in: .money, CGRect(x: 0, y: 200, width: 300, height: 80))
        XCTAssertEqual(Array(ledges.frames.keys), [day])
        ledges.show(.money)
        XCTAssertEqual(Array(ledges.frames.keys), [sum])
        XCTAssertFalse(ledges.quiet, "the section is still sliding in")
        ledges.show(.today)
        XCTAssertEqual(Array(ledges.frames.keys), [day], "its blocks are where they were")
    }

    /// A week counts with five days of closed plans or three workouts; the running week does not count yet.
    func testCountedWeeks() throws {
        func task(_ day: String) -> PlanItem { PlanItem(id: day, kind: "task", title: day, date: day, completed: true) }
        let iso = ISO8601DateFormatter()
        func workout(_ day: String) throws -> WorkoutRecord {
            let start = Int64(try XCTUnwrap(iso.date(from: day + "T07:00:00Z")).timeIntervalSince1970 * 1000)
            return WorkoutRecord(id: day, startedAt: start, endedAt: start + 3_600_000, title: "Спина",
                                 exercises: [WorkoutRecordExercise(name: "Тяга", sets: [WorkoutRecordSet(done: true, weightKg: 50, reps: 8)])])
        }
        // Thursday 12 November 2026: the week before it is 2–8 November.
        let fiveDays = (2...6).map { task("2026-11-0\($0)") }
        let fourDays = (26...29).map { task("2026-10-\($0)") }
        let thisWeek = (9...12).map { task(String(format: "2026-11-%02d", $0)) } + [task("2026-11-15")]
        let threeWorkouts = try ["2026-10-19", "2026-10-21", "2026-10-25"].map(workout)
        XCTAssertEqual(MascotArcs.countedWeeks(plans: fiveDays, records: [], today: "2026-11-12"), 1)
        XCTAssertEqual(MascotArcs.countedWeeks(plans: fourDays + thisWeek, records: [], today: "2026-11-12"), 0)
        XCTAssertEqual(MascotArcs.countedWeeks(plans: fiveDays + fourDays + thisWeek, records: threeWorkouts, today: "2026-11-12"), 2)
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
        XCTAssertTrue(MascotEvent.streakWeek.important)
    }
}
