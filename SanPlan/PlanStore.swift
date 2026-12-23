import Foundation

@MainActor
public final class PlanStore: ObservableObject {
    @Published public var plans: [PlanItem] = [] {
        didSet {
            plansRevision += 1
            reconcileDraftsWithSaved()
            if plans != oldValue { saveCache() }
        }
    }
    @Published public var remoteEvents: [PlanItem] = []
    @Published public var upcomingEvents: [PlanItem] = []
    @Published public var selectedDate: String
    @Published public var timeZone: String = PlanDomain.defaultTimeZone
    @Published public var draftPlans: [PlanItem] = [] {
        didSet { saveDraftToDisk(); draftSync?.localChanged(draftPlans) }
    }
    @Published public var editingPlanId: String? = nil
    @Published public var isLoading: Bool = false
    /// Only a save in flight blocks «Сохранить планы»; a background reload must not.
    @Published public var isSaving: Bool = false
    /// True once the account's saved plans have been read at least once; before that an empty list means «unknown», not «none».
    public private(set) var hasLoadedPlans = false
    @Published public var isParsing: Bool = false
    @Published public var errorMessage: String? = nil
    @Published public var pendingTaskIds: Set<String> = []
    @Published public var googlePendingId: String? = nil
    /// Drafts the server refused because they overlap something; saving them needs an explicit choice.
    @Published public var conflictedDraftIds: Set<String> = []

    /// Deleted plans that can still come back («Недавно удалённые»); the server keeps them for every device.
    public var deletedPlans: [DeletedPlan] = [] {
        didSet { RecentlyDeleted.shared.register(self) }
    }

    /// The server takes 4 MB of JSON, and base64 inflates audio by a third.
    public static let maxAudioBytes = 2_900_000

    private let client: APIClient
    private let onUnauthorized: () -> Void
    private let onPlansChanged: ([PlanItem]) -> Void
    private let draftPersistenceKey = "arna.planner.draft.json"
    private var loadedRange: (start: String, end: String)? = nil
    /// Bumped at sign-out so a response still in flight cannot bring the old account's plans back.
    private var generation = 0
    /// Bumped on every write to `plans`, so a list fetched before a save cannot overwrite the save.
    private var plansRevision = 0
    private var reloadInFlight = false
    private var draftSync: PlanDraftSync?

    public init(
        client: APIClient,
        onUnauthorized: @escaping () -> Void,
        onPlansChanged: @escaping ([PlanItem]) -> Void = { _ in }
    ) {
        self.client = client
        self.onUnauthorized = onUnauthorized
        self.onPlansChanged = onPlansChanged
        self.selectedDate = PlanDomain.today()

        loadDraftFromDisk()
    }

    public var activeDraft: PlanItem? {
        get {
            if let editingId = editingPlanId {
                return draftPlans.first(where: { $0.id == editingId })
            }
            return draftPlans.first
        }
        set {
            if let val = newValue {
                updateDraft(val)
            }
        }
    }

    public var dayAgenda: [AgendaItem] {
        PlanDomain.getAgendaItems(
            plans: plans + draftPlans + remoteEvents,
            targetDate: selectedDate,
            targetTimeZone: timeZone
        )
    }

    public func agenda(for date: String) -> [AgendaItem] {
        PlanDomain.getAgendaItems(
            plans: plans + draftPlans + remoteEvents,
            targetDate: date,
            targetTimeZone: timeZone
        )
    }

    public var upcomingAgenda: [AgendaItem] {
        PlanDomain.getUpcomingItems(
            plans: plans + draftPlans + upcomingEvents,
            nowEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
            timeZone: timeZone
        )
    }

    /// Adds to the unsaved drafts (same id: replaced), so a second «Разобрать» keeps what was corrected by hand.
    public func setDraftPlans(_ drafts: [PlanItem]) {
        let added = drafts.map { Self.withDefaultDuration(PlanDomain.withDefaultReminders($0)) }
        let ids = Set(added.map(\.id))
        let kept = draftPlans.filter { !ids.contains($0.id) }
        self.draftPlans = kept + added
        self.editingPlanId = added.first?.id ?? editingPlanId
        self.conflictedDraftIds.formIntersection(kept.map(\.id))
    }

