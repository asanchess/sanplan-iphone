import SwiftUI

/// The mascot's cards, by the sketches approved on 23.12 (docs/design/ui-2026-12/mascot-card-*.webp). A card edits its
/// own copy of the fields; what the buttons do is in `MascotChat` and `MascotStores`.
struct MascotCardView: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    /// Says something for the owner: a tapped row in words.
    let send: (String) -> Void
    /// Puts the cursor into the field below.
    let write: () -> Void
    /// Closes the mascot's window: the usual editor is open under it.
    let leave: () -> Void

    var body: some View {
        content
            .environment(\.sectionAccent, accent)
            // Off the mascot's own list of places to sit on: the one who walks the screen is not here now.
            .environment(\.sectionTab, nil)
            .environment(\.tabIsActive, false)
            .disabled(item.isSaving || chat.isWaiting)
            .opacity(chat.isWaiting ? 0.6 : 1)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pet-card-\(item.card.action)")
    }

    private var accent: Color {
        switch item.card {
        case .plan, .habit, .goal: return DS.Colors.plans
        case .note: return DS.Colors.notes
        case .exercise, .program, .swap, .balance: return DS.Colors.workout
        case .delete: return DS.Colors.destructive
        case .change(let card): return card.record.type.accent
        case .choose(let card): return card.records.first?.type.accent ?? DS.Colors.plans
        }
    }

    @ViewBuilder private var content: some View {
        switch item.card {
        case .plan(let fields):
            MascotPlanCard(chat: chat, item: item, plan: chat.binding(item.id, fields, { if case .plan(let new) = $0 { return new } else { return nil } }, { .plan($0) }), leave: leave)
        case .habit(let fields):
            MascotHabitCard(chat: chat, item: item, habit: chat.binding(item.id, fields, { if case .habit(let new) = $0 { return new } else { return nil } }, { .habit($0) }))
        case .goal(let fields):
            MascotGoalCard(chat: chat, item: item, goal: chat.binding(item.id, fields, { if case .goal(let new) = $0 { return new } else { return nil } }, { .goal($0) }))
        case .note(let fields):
            MascotNoteCard(chat: chat, item: item, note: chat.binding(item.id, fields, { if case .note(let new) = $0 { return new } else { return nil } }, { .note($0) }))
        case .exercise(let fields):
            MascotExerciseCard(chat: chat, item: item, new: chat.binding(item.id, fields, { if case .exercise(let new) = $0 { return new } else { return nil } }, { .exercise($0) }))
        case .program(let program): MascotProgramCard(chat: chat, item: item, program: program, write: write)
        case .change(let change): MascotChangeCard(chat: chat, item: item, change: change)
        case .delete(let removal): MascotDeleteCard(chat: chat, item: item, record: removal.record)
        case .swap(let swap): MascotSwapCard(chat: chat, item: item, swap: swap, send: send)
        case .balance(let balance): MascotBalanceCard(chat: chat, item: item, balance: balance, send: send)
        case .choose(let choice): MascotChooseCard(chat: chat, item: item, records: choice.records, send: send)
        }
    }
}

// MARK: - What the cards say

@MainActor
enum MascotText {
    /// «Пт, 25 декабря».
    static func day(_ day: String) -> String {
        let weekday = HabitCalendar.isoWeekday(day)
        guard (1...7).contains(weekday) else { return day }
        return "\(HabitText.weekdayShort[weekday - 1]), \(GoalText.dateLabel(day))"
    }

    static func reminders(_ offsets: [Int]) -> String {
        if let known = SectionPrefs.reminderChoices.first(where: { $0.offsets == offsets }) { return known.title }
        return offsets.map { PlanDomain.formatReminderOffset($0) }.joined(separator: ", ")
    }

    /// «Грудь, помогают трицепс и передняя дельта».
    static func muscles(_ main: [String], _ also: [String]) -> String {
        let first = capital(main.joined(separator: ", "))
        guard let last = also.last else { return first }
        let rest = also.dropLast().joined(separator: ", ")
        return "\(first), \(also.count == 1 ? "помогает" : "помогают") \(rest.isEmpty ? last : rest + " и " + last)"
    }

    static func capital(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    static func load(sets: Int, reps: Int, seconds: Bool?, minutes: Bool? = nil) -> String {
        "\(sets) × \(reps)\(seconds == true ? " с" : minutes == true ? " мин" : "")"
    }

    static func when(_ record: MascotCard.Target) -> String? {
        if let weekday = record.weekday, (1...7).contains(weekday) { return WorkoutFormat.weekdayNames[weekday - 1] }
        guard let date = record.date else { return nil }
        if record.type == .goal { return "до \(GoalText.dateLabel(date))" }
        return [day(date), record.time].compactMap { $0 }.joined(separator: ", ")
    }

    /// What is said for a tapped row: enough for the server to know it from the others.
    static func said(_ record: MascotCard.Target) -> String {
        ["«\(record.title)»", when(record)].compactMap { $0 }.joined(separator: ", ")
    }

    /// The fields that change, one line each; `other` says which of them the pair of boxes is about.
    static func lines(_ fields: MascotCard.Fields, with other: MascotCard.Fields, of record: MascotCard.Target? = nil) -> [String] {
        func has<Value>(_ field: KeyPath<MascotCard.Fields, Value?>) -> Bool { fields[keyPath: field] != nil || other[keyPath: field] != nil }
        var lines: [String] = []
        if has(\.title) { lines.append(fields.title ?? "Без названия") }
        if has(\.date) { lines.append(fields.date.map { day($0) } ?? "Без дня") }
        if has(\.time) { lines.append(fields.time ?? "Без времени") }
        if has(\.durationMinutes) { lines.append(fields.durationMinutes.map { "\($0) минут" } ?? "Без длительности") }
        if has(\.reminders) { lines.append(reminders(fields.reminders ?? [])) }
        if has(\.days) || has(\.timesPerWeek) {
            if let days = fields.days { lines.append(HabitText.schedule(.onWeekdays(Set(days)))) }
            if let times = fields.timesPerWeek { lines.append(HabitText.schedule(.timesPerWeek(times))) }
        }
        if has(\.amount) { lines.append("Норма: \(fields.amount ?? 1)") }
        if has(\.due) { lines.append(fields.due.map { "До \(GoalText.dateLabel($0))" } ?? "Без срока") }
        if has(\.weekday), let weekday = fields.weekday, (1...7).contains(weekday) { lines.append(WorkoutFormat.weekdayNames[weekday - 1]) }
        if has(\.sets) { lines.append("Подходы: \(fields.sets ?? 0)") }
        if has(\.reps) {
            let unit = record?.minutes == true ? 60 : 1
            if record?.minutes == true || record?.seconds == true {
                lines.append("Время: " + (fields.reps.map { WorkoutFormat.time($0 * unit) } ?? "другое"))
            } else {
                lines.append("Повторы: \(fields.reps ?? 0)")
            }
        }
        if has(\.rest) { lines.append("Отдых: \(fields.rest ?? 0) с") }
        if has(\.text) { lines.append(NoteText.circled(fields.text ?? "")) }
        return lines
    }
}

extension MascotCard.Target.Kind {
    var accent: Color {
        switch self {
        case .plan, .habit, .goal: return DS.Colors.plans
        case .note: return DS.Colors.notes
        case .exercise: return DS.Colors.workout
        }
    }

