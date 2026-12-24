import SwiftUI
import UIKit

/// Applies a pure change to the finance state; nil message means no status line. Returns nil once saved, else
/// the reason, so a sheet closes only on success and shows the reason otherwise.
struct FinanceApply {
    let run: (_ message: String?, _ change: (FinanceState) throws -> FinanceState) -> String?

    @discardableResult
    func callAsFunction(_ message: String?, _ change: (FinanceState) throws -> FinanceState) -> String? {
        run(message, change)
    }
}

// MARK: - Text and shared helpers

enum FinanceText {
    static let zone = TimeZone(identifier: "Asia/Qyzylorda") ?? TimeZone(secondsFromGMT: 5 * 3600)!

    private static func formatter(_ pattern: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.timeZone = zone
        f.dateFormat = pattern
        return f
    }

    private static let ymd = formatter("yyyy-MM-dd")
    private static let weekdayDay = formatter("EE, d MMMM")
    private static let dayMonthFormat = formatter("d MMMM")
    private static let standaloneMonth = formatter("LLLL")
    private static let shortDayFormat = formatter("d MMM")

    static func today() -> String { ymd.string(from: Date()) }

    static func currentMonth() -> String { String(today().prefix(7)) }

    static func date(_ day: String) -> Date? { ymd.date(from: day) }

    static func day(_ date: Date) -> String { ymd.string(from: date) }

    /// «Вт, 4 ноября»
    static func dayTitle(_ date: String) -> String {
        guard let d = ymd.date(from: date) else { return date }
        return capitalized(weekdayDay.string(from: d).replacingOccurrences(of: ".", with: ""))
    }

    /// «4 ноября»
    static func dayMonth(_ date: String) -> String {
        guard let d = ymd.date(from: date) else { return date }
        return dayMonthFormat.string(from: d)
    }

    /// «ноябрь»
    static func monthName(_ month: String) -> String {
        guard let d = ymd.date(from: month + "-01") else { return month }
        return standaloneMonth.string(from: d)
    }

    /// «октября», as in «Итоги октября».
    static func monthGenitive(_ month: String) -> String {
        guard let d = ymd.date(from: month + "-01") else { return month }
        let text = dayMonthFormat.string(from: d)
        return text.hasPrefix("1 ") ? String(text.dropFirst(2)) : text
    }

    static func capitalized(_ text: String) -> String {
        text.prefix(1).uppercased() + text.dropFirst()
    }

    static func money(_ minor: Int64) -> String {
        FinanceBudgeting.money(minor).replacingOccurrences(of: "-", with: "−")
    }

    /// «+12 000 ₸», «−3 400 ₸», «0 ₸».
    static func signed(_ minor: Int64) -> String {
        minor > 0 ? "+" + money(minor) : money(minor)
    }

    /// «150 000»: a sum without the sign of the currency, where the next one carries it.
    static func plain(_ minor: Int64) -> String { String(money(minor).dropLast(2)) }

    /// «22 дек»
    static func shortDay(_ date: String) -> String {
        guard let d = ymd.date(from: date) else { return date }
        return shortDayFormat.string(from: d).replacingOccurrences(of: ".", with: "")
    }

    /// Whole tenge typed into a field: digits only, at most a hundred billion, so minor units never overflow.
    static func tenge(_ raw: String) -> Int64? {
        let digits = raw.filter(\.isNumber)
        guard !digits.isEmpty, digits.count <= 11, let value = Int64(digits), value <= 100_000_000_000 else { return nil }
        return value
    }

    /// Whole tenge for an editable field: «25000».
    static func field(_ minor: Int64?) -> String {
        guard let minor, minor > 0 else { return "" }
        return String(minor / 100)
    }
}

enum FinanceEnvelopes {
    static func goals(_ state: FinanceState) -> [FinanceRecord] {
        state.records.filter { $0.kind == "goal" }
    }

    /// The envelope incomes go into: the one the owner chose, else the first that is not full yet.
    static func savingsGoal(_ state: FinanceState) -> FinanceRecord? {
        let all = goals(state)
        if let id = state.budget?.savingsGoalId, let chosen = all.first(where: { $0.id == id }) { return chosen }
        return all.first(where: { room($0) > 0 }) ?? all.first
    }

    static func room(_ goal: FinanceRecord) -> Int64 {
        max(0, (goal.amountMinor ?? 0) - (goal.savedMinor ?? 0))
    }
}

/// A small rounded chip for filters.
struct FilterChip: View {
    @Environment(\.sectionAccent) private var accent
    let title: String
    var isActive = false
    var showsChevron = true

    var body: some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down").font(DS.Fonts.text(11, .semibold, relativeTo: .caption2))
            }
        }
        .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
        .foregroundColor(isActive ? MoneyStyle.onAccent : DS.Colors.textPrimary)
        .padding(.horizontal, 12)
        .frame(minHeight: DS.Metrics.minHitTarget)
        .background(isActive ? accent : DS.Colors.surfaceRaised)
        .clipShape(Capsule())
        .contentShape(Capsule())
    }
}

/// One line of «label … amount».
struct MoneyRow: View {
    let label: String
    let value: String
    var emphasized = false
    var valueColor: Color = DS.Colors.textPrimary

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(emphasized ? .subheadline.weight(.semibold) : .subheadline)
                .foregroundColor(emphasized ? DS.Colors.textPrimary : DS.Colors.textSecondary)
            Spacer(minLength: 8)
            Text(value)
                .font(DS.Fonts.text(15, emphasized ? .semibold : .regular, relativeTo: .subheadline))
                .foregroundColor(valueColor)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Sheet chrome shared by the money sheets: title, «Готово», canvas background.
struct FinanceSheet<Content: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder let content: () -> Content
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Metrics.spacing16) {
                    content()
                }
                .padding(DS.Metrics.screenGutter)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(DS.Colors.canvas.ignoresSafeArea())
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Готово", action: onClose)
                }
            }
        }
        .tint(accent)
    }
}

struct HintRow: View {
    let hint: FinanceHint

