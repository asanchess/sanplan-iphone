import Foundation
import Combine

/// «Отменить» for the last change: shown for a few seconds after it.
public struct WorkoutUndoOffer: Equatable, Identifiable {
    public let id: UUID
    public let label: String
}

/// Writes finished workouts to Apple Health and keeps them in step with edits and deletes in the history.
@MainActor
public protocol WorkoutHealthSyncing: AnyObject {
    func sync(previous: [WorkoutRecord], next: [WorkoutRecord])
}

@MainActor
public final class WorkoutStore: ObservableObject {
    /// One store per process, so a lock-screen button launched in the background acts on the same session as the screen.
    /// It reopens the account that was signed in last, since the lock screen can act before sign-in is checked.
    public static let shared = WorkoutStore(rememberOwner: true)

    @Published public var training: WorkoutTrainingPlan?
    @Published public var activeSession: WorkoutSessionState?
    @Published public var errorMessage: String?
    @Published public private(set) var history = WorkoutHistoryFile() { didSet { bestWeightCache = [:]; recordTextCache = [:] } }
    /// Records are asked for on every frame a set is dragged; each name is looked up once per history.
    var bestWeightCache: [String: Double?] = [:]
    var recordTextCache: [String: String?] = [:]
    @Published public private(set) var undoOffer: WorkoutUndoOffer?
    /// Перенос истории в зашифрованную коллекцию `training`.
    @Published public private(set) var vaultStatus: WorkoutMigrationStatus = .idle

    public let restAlarm: RestAlarmCoordinator
    public var health: WorkoutHealthSyncing?

    /// Where the workouts are kept: nothing while signed out, the phone's shared folder, or one account's folder.
    enum Location: Equatable {
        case none
        case device
        case account(folder: String)
    }

    private struct Snapshot {
        var label: String
        var training: WorkoutTrainingPlan?
        var session: WorkoutSessionState?
        var history: WorkoutHistoryFile
    }

    static let trainingFile = "arna_workout_training_v1.json"
    static let historyFile = "arna_workout_history_v1.json"
    static let ownerKey = "arna.workout.ownerFolder"
    static let undoLimit = 30
    static let migrationFile = "arna_workout_migration_v1.json"
    static let backupFile = "arna_workout_history_v1.premigration.json"
    static let programBackupFile = "arna_workout_program_v1.premigration.json"

    private(set) var location: Location
    private let fileManager = FileManager.default
    private let arnaDir: URL
    private let defaults: UserDefaults
    private let rememberOwner: Bool
    private var isUnavailable = false
    private var undoStack: [Snapshot] = []
    private var alarmWork: Task<Void, Never>?
    private var restAlarmObservation: AnyCancellable?
    private(set) var vault: VaultCollection<WorkoutVaultEntry>?
    /// Программа сверена с сервером после первой синхронизации; до этого локальные правки программы не выгружаются.
    private(set) var programReconciled = false
    private var programReconcileRunning = false
    /// When the plan was last edited here (ms). 0 until this phone has met the account's plan once: before that the account wins.
    private var programEditedAt: Int64 {
        get { Int64(defaults.integer(forKey: programEditedKey)) }
        set { defaults.set(Int(newValue), forKey: programEditedKey) }
    }
    private var programEditedKey: String {
        guard case .account(let folder) = location else { return "workout.programEditedAt" }
        return "workout.programEditedAt.\(folder)"
    }
    /// Состояние идущей тренировки, которым устройство последний раз обменялось с аккаунтом, и когда (мс).
    private var activeSynced: WorkoutSessionState?
    private var activeChangedAt: Int64 = 0
    private var syncingActive = false
    private var vaultObservation: AnyCancellable?
    private var migrationRunning = false

