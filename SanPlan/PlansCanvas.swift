import SwiftUI

// The pieces of «Планы» (docs/design/ui-2026-12/03-plans.webp). The section's blue comes from `sectionAccent`.

/// Canvas colours used only in «Планы».
enum PlansStyle {
    /// Border of an empty check box.
    static let boxBorder = DS.Colors.dyn(0x8E7CC2, 0xC4B8E2)
    /// A habit tile whose norm for the day is reached (#2C3F6B).
    static let doneTile = DS.Colors.dyn(0xDCE7FB, 0x2C3F6B)
    /// Track of a goal bar.
    static let goalTrack = DS.Colors.hairline
}

// MARK: - Bars

/// A rounded progress bar: accent fill over a track.
struct PlansBar: View {
    let fraction: Double
    var height: CGFloat = 10
    var track: Color = DS.Colors.hairline
    @Environment(\.sectionAccent) private var accent

    var body: some View { FillBar(fraction: fraction, height: height, color: accent, track: track) }
}

// MARK: - Filter chips

/// One row of small pills, the chosen one lit in the section colour: the note filter.
struct FilterChips<Value: Hashable>: View {
    /// What VoiceOver calls the row: «Какие заметки показать».
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, label: String)]
    /// Less than the usual 14 when four long names share the row with a button.
    var sidePadding: CGFloat = 14
    @Environment(\.sectionAccent) private var accent
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                let isOn = option.value == selection
                Button { withAnimation(DS.Motion.quick) { selection = option.value } } label: {
                    Text(option.label)
                        .font(DS.Fonts.text(14, .medium, relativeTo: .subheadline))
                        .lineLimit(1)
                        .foregroundColor(isOn ? DS.Colors.ink : DS.Colors.textPrimary)
                        .padding(.horizontal, sidePadding)
                        .frame(height: 32)
                        .background {
                            ZStack {
                                Color.clear.pill()
                                if isOn {
                                    Plate(color: accent, shape: Capsule(), glow: 4)
                                        .matchedGeometryEffect(id: "pill", in: pill)
                                }
                            }
                        }
                        .frame(minHeight: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, -6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

// MARK: - Day strip

/// Seven day tiles, Monday first: the chosen day is lit in the section colour, the dots say what the day holds.
struct PlansDayStrip: View {
    let days: [String]
    let selected: String
    let today: String
    let weekday: (String) -> String
    let number: (String) -> String
    let spoken: (String) -> String
    /// One dot per kind of plan on the day, at most three.
    let marks: (String) -> [Color]
    let onPick: (String) -> Void
    /// The dots take the colours of chosen pictures.
    @ObservedObject private var icons = IconStore.shared
    @Environment(\.sectionAccent) private var accent
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 6) {
            ForEach(days, id: \.self) { day in
                let isOn = day == selected
                let colors = marks(day)
                let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                Button { withAnimation(DS.Motion.page) { onPick(day) } } label: {
                    VStack(spacing: 1) {
                        Text(weekday(day))
                            .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                        Text(number(day))
                            .font(DS.Fonts.text(17, .bold))
                        HStack(spacing: 3) {
                            ForEach(Array(colors.prefix(3).enumerated()), id: \.offset) { _, color in
                                Circle().fill(isOn ? color.vivid : color).frame(width: 5.5, height: 5.5)
                            }
                        }
                        .padding(.horizontal, 4)
                        .frame(height: 10)
                        // On the lit tile the dots keep their colours in a dark slot.
                        .background { if isOn && !colors.isEmpty { Capsule().fill(DS.Colors.ink.opacity(0.75)) } }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundColor(isOn ? DS.Colors.ink : DS.Colors.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 58)
                    .background {
                        ZStack {
                            Color.clear.block(radius: 14, fill: DS.Colors.surfaceRaised)
                            if isOn {
                                Plate(color: accent, shape: shape, glow: 6)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                    }
                    // Today stays findable after another day is picked.
                    .overlay { if day == today && !isOn { shape.strokeBorder(accent, lineWidth: 1.5) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(day == today ? "Сегодня, \(spoken(day))" : spoken(day))
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
    }
}

// MARK: - The day

/// A day's plans in the order of the screen: what has started, what is ahead, what has no time, what is done.
struct PlansDay {
    var started: [AgendaItem] = []
    var ahead: [AgendaItem] = []
    var untimed: [AgendaItem] = []
    var done: [AgendaItem] = []

    /// `now`: minutes after midnight, nil for any day but today; then nothing counts as started.
    init(_ items: [AgendaItem], now: Int?) {
        for it in items {
            if it.item.completed == true {
                done.append(it)
            } else if let start = it.startMin, it.item.allDay != true {
                if let now, start <= now { started.append(it) } else { ahead.append(it) }
            } else {
                untimed.append(it)
            }
        }
    }
}

/// One plan: the time, a bar and a picture in the colour of its kind, the title, then its length or the box to tick.
struct PlansTimelineRow: View {
    let time: String
    let title: String
    let note: String?
    let icon: String
    let color: Color
    let owner: IconOwner
    /// «30 мин» for an event.
    let length: String?
    let done: Bool
    /// Tasks can be ticked; events and drafts cannot.
    let canCheck: Bool
    let isPending: Bool
    let onToggle: () -> Void
    let onOpen: (() -> Void)?
    @ObservedObject private var icons = IconStore.shared

    var body: some View {
        HStack(spacing: 0) {
            Button { onOpen?() } label: {
                HStack(spacing: 10) {
                    Text(time)
                        .font(DS.Fonts.text(16, .bold, relativeTo: .callout))
                        .foregroundColor(DS.Colors.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(width: 46, alignment: .leading)
                    Plate(color: icons.choice(owner)?.tint.color ?? color, shape: Capsule(), glow: 3)
                        .frame(width: 5, height: 34)
                        .accessibilityHidden(true)
                    IconTile(icon: icon, color: color, size: 34, owner: owner)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title)
                            .font(DS.Fonts.text(16, .regular))
                            .strikethrough(done)
                            .foregroundColor(DS.Colors.textPrimary)
                            .lineLimit(2)
                        if let note, !note.isEmpty {
                            Text(note)
                                .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                                .foregroundColor(DS.Colors.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if let length { Chip(text: length) }
                }
                .padding(.vertical, 8)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlansOpenStyle())
            .disabled(onOpen == nil)
            .accessibilityHint(onOpen == nil ? "" : "Открывает план для правки")

            if canCheck { PlansTickButton(title: title, done: done, isPending: isPending, action: onToggle) }
        }
        .padding(.leading, 12)
        // The 44 pt target already holds air around the box.
        .padding(.trailing, canCheck ? 4 : 12)
        .block(radius: 16)
        .opacity(done ? 0.65 : 1)
    }
}

struct PlansTickButton: View {
    let title: String
    let done: Bool
    let isPending: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PlansCheckBox(done: done)
                .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(isPending)
        .accessibilityLabel(done ? "Вернуть задачу: \(title)" : "Выполнить задачу: \(title)")
        .accessibilityAddTraits(done ? [.isSelected] : [])
    }
}

/// The system's plain style greys out a row that has nothing to open: a plan from the calendar must read as well as any.
private struct PlansOpenStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// The present moment between what has started and what is ahead.
struct PlansNowLine: View {
    let time: String

    var body: some View {
        HStack(spacing: 0) {
            Text(time)
                .font(DS.Fonts.text(12, .bold, relativeTo: .caption))
                .foregroundColor(DS.Colors.ink)
                .padding(.horizontal, 9)
                .frame(minHeight: 20)
                .plate(DS.Colors.destructive, in: Capsule())
            Rectangle().fill(DS.Colors.destructive).frame(height: 1.5)
            Circle().fill(DS.Colors.destructive).frame(width: 6, height: 6)
        }
        .shadow(color: DS.Colors.destructive.opacity(0.4), radius: 4)
        .padding(.leading, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Сейчас \(time)")
    }
}

/// «Готово · 2», «Октябрь · 5»: what is not needed now folds into one line and opens on a tap.
struct PlansDoneFold: View {
    var title = "Готово"
    let count: Int
    let isOpen: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text("\(title) · \(count)")
                    .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
            }
            .foregroundColor(DS.Colors.textPrimary)
            .padding(.horizontal, 16)
            .frame(minHeight: DS.Metrics.minHitTarget)
            .block(radius: 16)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint(isOpen ? "Свернуть" : "Показать")
    }
}

/// A plan without a time, in the dashed «Без времени» block.
struct PlansUntimedTile: View {
    let title: String
    let icon: String
    let color: Color
    let owner: IconOwner
    let canCheck: Bool
    let isPending: Bool
    let onToggle: () -> Void
    let onOpen: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            Button { onOpen?() } label: {
                HStack(spacing: 8) {
                    IconTile(icon: icon, color: color, size: 28, owner: owner)
                    Text(title)
                        .font(DS.Fonts.text(14, .regular, relativeTo: .subheadline))
                        .foregroundColor(DS.Colors.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlansOpenStyle())
            .disabled(onOpen == nil)
            if canCheck { PlansTickButton(title: title, done: false, isPending: isPending, action: onToggle) }
        }
        .padding(.leading, 12)
        .padding(.trailing, canCheck ? 0 : 12)
        .block(radius: 16, fill: DS.Colors.surfaceRaised)
    }
}

/// A box still to tick: slightly sunken, with a clear border.
struct EmptyBox<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        shape.fill(DS.Colors.canvas.opacity(0.35).shadow(.inner(color: .black.opacity(0.3), radius: 2, y: 1)))
            .overlay(shape.strokeBorder(PlansStyle.boxBorder, lineWidth: 1.6))
    }
}

/// The 25 pt check box: an outlined square, or the section colour with a tick.
struct PlansCheckBox: View {
    let done: Bool
    @Environment(\.sectionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if done {
                Plate(color: accent, shape: RoundedRectangle(cornerRadius: 8, style: .continuous), glow: 3)
                Image(systemName: "checkmark")
                    .font(.system(size: 13, weight: .heavy))
                    .foregroundColor(DS.Colors.ink)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity))
            } else {
                EmptyBox(shape: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .frame(width: 25, height: 25)
        .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.6), value: done)
    }
}

// MARK: - Outlined link (Будильники, Сферы)

/// The 52 pt outlined row from the canvas («Будильники · 2 включены»).
struct PlansOutlineLink: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(DS.Fonts.text(16, .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(DS.Colors.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .block(radius: 18)
        }
        .buttonStyle(PressScaleStyle())
    }
}

// MARK: - Habit tile

/// What one habit tile shows; built from HabitStore, or made up for screenshots.
struct PlansHabitTileModel: Identifiable, Equatable {
    let id: String
    let title: String
    let count: Int
    let goal: Int
    let note: String
    let streak: HabitStreak?
    /// Marked by a rule (training, no spending): the tile cannot be ticked by hand.
    let isAuto: Bool
    /// Done today, so the streak just grew.
    var streakToday = false

    var isFull: Bool { count >= goal }
    var fraction: Double { goal > 0 ? Double(count) / Double(goal) : 0 }
}

/// The canvas habit tile: name, «5 / 8», an 8 pt bar and a note. Darker blue once the norm is reached.
struct PlansHabitTile: View {
    let model: PlansHabitTileModel
    let onTick: () -> Void
    let onEdit: (() -> Void)?
    /// Marks the whole norm at once (was the swipe on the old row).
    var onComplete: (() -> Void)? = nil
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        Button(action: onTick) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 9) {
                    IconTile(icon: TitleIcon.symbol(model.title) ?? "repeat", color: accent, size: 34, owner: .habit(model.id))
                    Text(model.title)
                        .font(DS.Fonts.text(16, .semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 6)
                Text("\(model.count) / \(model.goal)")
                    .font(DS.Fonts.display(26, relativeTo: .title))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 6)
                PlansBar(fraction: model.fraction, height: 8)
                Spacer(minLength: 6)
                Text(model.isFull ? "Готово на сегодня" : model.note)
                    .font(DS.Fonts.text(14, .semibold, relativeTo: .footnote))
                    .opacity(0.8)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let streak = model.streak, streak.count > 0 {
                    StreakBadge(count: streak.count, unit: streak.unit, extendedToday: model.streakToday, size: 18)
                        .padding(.top, 4)
                }
            }
            .foregroundColor(DS.Colors.textPrimary)
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .block(radius: 20, fill: model.isFull ? PlansStyle.doneTile : DS.Colors.surface)
        }
        .buttonStyle(PressScaleStyle())
        .disabled(model.isAuto)
        .contextMenu {
            if let onComplete, !model.isFull, !model.isAuto {
                Button("Готово", systemImage: "checkmark", action: onComplete)
            }
            if let onEdit {
                Button("Изменить", systemImage: "pencil", action: onEdit)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.title): \(model.count) из \(model.goal)")
        .accessibilityValue(model.isFull ? "выполнено" : "")
        .accessibilityHint(model.isAuto ? "Отмечается само" : "Отметить")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Отметить") { if !model.isAuto { onTick() } }
        .accessibilityAction(named: "Готово") { if !model.isFull && !model.isAuto { onComplete?() } }
        .accessibilityAction(named: "Изменить") { onEdit?() }
        .sensoryFeedback(trigger: model.count) { (old: Int, new: Int) -> SensoryFeedback? in
            guard new > old else { return nil }
            return new >= model.goal ? .success : .impact(weight: .light)
        }
    }
}

// MARK: - Goal card

/// What one goal card shows; built from GoalStore, or made up for screenshots.
struct PlansGoalCardModel: Identifiable, Equatable {
    let id: String
    let sphere: String?
    let title: String
    /// The short figure on the right: «2 из 3», «182 400 ₸», «61%».
    let figure: String
    let fraction: Double?
    let note: String
    let isOverdue: Bool
    let isWeekGoal: Bool
}

/// The canvas goal card: sphere in the section colour, the figure, the name, a 10 pt bar and a note.
struct PlansGoalCard: View {
    let model: PlansGoalCardModel
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text((model.sphere ?? "Без сферы").uppercased())
                    .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                    .tracking(0.8)
                    .foregroundColor(accent)
                    .lineLimit(1)
                if model.isWeekGoal {
                    SkewTag("Цель недели", color: accent)
                }
                Spacer(minLength: 0)
                Text(model.figure)
                    .font(DS.Fonts.text(15, .heavy, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
            }
            HStack(spacing: 12) {
                IconTile(icon: TitleIcon.symbol(model.title) ?? "target", color: accent, size: 40, owner: .goal(model.id))
                Text(model.title)
                    .font(DS.Fonts.text(19, .bold, relativeTo: .title3))
                    .lineSpacing(2)
                    .foregroundColor(DS.Colors.textPrimary)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let fraction = model.fraction {
                PlansBar(fraction: fraction, height: 10, track: PlansStyle.goalTrack)
            }
            Text(model.note)
                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                .foregroundColor(model.isOverdue ? DS.Colors.destructive : DS.Colors.textSecondary)
                .multilineTextAlignment(.leading)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block(radius: 20)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - «Понял так» card

/// The card that shows what the bottom field understood before anything is saved.
struct PlansUnderstoodCard<Content: View>: View {
    let title: String
    let onCancel: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                SkewTag(title, color: accent)
                Spacer(minLength: 0)
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(DS.Colors.textSecondary)
                        .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Отменить")
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block(radius: 20)
        .inked(cornerRadius: 20, shadow: 4)
    }
}

/// One «what — value» line inside the understood card.
struct PlansFactLine: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
                .font(DS.Fonts.text(14, .semibold, relativeTo: .footnote))
                .foregroundColor(DS.Colors.textSecondary)
                .frame(width: 104, alignment: .leading)
            Text(value)
                .font(DS.Fonts.text(16, .semibold, relativeTo: .callout))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
    }
}
