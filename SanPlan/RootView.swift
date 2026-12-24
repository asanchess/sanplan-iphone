import SwiftUI
import UIKit

/// Raw values stay fixed for `--screenshot-tab` and UI tests; tabs show in the order of `mainTabsView`.
public enum MainTab: Int, CaseIterable, Identifiable, Sendable {
    case today = 0
    case money = 1
    case plans = 2
    case workout = 3
    case notes = 4

    public var id: Int { rawValue }

    public var title: String {
        switch self {
        case .today: return "Сегодня"
        case .money: return "Деньги"
        case .plans: return "Планы"
        case .workout: return "Тренировка"
        case .notes: return "Заметки"
        }
    }

    public var icon: String {
        switch self {
        case .today: return "sun.max"
        case .money: return "creditcard"
        case .plans: return "calendar"
        case .workout: return "figure.run"
        case .notes: return "note.text"
        }
    }
}

public struct RootView: View {
    @ObservedObject var model: AppModel
    @EnvironmentObject private var authService: AuthService
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedTab: MainTab = .today
    @State private var starterSuggestions: [SectionStarter.Suggestion] = []
    @State private var goalsRequest = 0
    @State private var habitsRequest = 0
    @ObservedObject private var tour = TourCenter.shared
    @ObservedObject private var sections = SectionSettings.shared
    @State private var showSettingsSheet: Bool = false
    @State private var fullAlarmText: String? = nil
    @State private var showCapture = false
    /// «Планы» / «Деньги» whose own input field the «+» has opened.
    @State private var openField: MainTab? = nil
    @State private var showProgress = false
    @State private var calendar: CalendarStart? = nil
    @State private var bobikShot: BobikShot? = nil
    @State private var headerShortcuts = KeptShortcuts()
    @State private var keyboardVisible = false
    @State private var tabBarHeight: CGFloat = 0
    /// The home indicator's strip; the bar reaches into it, as the system's own does.
    @State private var safeBottom: CGFloat = 34
    @State private var mounted: Set<MainTab> = []
    /// The start: the hero alone for one frame, then the sections are built behind it, then it leaves.
    @State private var built = false
    @State private var starting = true
    @ObservedObject private var undoCenter = UndoCenter.shared
    @ObservedObject private var reviewNotifications = ReviewNotifications.shared