    /// - Parameters:
    ///   - baseDirectory: the folder holding `ARNA`; Application Support by default, a temporary folder in tests.
    ///   - owner: whose workouts to open; by default the remembered one for the shared store, else the phone's shared file.
    public init(
        restAlarm: RestAlarmCoordinator? = nil,
        baseDirectory: URL? = nil,
        owner: FinanceStore.Owner? = nil,
        defaults: UserDefaults = .standard,
        rememberOwner: Bool = false
    ) {
        self.restAlarm = restAlarm ?? RestAlarmCoordinator()
        let base = baseDirectory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        self.arnaDir = base.appendingPathComponent("ARNA", isDirectory: true)
        self.defaults = defaults
        self.rememberOwner = rememberOwner
        if let owner {
            self.location = Self.location(for: owner)
        } else if rememberOwner {
            self.location = Self.remembered(defaults.string(forKey: Self.ownerKey))
        } else {
            self.location = .device
        }
        // The workout screen reads the alarm warning through this store, so redraw it when the warning changes.
        restAlarmObservation = self.restAlarm.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.objectWillChange.send() }
        }
        if case .account(let folder) = location { adoptSharedFiles(into: folder) }
        loadFromDisk()
    }

    static func location(for owner: FinanceStore.Owner) -> Location {
        switch owner {
        case .none: return .none
        case .device: return .device
        case .account(let email): return .account(folder: FinanceStore.accountFolderName(email))
        }
    }

    private static func remembered(_ value: String?) -> Location {
        switch value ?? "device" {
        case "device": return .device
        case "none": return .none
        case let folder: return .account(folder: folder)
        }
    }

    // MARK: - Accounts

    /// Opens the workouts of whoever is signed in now; the same owner again changes nothing, so a running workout stays.
    /// Signing out unloads them without deleting: the session, plan and history wait in that account's folder.
    /// The first account after the update takes over the phone's earlier shared files.
    public func switchOwner(to owner: FinanceStore.Owner, now: Int64 = WorkoutStore.nowMs()) {
        let next = Self.location(for: owner)
        guard next != location else { return }
        detachVault()
        location = next
        if rememberOwner {
            switch next {
            case .none: defaults.set("none", forKey: Self.ownerKey)
            case .device: defaults.set("device", forKey: Self.ownerKey)
            case .account(let folder): defaults.set(folder, forKey: Self.ownerKey)
            }
        }
        undoStack = []
        undoOffer = nil
        errorMessage = nil
        training = nil
        activeSession = nil
        history = WorkoutHistoryFile()
        isUnavailable = false
        if case .account(let folder) = next { adoptSharedFiles(into: folder) }
        loadFromDisk(now: now)
        syncRestAlarm(now: now)
    }

    public var isSignedOut: Bool { location == .none }

    private var directory: URL? {
        switch location {
        case .none: return nil
        case .device: return arnaDir
        case .account(let folder):
            return arnaDir.appendingPathComponent("accounts", isDirectory: true).appendingPathComponent(folder, isDirectory: true)
        }
    }

    /// A move, not a copy: the next account to sign in starts empty instead of seeing these workouts.
    private func adoptSharedFiles(into folder: String) {
        guard let target = directory else { return }
        try? fileManager.createDirectory(at: target, withIntermediateDirectories: true, attributes: nil)
        for name in [Self.trainingFile, Self.historyFile] {
            let shared = arnaDir.appendingPathComponent(name)
            let own = target.appendingPathComponent(name)
            if !fileManager.fileExists(atPath: own.path), fileManager.fileExists(atPath: shared.path) {
                try? fileManager.moveItem(at: shared, to: own)
            }
        }
    }

    // MARK: - Files

    public func loadFromDisk(now: Int64 = WorkoutStore.nowMs()) {
        guard let directory else { return }
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
        let trainingURL = directory.appendingPathComponent(Self.trainingFile)
        let historyURL = directory.appendingPathComponent(Self.historyFile)

        if fileManager.fileExists(atPath: trainingURL.path) {
            // Unreadable before the first unlock after a restart: not corruption, so keep the file.
            guard let data = try? Data(contentsOf: trainingURL) else {
                markUnavailable()
                return
            }
            do {
                let decoded = WorkoutProgram.migrated(try JSONDecoder().decode(WorkoutTrainingPlan.self, from: data))
                training = decoded
                activeSession = decoded.session
                // A broken workout in progress costs only that workout, not the whole plan.
                if let session = decoded.session, (try? WorkoutDomain.validateState(session)) == nil {
                    training?.session = nil
                    activeSession = nil
                    errorMessage = "Незавершённую тренировку не удалось восстановить, план сохранён."
                }
            } catch {
                moveAside(trainingURL)
                training = nil
                activeSession = nil
                errorMessage = "Предыдущие поврежденные данные тренировки перемещены в архив."
            }
        }

        if fileManager.fileExists(atPath: historyURL.path) {
            guard let data = try? Data(contentsOf: historyURL) else {
                markUnavailable()
                return
            }
            do {
                var decoded = try JSONDecoder().decode(WorkoutHistoryFile.self, from: data)
                decoded.records = WorkoutHistory.sorted(decoded.records)
                history = decoded
            } catch {
                moveAside(historyURL)
                history = WorkoutHistoryFile()
                errorMessage = "История тренировок была повреждена и перемещена в архив."
            }
        }
        reconcileClock(now: now)
    }

    /// Reads the files again once the phone is unlocked, if they could not be read before.
    public func reloadIfUnavailable() {
        guard isUnavailable else { return }
        isUnavailable = false
        errorMessage = nil
        loadFromDisk()
    }

    private func markUnavailable() {
        isUnavailable = true
        training = nil
        activeSession = nil
        history = WorkoutHistoryFile()
        errorMessage = "Тренировка недоступна, пока телефон не разблокирован."
    }

    private func moveAside(_ url: URL) {
        let stamp = Int(Date().timeIntervalSince1970)
        let name = url.deletingPathExtension().lastPathComponent + "_corrupt_\(stamp).json"
        try? fileManager.moveItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent(name))
    }

    public func saveToDisk() {
        saveTraining()
    }

    private func saveTraining() {
        guard let directory, !isUnavailable else { return }
        var toSave = training ?? WorkoutProgram.empty()
        toSave.session = activeSession
        write(toSave, to: directory.appendingPathComponent(Self.trainingFile), what: "тренировку")
        pushProgram()
        syncActive()
    }

    private func saveHistory() {
        guard let directory, !isUnavailable else { return }
        write(history, to: directory.appendingPathComponent(Self.historyFile), what: "историю тренировок")
    }

    private func write<T: Encodable>(_ value: T, to url: URL, what: String) {
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true, attributes: nil)
            let data = try JSONEncoder().encode(value)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            errorMessage = "Не удалось сохранить \(what): \(error.localizedDescription)"
        }
    }

    // MARK: - Changes and «Отменить»

    /// Every change goes through here: it is checked, the finished workout is kept in the history, files are written,
    /// the rest alarm follows, and a change with a label can be undone.
    private func change(_ label: String?, now: Int64, _ body: () throws -> Void) {
        guard location != .none else {
            errorMessage = "Войдите в аккаунт, чтобы сохранять тренировки."
            return
        }
        reloadIfUnavailable()
        guard !isUnavailable else { return }
        let before = snapshot(label ?? "")
        do {
            try body()
        } catch {
            restore(before)
            errorMessage = error.localizedDescription
            return
        }
        if activeSession != before.session {
            archiveSession(now: now)
        }
        let changed = training != before.training || activeSession != before.session || history != before.history
        if let label, changed {
            undoStack.append(before)
            if undoStack.count > Self.undoLimit { undoStack.removeFirst(undoStack.count - Self.undoLimit) }
            undoOffer = WorkoutUndoOffer(id: UUID(), label: label)
        }
        persist(since: before)
        syncRestAlarm(now: now)
    }

    /// Puts back the state before the last change that offered «Отменить». Each further call goes one step back.
    public func undoLast(now: Int64 = WorkoutStore.nowMs()) {
        guard let previous = undoStack.popLast() else { return }
        let before = snapshot("")
        restore(previous)
        undoOffer = nil
        persist(since: before)
        syncRestAlarm(now: now)
        // A rest that ran out in the meantime rings now, as it would have.
        reconcileClock(now: now)
    }

    public var canUndo: Bool { !undoStack.isEmpty }

    /// Hides the offer once its few seconds have passed; the change can still be undone from the stack.
    public func dismissUndo(_ id: UUID) {
        if undoOffer?.id == id { undoOffer = nil }
    }

    private func snapshot(_ label: String) -> Snapshot {
        Snapshot(label: label, training: training, session: activeSession, history: history)
    }

    private func restore(_ snapshot: Snapshot) {
        training = snapshot.training
        activeSession = snapshot.session
        history = snapshot.history
    }

    private func persist(since before: Snapshot) {
        if programEditedAt > 0, training.map(WorkoutProgramPayload.init) != before.training.map(WorkoutProgramPayload.init) {
            programEditedAt = Self.nowMs()
        }
        if training != before.training || activeSession != before.session {
            saveTraining()
        }
        if history != before.history {
            saveHistory()
            health?.sync(previous: before.history.records, next: history.records)
            pushHistory(from: before.history.records, to: history.records)
        }
    }

    /// A finished workout is kept in the history and follows later edits on its summary. One with no set done is not kept.
    private func archiveSession(now: Int64) {
        guard var session = activeSession, session.phase == .complete else { return }
        if session.recordId == nil {
            session.recordId = UUID().uuidString
            activeSession = session
        }
        let id = session.recordId ?? UUID().uuidString
        let existing = history.records.first { $0.id == id }
        guard var record = WorkoutHistory.record(from: session, id: id, now: now) else {
            if existing != nil { history.records = WorkoutHistory.removing(history.records, id: id) }
            return
        }
        if record.endedAt - record.startedAt > WorkoutHistory.maxDurationMs {
            record.startedAt = record.endedAt - WorkoutHistory.maxDurationMs
        }
        if let existing {
            record.note = existing.note
            record.healthId = existing.healthId
        }
        if let next = try? WorkoutHistory.upsert(history.records, record) {
            history.records = next
        }
    }

    // MARK: - Зашифрованная история (коллекция «training»)

    /// Подключает коллекцию после разблокировки ключа. `account` — почта аккаунта: записи другого аккаунта
    /// в эту папку не попадут. Идущую тренировку и план коллекция не касается.
    public func attachVault(_ collection: VaultCollection<WorkoutVaultEntry>, account: String, autoMigrate: Bool = true) {
        detachVault()
        guard case .account(let folder) = location, folder == FinanceStore.accountFolderName(account) else { return }
        vault = collection
        ensureBackup()
        vaultObservation = collection.objectWillChange.debounce(for: .milliseconds(0), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.vaultChanged(autoMigrate: autoMigrate) }
        vaultChanged(autoMigrate: autoMigrate)
        reconcileProgramAfterSync(collection)
    }

    /// Выход из аккаунта или смена владельца: коллекция отпускается, локальные файлы остаются.
    public func detachVault() {
        vaultObservation = nil
        vault = nil
        programReconciled = false
        programReconcileRunning = false
        activeSynced = nil
        activeChangedAt = 0
        migrationRunning = false
        vaultStatus = .idle
    }

    /// После ошибки сверки: пробует выгрузить и сверить снова.
    public func retryMigration() {
        guard vault != nil else { return }
        vaultStatus = .idle
        vaultChanged(autoMigrate: true)
    }

    private func vaultChanged(autoMigrate: Bool) {
        guard let vault, vault.isAvailable, !isUnavailable else { return }
        mergeVault(vault)
        uploadMissing(vault)
        if programReconciled { mergeProgram(vault); syncActive() }
        else if vault.syncState == .idle { reconcileProgramAfterSync(vault) }
        if autoMigrate, vaultStatus == .idle, !migrationRunning {
            Task { @MainActor in _ = await self.migrateHistory() }
        }
    }

    private func mergeVault(_ vault: VaultCollection<WorkoutVaultEntry>) {
        let merged = WorkoutVaultMigration.merged(local: history.records, vault: WorkoutVaultMigration.recordItems(vault.all))
        guard merged != history.records else { return }
        history.records = merged
        // Снимки для «Отменить» старше этого слияния вернули бы удалённое или стёрли чужое.
        undoStack = []
        undoOffer = nil
        if let session = activeSession, session.phase == .complete, let id = session.recordId,
           !merged.contains(where: { $0.id == id }) {
            activeSession = nil
            saveTraining()
        }
        saveHistory()
    }

    /// Тренировки, которых в коллекции ещё нет (старая история, записанное без связи). Повтор ничего не дублирует.
    private func uploadMissing(_ vault: VaultCollection<WorkoutVaultEntry>) {
        let missing = history.records.compactMap { record -> (id: String, data: WorkoutVaultEntry, updatedAt: Int64)? in
            let id = WorkoutVaultMigration.vaultID(for: record.id)
            return vault.all[id] == nil ? (id, .record(WorkoutVaultMigration.payload(record)), record.endedAt) : nil
        }
        if !missing.isEmpty { _ = vault.importMany(missing) }
    }

    /// Правка истории на этом устройстве уходит в коллекцию сразу: добавленное и изменённое — записью, удалённое — надгробием.
    private func pushHistory(from old: [WorkoutRecord], to new: [WorkoutRecord]) {
        guard let vault, vault.isAvailable else { return }
        let before = Dictionary(old.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let kept = Set(new.map(\.id))
        for record in new where before[record.id] != record {
            vault.put(WorkoutVaultMigration.vaultID(for: record.id), .record(WorkoutVaultMigration.payload(record)))
        }
        for record in old where !kept.contains(record.id) {
            vault.remove(WorkoutVaultMigration.vaultID(for: record.id))
        }
    }

    // MARK: Программа в коллекции

    /// Первая сверка программы — только после синхронизации, чтобы старый кэш не затёр план с другого устройства.
    private func reconcileProgramAfterSync(_ collection: VaultCollection<WorkoutVaultEntry>) {
        guard !programReconciled, !programReconcileRunning else { return }
        programReconcileRunning = true
        Task { @MainActor in
            defer { if self.vault === collection { self.programReconcileRunning = false } }
            // `whenSynced()` отвечает «да» сразу, если нечего отправлять, — до того как коллекция забрала записи сервера.
            // Поэтому ждём настоящей синхронизации: она сначала отправляет, потом забирает.
            await collection.sync()
            var waited = 0
            while collection.syncState == .syncing, waited < 500 {
                try? await Task.sleep(nanoseconds: 20_000_000)
                waited += 1
            }
            // Нет связи или вход устарел — программу сверим позже, когда синхронизация пройдёт.
            guard self.vault === collection, collection.syncState == .idle, !self.isUnavailable else { return }
            self.mergeProgram(collection)
            self.programReconciled = true
            self.programEditedAt = max(self.programEditedAt, 1)
            self.pushProgram()
            self.syncActive()
        }
    }

    /// Программа из коллекции главнее, кроме правки, сделанной здесь позже неё (зал без связи): та уйдёт в аккаунт. Если локальная была другой, её копия остаётся в файле рядом (один раз).
    /// Идущая тренировка не меняется.
    private func mergeProgram(_ vault: VaultCollection<WorkoutVaultEntry>) {
        guard let item = vault.item(WorkoutVaultMigration.programID), case .program(let remote)? = item.data,
              item.updatedAt >= programEditedAt, !WorkoutVaultMigration.same(training, remote) else { return }
        if !programReconciled, let local = training, !local.days.isEmpty, let directory {
            let url = directory.appendingPathComponent(Self.programBackupFile)
            if !fileManager.fileExists(atPath: url.path) { write(local, to: url, what: "копию плана") }
        }
        var plan = remote.plan
        plan.session = activeSession
        training = plan
        undoStack = []
        undoOffer = nil
        saveTraining()
    }

    /// Правка программы на этом устройстве уходит в коллекцию записью `t-program`.
    private func pushProgram() {
        guard programReconciled, let vault, vault.isAvailable, let plan = training else { return }
        let payload = WorkoutProgramPayload(plan)
        if case .program(let current)? = vault.item(WorkoutVaultMigration.programID)?.data, current == payload { return }
        vault.put(WorkoutVaultMigration.programID, .program(payload))
    }

    // MARK: Идущая тренировка в коллекции

    /// Одна идущая тренировка на всех устройствах: запись `t-active`. Начатая здесь уходит в аккаунт сразу после каждого действия,
    /// начатая на другом устройстве приходит сюда; завершение или удаление ставит надгробие, и тренировка исчезает везде.
    private func syncActive() {
        guard programReconciled, !syncingActive, let vault, vault.isAvailable, !isUnavailable else { return }
        syncingActive = true
        defer { syncingActive = false }
        let item = vault.all[WorkoutVaultMigration.activeID]
        let remoteLive = item.map { !$0.deleted && $0.data?.active != nil } ?? false
        if activeSession == nil, !remoteLive { activeSynced = nil }
        if let item, !item.deleted, let payload = item.data?.active, payload.session == activeSession, activeSynced != payload.session {
            activeSynced = payload.session
        }
        // Finished here without a connection, and the app restarted since: the account still shows it running.
        if activeSession == nil, let item, let running = item.data?.active?.session, !item.deleted, running.phase != .complete,
           history.records.contains(where: { $0.id == running.recordId && $0.endedAt >= item.updatedAt }) {
            vault.remove(WorkoutVaultMigration.activeID)
            return
        }
        switch WorkoutActiveSync.decide(remote: item, local: activeSession, lastSynced: activeSynced, changedAt: activeChangedAt) {
        case .none:
            break
        case .push:
            guard let session = activeSession else { return }
            vault.put(WorkoutVaultMigration.activeID, .active(WorkoutActivePayload(session: session)))
            activeSynced = session
            activeChangedAt = max(Self.nowMs(), session.lastNow)
        case .apply(let session):
            let before = snapshot("")
            activeSynced = session
            activeChangedAt = item?.updatedAt ?? Self.nowMs()
            activeSession = session
            archiveSession(now: Self.nowMs())
            undoStack = []
            undoOffer = nil
            persist(since: before)
            syncRestAlarm(now: Self.nowMs())
        case .clearLocal:
            activeSynced = nil
            let before = snapshot("")
            activeSession = nil
            undoStack = []
            undoOffer = nil
            persist(since: before)
            syncRestAlarm(now: Self.nowMs())
        case .removeRemote:
            activeSynced = nil
            vault.remove(WorkoutVaultMigration.activeID)
        }
    }

    private var journalURL: URL? { directory?.appendingPathComponent(Self.migrationFile) }

    func loadJournal() -> WorkoutMigrationJournal {
        guard let url = journalURL, let data = try? Data(contentsOf: url),
              let journal = try? JSONDecoder().decode(WorkoutMigrationJournal.self, from: data) else {
            return WorkoutMigrationJournal()
        }
        return journal
    }

    private func saveJournal(_ journal: WorkoutMigrationJournal) {
        guard let url = journalURL, let data = try? JSONEncoder().encode(journal) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Копия локальной истории до первого слияния с коллекцией; хранится 30 дней после подтверждённого переноса.
    private func ensureBackup() {
        guard let directory, loadJournal().confirmedAt == nil else { return }
        let source = directory.appendingPathComponent(Self.historyFile)
        let backup = directory.appendingPathComponent(Self.backupFile)
        if fileManager.fileExists(atPath: source.path), !fileManager.fileExists(atPath: backup.path) {
            try? fileManager.copyItem(at: source, to: backup)
        }
    }

    static let backupDaysMs: Int64 = WorkoutVaultMigration.backupDays * 24 * 3_600_000

    func purgeExpiredBackup(now: Int64) {
        guard let directory, let confirmed = loadJournal().confirmedAt,
              now - confirmed >= Self.backupDaysMs else { return }
        try? fileManager.removeItem(at: directory.appendingPathComponent(Self.backupFile))
    }

    /// Выгружает историю, ждёт подтверждения сервера и сверяет показатели. Локальный файл не удаляется:
    /// он остаётся кэшем, а страховочная копия до переноса живёт 30 дней.
    @discardableResult
    public func migrateHistory(now: Int64 = WorkoutStore.nowMs()) async -> WorkoutMigrationStatus {
        guard let vault, vault.isAvailable, !migrationRunning else { return vaultStatus }
        var journal = loadJournal()
        if journal.confirmedAt != nil {
            purgeExpiredBackup(now: now)
            vaultStatus = .confirmed
            return vaultStatus
        }
        migrationRunning = true
        vaultStatus = .running
        defer { migrationRunning = false }
        mergeVault(vault)
        uploadMissing(vault)
        let before = WorkoutVaultMigration.report(history.records)
        let synced = await vault.whenSynced()
        // Аккаунт мог смениться, пока шла выгрузка.
        guard self.vault === vault else { return vaultStatus }
        guard synced else {
            vaultStatus = .failed("История ещё не выгружена: нет связи. Локальные данные не тронуты.")
            return vaultStatus
        }
        let after = WorkoutVaultMigration.report(vault.items.compactMap { $0.data?.record })
        journal.before = before
        journal.after = after
        guard before == after else {
            saveJournal(journal)
            vaultStatus = .failed("Число тренировок, подходов или тоннаж до и после переноса не совпали. Локальные данные не тронуты.")
            return vaultStatus
        }
        journal.confirmedAt = now
        saveJournal(journal)
        vaultStatus = .confirmed
        return vaultStatus
    }

    // MARK: - Plan

    /// The weekly program as the builder sees it; empty before the first exercise is added.
    public var program: WorkoutTrainingPlan {
        training ?? WorkoutProgram.empty()
    }

    /// One builder edit. A running workout is never touched; errors show as a banner.
    /// Pass a nil label for edits too small to offer «Отменить», like each typed letter of a title.
    public func updateProgram(label: String? = "План изменён", _ edit: (WorkoutTrainingPlan) throws -> WorkoutTrainingPlan) {
        change(label, now: Self.nowMs()) {
            training = try edit(program)
        }
    }

    public func setTrainingPlan(_ plan: WorkoutTrainingPlan) {
        change(nil, now: Self.nowMs()) {
            training = plan
            activeSession = plan.session
        }
    }

    // MARK: - Workout

    /// Starts a workout from a plan day with last time's results and today's targets filled in.
    public func startWorkout(day: WorkoutDayPlan, now: Int64 = WorkoutStore.nowMs()) {
        change("Тренировка начата", now: now) {
            let planned = try WorkoutDomain.sessionExercises(from: day)
            let exercises = WorkoutHistory.prepared(planned, history: history.records)
            var session = try WorkoutDomain.createWorkout(exercises: exercises, now: now)
            session.planDay = day
            session.recordId = UUID().uuidString
            activeSession = session
        }
    }

    public func dispatch(command: WorkoutCommand, now: Int64 = WorkoutStore.nowMs()) {
        guard let current = activeSession else { return }
        let at = command.type == "recoverClock" ? now : WorkoutDomain.userCommandTime(now, state: current)
        change(Self.undoLabel(for: command.type), now: at) {
            // A tap on a button drawn for the phase before (the rest ran out at that moment, a double tap) no longer applies:
            // it is dropped instead of showing the domain's English error.
            if let next = try? WorkoutDomain.workoutCommand(state: current, command: command, now: at) {
                activeSession = next
            }
        }
    }

    /// What «Отменить» says for a command; nil for clock steps and small adjustments that are not worth undoing.
    static func undoLabel(for type: String) -> String? {
        switch type {
        case "startRest": return "Подход отмечен"
        case "finishSet", "finish": return "Тренировка завершена"
        case "skipRest": return "Отдых пропущен"
        case "acknowledge": return "Следующий подход"
        case "startNow": return "Подход начат"
        case "setSets": return "Подходы изменены"
        case "startTimer": return "Отсчёт начат"
        default: return nil
        }
    }

    /// An edit of the running or just finished workout: logged sets, its exercises, or where the user is.
    /// Stepper adjustments pass a nil label: the opposite step undoes them, so they offer no toast.
    public func editSession(
        _ label: String?,
        now: Int64 = WorkoutStore.nowMs(),
        _ edit: (WorkoutSessionState) throws -> WorkoutSessionState
    ) {
        guard let current = activeSession else { return }
        change(label, now: now) {
            var next = try edit(current)
            // An edit is the newest word on the session, or a copy saved earlier would replace it.
            if next != current { next.lastNow = max(next.lastNow, now) }
            activeSession = next
        }
    }

    /// The plan day as the workout ended up, when it differs from the plan.
    public var pendingPlanChanges: WorkoutDayPlan? {
        activeSession.flatMap(WorkoutHistory.planChanges)
    }

    /// День плана, который «Сохранить в план» заменил бы другой тренировкой: на этот день недели в плане уже есть
    /// день, не совпадающий с тем, с которого началась тренировка (так бывает после «Повторить»). Nil — замены нет.
    public var planDayToReplace: WorkoutDayPlan? {
        guard let start = activeSession?.planDay,
              let existing = WorkoutProgram.day(program, weekday: start.weekday),
              existing.exercises != start.exercises else { return nil }
        return existing
    }

    /// «Сохранить изменения в план»: the workout's exercises, sets, reps, rests and weights become the plan of its day.
    public func saveSessionChangesToPlan(now: Int64 = WorkoutStore.nowMs()) {
        guard var session = activeSession, let day = WorkoutHistory.planChanges(session) else { return }
        change("План обновлён", now: now) {
            let next = try WorkoutProgram.replaceDay(program, with: day)
            training = next
            let saved = WorkoutProgram.day(next, weekday: day.weekday)
            if let saved {
                for i in session.exercises.indices where saved.exercises.indices.contains(i) {
                    session.exercises[i].exerciseId = saved.exercises[i].id
                }
            }
            session.planDay = saved
            activeSession = session
        }
    }

    public func reconcileClock(now: Int64 = WorkoutStore.nowMs()) {
        guard let session = activeSession else { return }
        if now < session.lastNow {
            dispatch(command: .recoverClock(), now: now)
            return
        }
        if session.phase == .preparing || session.phase == .resting {
            if let deadline = session.deadline, now >= deadline {
                dispatch(command: .tick(), now: now)
            }
        }
    }

    /// Closes the workout screen. A finished workout is already in the history; one in progress is dropped.
    public func discardWorkout(now: Int64 = WorkoutStore.nowMs()) {
        guard let session = activeSession else { return }
        change(session.phase == .complete ? nil : "Тренировка удалена", now: now) {
            activeSession = nil
        }
    }

    // MARK: - History

    public var records: [WorkoutRecord] { history.records }

    #if DEBUG
    /// Screenshots only (`--screenshot-demo-data`): made-up history in memory, not written anywhere.
    public func showDemoHistory(_ records: [WorkoutRecord]) {
        history.records = records
    }
    #endif

    /// Saves an edited workout or one added by hand.
    public func saveRecord(_ record: WorkoutRecord, now: Int64 = WorkoutStore.nowMs()) {
        let exists = history.records.contains { $0.id == record.id }
        change(exists ? "Тренировка изменена" : "Тренировка добавлена", now: now) {
            history.records = try WorkoutHistory.upsert(history.records, record)
        }
    }

    public func deleteRecord(id: String, now: Int64 = WorkoutStore.nowMs()) {
        guard history.records.contains(where: { $0.id == id }) else { return }
        change("Тренировка удалена", now: now) {
            history.records = WorkoutHistory.removing(history.records, id: id)
            // The finished workout still on screen would otherwise bring the record back with its next edit.
            if let session = activeSession, session.phase == .complete, session.recordId == id {
                activeSession = nil
            }
        }
    }

    /// Workouts a week for the streak; nil goes back to one per training day of the plan.
    public func setWeeklyGoal(_ goal: Int?) {
        change(nil, now: Self.nowMs()) {
            if let goal, !WorkoutHistory.goalRange.contains(goal) {
                throw WorkoutDomainError("Цель — от 1 до 14 тренировок в неделю")
            }
            history.weeklyGoal = goal
        }
    }

    public var weeklyGoal: Int {
        WorkoutHistory.effectiveGoal(history.weeklyGoal, planDays: program.days.count)
    }

    // MARK: - Rest alarm

    /// What the system rest alarm should do for a session.
    public enum RestAlarmAction: Equatable {
        case schedule(Date, String)
        /// The rest has run out and the alarm is ringing: leave it alone until the person stops it or starts the next set.
        case keep
        case cancel
    }

    /// Resting sets the alarm for the deadline. Alerting keeps it: cancelling there silences a ringing alarm after a couple of seconds
    /// whenever the app is open and moves the session from resting to alerting. Pause, a new set, finishing or no workout cancel it.
    /// The countdown of a timed set rings at its goal in the same way.
    public nonisolated static func restAlarmAction(for session: WorkoutSessionState?, now: Int64 = WorkoutStore.nowMs()) -> RestAlarmAction {
        guard let session else { return .cancel }
        switch session.phase {
        case .resting:
            guard let deadline = session.deadline, session.exercises.indices.contains(session.exerciseIndex) else { return .cancel }
            return .schedule(Date(timeIntervalSince1970: Double(deadline) / 1000.0), session.title(at: session.exerciseIndex))
        case .alerting:
            return .keep
        case .working:
            guard let started = session.timer?.startedAt, let target = session.timerTarget, let index = session.timedIndex else { return .cancel }
            let end = started + Int64(target) * 1000
            return end > now
                ? .schedule(Date(timeIntervalSince1970: Double(end) / 1000), LiveRestAlarmService.timeUpPrefix + session.exercises[index].baseName)
                : .keep
        default:
            return .cancel
        }
    }

    private func syncRestAlarm(now: Int64) {
        let action = Self.restAlarmAction(for: activeSession, now: now)
        if action == .keep { return }
        var fire: (date: Date, name: String)?
        if case .schedule(let date, let name) = action { fire = (date, name) }
        // Chained so a quick pause and resume cannot apply out of order and leave the wrong alarm.
        let previous = alarmWork
        let alarm = restAlarm
        alarmWork = Task {
            await previous?.value
            if let fire {
                await alarm.schedule(at: fire.date, exerciseName: fire.name)
            } else {
                await alarm.cancel()
            }
        }
    }

    /// Lets a lock-screen button's process live until the rest alarm is really set or cancelled.
    func waitForRestAlarm() async { await alarmWork?.value }

    public nonisolated static func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }
}
