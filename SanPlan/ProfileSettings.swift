import SwiftUI

/// Settings sections of «Профиль» (canvas Profile.html, screen «Настройки»), one chip each.
enum ProfileSettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general, plans, notes, money, workout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "Общие"
        case .plans: return "Планы и будильники"
        case .notes: return "Заметки"
        case .money: return "Деньги"
        case .workout: return "Тренировка"
        }
    }

    var chipTitle: String {
        switch self {
        case .plans: return "Планы"
        default: return title
        }
    }

    var note: String {
        switch self {
        case .general: return "Фон, разделы, краткий тур"
        case .plans: return "Календарь, будильники, звук"
        case .notes: return "Как хранятся заметки"
        case .money: return "План бюджета, операции"
        case .workout: return "Подходы, отдых, серия"
        }
    }

    /// The tab whose settings these are; «Общие» belongs to «Сегодня», which is always on.
    var tab: MainTab {
        switch self {
        case .general: return .today
        case .plans: return .plans
        case .notes: return .notes
        case .money: return .money
        case .workout: return .workout
        }
    }

    /// Shared settings stay violet; a section's own settings take its colour.
    var color: Color {
        switch self {
        case .general: return DS.Colors.lilac
        case .plans: return DS.Colors.plans
        case .notes: return DS.Colors.notes
        case .money: return DS.Colors.money
        case .workout: return DS.Colors.workout
        }
    }
}

/// One background to choose: a small screen with its drawing.
private struct BackdropTile: View {
    let art: BackdropArt
    let chosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 6) {
                DS.Colors.canvas
                    // Twice as close and a little to the left, where the cat sits: a whole screen in 66 pt shows nothing.
                    .overlay(alignment: .bottom) { BackdropPicture(art: art, color: DS.Colors.lilac.vivid).scaleEffect(2, anchor: UnitPoint(x: 0.2, y: 1)) }
                    .frame(height: 124)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14)
                            .strokeBorder(chosen ? DS.Colors.lilac : DS.Colors.edge, lineWidth: chosen ? 2 : 1)
                    }
                Text(art.title)
                    .font(DS.Fonts.text(13, .semibold, relativeTo: .caption))
                    .foregroundColor(chosen ? DS.Colors.lilac : DS.Colors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Фон «\(art.title)»")
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("backdrop-\(art.rawValue)")
    }
}

