import Foundation
import CryptoKit
import Combine

/// The body of a note record (E2E-SYNC.md): `{v, updatedAt, deleted?, data: {text, pinned, createdAt}}`.
public struct NotePayload: Codable, Equatable, Sendable {
    var text: String
    var pinned: Bool
    var createdAt: Int64
}

/// Notes of the signed-in account on the shared encrypted collection (`VaultCollection`, like the web's notes-vault.mjs):
/// on disk only ciphertext, plaintext in memory, edits save on the phone at once and sync in the background.
/// What notes add on top: their order, «Отменить», «Недавно удалённые» and photos that never leave this phone.
@MainActor
public final class NotesStore: ObservableObject {
    public static let collection = "notes"
    public typealias SyncState = VaultCollection<NotePayload>.SyncState

    /// The last deleted note, for «Отменить».
    @Published public private(set) var recentlyDeleted: Note?

    private let records: VaultCollection<NotePayload>
    private var forward: AnyCancellable?
    private var key: SymmetricKey?
    /// The account's folder, for photos.
    private var folder: URL?
    private let fileManager: FileManager
    private let baseDirectory: URL
    private let now: () -> Int64
    #if DEBUG
    private var demo: [String: Note]?
    #endif

    public init(fileManager: FileManager = .default, baseDirectory: URL? = nil, now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }) {
        let base = baseDirectory ?? (fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())).appendingPathComponent("ARNA", isDirectory: true)
        self.fileManager = fileManager
        self.baseDirectory = base
        self.now = now
        // Free text: when two devices edit one note, both texts stay (the other as a new note); a pin alone is no reason for a copy.
        records = VaultCollection(collection: Self.collection, policy: .copy, idPrefix: "n", fileManager: fileManager,
                                  baseDirectory: base, now: now, sameContent: { $0.text == $1.text })
        records.offlineMessage = "Нет связи. Заметки сохранены на телефоне и уйдут позже."
        records.unauthorizedMessage = "Войдите снова, чтобы заметки синхронизировались."
        records.refusedMessage = "Одна заметка слишком большая: она осталась только на телефоне. Остальные синхронизированы."
        forward = records.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    public var syncState: SyncState { records.syncState }
    /// Records that did not decrypt with this key (left untouched).
    public var unreadableCount: Int { records.unreadableCount }
    /// Highest server `seq` received; live sync asks only for records after it.
    public var syncCursor: Int { records.syncCursor }
    public var isAvailable: Bool { key != nil }
    public var onUnauthorized: (() -> Void)? {
        get { records.onUnauthorized }
        set { records.onUnauthorized = newValue }
    }
    /// Debounce before an edit goes to the server.
    public var syncDelay: Duration {
        get { records.syncDelay }
        set { records.syncDelay = newValue }
    }

    /// Every note including tombstones, by id.
    var all: [String: Note] {
        #if DEBUG
        if let demo { return demo }
        #endif
        return records.all.mapValues(Self.asNote)
    }

    /// Visible notes: pinned first, then the most recently edited.
    public var notes: [Note] {
        all.values.filter { !$0.deleted }.sorted {
            $0.pinned != $1.pinned ? $0.pinned : ($0.updatedAt != $1.updatedAt ? $0.updatedAt > $1.updatedAt : $0.id < $1.id)
        }
    }

    public func note(_ id: String) -> Note? {
        #if DEBUG
        if let demo { return demo[id].flatMap { $0.deleted ? nil : $0 } }
        #endif
        return records.item(id).map(Self.asNote)
    }

    private static func asNote(_ item: VaultItem<NotePayload>) -> Note {
        Note(id: item.id, text: item.data?.text ?? "", pinned: item.data?.pinned ?? false,
             createdAt: item.data?.createdAt ?? item.updatedAt, updatedAt: item.updatedAt, deleted: item.deleted)
    }

    private static func payload(_ note: Note) -> NotePayload {
        NotePayload(text: note.text, pinned: note.pinned, createdAt: note.createdAt)
    }

    // MARK: Account

    /// Opens this account's notes with its data key. `account` names the folder (hashed, like money).
    public func attach(account: String, key: SymmetricKey, transport: (any VaultTransport)?) {
        detach()
        self.key = key
        folder = baseDirectory.appendingPathComponent(FinanceStore.accountFolderName(account), isDirectory: true)
        records.attach(account: account, key: key, transport: transport)
    }

    /// Signed out: nothing of the previous account stays in memory. The encrypted file stays for its next sign-in.
    public func detach() {
        records.detach()
        key = nil
        folder = nil
        recentlyDeleted = nil
        #if DEBUG
        demo = nil
        #endif
    }

    // MARK: Photos (this phone only, encrypted with the vault key; never synced)

    private static let photoCollection = "note-photos"

    private func photoURL(_ id: String) -> URL? {
        folder?.appendingPathComponent("note_photos", isDirectory: true).appendingPathComponent(id + ".sealed")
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
        guard !trimmed.isEmpty, isAvailable else { return nil }
        let time = now()
        return records.put(Note.newID(), NotePayload(text: trimmed, pinned: pinned, createdAt: time), updatedAt: time)
    }

    /// Saves edited text. Emptied text deletes the note.
    public func update(_ id: String, text: String) {
        guard var note = note(id), note.text != text else { return }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            delete(id)
            return
        }
        #if DEBUG
        if demoChange(id, { $0.text = text }) { return }
        #endif
        note.text = text
        records.put(id, Self.payload(note))
    }

    public func togglePin(_ id: String) {
        guard var note = note(id) else { return }
        #if DEBUG
        if demoChange(id, { $0.pinned.toggle() }) { return }
        #endif
        note.pinned.toggle()
        records.put(id, Self.payload(note))
    }

    public func toggleChecklist(_ id: String, line: Int) {
        guard let note = note(id) else { return }
        update(id, text: NoteText.toggle(note.text, line: line))
    }

    public func delete(_ id: String) {
        guard let note = note(id) else { return }
        recentlyDeleted = note
        #if DEBUG
        if demoChange(id, { $0.deleted = true }) { return }
        #endif
        records.remove(id)
    }

    public func undoDelete() {
        guard let note = recentlyDeleted, records.all[note.id]?.deleted == true else { recentlyDeleted = nil; return }
        recentlyDeleted = nil
        records.restore(VaultItem(id: note.id, updatedAt: note.updatedAt, data: Self.payload(note)))
    }

    public func dismissUndo() { recentlyDeleted = nil }

    // MARK: Recently deleted (round 6)

    /// Brings back a deleted note whose text is still kept («Отменить», Профиль → Недавно удалённые).
    public func restore(_ id: String) {
        #if DEBUG
        if demoChange(id, { $0.deleted = false }) { if recentlyDeleted?.id == id { recentlyDeleted = nil }; return }
        #endif
        guard let item = records.all[id], item.deleted, !(item.data?.text ?? "").isEmpty else { return }
        if recentlyDeleted?.id == id { recentlyDeleted = nil }
        records.restore(item)
    }

    /// Erases a deleted note's text for good. The empty tombstone stays, so other devices drop the note too.
    public func purge(_ id: String) {
        guard let item = records.all[id], item.deleted, let data = item.data, !data.text.isEmpty else { return }
        if recentlyDeleted?.id == id { recentlyDeleted = nil }
        // The collection writes tombstones only from a live record: empty it, then delete it, as one save.
        records.batch {
            records.put(id, NotePayload(text: "", pinned: false, createdAt: data.createdAt))
            records.remove(id)
        }
    }

    #if DEBUG
    /// Debug screenshots only: replaces what is shown with made-up notes. Nothing is sealed, cached or synced here.
    func showDemo(_ notes: [Note]) {
        objectWillChange.send()
        demo = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        recentlyDeleted = nil
    }

    /// In demo mode an action changes only the shown notes, as the old store did. True when demo mode is on.
    private func demoChange(_ id: String, _ change: (inout Note) -> Void) -> Bool {
        guard var note = demo?[id] else { return demo != nil }
        objectWillChange.send()
        change(&note)
        note.updatedAt = max(now(), note.updatedAt + 1)
        demo?[id] = note
        return true
    }
    #endif

    // MARK: Sync

    public func syncNow() { records.syncNow() }

    /// The counter stayed ahead of every record we received (a write that lost its conflict): stop waiting for it.
    public func advanceCursor(to stamp: Int) { records.advanceCursor(to: stamp) }

    /// Sends local edits, then takes the server's newer records. Safe to call repeatedly.
    public func sync() async { await records.sync() }
}
