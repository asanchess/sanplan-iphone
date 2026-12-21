import XCTest
import CryptoKit
@testable import SanPlan

final class HabitCloudTests: XCTestCase {
    private func habit(_ id: String) -> Habit { Habit(id: id, title: "Зарядка", createdDay: "2026-11-01") }

    func testRecordIDs() {
        XCTAssertEqual(HabitCloud.habitRecordID("abc12345"), "h-abc12345")
        XCTAssertEqual(HabitCloud.marksRecordID("abc12345", month: "2026-11"), "m-abc12345-202611")
        XCTAssertTrue(HabitCloud.isValidID("h-abc12345"))
        XCTAssertFalse(HabitCloud.isValidID("h-1"))
    }

    func testRecordsGroupMarksByMonthAndSkipInvalidIDs() {
        let marks = ["abc12345": ["2026-10-31": 1, "2026-11-02": 1, "2026-11-03": 0]]
        let records = HabitCloud.records(habits: [habit("abc12345"), habit("x")], marks: marks, streak: .standard)
        let ids = Set(records.map(\.id))
        XCTAssertEqual(ids, ["h-abc12345", "m-abc12345-202610", "m-abc12345-202611", "s-streak"])
    }

    /// A phone that has not heard from the server yet must not overwrite the account's rest days with the defaults.
    @MainActor
    func testDefaultRestDaysNeverOverwriteTheAccount() async {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("habit-cloud-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let c = VaultCollection<HabitPayload>(collection: "habits", policy: .newest, idPrefix: "h", baseDirectory: base)
        c.attach(account: "owner@example.test", key: SymmetricKey(size: .bits256), transport: nil)
        let store = HabitStore(defaults: UserDefaults(suiteName: "habit-cloud-\(UUID().uuidString)")!, owner: .account("owner@example.test"))
        store.attach(collection: c)
        await store.moveToCollectionIfNeeded()
        store.add(habit("habit-0001"))
        XCTAssertNotNil(c.item("h-habit-0001"))
        XCTAssertNil(c.item(HabitCloud.streakRecordID))
        var custom = StreakSettings.standard
        custom.restDaysPerMonth += 1
        store.streakSettings = custom
        XCTAssertEqual(c.item(HabitCloud.streakRecordID)?.data?.streak, custom)
    }

    func testRoundTripThroughPayloads() {
        let marks = ["abc12345": ["2026-10-31": 1, "2026-11-02": 2]]
        let records = HabitCloud.records(habits: [habit("abc12345")], marks: marks, streak: .standard)
        // Payload переживает JSON, как в зашифрованной записи.
        for r in records {
            let data = try? JSONEncoder().encode(r.payload)
            XCTAssertNotNil(data)
            XCTAssertEqual(data.flatMap { try? JSONDecoder().decode(HabitPayload.self, from: $0) }, r.payload)
        }
    }
}
