import XCTest
@testable import SanPlan

final class AlertSoundTests: XCTestCase {
    func testStoredRoundTrip() {
        for choice in [AlertSoundChoice.system, .builtin("arna-tone-01-pulse.caf"), .custom("custom-ab12.m4a")] {
            XCTAssertEqual(AlertSoundChoice(stored: choice.stored), choice)
        }
    }

    func testUnknownOrEmptyStoredIsSystem() {
        XCTAssertEqual(AlertSoundChoice(stored: nil), .system)
        XCTAssertEqual(AlertSoundChoice(stored: ""), .system)
        XCTAssertEqual(AlertSoundChoice(stored: "builtin:"), .system)
        XCTAssertEqual(AlertSoundChoice(stored: "weird"), .system)
    }

    func testMissingFileFallsBackToSystem() {
        let b = AlertSoundChoice.builtin("arna-tone-01-pulse.caf")
        XCTAssertEqual(b.resolved(builtinExists: { _ in false }, customExists: { _ in true }), .system)
        XCTAssertEqual(b.resolved(builtinExists: { _ in true }, customExists: { _ in false }), b)
        let c = AlertSoundChoice.custom("custom-1.mp3")
        XCTAssertEqual(c.resolved(builtinExists: { _ in true }, customExists: { _ in false }), .system)
        XCTAssertEqual(c.resolved(builtinExists: { _ in false }, customExists: { _ in true }), c)
        XCTAssertNil(AlertSoundChoice.system.fileName)
        XCTAssertEqual(c.fileName, "custom-1.mp3")
    }

    func testSyncNewestWins() {
        XCTAssertEqual(AlertSoundSync.decide(localStored: "system", localAt: 0, remoteStored: nil, remoteAt: 0), .none)
        XCTAssertEqual(AlertSoundSync.decide(localStored: "custom:a.mp3", localAt: 5, remoteStored: nil, remoteAt: 9), .push)
        XCTAssertEqual(AlertSoundSync.decide(localStored: "system", localAt: 5, remoteStored: "system", remoteAt: 9), .none)
        XCTAssertEqual(AlertSoundSync.decide(localStored: "system", localAt: 5, remoteStored: "builtin:x.caf", remoteAt: 9), .apply("builtin:x.caf"))
        XCTAssertEqual(AlertSoundSync.decide(localStored: "system", localAt: 9, remoteStored: "builtin:x.caf", remoteAt: 5), .push)
    }

    func testBuiltinNamesAndTitles() {
        let names = AlertSoundLibrary.builtinNames(in: ["arna-tone-02-morning-bell.caf", "other.caf", "arna-tone-01-pulse.wav", "arna-tone-03.txt", "arna-tone-03.m4a"])
        XCTAssertEqual(names, ["arna-tone-01-pulse.wav", "arna-tone-02-morning-bell.caf", "arna-tone-03.m4a"])
        XCTAssertEqual(AlertSoundLibrary.title(forBuiltin: "arna-tone-02-morning-bell.caf"), "Morning bell")
        XCTAssertEqual(AlertSoundLibrary.title(forBuiltin: "arna-tone-03.m4a"), "Тон 3")
    }

    func testImportPlanAndNames() {
        XCTAssertEqual(AlertSoundImport.plan(duration: 12), .copy)
        XCTAssertEqual(AlertSoundImport.plan(duration: 30), .copy)
        XCTAssertEqual(AlertSoundImport.plan(duration: 95), .trim)
        XCTAssertEqual(AlertSoundImport.storedName(id: "ab", original: "My Song.MP3", plan: .copy), "custom-ab.mp3")
        XCTAssertEqual(AlertSoundImport.storedName(id: "ab", original: "My Song.mp3", plan: .trim), "custom-ab.m4a")
        XCTAssertTrue(AlertSoundImport.isSupported("a.wav"))
        XCTAssertFalse(AlertSoundImport.isSupported("a.pdf"))
    }

    func testSettingsKeepsChoiceAndFallsBackWhenFileMissing() async {
        let defaults = UserDefaults(suiteName: "alert-sound-test-\(UUID().uuidString)")!
        XCTAssertNil(AlertSoundSettings.restAlarmSoundName(defaults: defaults))
        defaults.set("custom:missing-file.mp3", forKey: AlertSoundSettings.restKey)
        XCTAssertNil(AlertSoundSettings.restAlarmSoundName(defaults: defaults))
        let settings = await AlertSoundSettings(defaults: defaults, now: { 42 })
        await settings.setRest(.builtin("arna-tone-01-pulse.caf"))
        let stored = defaults.string(forKey: AlertSoundSettings.restKey)
        XCTAssertEqual(stored, "builtin:arna-tone-01-pulse.caf")
    }
}
