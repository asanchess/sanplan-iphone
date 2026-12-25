import XCTest
import CryptoKit
@testable import SanPlan

/// История тренировок в коллекции `training`: id, слияние, сверка и повторный перенос.
@MainActor
final class WorkoutVaultTests: XCTestCase {
    private var base: URL!
    private var defaults: UserDefaults!
    private var suiteName: String!
    private let email = "owner@example.test"

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("workout-vault-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        suiteName = "workout-vault-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: base)
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func record(_ id: String, start: Int64, weight: Double = 60, reps: Int = 8, healthId: String? = nil) -> WorkoutRecord {
        WorkoutRecord(
            id: id, startedAt: start, endedAt: start + 3_600_000,
            exercises: [WorkoutRecordExercise(name: "Жим", sets: [
                WorkoutRecordSet(done: true, weightKg: weight, reps: reps),
                WorkoutRecordSet(done: false, weightKg: nil, reps: nil),
            ])],
            healthId: healthId
        )
    }

    private func store() -> WorkoutStore {
        WorkoutStore(
            restAlarm: RestAlarmCoordinator(service: FakeRestAlarmService()),
            baseDirectory: base, owner: .account(email), defaults: defaults
        )
    }

    private func collection(folder: String) -> VaultCollection<WorkoutVaultEntry> {
        let c = VaultCollection<WorkoutVaultEntry>(collection: "training", policy: .newest, idPrefix: "t",
                                               baseDirectory: base.appendingPathComponent(folder))
        c.syncDelay = .seconds(3600)
        return c
    }

    func testVaultIDIsDeterministicAndValid() {
        let uuid = "9F1C2B3A-1111-4222-8333-444455556666"
        let id = WorkoutVaultMigration.vaultID(for: uuid)
        XCTAssertEqual(id, "t-" + uuid)
        XCTAssertEqual(id, WorkoutVaultMigration.vaultID(for: uuid))
        XCTAssertTrue(VaultCollection<WorkoutVaultEntry>.isValidID(id))
        XCTAssertTrue(VaultCollection<WorkoutVaultEntry>.isValidID(WorkoutVaultMigration.vaultID(for: "a")))
        XCTAssertTrue(VaultCollection<WorkoutVaultEntry>.isValidID(WorkoutVaultMigration.vaultID(for: "тренировка №1")))
        XCTAssertTrue(VaultCollection<WorkoutVaultEntry>.isValidID(WorkoutVaultMigration.vaultID(for: String(repeating: "x", count: 100))))
        XCTAssertTrue(VaultCollection<WorkoutVaultEntry>.isValidID(WorkoutVaultMigration.programID))
    }

    func testReportCountsWorkoutsSetsAndTonnage() {
        let report = WorkoutVaultMigration.report([record("a", start: 1_000), record("b", start: 2_000, weight: 62.5, reps: 8)])
        XCTAssertEqual(report.workouts, 2)
        XCTAssertEqual(report.doneSets, 2)
        XCTAssertEqual(report.plannedSets, 4)
        XCTAssertEqual(report.exercises, 2)
        XCTAssertEqual(report.tonnageTenths, 9800)
    }

    func testPayloadDropsHealthLink() {
        XCTAssertNil(WorkoutVaultMigration.payload(record("a", start: 1, healthId: "hk-1")).healthId)
    }

