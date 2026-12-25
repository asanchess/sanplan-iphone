import XCTest
import Combine
import CryptoKit
@testable import SanPlan

private struct Lift: Codable, Equatable, Sendable {
    var title: String
    var weight: Int
    var reps: Int
}

@MainActor
final class VaultCollectionTests: XCTestCase {
    private var directory: URL!
    private var clock: Int64 = 1_000_000

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("vault-collection-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func store(_ policy: VaultConflictPolicy = .newest, folder: String = "a") -> VaultCollection<Lift> {
        let s = VaultCollection<Lift>(collection: "training", policy: policy, idPrefix: "t",
                                      baseDirectory: directory.appendingPathComponent(folder), now: { [unowned self] in self.clock })
        s.syncDelay = .seconds(3600)
        return s
    }

    /// Records sealed by the web (src/vault-collection.mjs format) open on the phone, tombstones included.
    func testOpensRecordsTheWebSealed() async throws {
        let key = SymmetricKey(data: Data(base64Encoded: "kT+mbrsKvcl4oneEDmvMt1WMrBzwHm69tfRUWhi/Zfk=")!)
        let server = MemoryVaultTransport()
        server.records["fixture-training-01"] = VaultRemoteRecord(id: "fixture-training-01", revision: 1,
            c: "LrlbBOIdM+Qpvr1z5eyXdSuFI0W7ZKK/8xsaUtXa1Ug6vZNJ42mbqRGh/c1AOm5RAvz8UZiYcT6lHPnusxHoeDSIXEf7xKXDqUGgMj56jyTp6orO3jdOSA2OWLpzg4sa70NM6pV8Yf1yTEIuPOmN6Zh5hp1W")
        server.records["fixture-training-02"] = VaultRemoteRecord(id: "fixture-training-02", revision: 1,
            c: "GA3d4qMmh0nMktVc7chdhNdNGKK0K4NzdxX51eROaPCK/wtOmDmZUBEHUGfFuA0NtjiZVPnNDzLEF3/Rbo5IzPx8vcOD70W584fQJAvZXQby+piVHS00OX+XyjanvofMR4Im465auRG2gvm/gOhIq5e7OZPAwP+UjPsxYf5Ci0lnew==")
        let s = store()
        s.attach(account: "fixture@example.test", key: key, transport: server)
        await s.sync()
        XCTAssertEqual(s.item("fixture-training-01")?.data, Lift(title: "Жим лёжа", weight: 80, reps: 5))
        XCTAssertEqual(s.item("fixture-training-01")?.updatedAt, 1762934400000)
        XCTAssertNil(s.item("fixture-training-02"))
        XCTAssertEqual(s.all["fixture-training-02"]?.deleted, true)
        XCTAssertEqual(s.unreadableCount, 0)
    }

