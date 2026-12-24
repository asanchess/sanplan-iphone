import AppIntents
import SwiftUI

/// «Добавь план в A-san»: Siri asks what and when, the same server reading as in «Планы» makes a plan of it, and the
/// plan is saved with its reminders. The app stays closed.
struct AddPlanIntent: AppIntent {
    static var title: LocalizedStringResource = "Добавить план"
    static var description = IntentDescription("Скажите, что и когда: «врач завтра в 10». План сохранится в «Планах» вместе с напоминанием.")
    static var openAppWhenRun = false

    @Parameter(title: "План", requestValueDialog: "Что и когда?") var text: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetIntent {
        let model = AppModel.shared
        let store = model.plans
        guard case .signedIn(let email) = model.auth.phase else { throw PlanVoiceError("Сначала откройте A-san и войдите в аккаунт.") }
        store.openCache(account: email)
        SectionSettings.shared.attach(email: email)

        let read: [PlanItem]
        do {
            read = try await PlanAPI.parse(client: model.auth.client, text: text, timeZone: store.timeZone)
        } catch {
            throw PlanVoiceError(error.localizedDescription)
        }
        let items = read.map { PlanStore.withDefaultDuration(PlanDomain.withDefaultReminders($0)) }
        guard let first = items.first else { throw PlanVoiceError("Не получилось разобрать. Скажите, например: врач завтра в 10.") }
        if let why = items.lazy.compactMap({ PlanDomain.validatePlan($0).first }).first { throw PlanVoiceError(why) }

        if await !store.savePlans(items, keepConflicts: false) {
            guard Self.failure(of: store).contains(PlanAPI.conflictMessage) else { throw PlanVoiceError(Self.failure(of: store)) }
            store.errorMessage = nil
            try await requestConfirmation(actionName: .add, dialog: "В это время уже есть другое событие. Всё равно добавить?")
            guard await store.savePlans(items, keepConflicts: true) else { throw PlanVoiceError(Self.failure(of: store)) }
        }
        // The answer of the save has no Google events, and without them the widget would lose them.
        await store.reload()
        WidgetBridge.publish(plans: store)

        let today = PlanDomain.today(timeZone: store.timeZone)
        let title = items.count == 1 ? first.title : ReviewFormat.plural(items.count, "план", "плана", "планов")
        let when = items.count == 1 ? PlanVoice.when(first, today: today) : items.map(\.title).joined(separator: ", ")
        return .result(dialog: "Добавлено: \(title), \(when)",
                       snippetIntent: PlanAddedSnippet(title: title, when: when, day: first.date ?? today))
    }

    @MainActor
    private static func failure(of store: PlanStore) -> String { store.errorMessage ?? "Не удалось сохранить. Попробуйте ещё раз." }
}

/// What Siri says when nothing was added.
struct PlanVoiceError: Error, CustomLocalizedStringResourceConvertible {
    let text: String
    init(_ text: String) { self.text = text }
    var localizedStringResource: LocalizedStringResource { "\(text)" }
}

enum PlanVoice {
    /// «завтра, 10:00», «31 декабря», «без даты».
    static func when(_ plan: PlanItem, today: String) -> String {
        guard let day = plan.date, !day.isEmpty else { return "без даты" }
        let utc = TimeZone(secondsFromGMT: 0) ?? .current
        let name: String
        if day == today {
            name = "сегодня"
        } else if day == PlanDomain.addDays(dateStr: today, days: 1) {
            name = "завтра"
        } else {
            name = FormatterCache.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: utc).date(from: day)
                .map { FormatterCache.date("d MMMM", locale: "ru_RU", timeZone: utc).string(from: $0) } ?? day
        }
        guard let time = plan.time, !time.isEmpty else { return name }
        return "\(name), \(time)"
    }
}

/// The card under Siri's answer. Its own intent, because only such a card may have a working button.
struct PlanAddedSnippet: SnippetIntent {
    static var title: LocalizedStringResource = "Добавленный план"
    static var isDiscoverable = false

    @Parameter(title: "План") var plan: String
    @Parameter(title: "Когда") var when: String
    @Parameter(title: "День") var day: String

    init() {}

    init(title: String, when: String, day: String) {
        plan = title
        self.when = when
        self.day = day
    }

    @MainActor
    func perform() async throws -> some IntentResult & ShowsSnippetView {
        .result(view: PlanAddedCard(title: plan, when: when, day: day))
    }
}

struct PlanAddedCard: View {
    let title: String
    let when: String
    let day: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(WidgetInk.dark)
                .frame(width: 40, height: 40)
                .background(WidgetInk.plans, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(WidgetType.display(17)).foregroundStyle(WidgetInk.text).lineLimit(2)
                Text(when).font(WidgetType.text(14, .medium)).foregroundStyle(WidgetInk.muted).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(intent: OpenPlansDayIntent(day: day)) {
                Text("Изменить")
                    .font(WidgetType.text(14, .semibold))
                    .foregroundStyle(WidgetInk.text)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(16)
        .background(LinearGradient(colors: [WidgetInk.top, WidgetInk.bottom], startPoint: .top, endPoint: .bottom))
    }
}

/// «Изменить» on Siri's card: opens the plans of that day.
struct OpenPlansDayIntent: AppIntent {
    static var title: LocalizedStringResource = "Открыть планы дня"
    static var isDiscoverable = false
    static var openAppWhenRun = true

    @Parameter(title: "День") var day: String

    init() {}

    init(day: String) { self.day = day }

    @MainActor
    func perform() async throws -> some IntentResult {
        DeepLinks.shared.open(.plansDay(day))
        return .result()
    }
}

/// The phrases Siri knows without any set-up. A phrase cannot hold the plan itself, so Siri asks for it.
struct AsanShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AddPlanIntent(),
            phrases: ["Добавь план в \(.applicationName)", "Запиши план в \(.applicationName)", "Новый план в \(.applicationName)"],
            shortTitle: "Добавить план",
            systemImageName: "calendar.badge.plus"
        )
        AppShortcut(
            intent: OpenCaptureIntent(),
            phrases: ["Добавь запись в \(.applicationName)", "Новая запись в \(.applicationName)"],
            shortTitle: "Добавить",
            systemImageName: "plus"
        )
    }
}