    func testMergeBringsRemoteEditsAndTombstonesAndKeepsHealthLink() {
        let mine = record("a", start: 1_000, healthId: "hk-1")
        let gone = record("b", start: 2_000)
        let remoteEdit = record("a", start: 1_000, weight: 70)
        let vault: [String: VaultItem<WorkoutRecord>] = [
            "t-a": VaultItem(id: "t-a", updatedAt: 5, data: remoteEdit),
            "t-b": VaultItem(id: "t-b", updatedAt: 6, deleted: true, data: gone),
            "t-c": VaultItem(id: "t-c", updatedAt: 7, data: record("c", start: 3_000)),
        ]
        let merged = WorkoutVaultMigration.merged(local: [mine, gone], vault: vault)
        XCTAssertEqual(merged.map(\.id), ["c", "a"])
        XCTAssertEqual(merged.first { $0.id == "a" }?.exercises.first?.sets.first?.weightKg, 70)
        XCTAssertEqual(merged.first { $0.id == "a" }?.healthId, "hk-1")
        // Слияние идемпотентно: второй проход ничего не меняет.
        XCTAssertEqual(WorkoutVaultMigration.merged(local: merged, vault: vault), merged)
    }

    /// Workouts the site saved before 21.12.2026 carry their vault id as their own id and no exercise ids.
    /// They open on the phone, stay one copy each, and a deletion on the site still removes them here.
    func testOldSiteRecordsOpenWithoutCopies() throws {
        let json = #"{"id":"t-w1765000000000","title":null,"startedAt":1765000000000,"endedAt":1765003600000,"manual":false,"exercises":[{"name":"Присед","sets":[{"done":true,"weightKg":80,"reps":5},{"done":false}]},{"name":"Подтягивания","bodyweight":true,"sets":[{"done":true,"reps":8}]}]}"#
        let site = try XCTUnwrap(JSONDecoder().decode(WorkoutVaultEntry.self, from: Data(json.utf8)).record)
        XCTAssertEqual(site.exercises.map(\.id), ["e1", "e2"])
        XCTAssertEqual(site.exercises.map(\.bodyweight), [false, true])
        XCTAssertEqual(site.doneSetCount, 2)
        XCTAssertEqual(WorkoutVaultMigration.vaultID(for: site.id), site.id, "no «t-t-…» copy on upload or delete")

        // Finished on this phone, then overwritten by the site under «t-<id>»: one workout with the phone's id and Health link.
        let uuid = "9F1C2B3A-1111-4222-8333-444455556666"
        let overwritten = record("t-" + uuid, start: 1_000, weight: 70)
        let vault: [String: VaultItem<WorkoutRecord>] = [
            site.id: VaultItem(id: site.id, updatedAt: 5, data: site),
            "t-" + uuid: VaultItem(id: "t-" + uuid, updatedAt: 6, data: overwritten),
        ]
        let merged = WorkoutVaultMigration.merged(local: [record(uuid, start: 1_000, healthId: "hk-1")], vault: vault)
        XCTAssertEqual(merged.map(\.id), [site.id, uuid])
        XCTAssertEqual(merged.last?.healthId, "hk-1")
        XCTAssertEqual(merged.last?.exercises.first?.sets.first?.weightKg, 70)
        XCTAssertEqual(WorkoutVaultMigration.merged(local: merged, vault: vault), merged)

        let deleted: [String: VaultItem<WorkoutRecord>] = ["t-" + uuid: VaultItem(id: "t-" + uuid, updatedAt: 7, deleted: true, data: overwritten)]
        XCTAssertEqual(WorkoutVaultMigration.merged(local: merged, vault: deleted).map(\.id), [site.id])
    }

    func testMigrationUploadsConfirmsAndIsIdempotent() async throws {
        let key = SymmetricKey(size: .bits256)
        let server = MemoryVaultTransport()
        let s = store()
        s.saveRecord(record("rec-0001", start: 1_700_000_000_000))
        s.saveRecord(record("rec-0002", start: 1_700_100_000_000, weight: 65))
        XCTAssertEqual(s.records.count, 2)

        let a = collection(folder: "a")
        a.attach(account: email, key: key, transport: server)
        s.attachVault(a, account: email, autoMigrate: false)
        let status = await s.migrateHistory()
        XCTAssertEqual(status, .confirmed)
        XCTAssertEqual(server.records.count, 2)
        XCTAssertNotNil(s.loadJournal().confirmedAt)
        XCTAssertEqual(s.loadJournal().before, s.loadJournal().after)
        XCTAssertEqual(s.records.count, 2, "локальная история не удаляется")

        // Повторный запуск на другом экземпляре коллекции того же аккаунта ничего не дублирует.
        let again = store()
        let b = collection(folder: "b")
        b.attach(account: email, key: key, transport: server)
        again.attachVault(b, account: email, autoMigrate: false)
        _ = await again.migrateHistory()
        _ = await b.whenSynced()
        XCTAssertEqual(server.records.count, 2)
    }