    private var icon: (name: String, color: Color) {
        switch hint.kind {
        case .overLimit: return ("exclamationmark.circle", DS.Colors.destructive)
        case .pace, .nearLimit: return ("speedometer", DS.Colors.warning)
        case .growth: return ("arrow.up.right", DS.Colors.warning)
        case .recurring: return ("arrow.triangle.2.circlepath", DS.Colors.textSecondary)
        case .smallFrequent: return ("cart", DS.Colors.textSecondary)
        case .runway: return ("shield", hint.priority >= 70 ? DS.Colors.warning : DS.Colors.textSecondary)
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Metrics.spacing12) {
            Image(systemName: icon.name)
                .foregroundColor(icon.color)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(hint.text)
                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Обзор месяца

struct MonthReviewSheet: View {
    @ObservedObject var store: FinanceStore
    let today: String
    let month: String
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var confirmExport = false
    @State private var copied = false

    var body: some View {
        let review = FinanceBudgeting.review(store.state, month: month, today: today)
        let isCurrent = month == String(today.prefix(7))
        FinanceSheet(title: "Обзор: \(FinanceText.monthName(month))", onClose: onClose) {
            Card {
                VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                    MoneyRow(label: "Доходы", value: FinanceText.money(review.incomeMinor))
                    MoneyRow(label: isCurrent ? "Расходы на сегодня" : "Расходы", value: FinanceText.money(review.expenseMinor), emphasized: true)
                    MoneyRow(label: "Месяцем раньше", value: FinanceText.money(review.previousExpenseMinor))
                    if let average = review.averageExpenseMinor {
                        MoneyRow(label: "В среднем за полный месяц", value: FinanceText.money(average))
                    }
                }
            }
            MonthInsightsCard(insights: FinanceInsights.compute(store.state, month: month, today: today))
            if !review.limits.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                        SectionHeader("Лимиты")
                        ForEach(review.limits) { l in
                            MoneyRow(
                                label: l.category,
                                value: l.overMinor > 0
                                    ? "перерасход \(FinanceText.money(l.overMinor))"
                                    : "\(FinanceText.money(l.spentMinor)) из \(FinanceText.money(l.limitMinor))",
                                valueColor: l.overMinor > 0 ? DS.Colors.destructive : DS.Colors.textPrimary
                            )
                        }
                        if !isCurrent && review.savedOnLimitsMinor > 0 {
                            MoneyRow(label: "Осталось от лимитов", value: FinanceText.money(review.savedOnLimitsMinor), valueColor: DS.Colors.positive)
                        }
                    }
                }
            }
            if !review.paidPayments.isEmpty || !review.unpaidPayments.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: DS.Metrics.spacing8) {
                        SectionHeader("Платежи")
                        if !review.paidPayments.isEmpty {
                            Text("Оплачено: " + review.paidPayments.joined(separator: ", "))
                                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.textPrimary)
                        }
                        if !review.unpaidPayments.isEmpty {
                            Text((isCurrent ? "Ещё не оплачено: " : "Не оплачено: ") + review.unpaidPayments.joined(separator: ", "))
                                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                                .foregroundColor(isCurrent ? DS.Colors.textSecondary : DS.Colors.warning)
                        }
                    }
                }
            }
            if isCurrent {
                let hints = FinanceBudgeting.hints(store.state, today: today)
                if !hints.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                            SectionHeader("Все подсказки")
                            ForEach(hints) { HintRow(hint: $0) }
                        }
                    }
                }
            }
            Card {
                VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                    SectionHeader("Разбор в чате")
                    Text("Скопирует сводку с \(FinanceText.dayMonth(FinanceBudgeting.analysisStart(store.state))) и готовый запрос для Claude или ChatGPT. Имён людей и номеров счетов в тексте нет.")
                        .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                        .foregroundColor(DS.Colors.textSecondary)
                    PillButton(copied ? "Скопировано" : "Скопировать для чата", icon: "doc.on.doc", style: .secondary) {
                        confirmExport = true
                    }
                }
            }
        }
        .alert("Скопировать сводку?", isPresented: $confirmExport) {
            Button("Отмена", role: .cancel) {}
            Button("Скопировать") {
                UIPasteboard.general.string = FinanceBudgeting.exportText(store.state, today: today)
                copied = true
            }
        } message: {
            Text("Всё, что ты вставишь в чат, уйдёт в сторонний сервис. В тексте — итоги по месяцам и категориям, магазины, план и лимиты.")
        }
    }
}

// MARK: - Envelopes

/// One envelope opened from the «Конверты» row: progress, «Отложить / Забрать», income choice and the full history.
struct EnvelopeSheet: View {
    @ObservedObject var store: FinanceStore
    let goalId: String
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var movingEnvelope: EnvelopeMove? = nil
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var editingItems = false
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let goals = FinanceEnvelopes.goals(store.state)
        let savingsId = FinanceEnvelopes.savingsGoal(store.state)?.id
        FinanceSheet(title: goals.first { $0.id == goalId }?.title ?? "Конверт", onClose: onClose) {
            if let g = goals.first(where: { $0.id == goalId }) {
                EnvelopeRow(
                    goal: g,
                    places: FinanceBudgeting.envelopePlaces(g, in: store.state),
                    state: store.state,
                    receivesIncome: g.id == savingsId,
                    canChoose: goals.count > 1,
                    onMovePlace: { from, to in
                        apply(nil) { try FinanceBudgeting.relocate($0, goalId: g.id, from: from, to: to) }
                    },
                    onAdd: { movingEnvelope = EnvelopeMove(goal: g, isWithdraw: false) },
                    onWithdraw: { movingEnvelope = EnvelopeMove(goal: g, isWithdraw: true) },
                    onChoose: { apply(nil) { try FinanceBudgeting.updateBudget($0) { $0.savingsGoalId = g.id } } },
                    history: FinanceBudgeting.envelopeHistory(store.state, goalId: g.id),
                    onUndoLine: { line in
                        apply("\(line.amountMinor > 0 ? "Отложенные" : "Забранные") \(FinanceText.money(abs(line.amountMinor))) возвращены.") {
                            try FinanceBudgeting.undoEnvelopeLine($0, lineId: line.id)
                        }
                    }
                )
                EnvelopeItemsList(goal: g, onEdit: { editingItems = true }) { item in
                    apply("«\(item.title)» куплено, списано из конверта.") {
                        try FinanceBudgeting.markItemBought($0, goalId: g.id, itemId: item.id)
                    }
                }
                HStack(spacing: 14) {
                    IconPickButton(owner: .envelope(g.id), auto: MoneyIcon.envelope(g.title))
                    Button("Переименовать конверт") {
                        newTitle = g.title
                        renaming = true
                    }
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .foregroundColor(accent)
                    .frame(minHeight: DS.Metrics.minHitTarget)
                }
                Text("Деньги остаются на месте, но не входят в «Свободно».")
                    .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
            } else {
                Text("Конверта больше нет.")
                    .font(DS.Fonts.text(15, .medium))
                    .foregroundColor(DS.Colors.textSecondary)
            }
        }
        .presentationDetents([.medium, .large])
        .sheet(item: $movingEnvelope) { move in
            EnvelopeMoveSheet(move: move, state: store.state, apply: apply) { movingEnvelope = nil }
                .environment(\.sectionAccent, accent)
        }
        .sheet(isPresented: $editingItems) {
            if let g = FinanceEnvelopes.goals(store.state).first(where: { $0.id == goalId }) {
                EnvelopeItemsEditSheet(goal: g, apply: apply) { editingItems = false }
                    .environment(\.sectionAccent, accent)
            }
        }
        .alert("Название конверта", isPresented: $renaming) {
            TextField("Название", text: $newTitle)
            Button("Сохранить") {
                let name = newTitle
                apply("Конверт переименован.") { try FinanceBudgeting.renameEnvelope($0, goalId: goalId, title: name) }
            }
            Button("Отмена", role: .cancel) {}
        }
    }
}

