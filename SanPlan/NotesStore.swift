import Foundation
import CryptoKit

/// Notes of the signed-in account. On disk only ciphertext is kept (the same records the server holds);
/// plaintext lives in memory. Edits save instantly on the phone and sync in the background (E2E-SYNC.md).
@MainActor
public final class NotesStore: ObservableObject {
    public static let collection = "notes"

    public enum SyncState: Equatable {
        case idle
        case syncing
        /// The last sync failed; the text stays saved on the phone and goes up on the next try.
        case offline(String)
    }

    struct CacheEntry: Codable, Equatable {
        var revision: Int
        var c: String
        var dirty: Bool
    }

    /// Every note including tombstones, by id.
    @Published private(set) var all: [String: Note] = [:]
    @Published public private(set) var syncState: SyncState = .idle
    /// The last deleted note, for «Отменить».
    @Published public private(set) var recentlyDeleted: Note?
    /// Records that did not decrypt with this key (left untouched).
    @Published public private(set) var unreadableCount = 0

    private var cache: [String: CacheEntry] = [:]
    private var key: SymmetricKey?
    private var transport: (any VaultTransport)?
    private var fileURL: URL?
    private var syncTask: Task<Void, Never>?
    private var isSyncing = false
    private var syncAgain = false
    /// id → sealed content the server refused for good (400, 413); it waits for the next edit instead of stopping every note.
    private var refused: [String: String] = [:]
    /// Bumped on every account change, so a sync started for one account never writes into another.
    private var generation = 0
    /// Highest server `seq` received; live sync asks only for records after it (0: everything).
    public private(set) var syncCursor = 0
    private let fileManager: FileManager
    private let baseDirectory: URL
    private let now: () -> Int64
    public var onUnauthorized: (() -> Void)?
    /// Debounce before an edit goes to the server.
    public var syncDelay: Duration = .milliseconds(1200)