    func testVaultOfAnotherAccountIsNotAttached() {
        let s = store()
        let c = collection(folder: "x")
        s.attachVault(c, account: "someone@else.test", autoMigrate: false)
        XCTAssertNil(s.vault)
    }

    func testEditsAndDeletesGoToTheCollection() async throws {
        let key = SymmetricKey(size: .bits256)
        let s = store()
        let c = collection(folder: "c")
        c.attach(account: email, key: key, transport: nil)
        s.attachVault(c, account: email, autoMigrate: false)
        s.saveRecord(record("rec-0003", start: 1_700_000_000_000))
        let vid = WorkoutVaultMigration.vaultID(for: "rec-0003")
        XCTAssertEqual(c.item(vid)?.data?.record?.id, "rec-0003")
        s.deleteRecord(id: "rec-0003")
        XCTAssertNil(c.item(vid))
        XCTAssertEqual(c.all[vid]?.deleted, true)
    }
    // MARK: - Программа

    private func plan(_ title: String, exercise: String = "Присед") -> WorkoutTrainingPlan {
        // An older version is emptied when the store is opened again.
        WorkoutTrainingPlan(version: WorkoutProgram.currentVersion, days: [WorkoutDayPlan(weekday: 2, exercises: [WorkoutExercisePlan(name: exercise, sets: 3, reps: 5, id: "ex-\(exercise)")], title: title)])
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 where !condition() { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    func testEntryKeepsOldRecordFormatAndReadsProgramAndUnknownKinds() throws {
        let rec = record("rec-0001", start: 1_000)
        let encoded = try JSONEncoder().encode(WorkoutVaultEntry.record(rec))
        XCTAssertNil((try JSONSerialization.jsonObject(with: encoded) as? [String: Any])?["kind"])
        XCTAssertEqual(try JSONDecoder().decode(WorkoutVaultEntry.self, from: encoded).record?.id, "rec-0001")
        let program = WorkoutVaultEntry.program(WorkoutProgramPayload(plan("Ноги")))
        let again = try JSONDecoder().decode(WorkoutVaultEntry.self, from: JSONEncoder().encode(program))
        XCTAssertEqual(again, program)
        XCTAssertEqual(again.program?.days.first?.title, "Ноги")
        let unknown = try JSONDecoder().decode(WorkoutVaultEntry.self, from: Data(#"{"kind":"future","x":1}"#.utf8))
        XCTAssertEqual(unknown, .unknown)
    }

    func testProgramGoesToTheCollectionWithoutTheRunningSession() async throws {
        let key = SymmetricKey(size: .bits256)
        let server = MemoryVaultTransport()
        let s = store()
        s.setTrainingPlan(plan("Ноги"))
        let c = collection(folder: "p1")
        c.attach(account: email, key: key, transport: server)
        s.attachVault(c, account: email, autoMigrate: false)
        await waitUntil { s.programReconciled }
        XCTAssertTrue(s.programReconciled)
        XCTAssertEqual(c.item(WorkoutVaultMigration.programID)?.data?.program?.days.first?.title, "Ноги")

        // Правка плана уходит сразу.
        s.updateProgram(label: nil) { var p = $0; p.days[0].title = "Спина"; return p }
        XCTAssertEqual(c.item(WorkoutVaultMigration.programID)?.data?.program?.days.first?.title, "Спина")
        let syncedc = await c.whenSynced()
        XCTAssertTrue(syncedc)
    }

    func testProgramFromTheServerWinsAndLocalOneIsKept() async throws {
        let key = SymmetricKey(size: .bits256)
        let server = MemoryVaultTransport()
        let first = store()
        first.setTrainingPlan(plan("Ноги"))
        let a = collection(folder: "pa")
        a.attach(account: email, key: key, transport: server)
        first.attachVault(a, account: email, autoMigrate: false)
        await waitUntil { first.programReconciled }
        let synceda = await a.whenSynced()
        XCTAssertTrue(synceda)

        // Другое устройство: свой план и идущая тренировка; после первой синхронизации план берётся с сервера.
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("workout-vault-b-\(UUID().uuidString)", isDirectory: true)
        let otherSuite = suiteName + "-b"
        let otherDefaults = try XCTUnwrap(UserDefaults(suiteName: otherSuite))
        defer {
            try? FileManager.default.removeItem(at: other)
            otherDefaults.removePersistentDomain(forName: otherSuite)
        }
        let second = WorkoutStore(restAlarm: RestAlarmCoordinator(service: FakeRestAlarmService()),
                                  baseDirectory: other, owner: .account(email), defaults: otherDefaults)
        let mine = plan("Руки", exercise: "Бицепс")
        second.setTrainingPlan(mine)
        second.startWorkout(day: mine.days[0])
        let running = second.activeSession
        XCTAssertNotNil(running)
        let b = collection(folder: "pb")
        b.attach(account: email, key: key, transport: server)
        second.attachVault(b, account: email, autoMigrate: false)
        await waitUntil { second.programReconciled }

        XCTAssertEqual(second.program.days.first?.title, "Ноги")
        XCTAssertEqual(second.activeSession, running, "идущая тренировка не меняется")
        let backup = other.appendingPathComponent("ARNA")
        let found = try FileManager.default.subpathsOfDirectory(atPath: backup.path).contains { $0.hasSuffix(WorkoutStore.programBackupFile) }
        XCTAssertTrue(found, "локальный план сохранён копией")
    }

    // MARK: - Зал без связи и перезапуск

    /// A store synced with the account, then closed: the next `store()` is the same phone after a restart.
    private func syncedThenClosed(_ server: MemoryVaultTransport, _ key: SymmetricKey, _ change: (WorkoutStore) -> Void = { _ in }) async {
        let first = store()
        first.setTrainingPlan(plan("Ноги"))
        let c = collection(folder: "phone")
        c.attach(account: email, key: key, transport: server)
        first.attachVault(c, account: email, autoMigrate: false)
        await waitUntil { first.programReconciled }
        change(first)
        let synced = await c.whenSynced()
        XCTAssertTrue(synced)
        first.detachVault()
        c.detach()
        // The next edit gets a later time than what the account holds.
        try? await Task.sleep(nanoseconds: 5_000_000)
    }

    func testAPlanEditedOfflineIsNotRolledBackAfterARestart() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        await syncedThenClosed(server, key)
        let again = store()
        guard !again.program.days.isEmpty else { return XCTFail("The plan is gone after a restart") }
        again.updateProgram(label: nil) { var p = $0; p.days[0].title = "Спина"; return p }
        let c = collection(folder: "phone")
        c.attach(account: email, key: key, transport: server)
        again.attachVault(c, account: email, autoMigrate: false)
        await waitUntil { again.programReconciled }
        XCTAssertEqual(again.program.days.first?.title, "Спина")
        XCTAssertEqual(c.item(WorkoutVaultMigration.programID)?.data?.program?.days.first?.title, "Спина")
    }

    func testAWorkoutFinishedOfflineDoesNotComeBackAfterARestart() async throws {
        let key = SymmetricKey(size: .bits256), server = MemoryVaultTransport()
        await syncedThenClosed(server, key) { $0.startWorkout(day: self.plan("Ноги").days[0]) }
        let again = store()
        XCTAssertNotNil(again.activeSession)
        again.dispatch(command: .startNow())
        again.dispatch(command: .startRest())
        again.dispatch(command: .finish())
        again.discardWorkout()
        XCTAssertEqual(again.records.count, 1)
        let c = collection(folder: "phone")
        c.attach(account: email, key: key, transport: server)
        again.attachVault(c, account: email, autoMigrate: false)
        await waitUntil { c.all[WorkoutVaultMigration.activeID]?.deleted == true }
        XCTAssertEqual(c.all[WorkoutVaultMigration.activeID]?.deleted, true)
        XCTAssertNil(again.activeSession)
        XCTAssertEqual(again.records.count, 1)
    }

    // MARK: - Идущая тренировка и настройки

    private func session(phase: WorkoutPhase = .working, lastNow: Int64 = 10_000, recordId: String? = "REC-1") -> WorkoutSessionState {
        WorkoutSessionState(
            revision: 1, phase: phase,
            exercises: [SessionExercise(name: "Жим · 8", rests: [90, 90], title: "Жим", reps: 8, weightKg: 60, log: [SetLog(), SetLog()])],
            lastNow: lastNow, startedAt: 1_000, recordId: recordId
        )
    }

    private func remote(_ session: WorkoutSessionState, at: Int64) -> VaultItem<WorkoutVaultEntry> {
        VaultItem(id: WorkoutVaultMigration.activeID, updatedAt: at, data: .active(WorkoutActivePayload(session: session)))
    }

    func testActiveAndSettingsRecordsRoundTripAndStayOutOfHistory() throws {
        let entry = WorkoutVaultEntry.active(WorkoutActivePayload(session: session()))
        let json = try JSONEncoder().encode(entry)
        XCTAssertEqual((try JSONSerialization.jsonObject(with: json) as? [String: Any])?["kind"] as? String, "active")
        XCTAssertEqual(try JSONDecoder().decode(WorkoutVaultEntry.self, from: json), entry)
        XCTAssertEqual(try JSONDecoder().decode(WorkoutVaultEntry.self, from: json).active?.session.recordId, "REC-1")
        let items: [String: VaultItem<WorkoutVaultEntry>] = [WorkoutVaultMigration.activeID: remote(session(), at: 5)]
        XCTAssertTrue(WorkoutVaultMigration.recordItems(items).isEmpty, "идущая тренировка не попадает в историю")
        let sound = try JSONDecoder().decode(SettingsPayload.self, from: Data(#"{"kind":"training","restSound":false}"#.utf8))
        XCTAssertEqual(sound, SettingsPayload(restSound: false))
    }

    func testActiveSyncDecisions() throws {
        let local = session(lastNow: 10_000)
        let newer = session(phase: .resting, lastNow: 20_000)
        // Своё свежее состояние уходит в аккаунт, пока записи нет.
        XCTAssertEqual(WorkoutActiveSync.decide(remote: nil, local: local, lastSynced: nil, changedAt: 0), .push)
        // Законченное без живой записи не отправляется.
        XCTAssertEqual(WorkoutActiveSync.decide(remote: nil, local: session(phase: .complete), lastSynced: nil, changedAt: 0), .none)
        // Чужое более свежее состояние принимается; более старое — нет.
        XCTAssertEqual(WorkoutActiveSync.decide(remote: remote(newer, at: 20_000), local: local, lastSynced: local, changedAt: 10_000), .apply(newer))
        XCTAssertEqual(WorkoutActiveSync.decide(remote: remote(session(lastNow: 5_000), at: 5_000), local: local, lastSynced: nil, changedAt: 10_000), .push)
        // Без тренировки здесь: идущая принимается, законченная — нет.
        XCTAssertEqual(WorkoutActiveSync.decide(remote: remote(newer, at: 20_000), local: nil, lastSynced: nil, changedAt: 0), .apply(newer))
        XCTAssertEqual(WorkoutActiveSync.decide(remote: remote(session(phase: .complete), at: 20_000), local: nil, lastSynced: nil, changedAt: 0), .none)
        // Убрали здесь — убираем в аккаунте.
        XCTAssertEqual(WorkoutActiveSync.decide(remote: remote(local, at: 10_000), local: nil, lastSynced: local, changedAt: 10_000), .removeRemote)
        // Надгробие от другого устройства убирает идущую тренировку, но не законченную.
        let tomb = VaultItem<WorkoutVaultEntry>(id: WorkoutVaultMigration.activeID, updatedAt: 30_000, deleted: true, data: nil)
        XCTAssertEqual(WorkoutActiveSync.decide(remote: tomb, local: local, lastSynced: local, changedAt: 10_000), .clearLocal)
        XCTAssertEqual(WorkoutActiveSync.decide(remote: tomb, local: session(phase: .complete), lastSynced: nil, changedAt: 10_000), .none)
        // Отдых, который кончился сам, — не правка: он не отправляется и не спорит с тем, что сделано на другом устройстве.
        let resting = try WorkoutDomain.workoutCommand(state: local, command: .startRest(), now: 11_000)
        let over = try WorkoutDomain.workoutCommand(state: resting, command: .tick(), now: 300_000)
        XCTAssertEqual(over.phase, .alerting)
        XCTAssertEqual(WorkoutActiveSync.decide(remote: remote(resting, at: 11_000), local: over, lastSynced: resting, changedAt: 11_000), .none)
        XCTAssertEqual(WorkoutActiveSync.decide(remote: remote(newer, at: 20_000), local: over, lastSynced: resting, changedAt: 11_000), .apply(newer))
        // Тренировка, начатая после надгробия, им не стирается.
        XCTAssertEqual(WorkoutActiveSync.decide(remote: tomb, local: session(lastNow: 40_000), lastSynced: nil, changedAt: 0), .push)
    }

    func testActiveWorkoutMovesToAnotherDeviceAndDiscardEndsItEverywhere() async throws {
        let key = SymmetricKey(size: .bits256)
        let server = MemoryVaultTransport()
        let first = store()
        let mine = plan("Ноги")
        first.setTrainingPlan(mine)
        let a = collection(folder: "ta")
        a.attach(account: email, key: key, transport: server)
        first.attachVault(a, account: email, autoMigrate: false)
        await waitUntil { first.programReconciled }
        first.startWorkout(day: mine.days[0])
        let running = try XCTUnwrap(first.activeSession)
        XCTAssertEqual(a.item(WorkoutVaultMigration.activeID)?.data?.active?.session, running)
        let syncedA = await a.whenSynced()
        XCTAssertTrue(syncedA)

        let other = FileManager.default.temporaryDirectory.appendingPathComponent("workout-vault-c-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: other) }
        let second = WorkoutStore(restAlarm: RestAlarmCoordinator(service: FakeRestAlarmService()),
                                  baseDirectory: other, owner: .account(email), defaults: defaults)
        let b = collection(folder: "tb")
        b.attach(account: email, key: key, transport: server)
        second.attachVault(b, account: email, autoMigrate: false)
        await waitUntil { second.activeSession != nil }
        XCTAssertEqual(second.activeSession?.recordId, running.recordId, "та же тренировка, тот же id записи истории")
        XCTAssertEqual(second.activeSession?.deadline, running.deadline)

        second.discardWorkout()
        XCTAssertNil(second.activeSession)
        let syncedB = await b.whenSynced()
        XCTAssertTrue(syncedB)
        await a.sync()
        await waitUntil { first.activeSession == nil }
        XCTAssertNil(first.activeSession, "удаление на втором устройстве убрало тренировку и на первом")
    }
}