    public func updateDraft(_ draft: PlanItem) {
        if let idx = draftPlans.firstIndex(where: { $0.id == draft.id }) {
            draftPlans[idx] = draft
        } else {
            draftPlans.append(draft)
        }
    }

    /// Opens a saved plan for editing: a draft with the same id, which «Сохранить планы» writes over the saved one.
    public func beginEdit(_ item: PlanItem) {
        if !draftPlans.contains(where: { $0.id == item.id }) {
            draftPlans.insert(Self.withDefaultDuration(PlanDomain.withDefaultReminders(item)), at: 0)
        }
        editingPlanId = item.id
    }

    /// Done tasks and past events, newest first.
    public var completedAgenda: [AgendaItem] {
        PlanDomain.getCompletedItems(
            plans: plans,
            nowEpochMs: Int64(Date().timeIntervalSince1970 * 1000),
            timeZone: timeZone
        )
    }

    public func removeDraft(id: String) {
        draftPlans.removeAll(where: { $0.id == id })
        conflictedDraftIds.remove(id)
        if editingPlanId == id {
            editingPlanId = draftPlans.first?.id
        }
    }

    public func clearAllDrafts() {
        draftPlans = []
        conflictedDraftIds = []
        editingPlanId = nil
    }

    // MARK: The copy on this phone

    /// What the account last saw: shown at once on the next start and without a network. Removed on sign-out.
    private struct Cache: Codable {
        var plans: [PlanItem]
        var remoteEvents: [PlanItem]
        var upcomingEvents: [PlanItem]
    }

    private var cacheURL: URL?

