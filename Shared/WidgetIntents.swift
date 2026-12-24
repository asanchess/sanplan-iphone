import AppIntents
import WidgetKit

/// A tap on a habit in the widget. Runs without the app: the mark waits in the shared folder until A-san is open.
struct HabitTapIntent: AppIntent {
    static var title: LocalizedStringResource = "Отметить привычку"
    static var isDiscoverable = false

    @Parameter(title: "Привычка") var habit: String
    @Parameter(title: "День") var day: String

    init() {}

    init(habit: String, day: String) {
        self.habit = habit
        self.day = day
    }

    func perform() async throws -> some IntentResult {
        try WidgetShelf.shared()?.tap(habit: habit, day: day)
        // The system redraws only the widget that was tapped; the rings and the mascot count habits too.
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

/// «+» in Control Center and in Shortcuts: opens A-san on the sheet that takes a plan, a payment or a note.
struct OpenCaptureIntent: AppIntent {
    static var title: LocalizedStringResource = "Добавить в A-san"
    static var description = IntentDescription("Открывает «+»: план, трата или заметка.")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        await MainActor.run { DeepLinks.shared.open(.capture) }
        #endif
        return .result()
    }
}