/// What the envelope saves for: each item filled in order, «Хватает» when covered, «Куплено» on demand.
struct EnvelopeItemsList: View {
    @Environment(\.sectionAccent) private var accent
    let goal: FinanceRecord
    let onEdit: () -> Void
    let onBought: (EnvelopeItem) -> Void

    var body: some View {
        let fills = FinanceBudgeting.itemFills(goal)
        VStack(alignment: .leading, spacing: DS.Metrics.spacing8) {
            HStack {
                SectionHeader("На что копим")
                Spacer()
                Button(fills.isEmpty ? "Добавить" : "Изменить", action: onEdit)
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .foregroundColor(accent)
                    .frame(minHeight: DS.Metrics.minHitTarget)
            }
            ForEach(fills) { fill in
                itemRow(fill)
            }
        }
    }

    private func itemRow(_ fill: EnvelopeItemFill) -> some View {
        let bought = fill.item.bought == true
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: DS.Metrics.spacing8) {
                Text(fill.item.title)
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .strikethrough(bought)
                    .foregroundColor(bought ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                if fill.isEnough {
                    Text("Хватает")
                        .font(DS.Fonts.text(11, .semibold, relativeTo: .caption2))
                        .foregroundColor(DS.Colors.positive)
                }
                Spacer()
                Text(bought ? "куплено · \(FinanceText.money(fill.item.amountMinor))"
                            : "\(FinanceText.money(fill.filledMinor)) из \(FinanceText.money(fill.item.amountMinor))")
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .strikethrough(bought)
                    .foregroundColor(DS.Colors.textSecondary)
            }
            if !bought {
                ProgressView(value: Double(fill.filledMinor), total: Double(max(fill.item.amountMinor, 1)))
                    .tint(accent)
                Button("Куплено") { onBought(fill.item) }
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(accent)
                    .frame(minHeight: DS.Metrics.minHitTarget)
                    .accessibilityLabel("Отметить «\(fill.item.title)» купленным")
            }
        }
        .padding(12)
        .background(DS.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DS.Metrics.innerRadius))
    }
}

/// Add, edit, delete and drag to reorder the envelope's items; saved together.
struct EnvelopeItemsEditSheet: View {
    let goal: FinanceRecord
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var items: [EnvelopeItem]
    @State private var amounts: [String: String]
    @State private var newTitle = ""
    @State private var newAmount = ""
    @State private var error: String? = nil

    init(goal: FinanceRecord, apply: FinanceApply, onClose: @escaping () -> Void) {
        self.goal = goal
        self.apply = apply
        self.onClose = onClose
        let list = goal.items ?? []
        _items = State(initialValue: list)
        _amounts = State(initialValue: Dictionary(list.map { ($0.id, String($0.amountMinor / 100)) }, uniquingKeysWith: { a, _ in a }))
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach($items) { $item in
                        HStack {
                            TextField("Название", text: $item.title)
                                .strikethrough(item.bought == true)
                            TextField("₸", text: amountBinding(item.id))
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 120)
                                .disabled(item.bought == true)
                        }
                    }
                    .onMove { items.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { items.remove(atOffsets: $0) }
                } footer: {
                    Text("Деньги конверта заполняют позиции сверху вниз. Порядок меняется перетаскиванием.")
                }
                Section("Новая позиция") {
                    TextField("Название", text: $newTitle)
                    TextField("Сумма, ₸", text: $newAmount)
                        .keyboardType(.numberPad)
                    Button("Добавить") { add() }
                        .disabled(newTitle.trimmingCharacters(in: .whitespaces).isEmpty || newAmount.isEmpty)
                }
                if let error {
                    Text(error).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Позиции «\(goal.title)»")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена", action: onClose) }
                ToolbarItem(placement: .confirmationAction) { Button("Сохранить") { save() } }
            }
        }
    }

    private func amountBinding(_ id: String) -> Binding<String> {
        Binding(get: { amounts[id] ?? "" }, set: { amounts[id] = $0 })
    }

    private func add() {
        guard let tenge = FinanceText.tenge(newAmount), tenge > 0 else {
            error = "Введи сумму в тенге."
            return
        }
        let id = "item-" + UUID().uuidString.lowercased()
        items.append(EnvelopeItem(id: id, title: newTitle.trimmingCharacters(in: .whitespacesAndNewlines), amountMinor: tenge * 100))
        amounts[id] = String(tenge)
        newTitle = ""
        newAmount = ""
        error = nil
    }

    private func save() {
        var out: [EnvelopeItem] = []
        for var item in items {
            guard let tenge = FinanceText.tenge(amounts[item.id] ?? ""), tenge > 0,
                  !item.title.trimmingCharacters(in: .whitespaces).isEmpty else {
                error = "У каждой позиции нужны название и сумма."
                return
            }
            if item.bought != true { item.amountMinor = tenge * 100 }
            out.append(item)
        }
        let goalId = goal.id
        let list = out
        if let failure = apply("Позиции сохранены.", { try FinanceBudgeting.setEnvelopeItems($0, goalId: goalId, items: list) }) {
            error = failure
        } else {
            onClose()
        }
    }
}

