import Combine
import CryptoKit
import SwiftUI

/// A picture and a colour the person has picked. Stored as «cart/green».
struct IconChoice: Equatable {
    var symbol: String
    var tint: IconTint

    init(symbol: String, tint: IconTint) { self.symbol = symbol; self.tint = tint }

    /// Nil for anything this version cannot draw: the app then picks by the title, as before.
    init?(text: String) {
        let parts = text.split(separator: "/")
        guard parts.count == 2, let tint = IconTint(rawValue: String(parts[1])), IconCatalog.entry(String(parts[0])) != nil else { return nil }
        self.init(symbol: String(parts[0]), tint: tint)
    }

    var text: String { "\(symbol)/\(tint.rawValue)" }
}

/// What can wear a picture of its own.
enum IconOwner: Hashable {
    case plan(String), habit(String), goal(String), note(String), account(String), envelope(String)
    /// Spending categories have no id: the name is one.
    case category(String)
    /// Exercises go by the name too: one picture in every day, in the workout and in the mascot's cards.
    case exercise(String)

    static let prefix = "icon-"

    /// Record ids are short ASCII, and the server must not read a category's name in one: hence the hash.
    var recordID: String {
        let digest = SHA256.hash(data: Data((parts.kind + "|" + parts.id).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return Self.prefix + parts.kind + "-" + digest
    }

    private var parts: (kind: String, id: String) {
        switch self {
        case .plan(let id): return ("p", id)
        case .habit(let id): return ("h", id)
        case .goal(let id): return ("g", id)
        case .note(let id): return ("n", id)
        case .account(let id): return ("a", id)
        case .envelope(let id): return ("e", id)
        case .category(let name): return ("c", name)
        case .exercise(let name):
            return ("x", name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "ё", with: "е"))
        }
    }
}

/// The pictures people have picked: one record each in the account's encrypted `settings` collection, so every device has them
/// and neither the server nor the site needs to know about a new field in plans, notes or money.
/// shortcut: the record stays when its plan or note is deleted (a restored one gets its picture back); clean up if they ever pile up.
@MainActor
final class IconStore: ObservableObject {
    static let shared = IconStore()

    @Published private(set) var chosen: [String: IconChoice] = [:]
    private var collection: VaultCollection<SettingsPayload>?
    private var observer: AnyCancellable?

    func attach(collection: VaultCollection<SettingsPayload>) {
        detach()
        self.collection = collection
        observer = collection.$all.sink { [weak self] in self?.read($0) }
    }

    /// Signed out: nothing of the previous account stays in memory.
    func detach() {
        observer = nil
        collection = nil
        chosen = [:]
    }

    private func read(_ all: [String: VaultItem<SettingsPayload>]) {
        var next: [String: IconChoice] = [:]
        for (id, item) in all where id.hasPrefix(IconOwner.prefix) && !item.deleted {
            next[id] = item.data?.icon.flatMap(IconChoice.init(text:))
        }
        // The collection also carries drafts and sounds: their changes must not redraw every picture.
        if next != chosen { chosen = next }
    }

    func choice(_ owner: IconOwner?) -> IconChoice? {
        guard !chosen.isEmpty, let owner else { return nil }
        return chosen[owner.recordID]
    }

    /// A renamed exercise keeps its picture; the old name keeps its own, for the other days that use it.
    func carry(from old: IconOwner, to new: IconOwner) {
        guard let choice = choice(old), self.choice(new) == nil else { return }
        choose(choice, for: new)
    }

    /// Nil gives the choice back to the app.
    func choose(_ choice: IconChoice?, for owner: IconOwner) {
        let id = owner.recordID
        guard let collection else {
            // Screenshots have no account.
            if ScreenshotRoute.demoData { chosen[id] = choice }
            return
        }
        if let choice {
            var payload = SettingsPayload(kind: "icon")
            payload.icon = choice.text
            collection.put(id, payload)
        } else {
            collection.remove(id)
        }
    }
}
