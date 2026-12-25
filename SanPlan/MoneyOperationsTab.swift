import SwiftUI

/// «Операции» (sketch 05): what came and went, one block per day, every operation with its own picture.
struct MoneyOperationsTab: View {
    @ObservedObject var store: FinanceStore
    let today: String
    @Binding var filter: LedgerFilter
    @Binding var suggestions: [StatementImport.MergeSuggestion]
    @Binding var errorMessage: String?
    let isReading: Bool
    let onPick: () -> Void
    let onEdit: (FinanceRecord) -> Void
    let onDelete: (FinanceRecord) -> Void
    let onCategory: (FinanceRecord) -> Void

    @State private var pageSize = MoneyOperationsTab.page
    @State private var showsFilters = false
    @State private var showsReview = false
    @Environment(\.sectionAccent) private var accent

    private static let page = 30

    var body: some View {
        let days = store.ledger(filter)
        let count = days.reduce(0) { $0 + $1.entries.count }
        VStack(alignment: .leading, spacing: DS.Metrics.blockGap) {
            totals(days)
            if showsFilters || isNarrowed { filters(count: count) }
            HStack(spacing: 6) {
                FilterChips(title: "Какие операции показать", selection: $filter.kind,
                            options: [(.all, "Все"), (.expense, "Расходы"), (.income, "Доходы"), (.transfer, "Переводы")], sidePadding: 10)
                MoneyRoundButton(icon: "arrow.down.doc", label: "Загрузить выписку", isBusy: isReading, action: onPick)
                    .accessibilityHint("Импорт PDF-выписки")
                    .accessibilityIdentifier("statement-import")
                    .tourTarget("money.statements")
                    .padding(.vertical, -6)
            }
            questions
            if days.isEmpty {
                Text(isNarrowed || filter.kind != .all ? "Ничего не найдено." : "Операций за \(periodTitle) нет.")
                    .font(DS.Fonts.text(15, .medium))
                    .foregroundColor(DS.Colors.textSecondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, DS.Metrics.spacing8)
            }
            ForEach(paged(days)) { dayBlock($0) }
            if count > pageSize {
                MoneyTextButton("Показать ещё · \(count - pageSize)") { pageSize += Self.page }
                    .frame(maxWidth: .infinity)
            }
        }
        .animation(DS.Motion.quick, value: store.state.records.count)
        .onChange(of: filter) { _, _ in pageSize = Self.page }
        .sheet(isPresented: $showsReview) {
            AccountReviewSheet(store: store, today: today) { showsReview = false }
                .environment(\.sectionAccent, accent)
        }
    }

    // MARK: Came and went

    private func totals(_ days: [LedgerDay]) -> some View {
        // The chips below pick what is listed; the two sums stay the whole period's.
        var all = filter
        all.kind = .all
        let sums = FinanceBudgeting.ledgerTotals(filter.kind == .all ? days : store.ledger(all))
        return HStack(spacing: DS.Metrics.blockGap) {
            totalTile("Пришло", icon: "arrow.down", color: DS.Colors.money, minor: sums.incomeMinor)
            totalTile("Ушло", icon: "arrow.up", color: DS.Colors.workout, minor: sums.expenseMinor)
            Button { withAnimation(DS.Motion.quick) { showsFilters.toggle() } } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(showsFilters ? accent : DS.Colors.textPrimary)
                    .frame(width: DS.Metrics.minHitTarget, height: 60)
                    .block(radius: 16)
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Поиск и фильтры")
            .accessibilityValue(showsFilters || isNarrowed ? "открыты" : "закрыты")
            .accessibilityIdentifier("operations-filters")
        }
    }

    private func totalTile(_ title: String, icon: String, color: Color, minor: Int64) -> some View {
        HStack(spacing: 8) {
            IconTile(icon: icon, color: color, size: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                Text(FinanceText.money(minor)).font(DS.Fonts.text(17, .bold)).minimumScaleFactor(0.6)
            }
            .foregroundColor(DS.Colors.textPrimary)
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 60)
        .block(radius: 16)
        .accessibilityElement(children: .combine)
    }

