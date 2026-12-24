import AppIntents
import SwiftUI
import WidgetKit

/// The Home Screen widgets of `art/ideas/2-widgets.webp`: dark violet glass in both themes. The app compiles them too,
/// for the pictures in the tests.
enum WidgetInk {
    private static func hex(_ v: UInt32) -> Color {
        Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
    static let text = hex(0xF1ECFF)
    static let muted = hex(0xC3B8E6)
    static let dark = hex(0x1A1030)
    static let bubble = hex(0xE6DCFF)
    static let plans = hex(0x6FB3FF)
    static let habits = hex(0xB9A4FF)
    static let top = hex(0x46327A)
    static let bottom = hex(0x1C1138)

    /// `IconTint` raw value.
    static func tint(_ name: String) -> Color {
        switch name {
        case "blue": return plans
        case "green": return hex(0x6FE3B0)
        case "yellow": return hex(0xFFD05C)
        case "red": return hex(0xF7937C)
        case "rose": return hex(0xF59AC6)
        default: return habits
        }
    }
}

/// Onest at fixed sizes: a widget and the workout plate have a hard height limit.
enum WidgetType {
    static func display(_ size: CGFloat) -> Font {
        text(size, .bold)
    }
    static func text(_ size: CGFloat, _ weight: Font.Weight) -> Font {
        .custom(face(weight), fixedSize: size)
    }
    private static func face(_ weight: Font.Weight) -> String {
        switch weight {
        case .semibold: return "Onest-SemiBold"
        case .medium: return "Onest-Medium"
        case .bold, .heavy, .black: return "Onest-Bold"
        default: return "Onest-Regular"
        }
    }
}

struct WidgetGlass: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [WidgetInk.top, WidgetInk.bottom], startPoint: .top, endPoint: .bottom)
            ContainerRelativeShape().strokeBorder(.white.opacity(0.14), lineWidth: 1)
        }
    }
}

// MARK: - «Сегодня»

struct TodayWidgetView: View {
    let day: WidgetDay
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Сегодня")
                .font(WidgetType.display(17))
                .foregroundStyle(WidgetInk.text)
            HStack(spacing: 14) {
                if let url = plansURL {
                    Link(destination: url) { WidgetRing(name: "планы", done: day.plansDone, total: day.plansTotal, color: WidgetInk.plans) }
                }
                if let url = URL(string: "arna://habits") {
                    Link(destination: url) { WidgetRing(name: "привычки", done: day.habitsDone, total: day.habits.count, color: WidgetInk.habits) }
                }
                Capsule().fill(.white.opacity(0.16)).frame(width: 1)
                if let url = plansURL {
                    Link(destination: url) { nearest }
                }
            }
            .frame(maxHeight: .infinity)
        }
        .padding(16)
        .environment(\.locale, Locale(identifier: "ru_RU"))
    }

    private var plansURL: URL? { URL(string: "arna://plans?day=\(day.day)") }

    private var nearest: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let plan = day.nearest(at: now) {
                Text(plan.title)
                    .font(WidgetType.display(20))
                    .foregroundStyle(WidgetInk.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                    .privacySensitive()
                when(plan)
                    .font(WidgetType.text(14, .medium))
                    .foregroundStyle(WidgetInk.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                Text(day.plansTotal > 0 || !day.plans.isEmpty ? "Планы закрыты" : "Планов нет")
                    .font(WidgetType.display(17))
                    .foregroundStyle(WidgetInk.text)
                    .lineLimit(2)
            }
        }
        // A link centres its lines unless told otherwise.
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// «через 40 мин» counts on its own between the redraws.
    private func when(_ plan: WidgetDay.Plan) -> Text {
        guard let start = plan.start else { return Text("без времени") }
        let clock = Date.FormatStyle(date: .omitted, time: .shortened, locale: Locale(identifier: "ru_RU"))
        if start > now {
            return start.timeIntervalSince(now) <= WidgetSnapshot.soon
                ? Text(.currentDate, format: .reference(to: start, allowedFields: [.hour, .minute], maxFieldCount: 2, thresholdField: .day))
                : Text("в \(start.formatted(clock))")
        }
        return (plan.end ?? start) > now ? Text("сейчас") : Text("было в \(start.formatted(clock))")
    }
}

struct WidgetRing: View {
    let name: String
    let done: Int
    let total: Int
    let color: Color

