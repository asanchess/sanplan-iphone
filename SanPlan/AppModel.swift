import Combine
import SwiftUI

/// Owns the feature stores above the tabs, so recordings, drafts and a running workout survive tab switches.
@MainActor
public final class AppModel: ObservableObject {
    public let auth: AuthService
    public let alarms: AlarmCoordinator
    public let plans: PlanStore
    public let recorder: VoiceRecorder
    public let finance: FinanceStore
    public let workouts: WorkoutStore
    public let inputs: InputDrafts
    public let dictation: SpeechDictation
    public let notes: NotesStore
    public let vault: VaultKeySession
    /// Encrypted collections of Money and Training (docs/contracts/DOMAINS.md §3); the sections write on top of them.
    public let financeVault = VaultCollection<FinancePayload>(collection: "finance", policy: .newest, idPrefix: "f")
    public let trainingVault = VaultCollection<WorkoutVaultEntry>(collection: "training", policy: .newest, idPrefix: "t")
    /// Day reviews: free text, so both versions survive a conflict and ReviewStore merges them.
    public let reviewsVault = VaultCollection<ReviewDayRecord>(collection: "reviews", policy: .copy, idPrefix: "r")
    public let habitsVault = VaultCollection<HabitPayload>(collection: "habits", policy: .newest, idPrefix: "h")
    public let goalsVault = VaultCollection<GoalPayload>(collection: "goals", policy: .newest, idPrefix: "g")
    /// Settings shared by every device of the account: plan drafts, rest sound, the first-run tour flag (SettingsPayload.swift).
    public let settingsVault = VaultCollection<SettingsPayload>(collection: "settings", policy: .newest, idPrefix: "s")
    public let appSettings = AppSettingsStore()
    /// Day and week reviews; shared by «Сегодня» and the spheres screen in Plans.
    public let reviews = ReviewStore()
    /// Polls the server's change counters while the app is in front, so another device's edits arrive within seconds.
    public let liveSync: VaultLiveSync
    private var planSoundWatcher: PlanSoundWatcher?
    private var workoutDaysWatcher: AnyCancellable?
    private var widgetTapWatcher: AnyCancellable?

    /// One for the app and for Siri, which may start the app without any screen.
    public static let shared = AppModel()