/// «Профиль → Настройки»: chips for the sections and the settings of the chosen one.
struct ProfileSettingsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var authService: AuthService
    @EnvironmentObject private var alarmCoordinator: AlarmCoordinator
    @EnvironmentObject private var workouts: WorkoutStore
    @EnvironmentObject private var planStore: PlanStore
    @ObservedObject private var sounds = AlertSoundSettings.shared
    @State private var alarmEditor: AlarmEditorTarget?
    @ObservedObject private var sections = SectionSettings.shared
    @AppStorage(SectionPrefs.Key.todayHidden) private var hiddenCards = ""
    @AppStorage(SectionPrefs.Key.planReminders) private var planReminders = ""
    @AppStorage(SectionPrefs.Key.noteStartsAsList) private var noteStartsAsList = false
    @AppStorage(SectionPrefs.Key.deletedKeepDays) private var keepDays = 30
    @AppStorage(BackdropArt.key) private var backdrop = BackdropArt.standard

    @State private var section: ProfileSettingsSection
    /// Closes the whole profile sheet (the tour and the deep links need the tabs).
    let closeProfile: () -> Void

    init(section: ProfileSettingsSection, closeProfile: @escaping () -> Void) {
        _section = State(initialValue: section)
        self.closeProfile = closeProfile
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ProfileHeader(kicker: "Профиль", title: "Настройки", backLabel: "Назад") { dismiss() }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        // A section that is off has no settings chip; «Общие → Разделы» turns it back on.
                        ForEach(ProfileSettingsSection.allCases.filter { sections.isOn($0.tab) }) { item in
                            ProfileChip(title: item.chipTitle, color: item.color, selected: item == section) {
                                section = item
                            }
                            .accessibilityIdentifier("profile-chip-\(item.rawValue)")
                        }
                    }
                    .padding(.vertical, 4)
                    .padding(.trailing, 6)
                }
                content
                    .environment(\.sectionAccent, section.color)
                    .tint(section.color)
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .background { SectionBackdrop().environment(\.sectionAccent, section.color) }
        .toolbar(.hidden, for: .navigationBar)
    }

    @ViewBuilder
    private var content: some View {
        switch section {
        case .general: general
        case .plans: plans
        case .notes: notes
        case .money: money
        case .workout: WorkoutDefaultsSection(store: workouts)
        }
    }

    // MARK: Sections

    private var general: some View {
        VStack(alignment: .leading, spacing: 20) {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader("Фон")
            HStack(spacing: 8) {
                ForEach(BackdropArt.allCases) { art in
                    BackdropTile(art: art, chosen: art == backdrop) { backdrop = art }
                }
            }
        }
        ProfileGroup("Разделы") {
            ForEach(SectionSettings.optional, id: \.self) { tab in
                ProfileToggleRow(
                    name: tab.title,
                    note: sections.isOn(tab) ? nil : "Скрыт, данные сохранены",
                    isOn: Binding(get: { sections.isOn(tab) }, set: { sections.set(tab, on: $0) })
                )
                .accessibilityIdentifier("profile-section-\(SectionSettings.name(of: tab))")
            }
        }
        ProfileGroup("Сегодня") {
            ForEach(SectionPrefs.TodayCard.allCases.filter { $0.tab.map(sections.isOn) ?? true }) { card in
                ProfileToggleRow(name: card.title, isOn: cardBinding(card))
                    .accessibilityIdentifier("profile-today-\(card.rawValue)")
            }
        }
        ProfileGroup("Общие") {
            Button {
                closeProfile()
                Task { @MainActor in
                    // The sheet closes first, so the tour starts on the tabs.
                    try? await Task.sleep(for: .milliseconds(500))
                    TourCenter.shared.start(.short)
                }
            } label: {
                ProfileRow("Краткий тур", note: "Главное в каждом разделе").contentShape(Rectangle())
            }
            .buttonStyle(ProfileRowButtonStyle())
            .accessibilityIdentifier("profile-short-tour")
            Button {
                closeProfile()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    ReviewNotifications.shared.openDayReview()
                }
            } label: {
                ProfileRow("Итоги дня", note: "Что сделано, что перенести, вечернее напоминание").contentShape(Rectangle())
            }
            .buttonStyle(ProfileRowButtonStyle())
            .accessibilityIdentifier("profile-day-review")
            ProfileRow("Версия A-san") { ProfileValue(appVersion) }
        }
        }
    }

    private var plans: some View {
        VStack(alignment: .leading, spacing: 20) {
            ProfileGroup("Google Календарь") {
                ProfileRow("Синхронизация событий", note: calendarStatus)
                Button {
                    Task {
                        if isCalendarConnected { await authService.disconnectCalendar() } else { await authService.connectCalendar() }
                    }
                } label: {
                    ProfileRow(isCalendarConnected ? "Отключить календарь" : "Подключить календарь",
                               nameColor: isCalendarConnected ? DS.Colors.destructive : DS.Colors.plans) {
                        if authService.isAuthenticating { ProgressView().tint(DS.Colors.plans) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(ProfileRowButtonStyle())
                .disabled(authService.isAuthenticating)
            }
            ProfileGroup("Будильники") {
                ProfileRow("Системный доступ AlarmKit") { ProfileValue(alarmCoordinator.authorizationStatusText) }
                if !alarmCoordinator.isAuthorized {
                    Button {
                        Task { await alarmCoordinator.requestAuthorization() }
                    } label: {
                        ProfileRow("Разрешить доступ", nameColor: DS.Colors.plans).contentShape(Rectangle())
                    }
                    .buttonStyle(ProfileRowButtonStyle())
                }
                AlertSoundRow(title: "Звук напоминаний", choice: sounds.plan, onSelect: sounds.setPlan, volume: sounds.planVolume, onVolume: sounds.setPlanVolume)
            }
            ProfileGroup("Новый план") {
                ProfileRow("Напоминать") {
                    Picker("Напоминать", selection: reminderBinding) {
                        ForEach(SectionPrefs.reminderChoices) { Text($0.title).tag($0.id) }
                    }
                    .pickerStyle(.menu)
                    .tint(DS.Colors.plans)
                }
                .accessibilityIdentifier("profile-plan-reminders")
            }
            // The alarms themselves, edited here: no trip to «Планы» (owner, 19.11 G).
            ProfileGroup("Сигналы") {
                let rows = AlarmRows.build(plans: planStore.plans, nowMs: Int64(Date().timeIntervalSince1970 * 1000), showAll: false)
                ForEach(rows) { row in
                    Button { alarmEditor = .existing(row.plan) } label: {
                        ProfileRow(row.plan.title, note: row.nextSignal.map { PlanDateTime.long($0.fireMs, timeZone: row.timeZone) } ?? AlarmRows.status(of: row)) {
                            if let ms = row.nextSignal?.fireMs {
                                ProfileValue(PlanDateTime.clock(ms, timeZone: row.timeZone))
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(ProfileRowButtonStyle())
                    .accessibilityHint("Изменить будильник")
                }
                Button { alarmEditor = .new } label: {
                    ProfileRow("Создать будильник", nameColor: DS.Colors.plans).contentShape(Rectangle())
                }
                .buttonStyle(ProfileRowButtonStyle())
                .accessibilityIdentifier("settings-new-alarm")
            }
        }
        .sheet(item: $alarmEditor) { target in
            AlarmEditor(store: planStore, target: target)
                .keyboardDismissBar()
                .environment(\.sectionAccent, DS.Colors.plans)
                .tint(DS.Colors.plans)
        }
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 20) {
            ProfileGroup("Новая заметка") {
                ProfileToggleRow(name: "Сразу списком с галочками", isOn: $noteStartsAsList)
            }
            ProfileGroup("Заметки") {
                ProfileRow("Хранить удалённое") {
                    Picker("Хранить удалённое", selection: $keepDays) {
                        ForEach(SectionPrefs.keepDayChoices, id: \.self) { Text("\($0) дней").tag($0) }
                    }
                    .pickerStyle(.menu)
                    .tint(DS.Colors.notes)
                }
                ProfileRow("Шифрование", note: "Заметки хранятся зашифрованными ключом данных аккаунта.")
                ProfileNavRow(name: "Все заметки", note: "Открыть «Заметки»") { open(.notes) }
            }
        }
    }

    private var money: some View {
        VStack(alignment: .leading, spacing: 20) {
            ProfileGroup("Деньги") {
                ProfileNavRow(name: "План бюджета", note: "Лимиты и обязательные платежи") { open(.moneyPlan) }
                ProfileNavRow(name: "Операции", note: "Все траты и доходы, импорт выписки") { open(.moneyOperations) }
            }
        }
    }

    // MARK: Helpers

    private func cardBinding(_ card: SectionPrefs.TodayCard) -> Binding<Bool> {
        Binding(
            get: { !SectionPrefs.hiddenCards(hiddenCards).contains(card.rawValue) },
            set: { on in
                var hidden = SectionPrefs.hiddenCards(hiddenCards)
                if on { hidden.remove(card.rawValue) } else { hidden.insert(card.rawValue) }
                hiddenCards = SectionPrefs.encode(hidden: hidden)
            }
        )
    }

    private var reminderBinding: Binding<String> {
        Binding(
            get: { SectionPrefs.encode(offsets: SectionPrefs.decodeOffsets(planReminders) ?? PlanDomain.defaultReminderOffsets) },
            set: { planReminders = $0 }
        )
    }

    /// RootView closes the profile sheet and switches the tab on a deep link.
    private func open(_ link: DeepLink) {
        closeProfile()
        DeepLinks.shared.open(link)
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }

    private var isCalendarConnected: Bool { authService.status?.google?.connected ?? false }

    private var calendarStatus: String {
        guard let google = authService.status?.google else { return "Статус неизвестен" }
        guard google.connected else { return "Не подключён" }
        return google.needsReconnect == true ? "Нужно подключить заново" : "Подключён"
    }
}
