import Foundation

/// The one record type of the encrypted `settings` collection, shared by every section (docs/ONE-APP-PLAN.md).
/// Each record says what it is in `kind`; each section adds its own optional fields here and reads only its records:
/// - `s-plan-drafts`, kind `planDrafts`: `drafts` (PlanDraftSync.swift; web src/plan-drafts-sync.mjs).
/// Keep ONE `VaultCollection<SettingsPayload>` (AppModel.settingsVault): a second collection named `settings`
/// would share its cache and overwrite it. JSON is the same as the web's; fields this app does not know are ignored.
public struct SettingsPayload: Codable, Equatable, @unchecked Sendable {
    public var kind: String
    public var drafts: [PlanItem]?

    public init(kind: String) { self.kind = kind }
    public init(drafts: [PlanItem]) { self.kind = "planDrafts"; self.drafts = drafts }
}
