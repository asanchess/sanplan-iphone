import CryptoKit
import XCTest
@testable import SanPlan

@MainActor
final class IconTests: XCTestCase {
    private func settings() -> VaultCollection<SettingsPayload> {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let collection = VaultCollection<SettingsPayload>(collection: "settings", policy: .newest, idPrefix: "s", baseDirectory: dir)
        collection.attach(account: "a@example.com", key: SymmetricKey(size: .bits256), transport: nil)
        return collection
    }

    func testEveryPictureExistsOnceAndHasAName() {
        let symbols = IconCatalog.entries.map(\.symbol)
        XCTAssertEqual(Set(symbols).count, symbols.count, "The same picture twice")
        XCTAssertGreaterThanOrEqual(symbols.count, 80)
        for entry in IconCatalog.entries {
            XCTAssertNotNil(UIImage(systemName: entry.symbol) ?? UIImage(named: entry.symbol), entry.symbol)
            XCTAssertFalse(entry.name.isEmpty, entry.symbol)
        }
    }

    func testEveryBackgroundHasItsPicture() {
        for asset in BackdropArt.allCases.compactMap(\.asset) { XCTAssertNotNil(UIImage(named: asset), asset) }
        XCTAssertNil(BackdropArt.plain.asset)
    }

    func testEveryExerciseHasItsPicture() {
        let drawings = ExerciseLibrary.allExercises.map(ExerciseLook.symbol)
        XCTAssertTrue(drawings.allSatisfy { $0.hasPrefix(ExerciseLook.prefix) })
        // A walk is drawn on the treadmill and the rowing machine as the cable row: those two share a drawing.
        XCTAssertEqual(Set(drawings).count, drawings.count - 2, "Two exercises with one drawing")
        XCTAssertEqual(ExerciseLook.symbol("Сгибание ног в тренажёре"), "ex-leg-curl")
        XCTAssertEqual(ExerciseLook.symbol("Концентрированный подъём"), "ex-concentration-curl")
        // One's own names are read by their words.
        XCTAssertEqual(ExerciseLook.symbol("Скакалка"), "ex-jump-rope")
        XCTAssertEqual(ExerciseLook.symbol("Жим лёжа"), "ex-bench-press")
        XCTAssertEqual(ExerciseLook.symbol("Жим гантелей под углом"), "ex-incline-dumbbell")
        XCTAssertEqual(ExerciseLook.symbol("Моё упражнение"), "dumbbell")
        // One's own name finds its group by a word in it.
        XCTAssertEqual(ExerciseLook.color("Мой присед"), DS.Colors.lilac)
    }

    /// A picture outside the catalogue could not keep a new colour: the stored choice would not be read back.
    func testAutomaticPicturesAreInTheCatalogue() {
        let titles = ["отпуск", "подушка", "техника", "машина", "подарок", "учёба", "ремонт", "разное"]
        let symbols = MerchantCategories.all.map { MoneyIcon.category($0).icon } + titles.map { MoneyIcon.envelope($0).icon }
            + ["creditcard", "banknote", "building.columns", "checkmark", "calendar", "repeat", "target", "checklist", "photo", "doc.text", "dumbbell"]
        for symbol in symbols { XCTAssertNotNil(IconCatalog.entry(symbol), symbol) }
    }

    func testRenamedExerciseKeepsItsPicture() {
        let store = IconStore()
        store.attach(collection: settings())
        let own = IconChoice(symbol: "ex-plank", tint: .yellow)
        store.choose(own, for: .exercise("Жим лёжа"))
        XCTAssertEqual(store.choice(.exercise(" жим лежа ")), own, "One exercise however it is typed")
        store.carry(from: .exercise("Жим лёжа"), to: .exercise("Мой жим"))
        XCTAssertEqual(store.choice(.exercise("Мой жим")), own)
        XCTAssertEqual(store.choice(.exercise("Жим лёжа")), own, "Other days still use the old name")

        store.choose(IconChoice(symbol: "ex-squat", tint: .blue), for: .exercise("Присед"))
        store.carry(from: .exercise("Жим лёжа"), to: .exercise("Присед"))
        XCTAssertEqual(store.choice(.exercise("Присед"))?.symbol, "ex-squat", "A picture picked earlier stays")
    }

    func testSearchFindsByNameAndByMeaning() {
        XCTAssertTrue(IconCatalog.find("жим шт").contains { $0.symbol == "ex-bench-press" })
        XCTAssertTrue(IconCatalog.find("вод").contains { $0.symbol == "drop" })
        XCTAssertTrue(IconCatalog.find("созвон").contains { $0.symbol == "phone" })
        XCTAssertTrue(IconCatalog.find("  МАШ ").contains { $0.symbol == "car" })
        XCTAssertEqual(IconCatalog.find(" ").count, IconCatalog.entries.count)
        XCTAssertTrue(IconCatalog.find("ъъъ").isEmpty)
    }

    func testRecordIdsAreValidAndDifferent() {
        let owners: [IconOwner] = [.plan("1"), .habit("1"), .goal("1"), .note("1"), .account("1"), .envelope("1"), .category("Кафе и рестораны"), .exercise("1")]
        XCTAssertEqual(Set(owners.map(\.recordID)).count, owners.count)
        for owner in owners {
            XCTAssertTrue(VaultCollection<SettingsPayload>.isValidID(owner.recordID), owner.recordID)
        }
        XCTAssertFalse(IconOwner.category("Кафе и рестораны").recordID.contains("Кафе"))
    }

    func testChoiceIsKeptInTheAccountAndCanBeTakenBack() throws {
        let collection = settings()
        let store = IconStore()
        store.attach(collection: collection)
        XCTAssertNil(store.choice(.habit("water")))

        store.choose(IconChoice(symbol: "drop", tint: .rose), for: .habit("water"))
        XCTAssertEqual(store.choice(.habit("water")), IconChoice(symbol: "drop", tint: .rose))
        XCTAssertNil(store.choice(.plan("water")), "The same id of another kind")
        let record = try XCTUnwrap(collection.item(IconOwner.habit("water").recordID)?.data)
        XCTAssertEqual(record.kind, "icon")
        XCTAssertEqual(record.icon, "drop/rose")

        let other = IconStore()
        other.attach(collection: collection)
        XCTAssertEqual(other.choice(.habit("water")), IconChoice(symbol: "drop", tint: .rose))

        store.choose(nil, for: .habit("water"))
        XCTAssertNil(store.choice(.habit("water")))
        XCTAssertNil(other.choice(.habit("water")))

        store.choose(IconChoice(symbol: "car", tint: .blue), for: .account("a"))
        store.detach()
        XCTAssertNil(store.choice(.account("a")), "Nothing of the account stays after sign-out")
    }

    /// A picture of a later version must not break this one.
    func testUnknownPictureFallsBackToTheTitle() {
        XCTAssertNil(IconChoice(text: "no.such.symbol/rose"))
        XCTAssertNil(IconChoice(text: "car/ultraviolet"))
        XCTAssertNil(IconChoice(text: "car"))
        XCTAssertEqual(IconChoice(text: "car/blue"), IconChoice(symbol: "car", tint: .blue))
    }
}