    // MARK: Search and filters

    /// Something besides the chips narrows the list: the panel stays open so it is seen.
    private var isNarrowed: Bool {
        filter.source != nil || filter.category != nil || filter.month != String(today.prefix(7))
            || !filter.query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var periodTitle: String { filter.month.map(FinanceText.monthName) ?? "всё время" }

    private var months: [String] {
        let all = Set(store.state.records.compactMap { r -> String? in
            guard r.kind == "income" || r.kind == "expense", let d = r.date, d.count >= 7 else { return nil }
            return String(d.prefix(7))
        })
        return all.union([String(today.prefix(7))]).sorted(by: >)
    }

    private func filters(count: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: DS.Metrics.spacing8) {
                Image(systemName: "magnifyingglass").foregroundColor(DS.Colors.textSecondary).accessibilityHidden(true)
                TextField("Поиск: магазин, описание", text: $filter.query)
                    .accessibilityIdentifier("operations-search")
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !filter.query.isEmpty {
                    Button { filter.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundColor(DS.Colors.textSecondary)
                            .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                    }
                    .padding(.trailing, -12)
                    .accessibilityLabel("Очистить поиск")
                }
            }
            .padding(.horizontal, 12)
            .frame(minHeight: DS.Metrics.minHitTarget)
            .background(DS.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DS.Metrics.innerRadius, style: .continuous))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Metrics.spacing8) {
                    Menu {
                        ForEach(months, id: \.self) { month in
                            Button(FinanceText.capitalized(FinanceText.monthName(month)) + " " + String(month.prefix(4))) { filter.month = month }
                        }
                        Button("Всё время") { filter.month = nil }
                    } label: {
                        FilterChip(title: FinanceText.capitalized(periodTitle))
                    }
                    Menu {
                        Button("Все банки") { filter.source = nil }
                        ForEach(FinanceBudgeting.ledgerSources(store.state), id: \.self) { source in
                            Button(source) { filter.source = source }
                        }
                    } label: {
                        FilterChip(title: filter.source ?? "Все банки", isActive: filter.source != nil)
                    }
                    if let category = filter.category {
                        Button { filter.category = nil } label: {
                            FilterChip(title: category + "  ✕", isActive: true, showsChevron: false)
                        }
                        .accessibilityLabel("Убрать фильтр «\(category)»")
                    }
                }
            }
            if isNarrowed {
                Text("Найдено: \(MoneyFormat.operations(count))")
                    .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
            }
        }
        .padding(10)
        .block(radius: 16)
    }

    // MARK: Questions

    @ViewBuilder
    private var questions: some View {
        let review = store.state.records.filter { $0.status == "review" }.count
        if review > 0 {
            MoneyAskRow(icon: "questionmark.circle", text: "Проверьте \(MoneyFormat.operations(review))", button: "Открыть") { showsReview = true }
        }
        ForEach(suggestions) { suggestion in
            let manual = store.state.records.first { $0.id == suggestion.manualId }
            VStack(alignment: .leading, spacing: 4) {
                Text("Одна операция? «\(manual?.title ?? "")» \(MoneyFormat.kzt(manual?.amountMinor ?? 0)), \(MoneyFormat.date(manual?.date)) есть и в выписке")
                    .font(DS.Fonts.text(14, .semibold, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: DS.Metrics.spacing8) {
                    PillButton("Объединить", style: .primary) { merge(suggestion) }
                    PillButton("Оставить обе", style: .secondary) { suggestions.removeAll { $0 == suggestion } }
                }
            }
            .padding(12)
            .dashedEdge(radius: 16, color: DS.Colors.warning)
        }
    }

    private func merge(_ suggestion: StatementImport.MergeSuggestion) {
        do {
            try store.replaceState(with: StatementImport.merge(suggestion, in: store.state), today: today)
            suggestions.removeAll { $0 == suggestion }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Days

    private func dayBlock(_ day: LedgerDay) -> some View {
        let title = MoneyDays.title(day.date, today: today)
        let net = FinanceText.signed(day.netMinor)
        return VStack(spacing: 4) {
            HStack(spacing: 10) {
                IconTile(icon: "calendar", color: DS.Colors.today, size: 28)
                Text(title)
                    .font(DS.Fonts.text(17, .bold))
                    .foregroundColor(DS.Colors.textPrimary)
                Spacer(minLength: 8)
                if day.netMinor != 0 {
                    Text(net)
                        .font(DS.Fonts.text(16, .bold))
                        .foregroundColor(day.netMinor > 0 ? accent : DS.Colors.destructive)
                }
            }
            .lineLimit(1)
            .padding(.horizontal, 6)
            .frame(minHeight: 36)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(net)")
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("money-day-\(day.date)")
            ForEach(day.entries) { entry in
                hairline
                FinanceSwipeRow(actions: swipeActions(for: entry)) {
                    LedgerRow(entry: entry, state: store.state) { onEdit(entry.record) }
                }
            }
            ForEach(day.moves) { move in
                hairline
                moveRow(move)
            }
        }
        .padding(8)
        .block()
    }

    private var hairline: some View {
        Rectangle().fill(DS.Colors.hairline).frame(height: 1).padding(.horizontal, 6)
    }

    /// Money put into an envelope or taken back: violet, it never left the owner.
    private func moveRow(_ move: EnvelopeLogEntry) -> some View {
        let goal = store.state.records.first { $0.id == move.goalId }?.title ?? "конверт"
        let isIn = move.amountMinor >= 0
        return LedgerLine(icon: "envelope", iconColor: DS.Colors.today, title: (isIn ? "В конверт " : "Из конверта ") + goal,
                          tag: isIn ? "отложено" : "вернулось", note: store.state.accountTitle(move.account),
                          amount: FinanceText.money(abs(move.amountMinor)), amountColor: DS.Colors.today)
            .accessibilityElement(children: .combine)
    }

    /// Swipe left: change the category (income and spending only) or delete.
    private func swipeActions(for entry: LedgerEntry) -> [FinanceSwipeAction] {
        let record = entry.record
        return [
            FinanceSwipeAction(id: "category", title: "Категория", systemImage: "tag") { onCategory(record) },
            FinanceSwipeAction(id: "delete", title: "Удалить", systemImage: "trash", isDestructive: true) { onDelete(record) },
        ]
    }

    /// Whole pages of operations; a day cut by the page keeps its full total.
    private func paged(_ days: [LedgerDay]) -> [LedgerDay] {
        var out: [LedgerDay] = []
        var left = pageSize
        for day in days {
            if left <= 0 { break }
            var copy = day
            if copy.entries.count > left { copy.entries = Array(copy.entries.prefix(left)) }
            left -= copy.entries.count
            out.append(copy)
        }
        return out
    }
}

// MARK: - One line

/// Spending in red, income on a green ground, a transfer between own accounts in a grey dashed frame.
struct LedgerRow: View {
    let entry: LedgerEntry
    let state: FinanceState
    let onTap: () -> Void
    @Environment(\.sectionAccent) private var accent

    private var record: FinanceRecord { entry.record }

    var body: some View {
        Button(action: onTap) {
            line
                .background {
                    if record.kind == "income", entry.counts {
                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(accent.opacity(0.13))
                    }
                }
                .overlay { if entry.isOwnTransfer { Color.clear.dashedEdge(radius: 12) } }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Открыть запись для изменения")
    }

    @ViewBuilder
    private var line: some View {
        let sum = FinanceText.money(record.amountMinor ?? 0)
        let look = MoneyIcon.category(record.category)
        if entry.isOwnTransfer {
            LedgerLine(icon: "arrow.left.arrow.right", iconColor: MoneyIcon.neutral, title: route ?? record.title, tag: "не трата",
                       note: route == nil ? place : nil, amount: sum, amountColor: DS.Colors.textSecondary)
        } else if record.kind == "income" {
            LedgerLine(icon: "arrow.down", iconColor: DS.Colors.money, title: record.title,
                       tag: entry.counts ? "Доход" : "не учитывается", note: place,
                       amount: "+" + sum, amountColor: entry.counts ? accent : DS.Colors.textSecondary, isStruck: !entry.counts)
        } else {
            LedgerLine(icon: look.icon, iconColor: look.color, owner: record.category.map(IconOwner.category), title: record.title,
                       tag: entry.counts ? MoneyIcon.short(record.category) : "не учитывается",
                       note: record.obligationId == nil ? place : "платёж плана",
                       amount: "−" + sum, amountColor: entry.counts ? DS.Colors.destructive : DS.Colors.textSecondary, isStruck: !entry.counts)
        }
    }

    /// The account, else the bank; nothing for what was typed by hand.
    private var place: String? {
        state.accountTitle(record.accountId) ?? (entry.source == FinanceBudgeting.manualSource ? nil : entry.source)
    }

    /// «Основная → Наличка».
    private var route: String? {
        guard let from = state.accountTitle(record.transfer?.from), let to = state.accountTitle(record.transfer?.to) else { return nil }
        return "\(from) → \(to)"
    }
}

struct LedgerLine: View {
    let icon: String
    let iconColor: Color
    var owner: IconOwner? = nil
    let title: String
    let tag: String
    let note: String?
    let amount: String
    let amountColor: Color
    var isStruck = false

    var body: some View {
        HStack(spacing: 10) {
            IconTile(icon: icon, color: iconColor, size: 38, owner: owner)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(DS.Fonts.text(16, .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                HStack(spacing: 6) {
                    MoneyTag(text: tag)
                    if let note {
                        Text(note)
                            .font(DS.Fonts.text(11, .medium, relativeTo: .caption2))
                            .foregroundColor(DS.Colors.textSecondary)
                    }
                }
            }
            .lineLimit(1)
            Spacer(minLength: 6)
            Text(amount)
                .font(DS.Fonts.text(16, .bold))
                .foregroundColor(amountColor)
                .strikethrough(isStruck)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

// MARK: - Past statements

/// «История загрузок · N», folded: each statement with its period and «Удалить».
struct ImportsHistory: View {
    @ObservedObject var store: FinanceStore
    let today: String
    @Binding var errorMessage: String?
    @Binding var suggestions: [StatementImport.MergeSuggestion]

    @State private var isOpen = false
    @State private var importToDelete: FinanceImport?

    var body: some View {
        let imports = store.state.imports ?? []
        if !imports.isEmpty {
            MoneyFoldHeader("История загрузок", count: imports.count, isOpen: isOpen) {
                withAnimation(DS.Motion.quick) { isOpen.toggle() }
            }
            .accessibilityIdentifier("money-imports-history")
            .confirmationDialog(
                "Удалить выписку и все её операции?",
                isPresented: Binding(get: { importToDelete != nil }, set: { if !$0 { importToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Удалить", role: .destructive) {
                    if let item = importToDelete { delete(item) }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Записи, добавленные вручную, останутся.")
            }
            if isOpen {
                ForEach(imports) { row($0) }
            }
        }
    }

    private func row(_ item: FinanceImport) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(item.bank) · \(MoneyFormat.operations(item.count))")
                    .font(DS.Fonts.text(16, .semibold))
                    .foregroundColor(DS.Colors.textPrimary)
                Text(period(item))
                    .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            Spacer()
            MoneyTextButton("Удалить", role: .destructive) { importToDelete = item }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
        .block(radius: 16)
    }

    private func period(_ item: FinanceImport) -> String {
        if let start = item.periodStart, let end = item.periodEnd {
            return "\(MoneyFormat.date(start)) – \(MoneyFormat.date(end))"
        }
        return item.fileName
    }

    private func delete(_ item: FinanceImport) {
        do {
            try store.replaceStateUndoable(with: StatementImport.deleteImport(item.id, from: store.state), today: today, message: "Выписка удалена")
            suggestions.removeAll { suggestion in !store.state.records.contains { $0.id == suggestion.importedId } }
        } catch {
            errorMessage = error.localizedDescription
        }
        importToDelete = nil
    }
}