    var body: some View {
        VStack(spacing: 5) {
            ZStack {
                Circle().stroke(color.opacity(0.24), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: total > 0 ? CGFloat(done) / CGFloat(total) : 0)
                    .stroke(color, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .widgetAccentable()
                Text(total > 0 ? "\(done)/\(total)" : "0")
                    .font(WidgetType.display(16).monospacedDigit())
                    .foregroundStyle(WidgetInk.text)
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
            }
            .frame(width: 60, height: 60)
            Text(name)
                .font(WidgetType.text(12, .medium))
                .foregroundStyle(WidgetInk.muted)
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(total > 0 ? "\(name): \(done) из \(total)" : "\(name): нет")
    }
}

// MARK: - «Привычки»

struct HabitsWidgetView: View {
    let day: WidgetDay
    let now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Привычки")
                    .font(WidgetType.display(15))
                    .foregroundStyle(WidgetInk.text)
                Spacer(minLength: 4)
                if day.habits.count > 3 {
                    Text("\(day.habitsDone)/\(day.habits.count)")
                        .font(WidgetType.text(12, .semibold).monospacedDigit())
                        .foregroundStyle(WidgetInk.muted)
                }
            }
            .padding(.horizontal, 2)
            if day.habits.isEmpty {
                Text("На сегодня привычек нет")
                    .font(WidgetType.text(13, .medium))
                    .foregroundStyle(WidgetInk.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(day.shownHabits(at: now)) { habit in
                    if habit.isAuto {
                        WidgetHabitRow(habit: habit)
                    } else {
                        Button(intent: HabitTapIntent(habit: habit.id, day: day.day)) { WidgetHabitRow(habit: habit) }
                            .buttonStyle(.plain)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(12)
    }
}

struct WidgetHabitRow: View {
    let habit: WidgetDay.Habit
    /// In the tinted and clear looks of the Home Screen only the opacity survives: ink on a solid colour would vanish.
    @Environment(\.widgetRenderingMode) private var look

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: habit.symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(look == .fullColor ? WidgetInk.dark : WidgetInk.text)
                .frame(width: 24, height: 24)
                .background(look == .fullColor ? WidgetInk.tint(habit.tint) : .white.opacity(0.2), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(habit.title)
                .font(WidgetType.text(13, .medium))
                .foregroundStyle(WidgetInk.text)
                .lineLimit(1)
                .privacySensitive()
            Spacer(minLength: 2)
            tick
        }
        .padding(.horizontal, 5)
        .frame(maxHeight: 34)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(habit.title)
        .accessibilityValue(habit.isDone ? "сделано" : habit.target > 1 ? "\(habit.amount) из \(habit.target)" : "не сделано")
    }

    /// Glasses of water fill the ring one by one, with the count inside.
    private var tick: some View {
        ZStack {
            if habit.isDone {
                // The tick is cut out of the circle, so it stays visible in every look.
                Image(systemName: "checkmark.circle.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(WidgetInk.habits).widgetAccentable()
            } else {
                Circle().strokeBorder(WidgetInk.habits.opacity(habit.target > 1 ? 0.35 : 0.8), lineWidth: 2)
                if habit.target > 1 {
                    Circle().inset(by: 1)
                        .trim(from: 0, to: CGFloat(habit.amount) / CGFloat(habit.target))
                        .stroke(WidgetInk.habits, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(habit.amount)").font(WidgetType.display(10)).foregroundStyle(WidgetInk.text)
                }
            }
        }
        .frame(width: 22, height: 22)
    }
}

// MARK: - Маскот

struct PetWidgetView: View {
    let phrase: String
    let pet: Image
    @Environment(\.widgetRenderingMode) private var look

    var body: some View {
        VStack(spacing: 0) {
            Text(phrase)
                .font(WidgetType.text(14, .bold))
                .foregroundStyle(look == .fullColor ? WidgetInk.dark : WidgetInk.text)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .minimumScaleFactor(0.75)
                .privacySensitive()
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity)
                .background(look == .fullColor ? WidgetInk.bubble : .white.opacity(0.2), in: WidgetBubble())
                .padding(.bottom, 6)
            pet
                .resizable()
                .widgetAccentedRenderingMode(.fullColor)
                .scaledToFit()
                .frame(maxWidth: .infinity, minHeight: 74, maxHeight: .infinity, alignment: .bottom)
                .accessibilityHidden(true)
        }
        // The hero stands behind the lower edge.
        .padding([.horizontal, .top], 12)
    }
}

/// A rounded cloud with a tail that points at the hero below.
struct WidgetBubble: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: min(18, rect.height / 2), style: .continuous)
        // The same way round as the cloud: drawn the other way, the overlap of the two becomes a hole.
        path.move(to: CGPoint(x: rect.midX + 2, y: rect.maxY - 2))
        path.addQuadCurve(to: CGPoint(x: rect.midX - 10, y: rect.maxY + 8), control: CGPoint(x: rect.midX - 2, y: rect.maxY + 5))
        path.addQuadCurve(to: CGPoint(x: rect.midX - 16, y: rect.maxY - 2), control: CGPoint(x: rect.midX - 12, y: rect.maxY + 4))
        path.closeSubpath()
        return path
    }
}

// MARK: - Нет данных

/// The reason in words: a widget that cannot reach the app's folder must not look like an empty day.
struct WidgetNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(WidgetType.text(14, .medium))
            .foregroundStyle(WidgetInk.text)
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(14)
    }
}

extension WidgetDay {
    /// The made-up day of the widget gallery and of the pictures in the tests.
    static func sample(now: Date = Date()) -> WidgetDay {
        WidgetDay(day: "2026-01-01", start: now.addingTimeInterval(-36_000), end: now.addingTimeInterval(36_000), plansDone: 4, plansTotal: 6,
                  plans: [Plan(title: "Созвон", start: now.addingTimeInterval(2_430), end: now.addingTimeInterval(4_200), isTask: false)],
                  habits: [Habit(id: "1", title: "Вода", symbol: "drop", tint: "blue", amount: 1, target: 1, isAuto: false),
                           Habit(id: "2", title: "Чтение", symbol: "book", tint: "violet", amount: 1, target: 1, isAuto: false),
                           Habit(id: "3", title: "Зарядка", symbol: "dumbbell", tint: "red", amount: 0, target: 1, isAuto: false)])
    }
}