    public init() {
        let auth = AuthService(client: APIClient())
        let alarms = AlarmCoordinator()
        self.auth = auth
        self.alarms = alarms
        self.plans = PlanStore(
            client: auth.client,
            onUnauthorized: { auth.signedOutLocally() },
            onPlansChanged: { plans in
                Task { await alarms.syncAlarms(plans: plans.map { $0.toNativePlan() }) }
            }
        )
        self.recorder = VoiceRecorder()
        // Money is loaded once the account is known; debug screenshots use the phone's shared file.
        #if DEBUG
        let screenshots = ProcessInfo.processInfo.arguments.contains("--screenshot-signed-in")
        #else
        let screenshots = false
        #endif
        self.finance = FinanceStore(owner: screenshots ? .device : .none)
        self.workouts = WorkoutStore.shared
        // Screenshots run signed in without an account, so their workouts live in the phone's shared folder too.
        if screenshots { WorkoutStore.shared.switchOwner(to: .device) }
        // Habits read the neighbours only through their day summaries (docs/contracts/DOMAINS.md §2).
        let finance = self.finance
        HabitStore.shared.context = HabitContext(
            trainingDay: { day in HabitTrainingDay(completed: WorkoutStore.shared.daySummary(for: day).completed) },
            financeDay: { day in
                let s = finance.daySummary(for: day)
                return HabitFinanceDay(spent: Int(s.spent), byCategory: s.byCategory.mapValues { Int($0) })
            }
        )
        if screenshots { HabitStore.shared.switchOwner(to: .device) }
        // Goals read the other sections only through their summaries (docs/contracts/DOMAINS.md §2).
        GoalStore.shared.context = GoalContext(
            savedAmount: { id in finance.savingsGoals.first(where: { $0.id == id }).map { Int($0.saved) } },
            trainingCompleted: { from, to in WorkoutStore.shared.periodSummary(from: from, to: to).completed },
            bestWeight: { exercise in WorkoutStore.shared.bestWeight(exercise: exercise) },
            habitCompletion: { id, from, to in
                let habits = HabitStore.shared
                guard let habit = habits.habits.first(where: { $0.id == id }) else { return nil }
                return HabitEngine.completion(habit, from: from, to: to, marks: habits.marks[id] ?? [:], context: habits.context)
            },
            spending: { from, to in
                let period = finance.periodSummary(from: from, to: to)
                guard period.count > 0 else { return nil }
                let top = period.byCategory.max { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }
                return (total: Int(period.spent), topCategory: top?.key, topAmount: Int(top?.value ?? 0))
            }
        )
        if screenshots { GoalStore.shared.switchOwner(to: .device) }
        ReviewNotifications.shared.install()
        let inputs = InputDrafts()
        self.inputs = inputs
        self.dictation = SpeechDictation(drafts: inputs)
        WorkoutLiveActivityController.shared.attach(to: WorkoutStore.shared)
        let vault = VaultKeySession()
        self.vault = vault
        if screenshots {
            // Screenshots: a throwaway key and a temporary folder, nothing reaches the account's notes.
            let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ARNA-screenshots", isDirectory: true)
            try? FileManager.default.removeItem(at: folder)
            self.notes = NotesStore(baseDirectory: folder)
        } else {
            self.notes = NotesStore()
        }
        let notes = self.notes
        notes.onUnauthorized = { auth.signedOutLocally() }
        let client = auth.client
        let live = VaultLiveSync(
            stamps: { try await HTTPVaultTransport(client: client).stamps() },
            canPoll: { [weak vault] in
                guard let vault, case .signedIn = auth.phase else { return false }
                return vault.phase == .ready
            },
            onPlansMoved: { [plans = self.plans] in Task { await plans.reload() } }
        )
        self.liveSync = live
        for target in [notes, self.financeVault, self.trainingVault, self.reviewsVault, self.habitsVault, self.goalsVault, self.settingsVault] as [any VaultSyncable] {
            live.register(target)
        }
        // The reminder time was changed on another device: the local notification follows it.
        self.reviews.onReminderChanged = { settings in Task { await ReviewReminder.apply(settings) } }
        vault.onReady = { [weak vault] in
            guard let vault, let account = vault.account, let key = vault.dataKey else { return }
            notes.attach(account: account, key: key, transport: HTTPVaultTransport(client: auth.client))
            // After accountSignedIn has switched money and workouts to this account's folder.
            Task { @MainActor [weak self] in
                guard let self, self.vault.account == account, self.vault.dataKey != nil else { return }
                self.financeVault.attach(account: account, key: key, transport: HTTPVaultTransport(client: auth.client))
                self.trainingVault.attach(account: account, key: key, transport: HTTPVaultTransport(client: auth.client))
                self.reviewsVault.attach(account: account, key: key, transport: HTTPVaultTransport(client: auth.client))
                self.habitsVault.attach(account: account, key: key, transport: HTTPVaultTransport(client: auth.client))
                HabitStore.shared.attach(collection: self.habitsVault)
                self.goalsVault.attach(account: account, key: key, transport: HTTPVaultTransport(client: auth.client))
                GoalStore.shared.attach(collection: self.goalsVault)
                self.settingsVault.attach(account: account, key: key, transport: HTTPVaultTransport(client: auth.client))
                self.plans.attachDrafts(collection: self.settingsVault, account: account)
                self.appSettings.setCollection(self.settingsVault)
                AlertSoundSettings.shared.attach(collection: self.settingsVault)
                ProfileNameStore.shared.attach(collection: self.settingsVault)
                IconStore.shared.attach(collection: self.settingsVault)
                self.finance.attach(collection: self.financeVault)
                self.workouts.attachVault(self.trainingVault, account: account)
            }
        }
        let planStore = self.plans
        let resync = PlanAlarmResync(alarms: alarms, plansLoaded: { planStore.hasLoadedPlans }, plans: { planStore.plans.map { $0.toNativePlan() } })
        planSoundWatcher = PlanSoundWatcher { Task { await resync.soundChanged() } }
        // The workout reminder follows the program's training days and re-syncs the alarms on any change.
        WorkoutReminderSettings.shared.onChange = { Task { await resync.soundChanged() } }
        workoutDaysWatcher = workouts.$training
            .map { ($0 ?? WorkoutProgram.empty()).days.map(\.weekday) }
            .removeDuplicates()
            .sink { days in MainActor.assumeIsolated { WorkoutReminderSettings.shared.setDays(days) } }
        // The habits come from the cloud a moment after the start; the marks made in the widget wait for them.
        widgetTapWatcher = HabitStore.shared.$habits.map(\.isEmpty).removeDuplicates().filter { !$0 }
            .receive(on: DispatchQueue.main)
            .sink { _ in MainActor.assumeIsolated { WidgetBridge.takeTaps() } }
        // Midnight, a new time zone or a clock change: «сегодня» moves on even if the app never left the screen.
        for name in [UIApplication.significantTimeChangeNotification, Notification.Name.NSCalendarDayChanged] {
            _ = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.checkDay() }
            }
        }
        #if DEBUG
        if screenshots { seedScreenshotNotes() }
        #endif
    }

    /// Today's "yyyy-MM-dd"; RootView hands it to every tab as `\.dayKey`.
    @Published public private(set) var today: String = PlanDomain.today()

    /// Moves «сегодня» on. Plans follow only if they were showing the old today.
    public func checkDay() {
        let now = PlanDomain.today()
        guard now != today else { return }
        let old = today
        today = now
        plans.dayTurned(from: old, to: now)
    }

    #if DEBUG
    /// Debug screenshots only: made-up notes under a throwaway key, never synced.
    private func seedScreenshotNotes() {
        vault.useEphemeralKeyForScreenshots()
        guard let key = vault.dataKey else { return }
        notes.attach(account: "screenshots", key: key, transport: nil)
        notes.create(text: "Купить домой\n- [x] молоко\n- [ ] хлеб\n- [ ] яблоки", pinned: true)
        notes.create(text: "Идея для подарка маме: тёплый плед и книга про сад")
        notes.create(text: "Позвонить в автосервис в пятницу в 10:00")
        notes.create(text: "Посмотреть на выходных «Сталкера» Тарковского")
    }
    #endif

    /// Plans, money and workouts belong to the signed-in account and must not show after sign-out. Money and workouts
    /// stay saved in that account's own folder on the phone and come back on its next sign-in.
    public func clearAccountData() {
        recorder.cancel()
        if dictation.isListening(to: .plans) || dictation.isListening(to: .money) || dictation.isListening(to: .notes) { dictation.stop() }
        inputs.clear(.plans)
        inputs.clear(.money)
        inputs.clear(.notes)
        if dictation.isListening(to: .review) { dictation.stop() }
        inputs.clear(.review)
        notes.detach()
        detachCollections()
        vault.reset()
        liveSync.reset()
        plans.resetForSignOut()
        finance.switchOwner(to: .none)
        workouts.switchOwner(to: .none)
        HabitStore.shared.switchOwner(to: .none)
        GoalStore.shared.switchOwner(to: .none)
        // The 21:00 review reminder belongs to the account that set it.
        ReviewReminder.cancel()
        WidgetBridge.clear()
    }

    /// Loads the money and workouts of the account that just signed in. A different account never sees the previous one's draft.
    public func accountSignedIn(email: String) {
        plans.openCache(account: email)
        if vault.account != email {
            // Another account's unsaved note draft and decrypted notes must not carry over.
            if vault.account != nil {
                if dictation.isListening(to: .notes) { dictation.stop() }
                inputs.clear(.notes)
            }
            notes.detach()
            detachCollections()
            vault.attach(account: email, transport: HTTPVaultTransport(client: auth.client))
            // The server's key wins over the cached one: ask on every start.
            Task { await vault.check() }
        }
        liveSync.start()
        let next = FinanceStore.Owner.account(email)
        workouts.switchOwner(to: next)
        HabitStore.shared.switchOwner(to: next)
        GoalStore.shared.switchOwner(to: next)
        guard finance.owner != next else { return }
        if case .account = finance.owner {
            if dictation.isListening(to: .money) { dictation.stop() }
            inputs.clear(.money)
        }
        finance.switchOwner(to: next)
    }

    /// Money and workouts go back to their local files; nothing decrypted stays in memory.
    private func detachCollections() {
        finance.detach()
        workouts.detachVault()
        financeVault.detach()
        trainingVault.detach()
        reviewsVault.detach()
        HabitStore.shared.detach()
        habitsVault.detach()
        GoalStore.shared.detach()
        goalsVault.detach()
        plans.detachDrafts()
        appSettings.setCollection(nil)
        AlertSoundSettings.shared.detach()
        ProfileNameStore.shared.detach()
        IconStore.shared.detach()
        settingsVault.detach()
    }

    /// Days with a real action in every section (DOMAINS.md §2), for the app streak; habit marks are added by HabitStore.
    public var streakSources: [StreakEngine.ActivitySource] {
        let plans = plans, finance = finance, workouts = workouts, notes = notes, reviews = reviewsVault
        return [
            { from, to in plans.activityDays(from: from, to: to) },
            { from, to in finance.activityDays(from: from, to: to) },
            { from, to in workouts.activityDays(from: from, to: to) },
            { from, to in notes.activityDays(from: from, to: to) },
            { from, to in reviews.items.compactMap { $0.data?.day }.filter { $0 >= from && $0 <= to } }
        ]
    }

    /// The app streak shown on Today and in Plans.
    public func appStreak(today: String) -> StreakState {
        HabitStore.shared.appStreak(today: today, sources: streakSources)
    }

    public func launched() async {
        await alarms.reconcileWithSystem()
    }

    /// The app left the foreground: no polling until it is back.
    public func becameInactive() {
        liveSync.stop()
        WidgetBridge.publish(plans: plans)
    }

    public func becameActive() {
        checkDay()
        WidgetBridge.takeTaps()
        finance.reloadIfUnavailable()
        finance.retryMoveIfNeeded()
        finance.takeInBankFeed(today: FinanceText.today())
        workouts.reloadIfUnavailable()
        workouts.reconcileClock()
        if case .signedIn = auth.phase {
            Task { await plans.reload() }
            Task { await vault.check() }
            liveSync.start()
            notes.syncNow()
            // Another device may have changed money, workouts, reviews or habits while ARNA was in the background.
            financeVault.syncNow()
            trainingVault.syncNow()
            reviewsVault.syncNow()
            habitsVault.syncNow()
            goalsVault.syncNow()
            settingsVault.syncNow()
        }
    }
}