struct EnvelopeMove: Identifiable {
    var id: String { goal.id + (isWithdraw ? "-out" : "-in") }
    let goal: FinanceRecord
    let isWithdraw: Bool
}

struct EnvelopeRow: View {
    @Environment(\.sectionAccent) private var accent
    let goal: FinanceRecord
    let places: [(place: EnvelopePlace, minor: Int64)]
    let state: FinanceState
    let receivesIncome: Bool
    let canChoose: Bool
    let onMovePlace: (_ from: EnvelopePlace, _ to: EnvelopePlace) -> Void
    let onAdd: () -> Void
    let onWithdraw: () -> Void
    let onChoose: () -> Void
    var history: [EnvelopeLogEntry] = []
    var onUndoLine: (EnvelopeLogEntry) -> Void = { _ in }

    @State private var showsAllHistory = false

    var body: some View {
        let saved = goal.savedMinor ?? 0
        let target = max(goal.amountMinor ?? 1, 1)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(goal.title)
                    .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textPrimary)
                if receivesIncome && canChoose {
                    Text("сюда с дохода")
                        .font(DS.Fonts.text(11, .regular, relativeTo: .caption2))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                Spacer()
                Text("\(FinanceText.money(saved)) из \(FinanceText.money(goal.amountMinor ?? 0))")
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            FillBar(fraction: Double(saved) / Double(target), height: 10, color: accent)
            // Where each part lies; a wrong answer is put right here.
            ForEach(places, id: \.place) { part in
                let look = state.placeLook(part.place)
                HStack(spacing: 8) {
                    Image(systemName: look.icon).frame(width: 22).accessibilityHidden(true)
                    Text("\(look.title) · \(FinanceText.money(part.minor))").lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    if !state.accountList.isEmpty {
                        Menu("Лежит не здесь") {
                            ForEach(PlacePicker.all(state.accountList).filter { $0.place != part.place }, id: \.place) { option in
                                Button(option.label) { onMovePlace(part.place, option.place) }
                            }
                        }
                        .foregroundColor(accent)
                        .frame(minHeight: DS.Metrics.minHitTarget)
                    }
                }
                .font(DS.Fonts.text(14, .medium, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
            }
            HStack(spacing: DS.Metrics.spacing16) {
                Button("Отложить", action: onAdd)
                    .disabled(FinanceEnvelopes.room(goal) == 0)
                Button("Забрать", action: onWithdraw)
                    .disabled(saved == 0)
                if canChoose && !receivesIncome {
                    Button("Откладывать сюда", action: onChoose)
                }
            }
            .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
            .foregroundColor(accent)
            .frame(minHeight: DS.Metrics.minHitTarget)
            if !history.isEmpty {
                Divider().overlay(DS.Colors.hairline)
                ForEach(showsAllHistory ? history : Array(history.prefix(3))) { line in
                    EnvelopeHistoryLine(line: line, account: state.accountTitle(line.account)) { onUndoLine(line) }
                }
                if history.count > 3 {
                    Button(showsAllHistory ? "Свернуть историю" : "Вся история (\(history.count))") { showsAllHistory.toggle() }
                        .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                        .foregroundColor(accent)
                        .frame(minHeight: DS.Metrics.minHitTarget)
                }
            }
        }
        .padding(12)
        .background(DS.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: DS.Metrics.innerRadius))
    }
}

/// «12 ноября · отложил 82 000 ₸ · Отменить»
struct EnvelopeHistoryLine: View {
    @Environment(\.sectionAccent) private var accent
    let line: EnvelopeLogEntry
    let account: String?
    let onUndo: () -> Void

    var body: some View {
        HStack(spacing: DS.Metrics.spacing8) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(line.amountMinor > 0 ? "Отложил" : "Забрал") \(FinanceText.money(abs(line.amountMinor)))")
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .foregroundColor(line.amountMinor > 0 ? DS.Colors.positive : DS.Colors.textPrimary)
                Text(FinanceText.dayMonth(line.date) + (line.outside == true ? " · вне счетов" : account.map { " · " + $0 } ?? ""))
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            Spacer()
            Button("Отменить", action: onUndo)
                .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                .foregroundColor(accent)
                .frame(minHeight: DS.Metrics.minHitTarget)
                .accessibilityLabel("Отменить: \(line.amountMinor > 0 ? "отложил" : "забрал") \(FinanceText.money(abs(line.amountMinor)))")
        }
    }
}

/// Picks the envelope and the amount for a set-aside offer; the offer's own button keeps the suggested ones.
struct SetAsideChoiceSheet: View {
    @Environment(\.sectionAccent) private var accent
    let goals: [FinanceRecord]
    let suggestedMinor: Int64
    /// Offered as the place of the money; empty when the place is already known.
    let accounts: [FinanceAccount]
    /// Runs the set-aside; returns the reason when it failed.
    let commit: (_ goalId: String, _ amountMinor: Int64, _ place: EnvelopePlace) -> String?
    let onClose: () -> Void

    @State private var goalId: String
    @State private var place: EnvelopePlace
    @State private var amount: String
    @State private var error: String? = nil

    init(goals: [FinanceRecord], initialGoalId: String?, suggestedMinor: Int64, accounts: [FinanceAccount] = [], initialPlace: EnvelopePlace = .unplaced,
         commit: @escaping (_ goalId: String, _ amountMinor: Int64, _ place: EnvelopePlace) -> String?, onClose: @escaping () -> Void) {
        self.goals = goals
        self.suggestedMinor = suggestedMinor
        self.accounts = accounts
        _place = State(initialValue: initialPlace)
        self.commit = commit
        self.onClose = onClose
        _goalId = State(initialValue: initialGoalId ?? goals.first?.id ?? "")
        _amount = State(initialValue: FinanceText.field(suggestedMinor))
    }

    private var goal: FinanceRecord? { goals.first { $0.id == goalId } }

    private var buttonTitle: String {
        guard let goal, let tenge = FinanceText.tenge(amount), tenge > 0 else { return "Отложить" }
        return "В «\(goal.title)» \(FinanceText.money(tenge * 100))"
    }

