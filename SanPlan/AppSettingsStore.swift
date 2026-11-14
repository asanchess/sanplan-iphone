import Foundation
import Combine

/// The payload of the shared app settings record `s-app` in the encrypted `settings` collection. The web writes the
/// same record (src/settings-store.mjs). Only settings that are the same on every device of the account live here;
/// notification permission, Apple Health and volume stay on the device. Unknown fields are not kept: add them here
/// and in settings-store.mjs together.
public struct AppSettingsRecord: Codable, Equatable, Sendable {
    /// The first-run tour was passed on some device of this account.
    public var onboardingDone: Bool?

    public init(onboardingDone: Bool? = nil) { self.onboardingDone = onboardingDone }
}

/// Shared settings of the signed-in account. Closed (nothing readable) until the account's vault key is available.
@MainActor
public final class AppSettingsStore: ObservableObject {
    public static let recordID = "s-app"

    private var collection: VaultCollection<AppSettingsRecord>?
    private var sub: AnyCancellable?

    public init() {}

    /// The account's `settings` collection, or nil while the vault is closed. The creator keeps it attached to the account.
    public func setCollection(_ next: VaultCollection<AppSettingsRecord>?) {
        guard next !== collection else { return }
        sub = nil
        collection = next
        if let next {
            sub = next.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        }
        objectWillChange.send()
    }

    /// True once the collection is open and has heard from the server at least once, so «not set» really means not set.
    public var isLoaded: Bool { collection?.isAvailable == true && collection?.hasSynced == true }

    public var record: AppSettingsRecord { collection?.item(Self.recordID)?.data ?? AppSettingsRecord() }

    public var onboardingDone: Bool { record.onboardingDone == true }

    @discardableResult
    public func setOnboardingDone(_ done: Bool) -> Bool {
        guard let collection, collection.isAvailable else { return false }
        var next = record
        next.onboardingDone = done
        return collection.put(Self.recordID, next) != nil
    }
}