    func testSyncsBetweenDevicesAndServerHoldsCiphertextOnly() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        let a = store(folder: "a"), b = store(folder: "b")
        a.attach(account: "acc1", key: key, transport: server)
        b.attach(account: "acc1", key: key, transport: server)
        let id = try XCTUnwrap(a.put("lift-0001", Lift(title: "Жим", weight: 80, reps: 5)))
        await a.sync()
        XCTAssertEqual(a.pendingCount, 0)
        XCTAssertFalse(server.records[id]!.c.contains("Жим"))
        await b.sync()
        XCTAssertEqual(b.item(id)?.data?.weight, 80)
        b.remove(id)
        await b.sync()
        await a.sync()
        XCTAssertNil(a.item(id))
    }

    /// A sync() that arrives while a pass runs waits for it (pull-to-refresh), and nothing hangs.
    func testOverlappingSyncCallsBothSeeTheServer() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        let a = store(folder: "a"), b = store(folder: "b")
        a.attach(account: "acc1", key: key, transport: server)
        b.attach(account: "acc1", key: key, transport: server)
        _ = b.put("lift-0002", Lift(title: "Тяга", weight: 60, reps: 8))
        await b.sync()
        async let first: Void = a.sync()
        await a.sync()
        XCTAssertEqual(a.item("lift-0002")?.data?.weight, 60)
        await first
        XCTAssertEqual(a.syncState, .idle)
    }

    func testNewestEditWinsWithoutDuplicates() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        let a = store(folder: "a"), b = store(folder: "b")
        a.attach(account: "acc1", key: key, transport: server)
        b.attach(account: "acc1", key: key, transport: server)
        a.put("lift-0001", Lift(title: "Жим", weight: 80, reps: 5))
        await a.sync(); await b.sync()
        clock += 10; a.put("lift-0001", Lift(title: "Жим", weight: 85, reps: 5))
        clock += 10; b.put("lift-0001", Lift(title: "Жим", weight: 90, reps: 5))
        await a.sync(); await b.sync(); await a.sync()
        XCTAssertEqual(a.item("lift-0001")?.data?.weight, 90)
        XCTAssertEqual(b.item("lift-0001")?.data?.weight, 90)
        XCTAssertEqual(server.records.count, 1)
    }

    func testCopyPolicyKeepsBothVersions() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        let a = store(.copy, folder: "a"), b = store(.copy, folder: "b")
        a.attach(account: "acc1", key: key, transport: server)
        b.attach(account: "acc1", key: key, transport: server)
        a.put("lift-0001", Lift(title: "Жим", weight: 80, reps: 5))
        await a.sync(); await b.sync()
        clock += 10; a.put("lift-0001", Lift(title: "Жим", weight: 85, reps: 5))
        clock += 10; b.put("lift-0001", Lift(title: "Жим", weight: 90, reps: 5))
        await b.sync(); await a.sync(); await b.sync()
        XCTAssertEqual(Set(a.items.compactMap { $0.data?.weight }), [85, 90])
        XCTAssertEqual(Set(b.items.compactMap { $0.data?.weight }), [85, 90])
    }

    func testImportIsIdempotentAndWhenSyncedConfirmsUpload() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        let a = store()
        a.attach(account: "acc1", key: key, transport: server)
        let local: [(id: String, data: Lift, updatedAt: Int64)] = [
            ("t-local-1", Lift(title: "Жим", weight: 80, reps: 5), 10),
            ("t-local-2", Lift(title: "Присед", weight: 100, reps: 3), 20)
        ]
        XCTAssertEqual(a.importMany(local).written, 2)
        let synced = await a.whenSynced()
        XCTAssertTrue(synced)
        XCTAssertEqual(a.pendingCount, 0)
        XCTAssertEqual(server.records.count, 2)
        XCTAssertEqual(a.importMany(local).skipped, 2, "second run uploads nothing")
        XCTAssertEqual(a.pendingCount, 0)
    }

    /// Every published change redraws the screens: many new records come as one, and a sync that brings nothing as none.
    func testASyncPublishesOnceAndOnlyWhenSomethingCame() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        let a = store(folder: "a"), b = store(folder: "b")
        a.attach(account: "acc1", key: key, transport: server)
        for i in 0..<5 { a.put("lift-000\(i)", Lift(title: "Жим", weight: 60 + i, reps: 5)) }
        let uploaded = await a.whenSynced()
        XCTAssertTrue(uploaded)

        b.attach(account: "acc1", key: key, transport: server)
        var published = 0
        let watch = b.$all.dropFirst().sink { _ in published += 1 }
        await b.sync()
        XCTAssertEqual(b.items.count, 5)
        XCTAssertEqual(published, 1)
        await b.sync()
        XCTAssertEqual(published, 1, "nothing new, nothing to redraw")
        watch.cancel()
    }

    /// A launch asks only for what changed since the saved place; an hour after the last full list everything comes again.
    func testSavedPlaceOutlivesARestartAndAFullListRunsHourly() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        let first = store()
        first.attach(account: "acc1", key: key, transport: server)
        first.put(nil, Lift(title: "Жим", weight: 60, reps: 5))
        await first.sync()
        let place = first.syncCursor
        XCTAssertGreaterThan(place, 0)
        first.detach()

        let relaunched = store()
        relaunched.attach(account: "acc1", key: key, transport: server)
        await relaunched.sync()
        XCTAssertTrue(server.listedSince.last == .some(place), "\(server.listedSince)")
        XCTAssertEqual(relaunched.items.map(\.data?.title), ["Жим"])

        clock += 60 * 60 * 1000
        await relaunched.sync()
        XCTAssertTrue(server.listedSince.last == .some(nil), "an hour later the whole list comes again")
    }

    /// A collection over the server's answer limit comes in pages; the phone asks until there is no more.
    func testListAsksPageAfterPage() async throws {
        var queries: [String] = []
        MockURLProtocol.requestHandler = { request in
            let query = request.url?.query ?? ""
            queries.append(query)
            let body = query.contains("after=")
                ? #"{"stamp":3,"records":[{"id":"note-0003","revision":1,"seq":3,"c":"c3"}]}"#
                : #"{"stamp":3,"more":true,"records":[{"id":"note-0001","revision":1,"seq":1,"c":"c1"},{"id":"note-0002","revision":1,"seq":2,"c":"c2"}]}"#
            return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, Data(body.utf8))
        }
        defer { MockURLProtocol.requestHandler = nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let transport = HTTPVaultTransport(client: APIClient(session: URLSession(configuration: configuration)))
        let listing = try await transport.list("notes", since: nil)
        XCTAssertEqual(listing.records.map(\.id), ["note-0001", "note-0002", "note-0003"])
        XCTAssertEqual(queries.count, 2)
        XCTAssertTrue(queries[0].contains("page=1") && !queries[0].contains("since="), queries[0])
        XCTAssertTrue(queries[1].contains("since=2") && queries[1].contains("after=note-0002"), queries[1])
    }

    /// One record the server refuses for good (too big) stays on the phone; the rest of the collection still syncs.
    func testRefusedRecordDoesNotStopTheCollection() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        server.refusedIDs = ["t-too-big1"]
        let a = store()
        a.attach(account: "acc1", key: key, transport: server)
        a.put("t-too-big1", Lift(title: "Большая", weight: 1, reps: 1))
        a.put("t-normal-1", Lift(title: "Жим", weight: 80, reps: 5))
        await a.sync()
        XCTAssertNotNil(server.records["t-normal-1"])
        XCTAssertNil(server.records["t-too-big1"])
        XCTAssertEqual(a.syncState, .offline(a.refusedMessage))
        XCTAssertEqual(a.pendingCount, 1)
        // An edit makes it worth another try.
        server.refusedIDs = []
        a.put("t-too-big1", Lift(title: "Меньше", weight: 1, reps: 1))
        await a.sync()
        XCTAssertNotNil(server.records["t-too-big1"])
        XCTAssertEqual(a.syncState, .idle)
        XCTAssertEqual(a.pendingCount, 0)
    }

    /// A big first upload takes longer than the wait's timeout; it must still count as synced while records keep
    /// arriving on the server (money migrations used to give up after 20 s and say «нет связи»).
    func testWhenSyncedKeepsWaitingWhileUploadProgresses() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        let slow = SlowVaultTransport(inner: server, delay: .milliseconds(80))
        let a = store()
        a.attach(account: "acc1", key: key, transport: slow)
        let local: [(id: String, data: Lift, updatedAt: Int64)] = (1...6).map {
            (id: "t-slow-\($0)", data: Lift(title: "Подход \($0)", weight: 50 + $0, reps: 5), updatedAt: Int64($0))
        }
        XCTAssertEqual(a.importMany(local).written, 6)
        let synced = await a.whenSynced(timeout: .milliseconds(200))
        XCTAssertTrue(synced, "6 × 80 ms upload outlasts the 200 ms timeout but keeps progressing")
        XCTAssertEqual(a.pendingCount, 0)
        XCTAssertEqual(server.records.count, 6)
    }

    func testRejectsIdsTheServerWouldRefuse() {
        XCTAssertFalse(VaultCollection<Lift>.isValidID("t1"))
        XCTAssertFalse(VaultCollection<Lift>.isValidID("тренировка-01"))
        XCTAssertTrue(VaultCollection<Lift>.isValidID("t-local-1"))
        let s = store()
        XCTAssertTrue(VaultCollection<Lift>.isValidID(s.newID()))
    }

    func testAccountsAreIsolatedAndCacheSurvivesRelaunch() async throws {
        let k1 = SymmetricKey(size: .bits256)
        let a = store()
        a.attach(account: "acc1", key: k1, transport: nil)
        a.put("habit-0001", Lift(title: "Вода", weight: 0, reps: 8))
        XCTAssertEqual(a.pendingCount, 1)
        a.attach(account: "acc2", key: SymmetricKey(size: .bits256), transport: nil)
        XCTAssertTrue(a.items.isEmpty)
        a.detach()
        let relaunched = store()
        relaunched.attach(account: "acc1", key: k1, transport: nil)
        XCTAssertEqual(relaunched.item("habit-0001")?.data?.title, "Вода")
        XCTAssertEqual(relaunched.pendingCount, 1, "unsent edit is still queued after relaunch")
    }
}

/// Answers every upload after a pause, like a slow mobile connection.
private final class SlowVaultTransport: VaultTransport, @unchecked Sendable {
    let inner: MemoryVaultTransport
    let delay: Duration
    init(inner: MemoryVaultTransport, delay: Duration) { self.inner = inner; self.delay = delay }
    func fetchAccountKey() async throws -> VaultAccountKey { try await inner.fetchAccountKey() }
    func adoptKey(_ key: Data) async throws -> VaultAdoptResult { try await inner.adoptKey(key) }
    func stamps() async throws -> [String: Int] { try await inner.stamps() }
    func list(_ collection: String, since: Int?) async throws -> VaultListing { try await inner.list(collection, since: since) }
    func put(_ collection: String, record: VaultRemoteRecord) async throws -> VaultPutResult {
        try await Task.sleep(for: delay)
        return try await inner.put(collection, record: record)
    }
}
