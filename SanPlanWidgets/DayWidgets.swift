import AppIntents
import SwiftUI
import WidgetKit

struct DayEntry: TimelineEntry {
    enum State {
        case day(WidgetDay)
        case note(String)
    }

    let date: Date
    let state: State
}

/// Reads the day the app left in the shared folder. Nothing is fetched: the app redraws the widgets when it is left,
/// and until then the entries turn plans, days and «через 40 мин» over on their own.
struct DayProvider: TimelineProvider {
    func placeholder(in context: Context) -> DayEntry { DayEntry(date: Date(), state: .day(.sample())) }

    func getSnapshot(in context: Context, completion: @escaping (DayEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entries()[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DayEntry>) -> Void) {
        completion(Timeline(entries: entries(), policy: .never))
    }

    private func entries(now: Date = Date()) -> [DayEntry] {
        guard let shelf = WidgetShelf.shared() else {
            return [DayEntry(date: now, state: .note("Эта установка не даёт виджету данные A-san"))]
        }
        guard let snapshot = shelf.current() else {
            return [DayEntry(date: now, state: .note("Откройте A-san: здесь появится ваш день"))]
        }
        return ([now] + snapshot.changes(after: now)).map { date in
            DayEntry(date: date, state: snapshot.day(at: date).map { .day($0) } ?? .note("Откройте A-san, чтобы обновить день"))
        }
    }
}

/// The glass and the words for a day that cannot be shown, the same for all three.
private struct DayWidgetBody<Content: View>: View {
    let entry: DayEntry
    @ViewBuilder let content: (WidgetDay) -> Content

    var body: some View {
        Group {
            switch entry.state {
            case .day(let day): content(day)
            case .note(let text): WidgetNote(text: text)
            }
        }
        .containerBackground(for: .widget) { WidgetGlass() }
        .environment(\.colorScheme, .dark)
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "today", provider: DayProvider()) { entry in
            DayWidgetBody(entry: entry) { TodayWidgetView(day: $0, now: entry.date) }
                .widgetURL(URL(string: "arna://today"))
        }
        .configurationDisplayName("Сегодня")
        .description("Планы и привычки дня и ближайшее дело.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct HabitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "habits", provider: DayProvider()) { entry in
            DayWidgetBody(entry: entry) { HabitsWidgetView(day: $0, now: entry.date) }
                .widgetURL(URL(string: "arna://habits"))
        }
        .configurationDisplayName("Привычки")
        .description("Нажмите на привычку, чтобы отметить её.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }
}

struct PetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "pet", provider: DayProvider()) { entry in
            DayWidgetBody(entry: entry) { day in
                let phrase = day.phrase(at: entry.date)
                PetWidgetView(phrase: phrase.text, pet: Self.pet(phrase.isDone ? .cheer : .think))
                    .widgetURL(URL(string: phrase.link))
            }
        }
        .configurationDisplayName("Маскот")
        .description("Говорит, что осталось на сегодня.")
        .supportedFamilies([.systemSmall])
        .contentMarginsDisabled()
    }

    /// In the costume chosen in the app; the widget's own drawing until the app has left one.
    private static func pet(_ pose: WidgetShelf.Pose) -> Image {
        if let shelf = WidgetShelf.shared(), let image = UIImage(contentsOfFile: shelf.petURL(pose).path) { return Image(uiImage: image) }
        return Image((pose == .cheer ? WidgetPet.Pose.cheer : .think).rawValue)
    }
}

/// «+» in Control Center, on the Lock Screen and on the Action button.
struct CaptureControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "capture") {
            ControlWidgetButton(action: OpenCaptureIntent()) { Label("Добавить", systemImage: "plus") }
        }
        .displayName("Добавить в A-san")
        .description("Открывает «+»: план, трата или заметка.")
    }
}