    private var isScreenshotSignedInMode: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("--screenshot-signed-in")
        #else
        return false
        #endif
    }

    private var screenshotTab: MainTab? {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--screenshot-tab"), index + 1 < arguments.count else { return nil }
        return Int(arguments[index + 1]).flatMap(MainTab.init(rawValue:))
        #else
        return nil
        #endif
    }

    public var body: some View {
        Group {
            if isScreenshotSignedInMode {
                mainTabsView
            } else {
                switch authService.phase {
                case .signedOut:
                    LoginView()
                case .signedIn where built:
                    mainTabsView
                case .checking, .signedIn:
                    DS.Colors.canvas.ignoresSafeArea()
                }
            }
        }
        .overlay {
            if starting && !isScreenshotSignedInMode || ScreenshotRoute.is("start") {
                StartScreen().transition(.opacity.combined(with: .scale(scale: 1.06)))
            }
            if ScreenshotRoute.is("icons") {
                IconPickerSheet(owner: .plan("demo"), auto: ("phone", DS.Colors.lilac)).environment(\.sectionAccent, MainTab.plans.accent)
            }
        }
        .task(id: authService.phase) {
            guard starting, authService.phase != .checking else { return }
            built = true
            // Returns once the main thread is free again, that is, after the first section has been laid out.
            try? await Task.sleep(for: .milliseconds(60))
            // The other sections are built here, one by one, behind the hero: built later, each of them held up
            // a scroll or a section change in the first seconds.
            if case .signedIn = authService.phase {
                for tab in MainTab.ordered where sections.isOn(tab) && !mounted.contains(tab) {
                    mounted.insert(tab)
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
            withAnimation(DS.Motion.page) { starting = false }
        }
        .sheet(isPresented: $showSettingsSheet) {
            SettingsView(onOpenProgress: {
                showSettingsSheet = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showProgress = true }
            }, onClose: { showSettingsSheet = false }, plans: model.plans)
        }
        .sheet(item: $bobikShot) { shot in
            BobikReportSheet(shot: shot, client: authService.client)
        }
        .onReceive(NotificationCenter.default.publisher(for: .bobikShake)) { _ in
            guard authService.isOwner, case .signedIn = authService.phase else { return }
            openBobik()
        }
        .alert("Будильник", isPresented: Binding(
            get: { fullAlarmText != nil },
            set: { if !$0 { fullAlarmText = nil } }
        )) {
            Button("Закрыть", role: .cancel) {}
        } message: {
            Text(fullAlarmText ?? "")
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("SanPlan_ReadFullAlarm"))) { _ in
            openPendingAlarmText()
        }
        .task {
            #if DEBUG
            if isScreenshotSignedInMode { sections.applyLaunchArguments(ProcessInfo.processInfo.arguments) }
            #endif
            if let tab = screenshotTab, sections.isOn(tab) { selectedTab = tab }
            // Round 6: sheets that a screenshot route opens straight away (sections handle their own sub-screens).
            if ScreenshotRoute.is("progress") { showProgress = true }
            if ScreenshotRoute.is("calendar") { calendar = CalendarStart() }
            if let screen = ScreenshotRoute.screen, screen.hasPrefix("profile") { showSettingsSheet = true }
            RecentlyDeleted.shared.register(HabitStore.shared)
            RecentlyDeleted.shared.register(GoalStore.shared)
            RecentlyDeleted.shared.register(model.notes)
            RecentlyDeleted.shared.register(model.plans)
            seedScreenshotWorkout()
            openPendingAlarmText()
            #if DEBUG
            if ScreenshotRoute.runsSections { await runSections() }
            #endif
            if !isScreenshotSignedInMode {
                await authService.loadStatus()
                await model.launched()
            }
        }
        .onChange(of: authService.phase, initial: true) { _, phase in
            guard !isScreenshotSignedInMode else { return }
            switch phase {
            case .signedOut:
                showSettingsSheet = false
                showProgress = false
                calendar = nil
                showCapture = false
                bobikShot = nil
                mounted = []
                undoCenter.dismiss()
                selectedTab = .today
                model.clearAccountData()
                sections.detach()
                tour.end()
            case .signedIn(let email):
                model.accountSignedIn(email: email)
                let process = ProcessInfo.processInfo
                // UI tests sign in without a person to answer «Что ведём?»: only `--sections-choice` asks there.
                let ask = !TourLaunch.isTestRun(arguments: process.arguments, environment: process.environment)
                    || process.arguments.contains(SectionSettings.choiceArgument)
                sections.attach(email: email, ask: ask)
                if !sections.isOn(selectedTab) { selectedTab = .today }
            case .checking:
                break
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && !isScreenshotSignedInMode { model.becameActive() }
            if phase == .background { model.becameInactive() }
        }
    }

    /// Debug screenshots only: an in-memory workout in the phase named after the flag. Saved only if a later command runs.
    private func seedScreenshotWorkout() {
        #if DEBUG
        guard isScreenshotSignedInMode else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--screenshot-workout-history") {
            seedScreenshotHistory(now: now)
        }
        guard arguments.contains("--screenshot-active-workout") else {
            // A workout left by the run before would stand in front of the made-up day.
            if ScreenshotRoute.demoData { model.workouts.activeSession = nil }
            return
        }
        var bench = (try? WorkoutSessionEdit.newExercise(name: "Жим лёжа", sets: 4, reps: 8, restSeconds: 90, restAfterExercise: 90, weightKg: 62.5))
            ?? SessionExercise(name: "Жим лёжа", rests: [90, 90, 90, 90])
        bench.lastTime = [SetLog(done: true, weightKg: 60, reps: 8), SetLog(done: true, weightKg: 60, reps: 8),
                          SetLog(done: true, weightKg: 60, reps: 8), SetLog(done: true, weightKg: 60, reps: 8)]
        bench.progressed = true
        let row = (try? WorkoutSessionEdit.newExercise(name: "Тяга в наклоне", sets: 3, reps: 10, restSeconds: 90, restAfterExercise: 90, weightKg: 50))
            ?? SessionExercise(name: "Тяга в наклоне", rests: [90, 90, 90])
        let exercises = [bench, row]
        let flag = arguments.firstIndex(of: "--screenshot-active-workout")!
        let phase = flag + 1 < arguments.count ? arguments[flag + 1] : "working"
        guard let created = try? WorkoutDomain.createWorkout(exercises: exercises, now: now - 10_000) else { return }
        var session: WorkoutSessionState? = created
        switch phase {
        case "preparing":
            break
        case "alerting":
            // A 90 s rest that ran out 5 s ago.
            session = (try? WorkoutDomain.createWorkout(exercises: exercises, now: now - 100_000))
                .flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .startRest(), now: now - 95_000) }
                .flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .tick(), now: now) }
        case "resting":
            // 56 s of a 90 s rest are left.
            session = (try? WorkoutDomain.createWorkout(exercises: exercises, now: now - 80_000))
                .flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .startRest(), now: now - 34_000) }
        case "complete":
            // Forty minutes, every set done.
            session = try? WorkoutDomain.createWorkout(exercises: exercises, now: now - 2_400_000)
            for minute in 1...6 {
                let start = now - 2_400_000 + Int64(minute) * 300_000
                session = session.flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .startRest(), now: start) }
                    .flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .skipRest(), now: start + 60_000) }
            }
            session = session.flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .finishSet(), now: now) }
        case "last":
            // The only set of a one-exercise workout: nothing follows it.
            session = (try? WorkoutDomain.createWorkout(exercises: [SessionExercise(name: "Тяга в наклоне", rests: [90])], now: now - 10_000))
                .flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .startNow(), now: now - 9_000) }
        case "timed":
            // The second plank of three, 38 s of the minute held; a run is next.
            let plank = SessionExercise(name: "Планка · 1:00", rests: [45, 45, 60], title: "Планка", kind: .time, targetSec: 60)
            let run = SessionExercise(name: "Бег · 20:00", rests: [60], title: "Бег", kind: .cardio, targetSec: 1200)
            session = (try? WorkoutDomain.createWorkout(exercises: [plank, run], now: now - 200_000))
                .flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .startTimer(), now: now - 160_000) }
                .flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .startRest(), now: now - 98_000) }
                .flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .skipRest(), now: now - 40_000) }
                .flatMap { try? WorkoutDomain.workoutCommand(state: $0, command: .startTimer(), now: now - 38_000) }
        default:
            session = try? WorkoutDomain.workoutCommand(state: created, command: .startNow(), now: now - 9_000)
        }
        model.workouts.activeSession = session
        #endif
    }

    #if DEBUG
    /// Cloud measurement: every section three times over; the meter's numbers go to the log.
    private func runSections() async {
        // All five sections are built by then.
        try? await Task.sleep(for: .seconds(8))
        RedrawCount.start()
        for round in 1...3 {
            for tab in MainTab.ordered where tab != selectedTab {
                FrameMeter.shared.start(touched: Date())
                selectedTab = tab
                try? await Task.sleep(for: .seconds(1.6))
                if let run = FrameMeter.shared.runs.last { fputs("\(round) \(tab) \(run)\n  drawn \(RedrawCount.take())\n", stderr) }
            }
        }
        // Then the windows: the first opening builds everything, the second is the usual one.
        let windows: [(MainTab, String)] = [(.today, "plus"), (.today, "profile"), (.today, "progress"), (.today, "calendar"), (.plans, "alarms"), (.money, "spending"),
                                            (.money, "account"), (.workout, "builder"), (.notes, "note")]
        func post(_ name: String, _ open: Bool) {
            NotificationCenter.default.post(name: .measuredWindow, object: name, userInfo: ["open": open])
        }
        for round in 1...2 {
            for (tab, name) in windows {
                selectedTab = tab
                try? await Task.sleep(for: .seconds(1.2))
                _ = RedrawCount.take()
                FrameMeter.shared.start(touched: Date())
                post(name, true)
                try? await Task.sleep(for: .seconds(1.6))
                if let run = FrameMeter.shared.runs.last { fputs("\(round) window \(name) \(run)\n  drawn \(RedrawCount.take())\n", stderr) }
                post(name, false)
                try? await Task.sleep(for: .seconds(1))
            }
        }
        fputs("windows done\n", stderr)
    }

    /// Debug screenshots only: a few weeks of made-up workouts for the history screen.
    private func seedScreenshotHistory(now: Int64) {
        // Fixed ids, so a later run replaces them instead of adding more; workouts left by UI tests stay beside them.
        let day: Int64 = 86_400_000
        for offset in [1, 3, 6, 8, 10, 13, 15, 17, 20, 22, 27, 29] {
            let start = now - Int64(offset) * day - 3_600_000
            let sets = (0..<4).map { WorkoutRecordSet(done: $0 < 4 - offset % 2, weightKg: 60 - Double(offset / 7) * 2.5, reps: 8) }
            let record = WorkoutRecord(
                id: "screenshot-\(offset)",
                startedAt: start,
                endedAt: start + Int64(48 + offset % 5 * 4) * 60_000,
                weekday: WorkoutProgram.weekday(of: WorkoutHistory.date(start)),
                title: offset % 2 == 0 ? "Верх" : "Ноги",
                exercises: [
                    WorkoutRecordExercise(name: "Жим лёжа", targetReps: 8, sets: sets),
                    WorkoutRecordExercise(name: "Подтягивания", bodyweight: true, targetReps: 10,
                                          sets: Array(repeating: WorkoutRecordSet(done: true, reps: 10), count: 3))
                ]
            )
            model.workouts.saveRecord(record, now: now)
        }
        model.workouts.dismissUndo(model.workouts.undoOffer?.id ?? UUID())
    }
    #endif

    /// A long plan title does not fit on the alarm screen, so the alarm's button opens it here.
    private func openPendingAlarmText() {
        guard let text = UserDefaults.standard.string(forKey: "SanPlan_AlarmDetailText"), !text.isEmpty else { return }
        UserDefaults.standard.removeObject(forKey: "SanPlan_AlarmDetailText")
        fullAlarmText = text
    }

    /// Owner-only: the screenshot is taken first, then the sheet opens; ignored while another sheet is up.
    private func openBobik() {
        guard bobikShot == nil, !showSettingsSheet, !showProgress, calendar == nil, !showCapture,
              let jpeg = BobikCapture.jpeg() else { return }
        bobikShot = BobikShot(jpeg: jpeg, screen: selectedTab.title)
    }

    /// The person's own numbers for the questions the phone answers itself.
    private func askData() -> AskData {
        AskData.current(plans: model.plans, finance: model.finance, workouts: model.workouts)
    }

    /// What the mascot reads and, after a tap on its card, writes. Money is not here.
    private var mascotStores: MascotStores {
        MascotStores(ask: askData, plans: model.plans, workouts: model.workouts, notes: model.notes,
                     habits: HabitStore.shared, goals: GoalStore.shared, icons: IconStore.shared)
    }

    private var mainTabsView: some View {
        ZStack {
            DS.Colors.canvas.ignoresSafeArea()
            ForEach(sections.visibleTabs) { tab in
                if mounted.contains(tab) || tab == selectedTab {
                    TabStage(isActive: tab == selectedTab, side: side(of: tab), keyboard: keyboardVisible) {
                        StableScreen(inputs: inputs(for: tab)) { screen(for: tab) }
                    }
                        .environment(\.sectionTab, tab)
                        .environment(\.sectionAccent, tab.accent)
                        .environment(\.shellBarInset, keyboardVisible && tab == selectedTab ? 0 : tabBarHeight)
                        .environment(\.dayKey, model.today)
                }
            }
        }
        .environment(\.headerShortcuts, headerShortcuts.same(as: HeaderShortcuts(
            openProfile: { showSettingsSheet = true },
            openBobik: authService.isOwner ? { openBobik() } : nil,
            openCalendar: { calendar = CalendarStart(day: $0) }
        )))
        .background(MascotEventWatcher(plans: model.plans, finance: model.finance, workouts: model.workouts, notes: model.notes))
        .overlay {
            GeometryReader { proxy in
                PetLayer(area: proxy.size, tab: selectedTab, covered: showSettingsSheet || showProgress || calendar != nil || showCapture,
                         inputs: model.inputs, dictation: model.dictation, stores: mascotStores)
            }
        }
        .overlay(alignment: .bottom) {
            UndoToast(center: undoCenter)
                // Above the open input field of «Планы» / «Деньги».
                .padding(.bottom, openField == selectedTab ? 84 : 12)
                .animation(DS.Motion.quick, value: undoCenter.offer?.id)
        }
        .overlay { MascotTourOverlay() }
        // «Что ведём?» comes first, once per account; the tour waits for the answer.
        .overlay {
            if sections.needsChoice {
                SectionChoiceScreen { keep in
                    withAnimation(DS.Motion.quick) {
                        sections.choose(keep: keep)
                        let starter = SectionStarter.suggestions(keep: keep)
                        if !starter.isEmpty, !UserDefaults.standard.bool(forKey: SectionStarter.shownKey) {
                            UserDefaults.standard.set(true, forKey: SectionStarter.shownKey)
                            starterSuggestions = starter
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        // Right after «Что ведём?»: a first step per kept section; the tour waits until it is closed.
        .overlay(alignment: .bottom) {
            if !starterSuggestions.isEmpty {
                SectionStarterCard(suggestions: starterSuggestions) { pick in
                    // The person chose where to go: the first-launch tour must not pull them away (the mascot explains a screen on a tap).
                    TourLaunch.markDone(.standard)
                    starterSuggestions = []
                    if let link = pick.link { DeepLinks.shared.open(link) } else { selectedTab = pick.tab }
                } onSkip: {
                    starterSuggestions = []
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        // A section turned off takes its tab away: the person lands on «Сегодня», nothing of it stays mounted.
        .onChange(of: sections.hidden) { _, _ in
            if !sections.isOn(selectedTab) { selectedTab = .today }
            mounted = mounted.filter { sections.isOn($0) }
        }
        // The tour leads: its step picks the tab, and sheets and the keyboard step aside while it runs.
        .onChange(of: tour.step?.section) { _, section in
            if let section { selectedTab = section.tab }
        }
        .onChange(of: tour.isActive) { _, active in
            guard active else { return }
            showProgress = false
            calendar = nil
            showSettingsSheet = false
            showCapture = false
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        .task(id: sections.needsChoice || !starterSuggestions.isEmpty) {
            // First launch: once per device, never in UI tests or screenshots unless `--mascot-tour` asks;
            // and only after «Что ведём?», so the tour shows just the sections the person keeps.
            guard !sections.needsChoice, starterSuggestions.isEmpty else { return }
            let process = ProcessInfo.processInfo
            guard let launch = TourLaunch.decide(arguments: process.arguments, environment: process.environment, defaults: .standard) else { return }
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled, !tour.isActive, !sections.needsChoice, starterSuggestions.isEmpty else { return }
            if !launch.forced { TourLaunch.markDone(.standard) }
            tour.start(launch.kind)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            // Under the window of the «+» the bar stays: it does not jump back in when the window closes.
            if !keyboardVisible || showCapture {
                HStack(spacing: 10) {
                    ArnaTabBar(selection: $selectedTab, tabs: sections.visibleTabs)
                        // Dimmed, not see-through: with opacity the list under the bar showed through the labels.
                        .brightness(tour.isActive ? -0.35 : 0)
                        .saturation(tour.isActive ? 0.3 : 1)
                    if captureAvailable {
                        ArnaPlusButton(accent: selectedTab.accent, hint: plusHint, isOpen: openField == selectedTab, action: plusTapped)
                            .brightness(tour.isActive && tour.step?.target != "shell.capture" ? -0.35 : 0)
                    }
                }
                .padding(.horizontal, DS.Metrics.screenGutter)
                .padding(.top, 6)
                .padding(.bottom, ArnaTabBar.bottomPadding(safeArea: safeBottom))
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tabBarHeight = $0 }
                // The tour picks the tab itself; a stray tap must not take the person away from it.
                .allowsHitTesting(!tour.isActive)
                .animation(.easeInOut(duration: 0.3), value: tour.isActive)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safeBottom = $0 }
        // After a sign-in there is no start screen to build the other sections behind: they are built one by one
        // while the person looks at the first.
        .task {
            try? await Task.sleep(for: .seconds(2.5))
            for tab in MainTab.ordered where sections.isOn(tab) && !mounted.contains(tab) {
                guard !Task.isCancelled else { return }
                mounted.insert(tab)
                try? await Task.sleep(for: .milliseconds(600))
            }
        }
        .onChange(of: selectedTab, initial: true) { _, tab in
            OpenSection.shared.tab = tab
            if !mounted.contains(tab) { mounted.insert(tab) }
            // An unfinished phrase is on screen when the person comes back to it.
            if openField != tab { openField = hasWords(tab) ? tab : nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardVisible = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardVisible = false }
        .tint(DS.Colors.accent)
        .font(DS.Fonts.body)
        .onChange(of: reviewNotifications.dayReviewRequests) { _, _ in selectedTab = .today }
        // Round 6: an exact place asked for by Progress/Today/Summary: switch the tab, close sheets; the section shows the place.
        .onReceive(DeepLinks.shared.$pending) { link in
            guard let link, let tab = MainTab(rawValue: link.tabRawValue), sections.isOn(tab) else { return }
            showProgress = false
            calendar = nil
            showSettingsSheet = false
            selectedTab = tab
            // No section owns these two. After this change is delivered, or the link would be set again behind it.
            guard link == .today || link == .capture else { return }
            if link == .capture { openCapture() }
            Task { DeepLinks.shared.consume() }
        }
        // «Поделиться → A-san» on a bank PDF: the file goes to «Деньги → Операции», which reads it at once.
        // A tap on a widget or on the workout's Live Activity opens its place.
        .onOpenURL { url in
            if let link = DeepLinks.link(for: url) { return DeepLinks.shared.open(link) }
            guard url.isFileURL, StatementInbox.shared.receive(url) else { return }
            DeepLinks.shared.open(.moneyOperations)
        }
        .measuredWindows(["plus": { showCapture = $0 }, "profile": { showSettingsSheet = $0 }, "progress": { showProgress = $0 },
                          "calendar": { calendar = $0 ? CalendarStart() : nil }])
        .sheet(isPresented: $showProgress) {
            ProgressScreen(plans: model.plans, finance: model.finance, workouts: model.workouts, notes: model.notes)
        }
        .sheet(item: $calendar) { start in
            CalendarScreen(plans: model.plans, workouts: model.workouts, streakSources: model.streakSources, day: start.day)
        }
        .sheet(isPresented: $showCapture) {
            CaptureSheet(
                inputs: model.inputs,
                dictation: model.dictation,
                notes: model.notes,
                onMakePlan: makePlan,
                onMakeExpense: makeExpense,
                notesOn: sections.isOn(.notes),
                onSaved: {},
                askData: askData
            )
            // No zoom out of the button: with it the keyboard came half a second later or more.
        }
    }

    private func side(of tab: MainTab) -> CGFloat {
        let order = MainTab.ordered
        return (order.firstIndex(of: tab) ?? 0) < (order.firstIndex(of: selectedTab) ?? 0) ? -1 : 1
    }

    /// Everything a section gets from this view by value; its stores and bindings reach it on their own.
    private func inputs(for tab: MainTab) -> ScreenInputs {
        var inputs = ScreenInputs(tab: tab, hidden: sections.hidden)
        switch tab {
        case .today:
            inputs.requests = [reviewNotifications.dayReviewRequests]
        case .plans:
            inputs.requests = [goalsRequest, habitsRequest]
            inputs.fieldOpen = openField == .plans
            inputs.savings = savingsOptions
            inputs.weeks = model.reviews.weeks
        case .money:
            inputs.fieldOpen = openField == .money
        case .notes, .workout:
            break
        }
        return inputs
    }

    private var savingsOptions: [GoalSavingsOption] {
        model.finance.savingsGoals.map { GoalSavingsOption(id: $0.id, title: $0.title) }
    }

    @ViewBuilder
    private func screen(for tab: MainTab) -> some View {
        switch tab {
        case .today:
            TodayScreen(
                plans: model.plans,
                finance: model.finance,
                workouts: model.workouts,
                onOpenWorkout: { selectedTab = .workout },
                showSettings: $showSettingsSheet,
                notes: model.notes,
                reviewsVault: model.reviewsVault,
                inputs: model.inputs,
                appStreak: { [model] day in model.appStreak(today: day) },
                dictation: model.dictation,
                onOpenGoals: { selectedTab = .plans; goalsRequest += 1 },
                onOpenHabits: { selectedTab = .plans; habitsRequest += 1 },
                reviewRequest: reviewNotifications.dayReviewRequests,
                onAddPlan: {
                    DeepLinks.shared.open(.plansAll)
                    openField = .plans
                },
                review: model.reviews
            )
        case .plans:
            PlanScreen(
                store: model.plans,
                recorder: model.recorder,
                inputs: model.inputs,
                dictation: model.dictation,
                workouts: model.workouts,
                showSettings: $showSettingsSheet,
                onOpenWorkout: { if sections.isOn(.workout) { selectedTab = .workout } },
                streakSources: model.streakSources,
                savingsOptions: savingsOptions,
                weekRatings: model.reviews.weeks,
                goalsRequest: goalsRequest,
                habitsRequest: habitsRequest,
                fieldOpen: openField == .plans,
                setField: { setField(.plans, $0) }
            )
            .keyboardDismissBar()
        case .notes:
            NotesScreen(
                store: model.notes,
                vault: model.vault,
                showSettings: $showSettingsSheet,
                onMakePlan: makePlan,
                onMakeExpense: makeExpense
            )
            .keyboardDismissBar()
        case .money:
            FinanceScreen(store: model.finance, inputs: model.inputs, dictation: model.dictation, vault: model.vault, client: isScreenshotSignedInMode ? nil : model.auth.client, showSettings: $showSettingsSheet, fieldOpen: openField == .money, setField: { setField(.money, $0) })
                .keyboardDismissBar()
        case .workout:
            WorkoutTab(store: model.workouts, showSettings: $showSettingsSheet)
        }
    }

    /// «Сделать планом» and «Записать трату» exist only while their section is on.
    private var makePlan: ((String) -> Void)? { sections.isOn(.plans) ? { handOff($0, to: .plans) } : nil }
    private var makeExpense: ((String) -> Void)? { sections.isOn(.money) ? { handOff($0, to: .money) } : nil }

    /// «+» writes a note, a plan or a spending: with all three sections off it has nowhere to write.
    private var captureAvailable: Bool { sections.isOn(.notes) || sections.isOn(.plans) || sections.isOn(.money) }

    private var plusHint: String {
        switch selectedTab {
        case .plans: return "Новый план, привычка или цель"
        case .money: return "Новая операция"
        default: return "Заметка, план или трата"
        }
    }

    /// «Планы» and «Деньги» have their own field with a mic; everywhere else the shared composer opens.
    private func plusTapped() {
        switch selectedTab {
        case .plans, .money:
            withAnimation(DS.Motion.quick) { openField = openField == selectedTab ? nil : selectedTab }
        default:
            openCapture()
        }
    }

    private func hasWords(_ tab: MainTab) -> Bool {
        switch tab {
        case .plans: return !model.inputs.plans.isEmpty
        case .money: return !model.inputs.money.isEmpty
        default: return false
        }
    }

    private func setField(_ tab: MainTab, _ open: Bool) {
        // A late answer for another section must not close the field of the one on screen.
        guard tab == selectedTab else { return }
        withAnimation(DS.Motion.quick) { openField = open ? tab : nil }
    }

    private func openCapture() {
        // The composer shares the mic with Plans and Money: stop theirs rather than record into two places.
        if model.dictation.isListening(to: .plans) || model.dictation.isListening(to: .money) { model.dictation.stop() }
        showCapture = true
    }

    /// Puts the text into that tab's own field and opens it; nothing is parsed or saved behind the person's back.
    private func handOff(_ text: String, to tab: MainTab) {
        let target: InputDrafts.Target = tab == .money ? .money : .plans
        let existing = model.inputs.text(target).trimmingCharacters(in: .whitespacesAndNewlines)
        model.inputs.edit(existing.isEmpty ? text : existing + "\n" + text, for: target)
        openField = tab
        selectedTab = tab
    }
}

private struct ScreenInputs: Equatable {
    let tab: MainTab
    let hidden: Set<MainTab>
    var requests: [Int] = []
    var fieldOpen = false
    var savings: [GoalSavingsOption] = []
    var weeks: [WeekReview] = []
}

/// Gives out the same closures until the header has to draw something else. «Сегодня» and «Планы» read them whole,
/// and a new closure counts as a change (see `StableScreen`), so both were rebuilt on every change of the shell.
@MainActor
private final class KeptShortcuts {
    private var kept: HeaderShortcuts?

    func same(as new: HeaderShortcuts) -> HeaderShortcuts {
        if kept != new { kept = new }
        return kept ?? new
    }
}

/// A section that is drawn again only when its own inputs change. The shell changes on every tab, sheet and keyboard
/// move, and each time all five sections used to be rebuilt in the same frame.
///
/// Not `.equatable()`: SwiftUI prepares in the background how to compare each type and until then compares plain bytes,
/// where a new closure is always a change. In most launches every section change of the measurement fell into that time
/// and rebuilt all five. A reference and a number compare right from the start.
private struct StableScreen<Content: View>: View {
    let inputs: ScreenInputs
    @ViewBuilder let content: () -> Content
    @State private var kept = Kept()

    var body: some View { Screen(kept: kept, version: kept.version(for: inputs, content)) }

    @MainActor
    final class Kept {
        private var inputs: ScreenInputs?
        private var version = 0
        private(set) var content: (() -> Content)?

        func version(for inputs: ScreenInputs, _ content: @escaping () -> Content) -> Int {
            if self.inputs != inputs {
                self.inputs = inputs
                self.content = content
                version += 1
            }
            return version
        }
    }

    private struct Screen: View {
        let kept: Kept
        let version: Int

        var body: some View {
            #if DEBUG
            let _ = RedrawCount.body("Section") { Self._printChanges() }
            #endif
            if let content = kept.content { content() }
        }
    }
}

private struct WorkoutTab: View {
    @ObservedObject var store: WorkoutStore
    @Binding var showSettings: Bool

    var body: some View {
        WorkoutScreen(store: store, showSettings: $showSettings)
            .keyboardDismissBar()
            .donStamp(on: store.activeSession?.phase == .complete)
    }
}