    /// In the accusative, as «Удалить …?» and «Изменить …» ask.
    var word: String {
        switch self {
        case .plan: return "план"
        case .habit: return "привычку"
        case .goal: return "цель"
        case .note: return "заметку"
        case .exercise: return "упражнение"
        }
    }

    var question: String {
        switch self {
        case .plan: return "Какой план?"
        case .habit: return "Какая привычка?"
        case .goal: return "Какая цель?"
        case .note: return "Какая заметка?"
        case .exercise: return "Какое упражнение?"
        }
    }
}

extension MascotChat.Item {
    /// The picture as it will be saved.
    @MainActor
    func look(_ icons: [MascotCard.Icon], title: String, empty: String) -> IconChoice {
        if let icon = icon ?? MascotStores.icon(icons) { return icon }
        let symbol = TitleIcon.symbol(title) ?? empty
        return IconChoice(symbol: symbol, tint: IconCatalog.entry(symbol)?.tint ?? .violet)
    }
}

// MARK: - The parts

struct MascotCardButton {
    let title: String
    var icon: String?
    let action: () -> Void
}

/// The frame every card has: the slanted tag, ✕, the fields, why it was not saved, and its buttons.
private struct MascotCardShell<Content: View>: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    let tag: String
    var second: MascotCardButton?
    var main: MascotCardButton?
    @ViewBuilder let content: () -> Content

    @Environment(\.sectionAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                SkewTag(tag, color: accent, size: 14).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                Button { chat.close(item.id) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(DS.Colors.textPrimary)
                        .frame(width: 34, height: 34)
                        .background(DS.Colors.surfaceRaised, in: Circle())
                        .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Закрыть карточку")
            }
            content()
            if let error = item.error { MascotWarning(text: error, color: DS.Colors.destructive) }
            buttons
        }
        .padding(.horizontal, 18)
        .padding(.top, 10)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block(radius: 28)
    }

    /// Side by side as in the sketch; one under the other when the words are long.
    @ViewBuilder private var buttons: some View {
        if let main, let second {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    secondary(second).frame(width: 118)
                    primary(main)
                }
                VStack(spacing: 8) {
                    primary(main)
                    secondary(second)
                }
            }
        } else if let main {
            primary(main)
        }
    }

    private func primary(_ button: MascotCardButton) -> some View {
        PillButton(button.title, icon: button.icon, isLoading: item.isSaving, action: button.action).accessibilityIdentifier("pet-card-save")
    }

    private func secondary(_ button: MascotCardButton) -> some View {
        PillButton(button.title, icon: button.icon, style: .secondary, action: button.action).accessibilityIdentifier("pet-card-second")
    }
}

private struct MascotWarning: View {
    let text: String
    var color = DS.Colors.warning

    var body: some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
            .foregroundColor(color)
            .fixedSize(horizontal: false, vertical: true)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: DS.Metrics.innerRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: DS.Metrics.innerRadius, style: .continuous).strokeBorder(color.opacity(0.4), lineWidth: 1))
    }
}

private struct MascotCaption: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(DS.Fonts.text(14, .regular, relativeTo: .footnote))
            .foregroundColor(DS.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The picture and the name, which is typed right here.
private struct MascotTitleField: View {
    let look: IconChoice
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 14) {
            IconTile(icon: look.symbol, color: look.tint.color, size: 54)
            TextField("Название", text: Binding(get: { text }, set: { typed in
                if typed.contains("\n") { focused = false }
                text = String(typed.replacingOccurrences(of: "\n", with: "").prefix(200))
            }), axis: .vertical)
                .font(DS.Fonts.display(22, relativeTo: .title2))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1...4)
                .submitLabel(.done)
                .focused($focused)
                .accessibilityIdentifier("pet-card-title")
            Button { focused = true } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 18, weight: .regular))
                    .foregroundColor(DS.Colors.textSecondary)
                    .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Изменить название")
        }
    }
}

/// A field as a chip: tapped, it opens its picker under the row. Dashed: nothing is chosen yet.
private struct MascotChip: View {
    let text: String
    let icon: String
    var isEmpty = false
    var isOpen = false
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 15, weight: .medium)).foregroundColor(accent).accessibilityHidden(true)
            Text(text)
                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                .foregroundColor(isEmpty ? DS.Colors.textSecondary : DS.Colors.textPrimary)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: DS.Metrics.minHitTarget)
        .background { if !isEmpty { shape.fill(DS.Colors.surfaceRaised) } }
        .overlay { if !isEmpty { shape.strokeBorder(isOpen ? accent : DS.Colors.edge, lineWidth: isOpen ? 2 : 1) } }
        .overlay { if isEmpty { shape.strokeBorder(DS.Colors.edgeLit, style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])) } }
        .contentShape(shape)
    }
}

