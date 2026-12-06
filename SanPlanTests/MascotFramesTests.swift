import XCTest
@testable import SanPlan

/// Every skin has every frame the walking hero asks for, and the renamed hunter skin keeps its owner's choice.
@MainActor
final class MascotFramesTests: XCTestCase {
    private let skins = ["base", "naruto", "luffy", "ichigo", "tanjiro"]

    func testEverySkinHasEveryFrame() {
        let names = ["idle", "blink"]
            + (1...MascotFrames.walkCount).map { "walk-\($0)" }
            + (1...MascotFrames.jumpCount).map { "jump-\($0)" }
        for skin in skins {
            for name in names {
                XCTAssertTrue(MascotAssets.exists("mascot-\(skin)-\(name)"), "mascot-\(skin)-\(name) is missing")
            }
        }
    }

    func testEveryNonBaseSkinHasEveryPose() {
        for skin in skins where skin != "base" {
            for pose in MascotPoseKey.allCases {
                XCTAssertNotNil(MascotAssets.pose(pose, skin: skin), "\(skin) has no \(pose.rawValue)")
            }
        }
    }

    /// The header avatar crops to a circle, so every drawn skin needs a head picture of its own.
    func testEveryNonBaseSkinHasAHeadForTheAvatar() {
        for skin in skins where skin != "base" {
            XCTAssertTrue(MascotAssets.exists("mascot-\(skin)-head"), "\(skin) has no head")
        }
    }

    func testHunterSkinIsTanjiro() {
        XCTAssertNotNil(MascotArcs.skin("tanjiro"))
        XCTAssertNil(MascotArcs.skin("killua"))
    }

    func testRenamedSkinIsMigrated() {
        let suite = "mascot-frames-tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defaults.set("killua", forKey: MascotWardrobe.skinKey)
        defaults.set(30, forKey: MascotWardrobe.weeksKey)
        XCTAssertEqual(MascotWardrobe(defaults: defaults).skinID, "tanjiro")
    }
}
