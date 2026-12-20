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

    func testEverySkinHasEveryPose() {
        for skin in skins {
            for pose in MascotPoseKey.allCases {
                XCTAssertNotNil(MascotAssets.pose(pose, skin: skin), "\(skin) has no \(pose.rawValue)")
            }
        }
    }

    /// The header avatar crops to a circle, so every drawn skin needs a head picture of its own.
    func testEverySkinHasAHeadForTheAvatar() {
        for skin in skins {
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

    func testHeroSizeStaysInsideTheSliderRange() {
        XCTAssertEqual(MascotSize.clamp(0.2), 1.1)
        XCTAssertEqual(MascotSize.clamp(9), 2)
        XCTAssertEqual(MascotSize.clamp(MascotSize.standard), CGFloat(MascotSize.standard))
    }

    func testEverySkinLooksOutInItsOwnPicture() {
        for skin in ["base", "naruto", "luffy", "ichigo", "tanjiro"] {
            XCTAssertEqual(MascotAssets.peek(skin: skin), "mascot-\(skin)-peek")
        }
        XCTAssertEqual(MascotAssets.peek(skin: "nobody"), "mascot-base-peek")
        XCTAssertTrue(MascotAssets.exists("mascot-base-peek"))
    }

    func testTheTourPointsInTheSameStyle() {
        for way in ["up", "down", "upleft"] { XCTAssertTrue(MascotAssets.exists("mascot-base-point-\(way)"), way) }
    }
}
