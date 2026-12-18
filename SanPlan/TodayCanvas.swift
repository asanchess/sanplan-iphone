import SwiftUI

// Pieces of «Сегодня» (docs/design/ui-2026-12/02-today.webp): the «Сейчас» block with the rings, the rows of the day
// and the habit tiles. Colours, blocks, tiles and chips come from DesignSystem.

enum TodayFormat {
    /// «11:00» from minutes after midnight.
    static func clock(_ minutes: Int) -> String {
        String(format: "%02d:%02d", (minutes / 60) % 24, minutes % 60)
    }

    /// «через 40 мин», «через 2 ч 10 мин», «сейчас» once it has started.
    static func until(_ start: Int, now: Int) -> String {
        start > now ? "через " + length(start - now) : "сейчас"
    }

    /// «30 мин», «1 ч 30 мин».
    static func length(_ minutes: Int) -> String {
        [minutes >= 60 ? "\(minutes / 60) ч" : "", minutes % 60 > 0 ? "\(minutes % 60) мин" : ""]
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func minute(of date: Date, in zone: TimeZone) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// A picture for a plan or a habit by the words of its title; nil: the caller's own default.
enum TitleIcon {
    /// «Купить билеты» is about the tickets: these two give way to anything more exact in the title.
    private static let weak: Set<String> = ["cart", "creditcard"]
    static let table: [(icon: String, stems: [String])] = [
        ("phone", ["звон", "позвон", "созвон", "набрать"]),
        ("book", ["чита", "чтен", "прочит", "книг"]),
        ("cart", ["купи", "покуп", "магаз", "продукт", "заказ"]),
        ("creditcard", ["оплат", "заплат", "счёт", "счет", "кредит"]),
        ("cross.case", ["врач", "стомат", "аптек", "анализ", "больниц"]),
        ("pills", ["витамин", "таблет", "лекарств"]),
        ("ticket", ["билет", "кино", "концерт", "театр"]),
        ("graduationcap", ["учёб", "учеб", "лекц", "урок", "экзам", "семинар", "домашк"]),
        ("dumbbell", ["трениров", "спортзал", "зала", "зале", "зарядк", "отжим"]),
        ("figure.run", ["бег", "пробеж"]),
        ("figure.walk", ["шаги", "шагов", "прогул", "ходьб"]),
        ("drop", ["вода", "воды", "воду", "пить", "выпить"]),
        ("bed.double", ["сон", "спать", "лечь"]),
        ("shippingbox", ["посылк", "доставк"]),
        ("person.2", ["встреч", "собран", "совещан"]),
        ("birthday.cake", ["рожден"]),
        ("house", ["уборк", "убрать", "помыть", "стирк", "ремонт"]),
        ("paperplane", ["отправ", "письм", "почта", "почту", "почты"]),
        ("wifi", ["интернет", "wifi"]),
        ("gift", ["подар"]),
        ("lightbulb", ["идея", "идеи", "идей"]),
        ("fork.knife", ["рецепт", "приготов", "ужин", "обед", "завтрак"]),
        ("ruler", ["размер", "замер"]),
        ("key", ["парол"]),
        ("car", ["машин", "заправ"]),
        ("airplane", ["поездк", "рейс", "самолёт", "самолет", "отпуск"]),
        ("battery.100", ["батаре", "заряд"]),
    ]

    /// The colour of the picture on a note: a few kinds have their own, the rest are lilac.
    static func color(_ icon: String) -> Color {
        switch icon {
        case "dumbbell", "figure.run", "fork.knife", "gift": return DS.Colors.workout
        case "book", "graduationcap", "creditcard": return DS.Colors.notes
        case "lightbulb", "airplane", "ticket", "wifi", "drop": return DS.Colors.plans
        case "house", "ruler", "cross.case", "pills": return DS.Colors.money
        default: return DS.Colors.lilac
        }
    }

    static func symbol(_ title: String) -> String? {
        var fallback: String?
        for word in title.lowercased().split(whereSeparator: { !$0.isLetter }) {
            guard let hit = table.first(where: { $0.stems.contains { word.hasPrefix($0) } }) else { continue }
            if !weak.contains(hit.icon) { return hit.icon }
            fallback = fallback ?? hit.icon
        }
        return fallback
    }
}

/// How a plan looks in every list: the picture by its words, the colour by what it is.
extension PlanItem {
    var rowIcon: String { TitleIcon.symbol(title) ?? (kind == "task" ? "checkmark" : "calendar") }
    var rowColor: Color {
        if rowIcon == "dumbbell" { return DS.Colors.workout }
        return kind == "task" ? DS.Colors.plans : DS.Colors.lilac
    }
}

/// One ring of «Сейчас»: plans or habits of the day.
struct TodayRingModel: Identifiable {
    let name: String
    let icon: String
    let done: Int
    let total: Int
    let color: Color
    let action: () -> Void

    var id: String { name }
    var spoken: String { total > 0 ? "\(name): \(done) из \(total)" : "\(name): на сегодня пусто" }
}

private struct TodayRing: View {
    let ring: TodayRingModel
    /// Alone in the block it is big and carries its name inside; two stand side by side with the names under them.
    let alone: Bool

    var body: some View {
        Button(action: ring.action) {
            VStack(spacing: 3) {
                ZStack {
                    Circle().stroke(DS.Colors.hairline, lineWidth: alone ? 12 : 8.5)
                    Circle()
                        .trim(from: 0, to: min(Double(ring.done) / Double(max(ring.total, 1)), 1))
                        .stroke(ring.color.gradient, style: StrokeStyle(lineWidth: alone ? 12 : 8.5, lineCap: ring.done > 0 ? .round : .butt))
                        .rotationEffect(.degrees(-90))
                        .shadow(color: ring.color.opacity(0.45), radius: 5)
                    VStack(spacing: 0) {
                        Text(alone ? "\(ring.done) из \(ring.total)" : "\(ring.done)/\(ring.total)")
                            .font(DS.Fonts.text(alone ? 21 : 17, .bold, relativeTo: .headline))
                            .monospacedDigit()
                            .foregroundColor(DS.Colors.textPrimary)
                        if alone { name }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, alone ? 14 : 8)
                }
                .frame(width: alone ? 108 : 62, height: alone ? 108 : 62)
                .padding(alone ? 6 : 4)
                if !alone { name }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .animation(.easeOut(duration: 0.35), value: ring.done)
        .accessibilityLabel(ring.spoken)
        .accessibilityHint("Открыть")
    }

    private var name: some View {
        Text(ring.name.lowercased())
            .font(DS.Fonts.text(13, .regular, relativeTo: .caption))
            .foregroundColor(DS.Colors.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// A short fact under the title of «Сейчас»: a time, a length, a count.
struct TodayFact: Hashable {
    let icon: String
    let text: String
}

/// «Сейчас»: the day's rings and the nearest thing with its time and one action.
/// An empty ring folds into a small dashed icon, and the other one takes its place; on an empty day there are none.
struct TodayNowBlock: View {
    let heading: String
    let title: String
    let facts: [TodayFact]
    /// Habits still to tick, shown when there is no plan to show.
    let lines: [String]
    let rings: [TodayRingModel]
    let actionTitle: String
    let open: () -> Void
    let primary: () -> Void
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let full = rings.filter { $0.total > 0 }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                BlockTitle(heading)
                if !full.isEmpty { ForEach(rings.filter { $0.total == 0 }) { folded($0) } }
            }
            HStack(spacing: full.count == 2 ? 8 : 12) {
                ForEach(full) { TodayRing(ring: $0, alone: full.count == 1) }
                if !full.isEmpty {
                    Rectangle().fill(DS.Colors.hairline).frame(width: 1).padding(.vertical, 4).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Button(action: open) { nearest }
                        .buttonStyle(PressScaleStyle())
                        .accessibilityLabel(([title] + facts.map(\.text) + lines).joined(separator: ". "))
                        .accessibilityHint("Открыть")
                    if full.count < 2 { actionButton }
                }
            }
            // The divider would otherwise stretch the row to any height it is offered.
            .fixedSize(horizontal: false, vertical: true)
            if full.count == 2 { actionButton }
        }
        .padding(12)
        .block()
    }

    private var nearest: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(DS.Fonts.text(18, .bold, relativeTo: .title3))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            ForEach(facts, id: \.self) { Chip(text: $0.text, icon: $0.icon, iconColor: accent) }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text("· " + line)
                    .font(DS.Fonts.text(15, .regular, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var actionButton: some View {
        Button(action: primary) {
            Text(actionTitle)
                .font(DS.Fonts.text(17, .bold, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.ink)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: DS.Metrics.minHitTarget)
                .background(accent.satin, in: Capsule())
                .shadow(color: accent.vivid.opacity(0.3), radius: 7, y: 1)
        }
        .buttonStyle(PressScaleStyle())
        .tourTarget("today.heroButton")
        .accessibilityLabel(lines.isEmpty ? "\(actionTitle): \(title)" : actionTitle)
    }

    private func folded(_ ring: TodayRingModel) -> some View {
        Button(action: ring.action) {
            Image(systemName: ring.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(width: 30, height: 30)
                .overlay(Circle().strokeBorder(DS.Colors.textMuted, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])))
                .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        // The 44 pt target reaches over the heading's line without making it taller.
        .padding(.vertical, -10)
        .accessibilityLabel(ring.spoken)
        .accessibilityHint("Открыть")
    }
}

/// A block's own heading.
struct BlockTitle: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(DS.Fonts.text(17, .bold, relativeTo: .headline))
            .foregroundColor(DS.Colors.textPrimary)
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A heading that leads to the whole section: «Дальше по дню  ›».
struct BlockLink: View {
    let title: String
    /// What VoiceOver hears as the destination: «Все планы».
    let destination: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                BlockTitle(title)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            // 44 pt for the finger: it takes the block's top padding instead of making the block taller.
            .frame(minHeight: DS.Metrics.minHitTarget)
            .contentShape(Rectangle())
            .padding(.top, -12)
            .padding(.bottom, -4)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title). \(destination)")
    }
}

/// The mark of a task or a habit: filled with a tick when done.
struct TodayTick: View {
    let done: Bool
    var busy = false
    let size: CGFloat
    let round: Bool
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: round ? size / 2 : size * 0.32, style: .continuous)
        ZStack {
            if done {
                shape.fill(accent.satin)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .heavy))
                    .foregroundColor(DS.Colors.ink)
                    .transition(.scale.combined(with: .opacity))
            } else {
                shape.strokeBorder(PlansStyle.boxBorder, lineWidth: 1.6)
            }
            if busy { ProgressView().controlSize(.mini).tint(DS.Colors.textPrimary) }
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.28, dampingFraction: 0.6), value: done)
    }
}