/// Three or four pictures from the mascot, all the others behind «…», and six colours.
private struct MascotIconRow: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    let icons: [MascotCard.Icon]
    let look: IconChoice
    @State private var picking = false
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MascotCaption("Иконка и цвет")
            HStack(spacing: 10) {
                ForEach(icons.prefix(4), id: \.symbol) { icon in picture(icon) }
                more
            }
            colours
        }
        .sensoryFeedback(.selection, trigger: look)
        .sheet(isPresented: $picking, onDismiss: { chat.takeBack(iconOf: item) }) {
            if let owner = item.owner {
                IconPickerSheet(owner: owner, auto: (look.symbol, look.tint.color)).environment(\.sectionAccent, accent)
            }
        }
    }

    private func picture(_ icon: MascotCard.Icon) -> some View {
        let isOn = icon.symbol == look.symbol
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            // Each picture comes in its own colour until the owner has chosen one.
            let own = IconCatalog.entry(look.symbol)?.tint == look.tint
            chat.pick(IconChoice(symbol: icon.symbol, tint: own ? IconCatalog.entry(icon.symbol)?.tint ?? look.tint : look.tint), for: item.id)
        } label: {
            if isOn {
                IconTile(icon: icon.symbol, color: look.tint.color, size: 44)
                    .padding(3)
                    .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(DS.Colors.textPrimary, lineWidth: 2))
            } else {
                IconGlyph(symbol: icon.symbol, size: 19)
                    .foregroundColor(DS.Colors.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(DS.Colors.surfaceRaised, in: shape)
                    .overlay(shape.strokeBorder(DS.Colors.edge, lineWidth: 1))
                    .contentShape(shape)
            }
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(icon.name)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private var more: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return Button {
            chat.lend(look, of: item)
            picking = true
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(width: 44, height: 44)
                .background(DS.Colors.surfaceRaised, in: shape)
                .overlay(shape.strokeBorder(DS.Colors.edge, lineWidth: 1))
                .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Все иконки")
    }

    private var colours: some View {
        HStack(spacing: 4) {
            ForEach(IconTint.allCases) { colour in
                let isOn = look.tint == colour
                Button { chat.pick(IconChoice(symbol: look.symbol, tint: colour), for: item.id) } label: {
                    Plate(color: colour.color, shape: Circle())
                        .frame(width: 28, height: 28)
                        .padding(4)
                        .overlay(Circle().strokeBorder(isOn ? DS.Colors.textPrimary : .clear, lineWidth: 2))
                        .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(colour.title)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
    }
}

/// A day of the calendar under its chip.
private struct MascotDayPicker: View {
    let day: String?
    let timeZone: String
    let pick: (String) -> Void
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        DatePicker("День", selection: Binding(get: { PlanDateTime.date(date: day, time: "12:00", timeZone: timeZone) },
                                              set: { pick(PlanDateTime.parts($0, timeZone: timeZone).date) }), displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .tint(accent)
            .environment(\.timeZone, TimeZone(identifier: timeZone) ?? .current)
            .environment(\.locale, Locale(identifier: "ru_RU"))
    }
}

/// «Развитие»: the sphere of life. Money is not the mascot's business.
private struct MascotSphereChip: View {
    @ObservedObject var goals: GoalStore
    @Binding var sphere: String?

    var body: some View {
        Menu {
            ForEach(goals.spheres.filter { $0.id != "money" }) { one in Button(one.title) { sphere = one.id } }
            Button("Без сферы") { sphere = nil }
        } label: {
            MascotChip(text: goals.sphereTitle(sphere) ?? "Сфера", icon: "square.grid.2x2", isEmpty: goals.sphereTitle(sphere) == nil)
        }
        .accessibilityLabel("Сфера: \(goals.sphereTitle(sphere) ?? "не выбрана")")
    }
}

/// «2 исследования, надёжность средняя»: opened, what each has found and a link to it.
struct MascotSources: View {
    let sources: [MascotSource]
    @State private var open = false
    @Environment(\.sectionAccent) private var accent

    private var strength: String {
        let all = Set(sources.map(\.strength))
        return all.count == 1 ? all.first ?? "" : "разная"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(DS.Motion.quick) { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "book.closed").font(.system(size: 15, weight: .medium)).foregroundColor(accent).accessibilityHidden(true)
                    Text("\(Text(ReviewFormat.plural(sources.count, "исследование", "исследования", "исследований")).underline()), надёжность \(strength)")
                        .font(DS.Fonts.text(14, .regular, relativeTo: .footnote))
                        .foregroundColor(DS.Colors.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                .frame(minHeight: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Свернуть" : "Показать, что нашли")
            if open {
                ForEach(sources, id: \.url) { source in paper(source) }
            }
        }
    }

    private func paper(_ source: MascotSource) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(source.finding).font(DS.Fonts.text(15, .regular, relativeTo: .subheadline)).foregroundColor(DS.Colors.textPrimary)
            MascotCaption([MascotText.capital(source.kind), source.year.map { "\($0)" }, "надёжность \(source.strength)"].compactMap { $0 }.joined(separator: ", "))
            // Only the library of papers: the address comes from the server.
            if let url = URL(string: source.url), url.scheme == "https", url.host() == "pubmed.ncbi.nlm.nih.gov" {
                Link("Открыть статью", destination: url)
                    .font(DS.Fonts.text(14, .semibold, relativeTo: .footnote))
                    .foregroundColor(accent)
                    .frame(minHeight: DS.Metrics.minHitTarget)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// «Как делать и частые ошибки».
struct MascotHowTo: View {
    var title = "Как делать и частые ошибки"
    let how: [String]
    let wrong: [String]
    var disputed: String?
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { withAnimation(DS.Motion.quick) { open.toggle() } } label: {
                HStack {
                    Text(title).font(DS.Fonts.text(15, .medium, relativeTo: .subheadline)).foregroundColor(DS.Colors.textPrimary).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(DS.Colors.textSecondary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .accessibilityHidden(true)
                }
                .frame(minHeight: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(open ? "Свернуть" : "Показать")
            if open {
                ForEach(how, id: \.self) { line in row(line, icon: "checkmark", color: DS.Colors.positive) }
                ForEach(wrong, id: \.self) { line in row(line, icon: "xmark", color: DS.Colors.destructive) }
                if let disputed { MascotCaption("Учёные спорят. \(disputed)") }
            }
        }
    }

    private func row(_ text: String, icon: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundColor(color).frame(width: 16)
                .accessibilityLabel(icon == "xmark" ? "Ошибка" : "Так")
            Text(text).font(DS.Fonts.text(15, .regular, relativeTo: .subheadline)).foregroundColor(DS.Colors.textPrimary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

/// The picture of a record of the person's own, as its section shows it.
private struct MascotRecordTile: View {
    let record: MascotCard.Target
    var size: CGFloat = 46

    var body: some View {
        switch record.type {
        case .plan: IconTile(icon: TitleIcon.symbol(record.title) ?? "calendar", color: record.type.accent, size: size, owner: .plan(record.id))
        case .habit: IconTile(icon: TitleIcon.symbol(record.title) ?? "repeat", color: record.type.accent, size: size, owner: .habit(record.id))
        case .goal: IconTile(icon: TitleIcon.symbol(record.title) ?? "target", color: record.type.accent, size: size, owner: .goal(record.id))
        case .note: IconTile(icon: TitleIcon.symbol(record.title) ?? "doc.text", color: record.type.accent, size: size, owner: .note(record.id))
        case .exercise: ExerciseTile(name: record.title, size: size)
        }
    }
}

/// A picture, a name and a line under it: the head of a card about something that already has a name.
private struct MascotHead<Tile: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let tile: () -> Tile

    var body: some View {
        HStack(spacing: 14) {
            tile()
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(DS.Fonts.display(20, relativeTo: .title3)).foregroundColor(DS.Colors.textPrimary)
                if let note { MascotCaption(note) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

private extension View {
    /// A raised row inside a card.
    func mascotRow() -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DS.Colors.surfaceRaised, in: shape)
            .overlay(shape.strokeBorder(DS.Colors.edge, lineWidth: 1))
            .contentShape(shape)
    }
}

// MARK: - New records

private struct MascotPlanCard: View {
    private enum Part { case date, time, reminders }

    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    @Binding var plan: MascotCard.NewPlan
    let leave: () -> Void
    @State private var open: Part?
    @Environment(\.sectionAccent) private var accent

    private var look: IconChoice { item.look(plan.icons, title: plan.title, empty: "calendar") }
    private var timeZone: String { chat.stores.plans.timeZone }

    var body: some View {
        MascotCardShell(chat: chat, item: item, tag: "Новый план", second: MascotCardButton(title: "Все поля") { allFields() },
                        main: MascotCardButton(title: item.overlaps ? "Всё равно создать" : "Создать") { Task { await chat.save(item.id) } }) {
            MascotTitleField(look: look, text: $plan.title)
            VStack(alignment: .leading, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { date; time }
                    VStack(alignment: .leading, spacing: 8) { date; time }
                }
                if plan.time != nil { reminders }
            }
            picker
            if let warning = plan.warning { MascotWarning(text: warning) }
            MascotIconRow(chat: chat, item: item, icons: plan.icons, look: look)
        }
    }

    private func toggle(_ part: Part) { withAnimation(DS.Motion.quick) { open = open == part ? nil : part } }

    private var date: some View {
        Button { toggle(.date) } label: { MascotChip(text: MascotText.day(plan.date), icon: "calendar", isOpen: open == .date) }
            .buttonStyle(PressScaleStyle())
            .accessibilityHint("Изменить день")
    }

    private var time: some View {
        Button {
            if plan.time == nil { set(time: "09:00") }
            toggle(.time)
        } label: { MascotChip(text: plan.time ?? "Во сколько?", icon: "clock", isEmpty: plan.time == nil, isOpen: open == .time) }
            .buttonStyle(PressScaleStyle())
            .accessibilityHint("Изменить время")
    }

    private var reminders: some View {
        let offsets = plan.reminders ?? []
        return Button { toggle(.reminders) } label: {
            MascotChip(text: offsets.isEmpty ? "Напомнить?" : MascotText.reminders(offsets), icon: "bell", isEmpty: offsets.isEmpty, isOpen: open == .reminders)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint("Выбрать напоминания")
    }

    private func set(time: String?) {
        if plan.time == nil, time != nil { plan.reminders = SectionPrefs.newPlanOffsets() }
        plan.time = time
        plan.warning = nil
    }

    @ViewBuilder private var picker: some View {
        switch open {
        case .date:
            MascotDayPicker(day: plan.date, timeZone: timeZone) {
                plan.date = $0
                plan.warning = nil
            }
        case .time:
            VStack(spacing: 4) {
                DatePicker("Время", selection: Binding(get: { PlanDateTime.date(date: plan.date, time: plan.time, timeZone: timeZone) },
                                                       set: { set(time: PlanDateTime.parts($0, timeZone: timeZone).time) }), displayedComponents: .hourAndMinute)
                    .datePickerStyle(.wheel)
                    .labelsHidden()
                    .frame(height: 150)
                    .clipped()
                    .environment(\.timeZone, TimeZone(identifier: timeZone) ?? .current)
                    .environment(\.locale, Locale(identifier: "ru_RU"))
                Button("Без времени") {
                    set(time: nil)
                    open = nil
                }
                .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                .foregroundColor(accent)
                .frame(minHeight: DS.Metrics.minHitTarget)
            }
            .frame(maxWidth: .infinity)
        case .reminders:
            VStack(spacing: 0) {
                ForEach(SectionPrefs.reminderChoices) { choice in
                    let isOn = choice.offsets == plan.reminders ?? []
                    Button {
                        plan.reminders = choice.offsets
                        toggle(.reminders)
                    } label: {
                        HStack {
                            Text(choice.title).font(DS.Fonts.text(15, .medium, relativeTo: .subheadline)).foregroundColor(DS.Colors.textPrimary)
                            Spacer(minLength: 8)
                            if isOn { Image(systemName: "checkmark").foregroundColor(accent).accessibilityHidden(true) }
                        }
                        .frame(minHeight: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? [.isSelected] : [])
                }
            }
        case nil:
            EmptyView()
        }
    }

    /// The usual editor in «Планы», with the same draft.
    private func allFields() {
        chat.lend(item.icon ?? MascotStores.icon(plan.icons), of: item)
        chat.stores.plans.setDraftPlans([chat.stores.plan(plan, id: item.recordID)])
        DeepLinks.shared.open(.plansAll)
        leave()
    }
}

private struct MascotHabitCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    @Binding var habit: MascotCard.NewHabit
    @State private var counting = false
    @State private var editing = false
    @Environment(\.sectionAccent) private var accent

    private var look: IconChoice { item.look(habit.icons, title: habit.title, empty: "repeat") }

    private var amount: String {
        if habit.unit.isEmpty { return habit.amount == 1 ? "Один раз" : HabitText.times(habit.amount) }
        return "\(habit.amount) \(habit.unit)"
    }

    var body: some View {
        MascotCardShell(chat: chat, item: item, tag: "Новая привычка", second: MascotCardButton(title: "Все поля") {
            chat.lend(item.icon ?? MascotStores.icon(habit.icons), of: item)
            editing = true
        }, main: MascotCardButton(title: "Создать") { Task { await chat.save(item.id) } }) {
            MascotTitleField(look: look, text: $habit.title)
            days
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { amountChip; MascotSphereChip(goals: chat.stores.goals, sphere: $habit.sphere) }
                VStack(alignment: .leading, spacing: 8) { amountChip; MascotSphereChip(goals: chat.stores.goals, sphere: $habit.sphere) }
            }
            if counting {
                let step = habit.amount >= 10 ? 5 : 1
                ValueStepperRow(title: "Норма за день", value: "\(habit.amount)", canDecrease: habit.amount > 1, canIncrease: habit.amount < 1000,
                                onDecrease: { habit.amount = max(1, habit.amount - step) }, onIncrease: { habit.amount = min(1000, habit.amount + step) },
                                onEnter: { typed in
                                    guard let value = Int(typed), (1...1000).contains(value) else { return false }
                                    habit.amount = value
                                    return true
                                })
            }
            MascotIconRow(chat: chat, item: item, icons: habit.icons, look: look)
        }
        .sheet(isPresented: $editing, onDismiss: { chat.returned(to: item.id) }) {
            HabitEditorSheet(habits: chat.stores.habits, existing: nil, today: chat.stores.today, draft: chat.stores.habit(habit, id: item.recordID))
                .environment(\.sectionAccent, accent)
        }
    }

    private var days: some View {
        let chosen = Set(habit.days ?? [])
        return VStack(alignment: .leading, spacing: 8) {
            MascotCaption(chosen.isEmpty ? "\(HabitText.times(habit.timesPerWeek ?? 1)) в неделю, в любые дни" : "Дни")
            HStack(spacing: 4) {
                ForEach(1...7, id: \.self) { day in
                    MascotDayButton(title: HabitText.weekdayShort[day - 1], isOn: chosen.contains(day)) {
                        let next = chosen.symmetricDifference([day])
                        // The last day stays: a habit without days is no habit.
                        guard !next.isEmpty else { return }
                        habit.days = next.sorted()
                        habit.timesPerWeek = nil
                    }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: habit.days)
    }

    private var amountChip: some View {
        Button { withAnimation(DS.Motion.quick) { counting.toggle() } } label: { MascotChip(text: amount, icon: "target", isOpen: counting) }
            .buttonStyle(PressScaleStyle())
            .accessibilityHint("Изменить норму")
    }
}

private struct MascotDayButton: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Metrics.innerRadius, style: .continuous)
        Button(action: action) {
            Text(title)
                .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundColor(isOn ? DS.Colors.ink : DS.Colors.textPrimary)
                .frame(maxWidth: .infinity, minHeight: DS.Metrics.minHitTarget)
                .background { if isOn { Plate(color: accent, shape: shape) } else { shape.fill(DS.Colors.surfaceRaised).overlay(shape.strokeBorder(DS.Colors.edge, lineWidth: 1)) } }
                .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

private struct MascotGoalCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    @Binding var goal: MascotCard.NewGoal
    @State private var picking = false
    @State private var editing = false
    @Environment(\.sectionAccent) private var accent

    private var look: IconChoice { item.look(goal.icons, title: goal.title, empty: "target") }

    var body: some View {
        MascotCardShell(chat: chat, item: item, tag: "Новая цель", second: MascotCardButton(title: "Все поля") {
            chat.lend(item.icon ?? MascotStores.icon(goal.icons), of: item)
            editing = true
        }, main: MascotCardButton(title: "Создать") { Task { await chat.save(item.id) } }) {
            MascotTitleField(look: look, text: $goal.title)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { due; MascotSphereChip(goals: chat.stores.goals, sphere: $goal.sphere) }
                VStack(alignment: .leading, spacing: 8) { due; MascotSphereChip(goals: chat.stores.goals, sphere: $goal.sphere) }
            }
            if picking {
                MascotDayPicker(day: goal.due ?? chat.stores.today, timeZone: chat.stores.plans.timeZone) { goal.due = $0 }
                Button("Без срока") {
                    goal.due = nil
                    picking = false
                }
                .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                .foregroundColor(accent)
                .frame(maxWidth: .infinity, minHeight: DS.Metrics.minHitTarget)
            }
            progress
            MascotIconRow(chat: chat, item: item, icons: goal.icons, look: look)
        }
        .sheet(isPresented: $editing, onDismiss: { chat.returned(to: item.id) }) {
            GoalEditorSheet(goals: chat.stores.goals, habits: chat.stores.habits, existing: nil, today: chat.stores.today, savings: [],
                            draft: chat.stores.goal(goal, id: item.recordID))
                .environment(\.sectionAccent, accent)
        }
    }

    private var due: some View {
        Button { withAnimation(DS.Motion.quick) { picking.toggle() } } label: {
            MascotChip(text: goal.due.map { "До \(GoalText.dateLabel($0))" } ?? "Срок?", icon: "calendar", isEmpty: goal.due == nil, isOpen: picking)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint("Изменить срок")
    }

    @ViewBuilder private var progress: some View {
        switch goal.progress {
        case "workouts":
            MascotCaption("Считаются тренировки: \(Int(goal.target ?? 0)).")
        case "weight":
            MascotCaption("Считается рабочий вес: \(goal.exercise ?? ""), \((goal.target ?? 0).formatted()) кг.")
        default:
            VStack(alignment: .leading, spacing: 6) {
                MascotCaption("Этапы")
                ForEach(Array((goal.steps ?? []).enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(index + 1)").font(DS.Fonts.text(15, .bold, relativeTo: .subheadline)).foregroundColor(accent)
                        Text(step).font(DS.Fonts.text(15, .medium, relativeTo: .subheadline)).foregroundColor(DS.Colors.textPrimary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

private struct MascotNoteCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    @Binding var note: MascotCard.NewNote

    var body: some View {
        MascotCardShell(chat: chat, item: item, tag: "Новая заметка", second: MascotCardButton(title: "Отмена") { chat.close(item.id) },
                        main: MascotCardButton(title: "Создать") { Task { await chat.save(item.id) } }) {
            TextField("Текст заметки", text: Binding { NoteText.circled(note.text) } set: { note.text = NoteText.plain($0) }, axis: .vertical)
                .font(DS.Fonts.text(17, .regular))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(3...14)
                .mascotRow()
        }
    }
}

// MARK: - Training

private struct MascotExerciseCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    @Binding var new: MascotCard.NewExercise

    private var program: WorkoutTrainingPlan { chat.stores.workouts.program }
    /// The days of the program, and the one the mascot offers.
    private var days: [Int] { Set(program.days.map(\.weekday) + [new.weekday]).sorted() }

    private var isThere: Bool {
        WorkoutProgram.day(program, weekday: new.weekday)?.exercises.contains { $0.name == new.exercise } ?? false
    }

    var body: some View {
        MascotCardShell(chat: chat, item: item, tag: "В программу", second: MascotCardButton(title: "Отмена") { chat.close(item.id) },
                        main: MascotCardButton(title: "Добавить в \(HabitText.weekdayShort[new.weekday - 1])") { Task { await chat.save(item.id) } }) {
            MascotHead(title: new.exercise, note: MascotText.muscles(new.main, new.also)) {
                ExerciseTile(name: new.exercise, size: 54)
            }
            VStack(alignment: .leading, spacing: 8) {
                MascotCaption("День")
                HStack(spacing: 6) {
                    ForEach(days, id: \.self) { day in
                        MascotDayButton(title: HabitText.weekdayShort[day - 1], isOn: day == new.weekday) { new.weekday = day }
                    }
                    other
                }
                if isThere { MascotCaption("В этом дне оно уже есть: будет ещё одно.") }
            }
            HStack(spacing: 8) {
                MascotLoadBox(title: "Подходы", value: $new.sets, range: WorkoutProgram.setsRange, step: 1)
                MascotLoadBox(title: new.minutes == true ? "Минуты" : new.seconds == true ? "Секунды" : "Повторы", value: $new.reps, range: WorkoutProgram.repsRange, step: new.seconds == true ? 5 : 1)
                MascotLoadBox(title: "Отдых, с", value: $new.rest, range: WorkoutProgram.restRange, step: 15)
            }
            MascotHowTo(how: new.how, wrong: new.wrong, disputed: new.disputed)
            if !item.sources.isEmpty { MascotSources(sources: item.sources) }
        }
    }

    @ViewBuilder private var other: some View {
        let rest = (1...7).filter { !days.contains($0) }
        if !rest.isEmpty {
            Menu {
                ForEach(rest, id: \.self) { day in Button(WorkoutFormat.weekdayNames[day - 1]) { new.weekday = day } }
            } label: {
                Text("Другой")
                    .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundColor(DS.Colors.textSecondary)
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: DS.Metrics.minHitTarget)
                    .dashedEdge(radius: DS.Metrics.innerRadius)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Другой день")
        }
    }
}

/// «Подходы − 3 +».
private struct MascotLoadBox: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Metrics.innerRadius, style: .continuous)
        VStack(spacing: 0) {
            MascotCaption(title)
            HStack(spacing: 0) {
                button("minus", by: -step)
                Text("\(value)")
                    .font(DS.Fonts.text(18, .bold))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity)
                button("plus", by: step)
            }
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity)
        .background(DS.Colors.canvas.opacity(0.6), in: shape)
        .overlay(shape.strokeBorder(DS.Colors.edge, lineWidth: 1))
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue("\(value)")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(by: step)
            case .decrement: change(by: -step)
            @unknown default: break
            }
        }
    }

    private func change(by step: Int) { withAnimation(DS.Motion.quick) { value = min(max(value + step, range.lowerBound), range.upperBound) } }

    private func button(_ icon: String, by step: Int) -> some View {
        Button { change(by: step) } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(accent)
                .frame(width: 34, height: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct MascotProgramCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    let program: MascotCard.NewProgram
    let write: () -> Void

    var body: some View {
        let old = chat.stores.workouts.program.days.filter { !$0.exercises.isEmpty }.count
        MascotCardShell(chat: chat, item: item, tag: "Программа, \(ReviewFormat.plural(program.days.count, "день", "дня", "дней"))",
                        second: MascotCardButton(title: "Изменить", action: write),
                        main: MascotCardButton(title: old == 0 ? "Сохранить" : "Заменить программу") { Task { await chat.save(item.id) } }) {
            ForEach(program.days, id: \.weekday) { day in
                MascotProgramDay(day: day)
            }
            if old > 0 {
                MascotWarning(text: "В программе уже есть \(ReviewFormat.plural(old, "день", "дня", "дней")). Новая заменит всё, вернуть можно кнопкой «Отменить».")
            }
            if !item.sources.isEmpty { MascotSources(sources: item.sources) }
        }
    }
}

private struct MascotProgramDay: View {
    let day: MascotCard.NewProgram.Day
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(DS.Colors.hairline).frame(height: 1)
            HStack(alignment: .top, spacing: 14) {
                Text(HabitText.weekdayShort[day.weekday - 1])
                    .font(DS.Fonts.text(16, .bold))
                    .foregroundColor(DS.Colors.ink)
                    .frame(width: 46, height: 46)
                    .plate(accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Text(WorkoutDayNames.title(own: day.title, exercises: day.exercises.map(\.name)))
                        .font(DS.Fonts.text(17, .bold))
                        .foregroundColor(DS.Colors.textPrimary)
                    ForEach(Array(day.exercises.enumerated()), id: \.offset) { _, exercise in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(exercise.name).foregroundColor(DS.Colors.textPrimary)
                            Spacer(minLength: 8)
                            Text(MascotText.load(sets: exercise.sets, reps: exercise.reps, seconds: exercise.seconds, minutes: exercise.minutes)).foregroundColor(DS.Colors.textSecondary)
                        }
                        .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

private struct MascotSwapCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    let swap: MascotCard.Swap
    let send: (String) -> Void
    @Environment(\.sectionAccent) private var accent

    private var place: MascotStores.SwapPlace { chat.stores.place(of: swap) }

    var body: some View {
        MascotCardShell(chat: chat, item: item, tag: "Замена") {
            VStack(alignment: .leading, spacing: 3) {
                Text("Вместо: \(swap.inWorkout ?? swap.from)").font(DS.Fonts.display(20, relativeTo: .title3)).foregroundColor(DS.Colors.textPrimary)
                MascotCaption("Те же мышцы: \(swap.main.joined(separator: ", "))")
            }
            .fixedSize(horizontal: false, vertical: true)
            ForEach(swap.options, id: \.name) { option in row(option) }
            MascotCaption(note)
        }
    }

    private var note: String {
        switch place {
        case .workout(let index):
            let started = chat.stores.workouts.activeSession?.exercises[index].sets.contains { $0.done } ?? false
            return "«Взять» меняет только сегодняшнюю тренировку. Программа остаётся прежней."
                + (started ? " Отмеченные подходы этого упражнения начнутся заново." : "")
        case .program: return "«Взять» меняет упражнение в программе, во всех днях, где оно есть."
        case .nowhere: return "Этого упражнения нет в вашей программе: «Взять» предложит добавить новое."
        }
    }

    private func row(_ option: MascotCard.Swap.Option) -> some View {
        HStack(spacing: 12) {
            ExerciseTile(name: option.name, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(option.name).font(DS.Fonts.text(16, .semibold)).foregroundColor(DS.Colors.textPrimary)
                MascotCaption(MascotText.capital(option.muscles.joined(separator: ", ")) + " · " + option.needs.joined(separator: ", "))
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                if place == .nowhere { send("Добавь в программу: \(option.name)") } else { Task { await chat.take(option, for: item.id) } }
            } label: {
                Text("Взять")
                    .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.ink)
                    .padding(.horizontal, 14)
                    .frame(minHeight: DS.Metrics.minHitTarget)
                    .plate(accent, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Взять: \(option.name)")
        }
        .mascotRow()
    }
}

private struct MascotBalanceCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    let balance: MascotCard.Balance
    let send: (String) -> Void
    @State private var all = false

    /// Shown at once; the other ten are behind «Показать все».
    private static let main: Set<String> = ["грудь", "широчайшие", "квадрицепс", "ягодицы", "икры", "пресс", "бицепс", "трицепс"]

    var body: some View {
        let sorted = balance.muscles.sorted { $0.sets < $1.sets }
        let least = sorted.first { Self.main.contains($0.muscle) } ?? sorted.first
        let shown = all ? sorted : sorted.filter { Self.main.contains($0.muscle) }
        let name = least?.muscle ?? ""
        MascotCardShell(chat: chat, item: item, tag: "Подходы за неделю", second: MascotCardButton(title: "Понятно") { chat.close(item.id) },
                        main: MascotCardButton(title: "Добавить: \(name)") { send("Добавь упражнение на мышцы: \(name)") }) {
            ForEach(shown.isEmpty ? sorted : shown, id: \.muscle) { muscle in MascotMuscleRow(muscle: muscle) }
            if !all, !shown.isEmpty, shown.count < sorted.count {
                Button { withAnimation(DS.Motion.quick) { all = true } } label: {
                    HStack {
                        MascotCaption("Показать все: \(ReviewFormat.plural(sorted.count, "мышца", "мышцы", "мышц"))")
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(DS.Colors.textSecondary).accessibilityHidden(true)
                    }
                    .frame(minHeight: DS.Metrics.minHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Text("Меньше всего подходов: \(name). Белая черта: 10 подходов, хороший ориентир для роста.")
                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            if let own = balance.uncounted, !own.isEmpty { MascotCaption("Не посчитаны, их нет в базе: \(own.joined(separator: ", ")).") }
            if !item.sources.isEmpty { MascotSources(sources: item.sources) }
        }
    }
}

private struct MascotMuscleRow: View {
    let muscle: MascotCard.Muscle
    /// Ten sets are the mark, fifteen fill the bar.
    private static let full = 15.0

    private var color: Color {
        switch muscle.level {
        case "мало": return DS.Colors.workout
        case "средне": return DS.Colors.warning
        default: return DS.Colors.positive
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(MascotText.capital(muscle.muscle))
                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            FillBar(fraction: muscle.sets / Self.full, height: 10, color: color, track: DS.Colors.canvas)
                .overlay {
                    GeometryReader { proxy in
                        Capsule().fill(DS.Colors.textPrimary.opacity(0.8))
                            .frame(width: 2, height: 20)
                            .position(x: proxy.size.width * 10 / Self.full, y: proxy.size.height / 2)
                    }
                }
                .frame(width: 140)
            Text(WorkoutFormat.number(muscle.sets))
                .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                .foregroundColor(color)
                .frame(minWidth: 32, alignment: .trailing)
        }
        .frame(minHeight: 26)
        .accessibilityElement()
        .accessibilityLabel("\(muscle.muscle), подходов: \(WorkoutFormat.number(muscle.sets)), \(muscle.level)")
    }
}

// MARK: - Records that are already there

private struct MascotChangeCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    let change: MascotCard.Change
    @Environment(\.sectionAccent) private var accent

    /// «09:00, время не меняется»: what stays, when only the day moves.
    private var note: String? {
        guard change.record.type == .plan, change.after.date != nil, change.after.time == nil, let time = change.record.time else { return MascotText.when(change.record) }
        return "\(time), время не меняется"
    }

    var body: some View {
        MascotCardShell(chat: chat, item: item, tag: "Изменить \(change.record.type.word)", second: MascotCardButton(title: "Не менять") { chat.close(item.id) },
                        main: MascotCardButton(title: item.overlaps ? "Всё равно изменить" : "Изменить") { Task { await chat.save(item.id) } }) {
            MascotHead(title: change.record.title, note: note) { MascotRecordTile(record: change.record, size: 54) }
            // The text of a note is long: only what it becomes.
            if change.record.type != .note {
                box("Было", MascotText.lines(change.before, with: change.after, of: change.record), isNew: false)
                Image(systemName: "arrow.down")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(accent)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
            }
            box("Станет", MascotText.lines(change.after, with: change.after, of: change.record), isNew: true)
            if let warning = change.warning { MascotWarning(text: warning) }
        }
    }

    private func box(_ title: String, _ lines: [String], isNew: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            MascotCaption(title)
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line)
                    .font(DS.Fonts.text(17, isNew ? .bold : .medium))
                    .strikethrough(!isNew)
                    .foregroundColor(isNew ? DS.Colors.textPrimary : DS.Colors.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(DS.Colors.surfaceRaised, in: shape)
        .overlay(shape.strokeBorder(isNew ? accent : DS.Colors.edge, lineWidth: isNew ? 2 : 1))
        .accessibilityElement(children: .combine)
    }
}

private struct MascotDeleteCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    let record: MascotCard.Target

    private var fate: String {
        switch record.type {
        case .plan: return "План попадёт в «Недавно удалённые», оттуда его можно вернуть."
        case .habit: return "Привычка попадёт в «Недавно удалённые», оттуда её можно вернуть."
        case .goal: return "Цель попадёт в «Недавно удалённые», оттуда её можно вернуть."
        case .note: return "Заметка попадёт в «Недавно удалённые», оттуда её можно вернуть."
        case .exercise: return "Упражнение уйдёт из программы. Вернуть можно сразу, кнопкой «Отменить»."
        }
    }

    var body: some View {
        MascotCardShell(chat: chat, item: item, tag: "Удалить \(record.type.word)?", second: MascotCardButton(title: "Оставить") { chat.close(item.id) },
                        main: MascotCardButton(title: "Удалить", icon: "trash") { Task { await chat.save(item.id) } }) {
            MascotHead(title: record.title, note: MascotText.when(record)) { MascotRecordTile(record: record, size: 54) }
            MascotCaption(fate)
        }
    }
}

private struct MascotChooseCard: View {
    @ObservedObject var chat: MascotChat
    let item: MascotChat.Item
    let records: [MascotCard.Target]
    let send: (String) -> Void
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let types = Set(records.map(\.type))
        MascotCardShell(chat: chat, item: item, tag: types.count == 1 ? records[0].type.question : "Какая запись?") {
            ForEach(records, id: \.id) { record in
                Button { send(MascotText.said(record)) } label: {
                    HStack(spacing: 12) {
                        MascotRecordTile(record: record)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.title).font(DS.Fonts.text(16, .semibold)).foregroundColor(DS.Colors.textPrimary).multilineTextAlignment(.leading)
                            if let when = MascotText.when(record) { MascotCaption(when) }
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundColor(accent).accessibilityHidden(true)
                    }
                    .mascotRow()
                }
                .buttonStyle(PressScaleStyle())
            }
        }
    }
}

// MARK: - Done

/// «План создан», with «Отменить».
struct MascotDoneRow: View {
    @ObservedObject var chat: MascotChat
    let done: MascotChat.Done

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.system(size: 16, weight: .semibold)).foregroundColor(DS.Colors.positive).accessibilityHidden(true)
                Text(done.saved.text)
                    .font(DS.Fonts.text(16, .medium))
                    .foregroundColor(DS.Colors.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("pet-done")
                Button { Task { await chat.undo(done.id) } } label: {
                    Text("Отменить")
                        .font(DS.Fonts.text(16, .bold))
                        .foregroundColor(DS.Colors.lilac)
                        .frame(minHeight: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(done.isUndoing)
                .opacity(done.isUndoing ? 0.5 : 1)
                .accessibilityIdentifier("pet-undo")
            }
            if let error = done.error { MascotCaption(error) }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .background(DS.Colors.surface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.litEdge, lineWidth: 1))
    }
}