    public init(fileManager: FileManager = .default, baseDirectory: URL? = nil, now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }) {
        self.fileManager = fileManager
        self.baseDirectory = baseDirectory ?? (fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent("ARNA", isDirectory: true)
        self.now = now
    }

    /// Visible notes: pinned first, then the most recently edited.
    public var notes: [Note] {
        all.values.filter { !$0.deleted }.sorted {
            $0.pinned != $1.pinned ? $0.pinned : ($0.updatedAt != $1.updatedAt ? $0.updatedAt > $1.updatedAt : $0.id < $1.id)
        }
    }

    public func note(_ id: String) -> Note? {
        all[id].flatMap { $0.deleted ? nil : $0 }
    }

    public var isAvailable: Bool { key != nil }

    // MARK: Account

    /// Opens this account's notes with its data key. `account` names the folder (hashed, like money).
    public func attach(account: String, key: SymmetricKey, transport: (any VaultTransport)?) {
        detach()
        self.key = key
        self.transport = transport
        let folder = baseDirectory.appendingPathComponent(FinanceStore.accountFolderName(account), isDirectory: true)
        try? fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        fileURL = folder.appendingPathComponent("notes_vault.json")
        loadCache()
        scheduleSync(after: .zero)
    }

    /// Signed out: nothing of the previous account stays in memory. The encrypted file stays for its next sign-in.
    public func detach() {
        generation += 1
        syncTask?.cancel()
        syncTask = nil
        key = nil
        transport = nil
        fileURL = nil
        cache = [:]
        all = [:]
        recentlyDeleted = nil
        unreadableCount = 0
        refused = [:]
        syncCursor = 0
        syncState = .idle
        isSyncing = false
        syncAgain = false
    }

    // MARK: Photos (this phone only, encrypted with the vault key; never synced)

    private static let photoCollection = "note-photos"

    private func photoURL(_ id: String) -> URL? {
        fileURL?.deletingLastPathComponent().appendingPathComponent("note_photos", isDirectory: true)
            .appendingPathComponent(id + ".sealed")
    }

    /// Seals the JPEG and returns its id for the note token, or nil when the vault is closed.
    public func savePhoto(_ jpeg: Data) -> String? {
        let id = Note.newID()
        guard let key, let url = photoURL(id),
              let sealed = try? VaultCrypto.seal(jpeg, key: key, collection: Self.photoCollection, id: id) else { return nil }
        try? fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        do {
            try Data(sealed.utf8).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch { return nil }
        return id
    }

    public func photo(_ id: String) -> Data? {
        guard let key, let url = photoURL(id), let data = try? Data(contentsOf: url) else { return nil }
        return try? VaultCrypto.open(String(decoding: data, as: UTF8.self), key: key, collection: Self.photoCollection, id: id)
    }

    // MARK: Editing

    @discardableResult
    public func create(text: String, pinned: Bool = false) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, key != nil else { return nil }
        let note = Note(text: trimmed, pinned: pinned, createdAt: now())
        store(note)
        return note.id
    }

    /// Saves edited text. Emptied text deletes the note.
    public func update(_ id: String, text: String) {
        guard var note = note(id), note.text != text else { return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            delete(id)
            return
        }
        note.text = text
        note.updatedAt = max(now(), note.updatedAt + 1)
        store(note)
    }

    public func togglePin(_ id: String) {
        guard var note = note(id) else { return }
        note.pinned.toggle()
        note.updatedAt = max(now(), note.updatedAt + 1)
        store(note)
    }

    public func toggleChecklist(_ id: String, line: Int) {
        guard let note = note(id) else { return }
        update(id, text: NoteText.toggle(note.text, line: line))
    }

    public func delete(_ id: String) {
        guard var note = note(id) else { return }
        recentlyDeleted = note
        note.deleted = true
        note.updatedAt = max(now(), note.updatedAt + 1)
        store(note)
    }

    public func undoDelete() {
        guard var note = recentlyDeleted, all[note.id]?.deleted == true else { recentlyDeleted = nil; return }
        recentlyDeleted = nil
        note.deleted = false
        note.updatedAt = max(now(), (all[note.id]?.updatedAt ?? 0) + 1)
        store(note)
    }

    public func dismissUndo() { recentlyDeleted = nil }

    // MARK: Recently deleted (round 6)

    /// Brings back a deleted note whose text is still kept («Отменить», Профиль → Недавно удалённые).
    public func restore(_ id: String) {
        guard var note = all[id], note.deleted, !note.text.isEmpty else { return }
        if recentlyDeleted?.id == id { recentlyDeleted = nil }
        note.deleted = false
        note.updatedAt = max(now(), note.updatedAt + 1)
        store(note)
    }

    /// Erases a deleted note's text for good. The empty tombstone stays, so other devices drop the note too.
    public func purge(_ id: String) {
        guard var note = all[id], note.deleted, !note.text.isEmpty else { return }
        if recentlyDeleted?.id == id { recentlyDeleted = nil }
        note.text = ""
        note.pinned = false
        note.updatedAt = max(now(), note.updatedAt + 1)
        store(note)
    }

    #if DEBUG
    /// Debug screenshots only: replaces what is shown with made-up notes. Nothing is sealed, cached or synced here.
    func showDemo(_ notes: [Note]) {
        all = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        recentlyDeleted = nil
    }
    #endif

    private func store(_ note: Note) {
        guard let key, let sealed = try? seal(note, key: key) else { return }
        all[note.id] = note
        cache[note.id] = CacheEntry(revision: cache[note.id]?.revision ?? 0, c: sealed, dirty: true)
        saveCache()
        scheduleSync(after: syncDelay)
    }

    // MARK: Sync

    public func syncNow() { scheduleSync(after: .zero) }

    /// The counter stayed ahead of every record we received (a write that lost its conflict): stop waiting for it.
    public func advanceCursor(to stamp: Int) { syncCursor = max(syncCursor, stamp) }

    private func scheduleSync(after delay: Duration) {
        guard transport != nil else { return }
        // Never cancel an upload in flight: the server may already have taken it while we forget it did,
        // and the next upload then «conflicts» with ourselves and leaves a copy of the note (seen as twins).
        if isSyncing { syncAgain = true; return }
        syncTask?.cancel()
        syncTask = Task { [weak self] in
            if delay > .zero { try? await Task.sleep(for: delay) }
            guard !Task.isCancelled else { return }
            await self?.sync()
        }
    }

    /// Sends local edits, then takes the server's newer records. Safe to call repeatedly.
    public func sync() async {
        guard let key, let transport else { return }
        if isSyncing { syncAgain = true; return }
        let started = generation
        isSyncing = true
        syncState = .syncing
        defer { if generation == started { isSyncing = false } }
        do {
            repeat {
                syncAgain = false
                try await push(key: key, transport: transport, generation: started)
                try await pull(key: key, transport: transport, generation: started)
            } while syncAgain && generation == started
            guard generation == started else { return }
            let stuck = refused.contains { cache[$0.key]?.dirty == true && cache[$0.key]?.c == $0.value }
            syncState = stuck ? .offline("Одна заметка слишком большая: она осталась только на телефоне. Остальные синхронизированы.") : .idle
        } catch APIError.unauthorized {
            guard generation == started else { return }
            syncState = .offline("Войдите снова, чтобы заметки синхронизировались.")
            onUnauthorized?()
        } catch {
            guard generation == started else { return }
            syncState = .offline("Нет связи. Заметки сохранены на телефоне и уйдут позже.")
        }
    }

    private func push(key: SymmetricKey, transport: any VaultTransport, generation started: Int) async throws {
        for (id, entry) in cache where entry.dirty && refused[id] != entry.c {
            let result: VaultPutResult
            do {
                result = try await transport.put(Self.collection, record: VaultRemoteRecord(id: id, revision: entry.revision, c: entry.c))
            } catch APIError.server(let status, _) where status == 400 || status == 413 {
                guard generation == started else { return }
                refused[id] = entry.c
                continue
            }
            guard generation == started else { return }
            guard var latest = cache[id] else { continue }
            switch result {
            case .saved(let revision):
                latest.revision = revision
                // Edited again while uploading: keep it dirty for the next round.
                if latest.c == entry.c { latest.dirty = false } else { syncAgain = true }
                cache[id] = latest
            case .conflict(let current):
                resolveConflict(id: id, local: all[id], current: current, key: key)
            }
            saveCache()
        }
    }

    /// The server's version wins under its id; a local edit with different text survives as a separate note.
    private func resolveConflict(id: String, local: Note?, current: VaultRemoteRecord?, key: SymmetricKey) {
        guard let current else {
            // Gone from the server: upload ours again as new.
            cache[id]?.revision = 0
            syncAgain = true
            return
        }
        let remote = try? open(current, key: key)
        cache[id] = CacheEntry(revision: current.revision, c: current.c, dirty: false)
        if let remote { all[id] = remote } else { all[id] = nil; unreadableCount += 1 }
        if let local, !local.deleted, remote == nil || remote!.deleted || remote!.text != local.text {
            var copy = Note(text: local.text, pinned: local.pinned, createdAt: local.createdAt, updatedAt: max(now(), local.updatedAt))
            copy.id = Note.newID()
            if let sealed = try? seal(copy, key: key) {
                all[copy.id] = copy
                cache[copy.id] = CacheEntry(revision: 0, c: sealed, dirty: true)
                syncAgain = true
            }
        }
    }

    private func pull(key: SymmetricKey, transport: any VaultTransport, generation started: Int) async throws {
        let full = syncCursor <= 0
        let listing = try await transport.list(Self.collection, since: full ? nil : syncCursor)
        guard generation == started else { return }
        var unreadable = 0
        var highest = syncCursor
        for record in listing.records {
            if let seq = record.seq { highest = max(highest, seq) }
            let local = cache[record.id]
            if let local, local.dirty || local.revision >= record.revision { continue }
            guard let note = try? open(record, key: key) else { unreadable += 1; continue }
            cache[record.id] = CacheEntry(revision: record.revision, c: record.c, dirty: false)
            all[record.id] = note
        }
        syncCursor = highest
        if full { unreadableCount = unreadable } else { unreadableCount += unreadable }
        saveCache()
    }

    // MARK: Encryption and disk

    private func seal(_ note: Note, key: SymmetricKey) throws -> String {
        try VaultCrypto.seal(JSONEncoder().encode(NoteRecord(note)), key: key, collection: Self.collection, id: note.id)
    }

    private func open(_ record: VaultRemoteRecord, key: SymmetricKey) throws -> Note {
        try open(id: record.id, c: record.c, key: key)
    }

    private func open(id: String, c: String, key: SymmetricKey) throws -> Note {
        let plain = try VaultCrypto.open(c, key: key, collection: Self.collection, id: id)
        let record = try JSONDecoder().decode(NoteRecord.self, from: plain)
        guard record.v == 1 else { throw VaultCrypto.Failure.unknownFormat }
        return record.note(id: id)
    }

    private func loadCache() {
        guard let fileURL, let key else { return }
        guard let data = try? Data(contentsOf: fileURL),
              let stored = try? JSONDecoder().decode([String: CacheEntry].self, from: data) else { return }
        var notes: [String: Note] = [:]
        var kept = stored
        for (id, entry) in stored {
            if let note = try? open(id: id, c: entry.c, key: key) { notes[id] = note } else { kept[id] = nil }
        }
        // Entries sealed under another key are dropped; the next sync fetches them again.
        cache = kept
        all = notes
    }

    private func saveCache() {
        guard let fileURL, let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