/// A row of «Дальше по дню»: the picture, the title, the time and, for a task, the box to tick.
struct TodayNextRow: View {
    let title: String
    let time: String
    let icon: String
    let color: Color
    let done: Bool
    var busy = false
    let open: () -> Void
    /// nil: an event or a workout, nothing to tick.
    let tick: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(spacing: 12) {
                    IconTile(icon: icon, color: color)
                    Text(title)
                        .font(DS.Fonts.text(16, .regular, relativeTo: .subheadline))
                        .foregroundColor(done ? DS.Colors.textMuted : DS.Colors.textPrimary)
                        .strikethrough(done, color: DS.Colors.textMuted)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !time.isEmpty { Chip(text: time) }
                }
                .frame(minHeight: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel([time, title].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint("Открыть")
            if let tick {
                Button(action: tick) {
                    TodayTick(done: done, busy: busy, size: 26, round: false)
                        .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .disabled(busy)
                .sensoryFeedback(.selection, trigger: done)
                .accessibilityLabel(title)
                .accessibilityValue(done ? "выполнено" : "не выполнено")
                .accessibilityHint("Отметить")
            }
        }
        .speedLines(on: done)
    }
}

/// A habit that is ticked right on «Сегодня».
struct TodayHabitTile: View {
    let row: SummaryHabitRow
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 0) {
                    IconTile(icon: TitleIcon.symbol(row.title) ?? "repeat", color: color, size: 30)
                    Spacer(minLength: 2)
                    TodayTick(done: row.done, size: 22, round: true)
                }
                Text(row.title)
                    .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(row.detail.isEmpty ? 2 : 1)
                    .multilineTextAlignment(.leading)
                if !row.detail.isEmpty {
                    Text(row.detail)
                        .font(DS.Fonts.text(12, .regular, relativeTo: .caption2))
                        .foregroundColor(DS.Colors.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
            .block(radius: 16, fill: DS.Colors.surfaceRaised)
        }
        .buttonStyle(PressScaleStyle())
        .sensoryFeedback(.selection, trigger: row.done)
        .speedLines(on: row.done)
        .accessibilityLabel([row.title, row.detail].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(row.done ? "выполнено" : "не выполнено")
        .accessibilityHint(row.auto ? "Отмечается сама. Открыть привычки" : "Отметить")
    }
}

/// The week's goal with its bar and the app's streak, in one block.
struct TodayGoalBlock: View {
    let goal: SummaryGoalRow?
    let streakDays: Int
    let action: () -> Void
    @Environment(\.sectionAccent) private var accent

    private var days: String { ReviewFormat.plural(streakDays, "день", "дня", "дней") }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconTile(icon: goal.map { TitleIcon.symbol($0.title) ?? "target" } ?? "flame", color: accent, size: 40)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 0) {
                            if goal?.isWeek == true {
                                Text("Цель недели")
                                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                                    .foregroundColor(DS.Colors.textSecondary)
                            }
                            Text(goal?.title ?? "Серия \(days)")
                                .font(DS.Fonts.text(16, .semibold, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.textPrimary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        if goal != nil && streakDays > 0 {
                            Chip(text: "серия \(days)", icon: "flame.fill", iconColor: DS.Colors.notes)
                        }
                    }
                    if let goal, goal.fraction != nil || !goal.text.isEmpty {
                        HStack(spacing: 8) {
                            if let fraction = goal.fraction { PlansBar(fraction: fraction) }
                            Text(goal.text)
                                .font(DS.Fonts.text(12, .semibold, relativeTo: .caption))
                                .monospacedDigit()
                                .foregroundColor(DS.Colors.textSecondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .block()
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Открыть цели")
    }
}