    var body: some View {
        FinanceSheet(title: "Куда отложить", onClose: onClose) {
            ForEach(goals) { g in
                Button { goalId = g.id; error = nil } label: {
                    HStack {
                        Image(systemName: g.id == goalId ? "largecircle.fill.circle" : "circle")
                            .foregroundColor(g.id == goalId ? accent : DS.Colors.textSecondary)
                            .accessibilityHidden(true)
                        Text(g.title).foregroundColor(DS.Colors.textPrimary)
                        Spacer()
                        Text("\(FinanceText.money(g.savedMinor ?? 0)) из \(FinanceText.money(g.amountMinor ?? 0))")
                            .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                            .foregroundColor(DS.Colors.textSecondary)
                    }
                    .frame(minHeight: DS.Metrics.minHitTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(g.id == goalId ? .isSelected : [])
            }
            TextField("Сумма, ₸", text: $amount)
                .keyboardType(.numberPad)
                .moneyField()
                .onChange(of: amount) { _, _ in error = nil }
            if !accounts.isEmpty { PlacePicker(title: "Где лежат деньги", place: $place, options: PlacePicker.all(accounts)) }
            if let goal, let tenge = FinanceText.tenge(amount), tenge * 100 > FinanceEnvelopes.room(goal) {
                Text("Цель «\(goal.title)» вырастет до \(FinanceText.money((goal.savedMinor ?? 0) + tenge * 100)).")
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            if let error {
                Text(error).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            PillButton(buttonTitle, style: .primary, isEnabled: goal != nil && !amount.isEmpty) { save() }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let tenge = FinanceText.tenge(amount), tenge > 0 else {
            error = "Введи сумму в тенге."
            return
        }
        if let failure = commit(goalId, tenge * 100, place) { error = failure } else { onClose() }
    }
}

// MARK: - Plan sheets

struct LimitsEditSheet: View {
    @Environment(\.sectionAccent) private var accent
    @ObservedObject var store: FinanceStore
    let today: String
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var values: [String: String] = [:]
    @State private var categories: [String] = []
    @State private var error: String? = nil
    @State private var auto: [String: Int64] = [:]

    /// Income-like categories never get a limit.
    private static let skipped: Set<String> = ["Пополнения", "Зарплата"]

    var body: some View {
        FinanceSheet(title: "Лимиты месяца", onClose: onClose) {
            Text("Лимит — сколько готов потратить на категорию за месяц. Пустое поле — авто: среднее за 3 месяца. Обязательные платежи сюда не входят.")
                .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                .foregroundColor(DS.Colors.textSecondary)
            PillButton("Предложить по тратам с \(FinanceText.dayMonth(FinanceBudgeting.analysisStart(store.state)))", icon: "wand.and.stars", style: .secondary) {
                suggest()
            }
            Card {
                VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                    ForEach(categories, id: \.self) { category in
                        HStack {
                            IconPickButton(owner: .category(category), auto: MoneyIcon.category(category), size: 34)
                            Text(category)
                                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.textPrimary)
                            Spacer()
                            // Empty: the 3-month average, recomputed each month.
                            TextField(auto[category].map { "авто " + FinanceText.field($0) } ?? "0", text: binding(category))
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 110)
                                .moneyField()
                                .accessibilityLabel("Лимит «\(category)», тенге")
                            Text("₸").foregroundColor(DS.Colors.textSecondary)
                        }
                    }
                    if !remaining.isEmpty {
                        Menu {
                            ForEach(remaining, id: \.self) { c in
                                Button(c) { categories.append(c) }
                            }
                        } label: {
                            Label("Добавить категорию", systemImage: "plus")
                                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                                .foregroundColor(accent)
                                .frame(minHeight: DS.Metrics.minHitTarget)
                        }
                    }
                }
            }
            if let error {
                Text(error).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            PillButton("Сохранить", style: .primary) { save() }
        }
        .onAppear(perform: load)
    }

    private var remaining: [String] {
        MerchantCategories.all.filter { !Self.skipped.contains($0) && !categories.contains($0) }
    }

    private func binding(_ category: String) -> Binding<String> {
        Binding(get: { values[category] ?? "" }, set: { values[category] = $0.filter(\.isNumber) })
    }

    private func load() {
        let limits = store.state.budget?.limits ?? [:]
        values = limits.mapValues { FinanceText.field($0) }
        auto = FinanceBudgeting.suggestedLimits(store.state, today: today)
        var names = Set(limits.keys).union(auto.keys.filter { !Self.skipped.contains($0) })
        let start = FinanceBudgeting.analysisStart(store.state)
        for r in store.state.records where r.kind == "expense" && r.excluded != true && r.obligationId == nil && (r.date ?? "") >= start {
            let c = r.category ?? "Без категории"
            if !Self.skipped.contains(c) { names.insert(c) }
        }
        categories = ordered(names)
    }

    private func suggest() {
        let suggested = FinanceBudgeting.suggestedLimits(store.state, today: today)
        guard !suggested.isEmpty else {
            error = "Пока нет ни одного полного месяца трат с начала анализа — предложить нечего."
            return
        }
        error = nil
        for (c, v) in suggested where !Self.skipped.contains(c) { values[c] = FinanceText.field(v) }
        categories = ordered(Set(categories).union(suggested.keys.filter { !Self.skipped.contains($0) }))
    }

    private func ordered(_ names: Set<String>) -> [String] {
        let known = MerchantCategories.all.filter { names.contains($0) }
        return known + names.subtracting(known).sorted()
    }

    private func save() {
        var limits: [String: Int64] = [:]
        for (c, raw) in values where !raw.isEmpty {
            guard let tenge = FinanceText.tenge(raw), tenge > 0, tenge < 1_000_000_000 else {
                error = "Проверь сумму у «\(c)»."
                return
            }
            limits[c] = tenge * 100
        }
        if let failure = apply("Лимиты сохранены.", { try FinanceBudgeting.setLimits($0, limits) }) {
            error = failure
        } else {
            onClose()
        }
    }
}

struct PaymentLinkSheet: View {
    @ObservedObject var store: FinanceStore
    let today: String
    let obligation: FinanceRecord
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var error: String? = nil

    var body: some View {
        let candidates = FinanceBudgeting.paymentCandidates(store.state, obligation: obligation, today: today)
        FinanceSheet(title: "Чем оплачен «\(obligation.title)»", onClose: onClose) {
            PillButton("Оплачен без операции", icon: "checkmark", style: .primary) {
                finish(apply("«\(obligation.title)» отмечен оплаченным.") {
                    try FinanceBudgeting.togglePaidByHand($0, obligationId: obligation.id, today: today)
                })
            }
            Text("Наличными, с чужой карты или выписки ещё нет. Или выбери операцию ниже — сначала самые близкие по сумме; получатель запомнится, и в следующий раз приложение предложит его само.")
                .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                .foregroundColor(DS.Colors.textSecondary)
            if let error {
                Text(error).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            if candidates.isEmpty {
                Text("В этом месяце нет расходов без отметки. Можно добавить расход через «+» или загрузить выписку.")
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            Card {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(candidates) { r in
                        Button {
                            finish(apply("«\(obligation.title)» оплачен.") {
                                try FinanceBudgeting.linkPayment($0, recordId: r.id, obligationId: obligation.id)
                            })
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.title).font(DS.Fonts.text(15, .regular, relativeTo: .subheadline)).foregroundColor(DS.Colors.textPrimary).lineLimit(2)
                                    Text(FinanceText.dayMonth(r.date ?? "")).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.textSecondary)
                                }
                                Spacer()
                                Text(FinanceText.money(r.amountMinor ?? 0))
                                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                                    .foregroundColor(DS.Colors.textPrimary)
                            }
                            .frame(minHeight: DS.Metrics.minHitTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().background(DS.Colors.hairline)
                    }
                }
            }
        }
    }

    private func finish(_ failure: String?) {
        if let failure { error = failure } else { onClose() }
    }
}

struct EnvelopeMoveSheet: View {
    let move: EnvelopeMove
    let state: FinanceState
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var amount = ""
    @State private var error: String? = nil
    /// Set when the amount is above what is left to the target; the next tap grows the target.
    @State private var growTarget = false
    @State private var place: EnvelopePlace
    /// The parts of the envelope, for taking back.
    private let held: [(place: EnvelopePlace, minor: Int64)]

    init(move: EnvelopeMove, state: FinanceState, apply: FinanceApply, onClose: @escaping () -> Void) {
        self.move = move
        self.state = state
        self.apply = apply
        self.onClose = onClose
        held = FinanceBudgeting.envelopePlaces(move.goal, in: state)
        // Taking back starts on the biggest part.
        _place = State(initialValue: move.isWithdraw ? held.max(by: { $0.minor < $1.minor })?.place ?? .unplaced
                                                     : FinanceBudgeting.defaultPlace(state, today: FinanceText.today()))
    }

    private var limit: Int64 {
        guard move.isWithdraw else { return FinanceEnvelopes.room(move.goal) }
        return held.first { $0.place == place }?.minor ?? 0
    }

    private var options: [(place: EnvelopePlace, label: String)] {
        guard move.isWithdraw else { return PlacePicker.all(state.accountList) }
        return held.map { (place: $0.place, label: state.placeLook($0.place).title + " · " + FinanceText.money($0.minor)) }
    }

    var body: some View {
        FinanceSheet(title: move.isWithdraw ? "Забрать из «\(move.goal.title)»" : "Отложить в «\(move.goal.title)»", onClose: onClose) {
            Text(move.isWithdraw ? "Сейчас отложено \(FinanceText.money(limit))." : "До цели осталось \(FinanceText.money(limit)).")
                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textSecondary)
            if options.count > 1 {
                PlacePicker(title: move.isWithdraw ? "Откуда" : "Где лежат деньги", place: $place, options: options)
                    .onChange(of: place) { _, _ in
                        growTarget = false
                        error = nil
                    }
            }
            Text(state.placeNote(place, isWithdraw: move.isWithdraw))
                .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                .foregroundColor(DS.Colors.textSecondary)
            TextField("Сумма, ₸", text: $amount)
                .keyboardType(.numberPad)
                .moneyField()
                .onChange(of: amount) { _, _ in
                    growTarget = false
                    error = nil
                }
            if let error {
                Text(error).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(growTarget ? DS.Colors.textSecondary : DS.Colors.destructive)
            }
            PillButton(growTarget ? "Отложить и поднять цель" : (move.isWithdraw ? "Забрать" : "Отложить"),
                       style: .primary, isEnabled: !amount.isEmpty) { save() }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard let tenge = FinanceText.tenge(amount), tenge > 0 else {
            error = "Введи сумму в тенге."
            return
        }
        let minor = tenge * 100
        if minor > limit {
            if move.isWithdraw {
                error = "Отложено меньше."
                return
            }
            if !growTarget {
                growTarget = true
                error = "Это больше, чем осталось до цели. Цель вырастет до \(FinanceText.money((move.goal.savedMinor ?? 0) + minor))."
                return
            }
        }
        let goalId = move.goal.id
        let raise = growTarget
        let place = self.place
        let failure: String?
        if move.isWithdraw {
            failure = apply("Забрано \(FinanceText.money(minor)).") {
                try FinanceBudgeting.withdraw($0, amountMinor: minor, goalId: goalId, place: place)
            }
        } else {
            failure = apply("Отложено \(FinanceText.money(minor)).") {
                try FinanceBudgeting.setAside($0, amountMinor: minor, goalId: goalId, raiseTarget: raise, place: place)
            }
        }
        if let failure { error = failure; growTarget = false } else { onClose() }
    }
}

struct NewEnvelopeSheet: View {
    let state: FinanceState
    let today: String
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var title = "Подушка"
    @State private var target = ""
    @State private var saved = ""
    /// Nil until the owner picks: the account the app would suggest.
    @State private var chosenPlace: EnvelopePlace?
    @State private var hasDue = false
    @State private var due = Calendar.current.date(byAdding: .month, value: 6, to: Date()) ?? Date()
    @State private var error: String? = nil
    /// The envelope just made must not read as a taken name while the sheet closes.
    @State private var isSaved = false
    @Environment(\.sectionAccent) private var accent

    private var isTaken: Bool { !isSaved && FinanceBudgeting.isTitleTaken(title, kind: "goal", in: state) }

    var body: some View {
        FinanceSheet(title: "Новый конверт", onClose: onClose) {
            TextField("Название", text: $title)
                .moneyField()
            if isTaken {
                Text("Такой конверт уже есть").font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            TextField("Сколько хочешь собрать, ₸", text: $target)
                .keyboardType(.numberPad)
                .moneyField()
            Toggle("К определённой дате", isOn: $hasDue.animation())
                .font(DS.Fonts.text(16, .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .tint(accent)
            if hasDue {
                DatePicker("Собрать к", selection: $due, in: Date()..., displayedComponents: .date)
                    .font(DS.Fonts.text(16, .medium))
                    .foregroundColor(DS.Colors.textPrimary)
                    .tint(accent)
                    .environment(\.locale, Locale(identifier: "ru_RU"))
            }
            TextField("Уже отложено, ₸ — необязательно", text: $saved)
                .keyboardType(.numberPad)
                .moneyField()
            if !saved.filter(\.isNumber).isEmpty {
                PlacePicker(title: "Где лежат деньги", place: Binding(get: { place }, set: { chosenPlace = $0 }),
                            options: PlacePicker.all(state.accountList))
                Text(state.placeNote(place, isWithdraw: false))
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            if let error {
                Text(error).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            PillButton("Создать", style: .primary, isEnabled: !title.trimmingCharacters(in: .whitespaces).isEmpty && !target.isEmpty && !isTaken) { save() }
        }
        .presentationDetents([.medium, .large])
    }

    private var place: EnvelopePlace { chosenPlace ?? FinanceBudgeting.defaultPlace(state, today: today) }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let goal = FinanceText.tenge(target), goal > 0 else {
            error = "Введи сумму цели в тенге."
            return
        }
        guard saved.filter(\.isNumber).isEmpty || FinanceText.tenge(saved) != nil else {
            error = "Проверь, сколько уже отложено."
            return
        }
        let already = FinanceText.tenge(saved) ?? 0
        guard already <= goal else {
            error = "Отложено больше, чем цель."
            return
        }
        let dueDay: String? = hasDue ? Self.ymd.string(from: due) : nil
        if let dueDay, dueDay <= today {
            error = "Дата должна быть позже сегодняшней."
            return
        }
        let draft = FinanceDraft(kind: "goal", title: name, amountMinor: goal * 100, savedMinor: already * 100, dueDate: dueDay)
        let date = today
        let place = self.place
        let failure = apply("Конверт «\(name)» создан.") { state in
            let before = Set(state.records.map(\.id))
            let next = try commitFinance(state: state, drafts: [draft], batchId: UUID().uuidString, nowDate: date)
            guard already > 0, place != .unplaced,
                  let id = next.records.first(where: { $0.kind == "goal" && !before.contains($0.id) })?.id else { return next }
            return try FinanceBudgeting.relocate(next, goalId: id, from: .unplaced, to: place)
        }
        if let failure {
            error = failure
        } else {
            isSaved = true
            onClose()
        }
    }

    private static let ymd: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = FinanceText.zone
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
}

// MARK: - Balance without accounts

struct ReconcileCard: View {
    let snapshot: BudgetSnapshot?
    let onReconcile: () -> Void

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                SectionHeader("Остаток на счетах")
                if let s = snapshot, let accounts = s.onAccountsMinor {
                    MoneyRow(label: s.asOf.map { "на \(FinanceText.dayMonth($0))" } ?? "сейчас", value: FinanceText.money(accounts), emphasized: true)
                    if s.isStale, let age = s.statementAgeDays {
                        Text("Последнему остатку \(age) дн. Загрузи свежие выписки или сверь остаток.")
                            .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                            .foregroundColor(DS.Colors.warning)
                    }
                } else {
                    Text("Остаток ещё не указан.")
                        .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                Text("Между выписками можно ввести, сколько сейчас на картах. Разница станет поправкой остатка — не доходом и не расходом.")
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
                PillButton("Сверить", icon: "checkmark.circle", style: .secondary, action: onReconcile)
            }
        }
    }
}

struct ReconcileSheet: View {
    let today: String
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var amount = ""
    @State private var error: String? = nil

    var body: some View {
        FinanceSheet(title: "Сверка остатка", onClose: onClose) {
            Text("Сколько сейчас на всех картах и счетах вместе, без отложенного наличными.")
                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textSecondary)
            TextField("Сумма, ₸", text: $amount)
                .keyboardType(.numberPad)
                .moneyField()
                .accessibilityLabel("Остаток на всех счетах, тенге")
            if let error {
                Text(error).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            PillButton("Сохранить", style: .primary, isEnabled: !amount.isEmpty) { save() }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard let tenge = FinanceText.tenge(amount) else {
            error = "Введи сумму в тенге."
            return
        }
        let date = today
        let failure = apply("Остаток сверен.") {
            try FinanceBudgeting.reconcile($0, totalMinor: tenge * 100, today: date, id: UUID().uuidString)
        }
        if let failure { error = failure } else { onClose() }
    }
}

// MARK: - Hand-entered history

enum ManualKind {
    static func title(_ kind: String) -> String {
        switch kind {
        case "balance": return "Остаток"
        case "income": return "Доход"
        case "expense": return "Расход"
        case "obligation": return "Регулярный платёж"
        case "planned_income": return "Ожидаемый доход"
        case "goal": return "Конверт"
        default: return "Запись"
        }
    }

    static func frequency(_ value: String?) -> String? {
        switch value {
        case "monthly": return "каждый месяц"
        case "weekly": return "каждую неделю"
        default: return nil
        }
    }
}

/// What the owner added by «+», voice or text, the last added first; a tap opens it for a fix or removal.
struct ManualEntriesCard: View {
    @Environment(\.sectionAccent) private var accent
    let state: FinanceState
    let onEdit: (FinanceRecord) -> Void

    @State private var isOpen = false
    @State private var showsAll = false
    private static let shortList = 5

    var body: some View {
        let entries = FinanceBudgeting.manualEntries(state)
        let shown = showsAll ? entries : Array(entries.prefix(Self.shortList))
        if !entries.isEmpty {
            MoneyFoldHeader("Добавлено вручную", count: entries.count, isOpen: isOpen) {
                withAnimation(DS.Motion.quick) { isOpen.toggle() }
            }
            .accessibilityIdentifier("manual-entries")
            if isOpen { Card {
                VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                    ForEach(shown, id: \.id) { record in
                        ManualEntryRow(record: record) { onEdit(record) }
                        if record.id != shown.last?.id {
                            Divider()
                        }
                    }
                    if entries.count > Self.shortList {
                        Button(showsAll ? "Свернуть" : "Показать все (\(entries.count))") {
                            withAnimation(DS.Motion.quick) { showsAll.toggle() }
                        }
                        .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                        .foregroundColor(accent)
                        .frame(minHeight: DS.Metrics.minHitTarget)
                        .accessibilityIdentifier("manual-entries-toggle")
                    }
                }
            } }
        }
    }
}

struct ManualEntryRow: View {
    let record: FinanceRecord
    let onTap: () -> Void

    private var subtitle: String {
        var parts = [ManualKind.title(record.kind)]
        switch record.kind {
        case "income", "expense":
            if let c = record.category { parts.append(c) }
            if let d = record.date { parts.append(FinanceText.dayMonth(d)) }
            if record.excluded == true { parts.append("не учитывается") }
        case "balance":
            if let d = record.date { parts.append("на " + FinanceText.dayMonth(d)) }
        case "obligation", "planned_income":
            if let f = ManualKind.frequency(record.frequency) { parts.append(f) }
        case "goal":
            parts.append("отложено " + FinanceText.money(record.savedMinor ?? 0))
        default:
            break
        }
        return parts.joined(separator: " · ")
    }

    private var amount: String {
        let value = record.amountMinor ?? 0
        switch record.kind {
        case "income": return "+" + FinanceText.money(value)
        case "expense": return "−" + FinanceText.money(value)
        default: return FinanceText.money(value)
        }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .center, spacing: DS.Metrics.spacing12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title)
                        .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                        .foregroundColor(DS.Colors.textPrimary)
                        .lineLimit(2)
                    Text(subtitle)
                        .font(DS.Fonts.text(11, .regular, relativeTo: .caption2))
                        .foregroundColor(DS.Colors.textSecondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                Text(amount)
                    .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                    .foregroundColor(record.kind == "income" ? DS.Colors.positive : DS.Colors.textPrimary)
                Image(systemName: "chevron.right")
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            .frame(minHeight: DS.Metrics.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Изменить или удалить")
    }
}

/// Fix or remove a hand-entered record; «Свободно», the plan and the envelopes recount at once.
struct ManualEditSheet: View {
    let record: FinanceRecord
    /// Nil when saved; otherwise the reason, and the sheet stays open.
    let onSave: (FinanceBudgeting.ManualEdit) -> String?
    let onDelete: () -> Void
    let onCancel: () -> Void

    @State private var kind = ""
    @State private var title = ""
    @State private var amount = ""
    @State private var date = Date()
    @State private var category = ""
    @State private var frequency = "monthly"
    @State private var note = ""
    @State private var excluded = false
    @State private var error: String?

    private var isFlow: Bool { record.kind == "income" || record.kind == "expense" }
    private var hasDate: Bool { isFlow || record.kind == "balance" }
    private var hasFrequency: Bool { record.kind == "obligation" || record.kind == "planned_income" }

    private static let ymd = PlanDateTime.formatter("yyyy-MM-dd", timeZone: "Asia/Qyzylorda")

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if isFlow {
                        Picker("Тип", selection: $kind) {
                            Text("Расход").tag("expense")
                            Text("Доход").tag("income")
                        }
                        .pickerStyle(.segmented)
                    } else {
                        LabeledContent("Тип", value: ManualKind.title(record.kind))
                    }
                    TextField("Название", text: $title)
                    TextField(record.kind == "goal" ? "Цель, ₸" : "Сумма, ₸", text: $amount)
                        .keyboardType(.decimalPad)
                    if hasDate {
                        DatePicker("Дата", selection: $date, displayedComponents: .date)
                            .environment(\.locale, Locale(identifier: "ru_RU"))
                            .environment(\.timeZone, TimeZone(identifier: "Asia/Qyzylorda") ?? .current)
                    }
                    if hasFrequency {
                        Picker("Как часто", selection: $frequency) {
                            Text("Каждый месяц").tag("monthly")
                            Text("Каждую неделю").tag("weekly")
                        }
                        .pickerStyle(.segmented)
                    }
                    if record.kind == "goal" {
                        Text("Отложено \(FinanceText.money(record.savedMinor ?? 0)). Положить или забрать деньги можно в самом конверте на вкладке «Отложено».")
                            .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                            .foregroundColor(DS.Colors.textSecondary)
                    }
                }
                if isFlow {
                    Section("Категория") {
                        Picker("Категория", selection: $category) {
                            ForEach(categoryOptions, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                Section {
                    TextField("Заметка", text: $note, axis: .vertical)
                    if hasDate {
                        Toggle("Не учитывать в итогах", isOn: $excluded)
                    }
                }
                if let error {
                    Section {
                        Text(error).font(DS.Fonts.text(13, .regular, relativeTo: .footnote)).foregroundColor(DS.Colors.destructive)
                    }
                }
                Section {
                    Button("Удалить запись", role: .destructive, action: onDelete)
                }
            }
            .navigationTitle("Запись")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) { Button("Сохранить", action: save).bold() }
            }
            .onAppear(perform: load)
        }
    }

    private var categoryOptions: [String] {
        var options = MerchantCategories.all
        if let current = record.category, !options.contains(current) { options.insert(current, at: 0) }
        return options
    }

    private func load() {
        kind = record.kind
        title = record.title
        amount = record.amountMinor.map { String(format: "%.2f", Double($0) / 100).replacingOccurrences(of: ".00", with: "") } ?? ""
        if let day = record.date, let parsed = Self.ymd.date(from: day) { date = parsed }
        category = record.category ?? "Без категории"
        frequency = record.frequency ?? "monthly"
        note = record.note ?? ""
        excluded = record.excluded == true
    }

    private func save() {
        let typed = amount.replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace }
        guard let minor = try? parseKzt(typed) else {
            error = "Введите сумму числом."
            return
        }
        let edit = FinanceBudgeting.ManualEdit(
            kind: kind,
            title: title,
            amountMinor: minor,
            date: hasDate ? Self.ymd.string(from: date) : nil,
            category: isFlow ? category : nil,
            frequency: hasFrequency ? frequency : nil,
            note: note,
            excluded: hasDate ? excluded : nil
        )
        error = onSave(edit)
    }
}