    nonisolated public static var cacheFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ARNA/accounts", isDirectory: true)
    }

    /// `hasLoadedPlans` stays false: the alarms follow only the server's list, never this copy.
    public func openCache(account: String, in folder: URL = PlanStore.cacheFolder) {
        let url = folder.appendingPathComponent(FinanceStore.accountFolderName(account), isDirectory: true)
            .appendingPathComponent("plans_cache.json")
        guard cacheURL != url else { return }
        cacheURL = url
        guard !hasLoadedPlans, let data = try? Data(contentsOf: url),
              let saved = try? JSONDecoder().decode(Cache.self, from: data) else { return }
        let revision = plansRevision
        plans = saved.plans
        // A list already on its way from the server is newer than this copy.
        plansRevision = revision
        remoteEvents = saved.remoteEvents
        upcomingEvents = saved.upcomingEvents
    }

    private func saveCache() {
        guard let cacheURL, hasLoadedPlans,
              let data = try? JSONEncoder().encode(Cache(plans: plans, remoteEvents: remoteEvents, upcomingEvents: upcomingEvents)) else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Forgets everything that belongs to the signed-in account.
    public func resetForSignOut() {
        if let cacheURL { try? FileManager.default.removeItem(at: cacheURL) }
        cacheURL = nil
        generation += 1
        reloadInFlight = false
        plans = []
        deletedPlans = []
        remoteEvents = []
        upcomingEvents = []
        loadedRange = nil
        hasLoadedPlans = false
        errorMessage = nil
        pendingTaskIds = []
        googlePendingId = nil
        isLoading = false
        isSaving = false
        isParsing = false
        clearAllDrafts()
    }

    public func reload() async {
        // Launch, the Today tab and the Plans tab all ask at once; one request answers them all.
        guard !reloadInFlight else { return }
        reloadInFlight = true
        let started = generation
        let revisionAtStart = plansRevision
        isLoading = true
        errorMessage = nil
        defer {
            reloadInFlight = false
            if started == generation { isLoading = false }
        }

        do {
            let loaded = try await PlanAPI.getPlans(client: client)
            guard started == generation else { return }
            hasLoadedPlans = true
            // A save or alarm change that landed meanwhile already holds the newer list.
            if revisionAtStart == plansRevision {
                plans = loaded
                onPlansChanged(loaded)
            }
        } catch let err as APIError {
            guard started == generation, !Task.isCancelled else { return }
            handleAPIError(err)
            return
        } catch {
            guard started == generation, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            return
        }
        await loadCalendar()
    }

    /// The saved plans stay on screen when only the calendar fails.
    private func loadCalendar() async {
        let started = generation
        let start = PlanDomain.addDays(dateStr: selectedDate, days: -7)
        let end = PlanDomain.addDays(dateStr: selectedDate, days: 14)
        do {
            async let range = PlanAPI.getCalendarRange(client: client, start: start, end: end, timeZone: timeZone)
            async let upcoming = PlanAPI.getUpcoming(client: client, timeZone: timeZone)
            let (rangeEvents, upcomingList) = try await (range, upcoming)
            guard started == generation else { return }
            remoteEvents = rangeEvents
            upcomingEvents = upcomingList
            loadedRange = (start, end)
            saveCache()
        } catch let err as APIError {
            guard started == generation, !Task.isCancelled else { return }
            if case .unauthorized = err {
                handleAPIError(err)
            } else {
                errorMessage = "Google Календарь сейчас недоступен. Показаны только планы A-san."
            }
        } catch {
            guard started == generation, !Task.isCancelled else { return }
            errorMessage = "Google Календарь сейчас недоступен. Показаны только планы A-san."
        }
    }

    /// The day turned over: a screen that stood on the old «сегодня» moves to the new one and loads its window.
    public func dayTurned(from old: String, to new: String) {
        let next = DayTurn.follow(selected: selectedDate, oldToday: old, newToday: new)
        guard next != selectedDate else { return }
        selectedDate = next
        Task { await ensureRangeLoaded() }
    }

    /// Moving between weeks only reaches the network once the selected day leaves the loaded window.
    public func ensureRangeLoaded() async {
        if let range = loadedRange, selectedDate >= range.start, selectedDate < range.end { return }
        await loadCalendar()
    }

    /// False: nothing was read and the caller should give the words back.
    @discardableResult
    public func parseText(_ text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let started = generation
        isParsing = true
        errorMessage = nil
        defer { if started == generation { isParsing = false } }

        do {
            let parsed = try await PlanAPI.parse(client: client, text: trimmed, timeZone: timeZone)
            // A reply for a signed-out account is «true»: its words must not land in the next one.
            guard started == generation else { return true }
            if parsed.isEmpty {
                errorMessage = "Не удалось распознать планы в тексте."
                return false
            }
            setDraftPlans(parsed)
            return true
        } catch let err as APIError {
            guard started == generation else { return true }
            handleAPIError(err)
            return false
        } catch {
            guard started == generation else { return true }
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func transcribe(audio: Data, mimeType: String) async {
        guard audio.count <= Self.maxAudioBytes else {
            errorMessage = "Запись слишком длинная. Продиктуй короче, до минуты."
            return
        }
        let started = generation
        isParsing = true
        errorMessage = nil
        defer { if started == generation { isParsing = false } }

        do {
            let response = try await PlanAPI.transcribe(
                client: client,
                audioBase64: audio.base64EncodedString(),
                mimeType: mimeType,
                timeZone: timeZone,
                intent: "plans"
            )
            guard started == generation else { return }
            if response.plans?.isEmpty != false && response.transcript?.isEmpty != false {
                errorMessage = "Не удалось разобрать запись. Попробуй ещё раз."
                return
            }
            handleTranscribeResult(transcript: response.transcript, plans: response.plans, intent: "plans")
        } catch let err as APIError {
            guard started == generation else { return }
            handleAPIError(err)
        } catch {
            guard started == generation else { return }
            errorMessage = error.localizedDescription
        }
    }

    public func handleTranscribeResult(transcript: String?, plans: [PlanItem]?, intent: String) {
        if let plans = plans, !plans.isEmpty {
            setDraftPlans(plans)
        } else if let t = transcript, !t.isEmpty {
            if intent == "plans" {
                Task {
                    await parseText(t)
                }
            } else if var draft = activeDraft {
                let prev = draft.title
                draft.title = prev.isEmpty ? t : "\(prev) \(t)"
                updateDraft(draft)
            }
        }
    }

    /// Only drafts the server confirms leave the list; a refused draft stays for correction.
    @discardableResult
    public func saveDrafts(keepConflicts: Bool = false) async -> Bool {
        guard !draftPlans.isEmpty else { return true }
        guard !isSaving else { return false }
        // A task switched to an event, or a draft from the server, may still lack the 60 min the editor shows.
        let filled = draftPlans.map(Self.withDefaultDuration)
        if filled != draftPlans { draftPlans = filled }
        for draft in draftPlans {
            let validationErrors = PlanDomain.validatePlan(draft)
            if !validationErrors.isEmpty {
                errorMessage = "«\(draft.title)»: " + validationErrors.joined(separator: " ")
                return false
            }
        }

        let started = generation
        isSaving = true
        errorMessage = nil
        defer { if started == generation { isSaving = false } }

        do {
            let response = try await PlanAPI.savePlans(
                client: client,
                plans: draftPlans,
                confirmed: true,
                keepConflicts: keepConflicts
            )
            guard started == generation else { return false }
            let results = response.results ?? []
            let savedIds = Set(results.filter { $0.status == "saved" }.compactMap(\.id))
            let refused = results.filter { $0.status != "saved" }

            draftPlans.removeAll { savedIds.contains($0.id) }
            editingPlanId = draftPlans.first?.id
            conflictedDraftIds = Set(refused.filter { $0.message == PlanAPI.conflictMessage }.compactMap(\.id))
            if let all = response.plans {
                plans = all
                onPlansChanged(all)
            }
            await loadCalendar()

            if !refused.isEmpty {
                errorMessage = refused.compactMap(\.message).joined(separator: " ")
                return false
            }
            return true
        } catch let err as APIError {
            guard started == generation else { return false }
            handleAPIError(err)
            return false
        } catch {
            guard started == generation else { return false }
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// False: the server refused and the tick was rolled back.
    @discardableResult
    public func toggleTaskCompletion(id: String, completed: Bool) async -> Bool {
        let started = generation
        pendingTaskIds.insert(id)
        plans = PlanDomain.setPlanCompletion(plans: plans, id: id, completed: completed)
        defer { pendingTaskIds.remove(id) }

        do {
            let updated = try await PlanAPI.completePlan(client: client, id: id, completed: completed)
            guard started == generation else { return false }
            if let updated, let idx = plans.firstIndex(where: { $0.id == updated.id }) {
                plans[idx] = updated
            }
            onPlansChanged(plans)
            return true
        } catch let err as APIError {
            guard started == generation else { return false }
            plans = PlanDomain.setPlanCompletion(plans: plans, id: id, completed: !completed)
            handleAPIError(err)
            return false
        } catch {
            guard started == generation else { return false }
            plans = PlanDomain.setPlanCompletion(plans: plans, id: id, completed: !completed)
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// «Перенести незакрытое на завтра»: сохраняет задачи с датой +1 день. Возвращает false при отказе сервера.
    @discardableResult
    public func moveOpenToTomorrow(_ ids: [String]) async -> Bool {
        let moved = PlanSummary.movedToNextDay(plans: plans, ids: ids)
        guard !moved.isEmpty else { return true }
        return await savePlans(moved, keepConflicts: true)
    }

    /// Saves these plans past the drafts: moving to tomorrow, the mascot's cards. False: `errorMessage` says why.
    public func savePlans(_ items: [PlanItem], keepConflicts: Bool) async -> Bool {
        let started = generation
        do {
            let response = try await PlanAPI.savePlans(client: client, plans: items, confirmed: true, keepConflicts: keepConflicts)
            guard started == generation else { return false }
            let refused = (response.results ?? []).filter { $0.status != "saved" }
            if let all = response.plans {
                plans = all
                onPlansChanged(all)
            }
            if !refused.isEmpty {
                errorMessage = refused.compactMap(\.message).joined(separator: " ")
                return false
            }
            return true
        } catch let err as APIError {
            guard started == generation else { return false }
            handleAPIError(err)
            return false
        } catch {
            guard started == generation else { return false }
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func exportPlanToGoogle(_ item: PlanItem) async {
        let started = generation
        googlePendingId = item.id
        defer { if started == generation { googlePendingId = nil } }

        do {
            let updated = try await PlanAPI.exportToGoogle(client: client, plan: item)
            guard started == generation else { return }
            if let updated, let idx = plans.firstIndex(where: { $0.id == updated.id }) {
                plans[idx] = updated
            }
            onPlansChanged(plans)
            await loadCalendar()
        } catch let err as APIError {
            guard started == generation else { return }
            handleAPIError(err)
        } catch {
            guard started == generation else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// The row waits for the server; then the plan leaves every list together with its alarms, reminders and Google event.
    public func deletePlan(_ item: PlanItem) async {
        guard let message = await changeTrash(.delete, id: item.id) else { return }
        // An open edit of it would save it back, and the calendar read earlier still holds its event.
        removeDraft(id: item.id)
        if let event = item.googleEventId {
            remoteEvents.removeAll { $0.googleEventId == event }
            upcomingEvents.removeAll { $0.googleEventId == event }
        }
        UndoCenter.shared.show(message) { [weak self] in
            Task { await self?.restorePlan(id: item.id) }
        }
        await loadDeletedPlans()
    }

    @discardableResult
    public func restorePlan(id: String) async -> Bool {
        guard await changeTrash(.restore, id: id) != nil else { return false }
        deletedPlans.removeAll { $0.plan.id == id }
        // Reading the plans again also puts its event back into Google Calendar.
        await reload()
        return true
    }

    @discardableResult
    public func purgePlan(id: String) async -> Bool {
        guard await changeTrash(.purge, id: id) != nil else { return false }
        deletedPlans.removeAll { $0.plan.id == id }
        return true
    }

    /// Without a connection the list simply stays as it was.
    public func loadDeletedPlans() async {
        let started = generation
        guard let items = try? await PlanAPI.getDeletedPlans(client: client, days: RecentlyDeleted.keepDays),
              started == generation else { return }
        deletedPlans = items
    }

    /// The server's message, or nil when it refused (the reason is in `errorMessage`).
    private func changeTrash(_ action: PlanTrashRequest.Action, id: String) async -> String? {
        guard !pendingTaskIds.contains(id) else { return nil }
        let started = generation
        pendingTaskIds.insert(id)
        errorMessage = nil
        defer { pendingTaskIds.remove(id) }
        do {
            let response = try await PlanAPI.trashPlan(client: client, action: action, id: id)
            guard started == generation else { return nil }
            if action != .purge {
                plans = response.plans
                onPlansChanged(response.plans)
            }
            return response.message
        } catch let err as APIError {
            guard started == generation else { return nil }
            handleAPIError(err)
        } catch {
            guard started == generation else { return nil }
            errorMessage = error.localizedDescription
        }
        return nil
    }

    /// Creates, changes or removes an alarm schedule. Returns a message when the server refuses.
    public func mutateAlarm(_ request: AlarmMutationRequest) async -> String? {
        let started = generation
        do {
            let updated = try await PlanAPI.mutateAlarm(client: client, request: request)
            guard started == generation else { return nil }
            plans = updated
            onPlansChanged(updated)
            return nil
        } catch let err as APIError {
            guard started == generation else { return nil }
            if case .unauthorized = err {
                handleAPIError(err)
                return nil
            }
            return err.localizedDescription
        } catch {
            guard started == generation else { return nil }
            return error.localizedDescription
        }
    }

    /// A save whose reply was lost may still have reached the server. An unchanged draft that is
    /// already stored leaves the list; an edited one gets a new id, because the server refuses a
    /// changed plan under an id it already holds.
    private func reconcileDraftsWithSaved() {
        guard !draftPlans.isEmpty else { return }
        let stored = Dictionary(plans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var changed = false
        var next: [PlanItem] = []
        for draft in draftPlans {
            // An open edit of a saved plan (it carries savedAt) leaves only on a confirmed save; a reload
            // landing while the editor is open must not drop it as «unchanged» or the sheet closes under the user.
            guard let saved = stored[draft.id], draft.savedAt == nil else { next.append(draft); continue }
            changed = true
            if Self.sameContent(saved, draft) {
                conflictedDraftIds.remove(draft.id)
                continue
            }
            var renamed = draft
            renamed.id = UUID().uuidString
            if editingPlanId == draft.id { editingPlanId = renamed.id }
            if conflictedDraftIds.remove(draft.id) != nil { conflictedDraftIds.insert(renamed.id) }
            next.append(renamed)
        }
        guard changed else { return }
        draftPlans = next
        if let editing = editingPlanId, !next.contains(where: { $0.id == editing }) {
            editingPlanId = next.first?.id
        }
    }

    /// The editor shows 60 min for an event without a duration; the saved plan must carry the same value.
    static func withDefaultDuration(_ plan: PlanItem) -> PlanItem {
        guard plan.kind == "event", plan.durationMinutes == nil else { return plan }
        var filled = plan
        filled.durationMinutes = 60
        return filled
    }

    /// Mirrors the server's sameness check for the fields a person can edit.
    static func sameContent(_ a: PlanItem, _ b: PlanItem) -> Bool {
        func offsets(_ p: PlanItem) -> [Int] { ((try? PlanDomain.getReminderOffsets(plan: p)) ?? []).sorted() }
        return a.title == b.title && a.kind == b.kind && a.date == b.date && a.time == b.time
            && a.durationMinutes == b.durationMinutes && offsets(a) == offsets(b)
    }

    private func handleAPIError(_ err: APIError) {
        if case .unauthorized = err {
            onUnauthorized()
            return
        }
        errorMessage = err.localizedDescription
    }

    /// Черновики следуют за аккаунтом через зашифрованную коллекцию `settings` (запись `s-plan-drafts`).
    public func attachDrafts(collection: VaultCollection<SettingsPayload>, account: String) {
        detachDrafts()
        let sync = PlanDraftSync(
            collection: collection,
            account: account,
            getDrafts: { [weak self] in self?.draftPlans ?? [] },
            setDrafts: { [weak self] next in
                guard let self else { return }
                self.draftPlans = next
                if let id = self.editingPlanId, next.contains(where: { $0.id == id }) { return }
                self.editingPlanId = next.first?.id
            }
        )
        draftSync = sync
        Task { await sync.start() }
    }

    public func detachDrafts() {
        draftSync?.stop()
        draftSync = nil
    }

    private func saveDraftToDisk() {
        guard let data = try? JSONEncoder().encode(draftPlans) else { return }
        UserDefaults.standard.set(data, forKey: draftPersistenceKey)
    }

    private func loadDraftFromDisk() {
        guard let data = UserDefaults.standard.data(forKey: draftPersistenceKey),
              let loaded = try? JSONDecoder().decode([PlanItem].self, from: data) else { return }
        draftPlans = loaded
        editingPlanId = loaded.first?.id
    }
}

// MARK: - «Недавно удалённые»

extension PlanStore: RecentlyDeletedSource {
    private static let itemPrefix = "plan:"

    var deletedItems: [DeletedItem] {
        deletedPlans.compactMap { entry in
            guard let date = PlanSummary.date(isoString: entry.deletedAt) else { return nil }
            return DeletedItem(id: Self.itemPrefix + entry.plan.id, title: "План «\(entry.plan.title)»", section: .plans, deletedAt: date)
        }
    }

    func restoreDeleted(id: String) { change(id, restorePlan) }

    func purgeDeleted(id: String) { change(id, purgePlan) }

    func refreshDeleted() async { await loadDeletedPlans() }

    /// A refusal is shown on «Недавно удалённые», where the tap was made, not on the plans screen.
    private func change(_ itemID: String, _ action: @escaping (String) async -> Bool) {
        Task {
            guard await !action(String(itemID.dropFirst(Self.itemPrefix.count))), let reason = errorMessage else { return }
            RecentlyDeleted.shared.errorMessage = reason
            errorMessage = nil
        }
    }
}
