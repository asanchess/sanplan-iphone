import SwiftUI

/// «Подписки и долги» (owner 24.12, sketch art/ideas/4-money.webp): what goes out every month and when next, what is
/// charged every month but is not in the plan yet, and who owes whom.
struct MoneyRegularSheet: View {
    @ObservedObject var store: FinanceStore
    let today: String
    let apply: FinanceApply
    let onClose: () -> Void

    private enum Editor: Identifiable {
        case payment(FinanceRecord?)
        case paying(FinanceRecord)
        case debt(FinanceDebt?)

        var id: String {
            switch self {
            case .payment(let record): return "payment-" + (record?.id ?? "new")
            case .paying(let record): return "paying-" + record.id
            case .debt(let debt): return "debt-" + (debt?.id ?? "new")
            }
        }
    }

    @State private var editor: Editor?
    @State private var error: String?
    /// The app's own «Отменить» bar stays under this sheet, so the sheet shows it too.
    @ObservedObject private var undo = UndoCenter.shared
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let charges = self.charges
        FinanceSheet(title: "Подписки и долги", onClose: onClose) {
            if let error { ErrorBanner(message: error) { self.error = nil } }
            totalBlock(charges)
            foundBlock
            chargesBlock(charges)
            debtsBlock
        }
        .overlay(alignment: .bottom) {
            UndoToast(center: undo)
                .padding(.bottom, 12)
                .animation(DS.Motion.quick, value: undo.offer?.id)
        }
        .sheet(item: $editor) { item in
            content(item).environment(\.sectionAccent, accent)
        }
    }

    @ViewBuilder
    private func content(_ item: Editor) -> some View {
        let close = { editor = nil }
        switch item {
        case .payment(let record): PaymentSheet(payment: record, state: store.state, today: today, apply: apply, onClose: close)
        case .paying(let record): PaymentLinkSheet(store: store, today: today, obligation: record, apply: apply, onClose: close)
        case .debt(let debt): DebtSheet(debt: debt, today: today, apply: apply, onClose: close)
        }
    }

    // MARK: Regular payments

    private struct Charge: Identifiable {
        var id: String { record.id }
        let record: FinanceRecord
        let date: String?
    }

    /// The nearest charge on top; what has no day goes last.
    private var charges: [Charge] {
        store.state.records.filter { $0.kind == "obligation" }
            .map { Charge(record: $0, date: FinanceBudgeting.nextCharge(store.state, obligation: $0, today: today)) }
            .sorted { ($0.date ?? "9") != ($1.date ?? "9") ? ($0.date ?? "9") < ($1.date ?? "9") : $0.record.title < $1.record.title }
    }

    private func totalBlock(_ charges: [Charge]) -> some View {
        let ahead = charges.filter { ($0.date ?? "") >= today }
        let weekEnd = MoneyDays.shift(today, by: 6)
        let week = ahead.filter { ($0.date ?? "") <= weekEnd }.reduce(Int64(0)) { $0 + ($1.record.amountMinor ?? 0) }
        return VStack(alignment: .leading, spacing: 4) {
            Text("В месяц уходит")
                .font(DS.Fonts.text(14, .semibold, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textSecondary)
            Text(FinanceText.money(FinanceBudgeting.monthlyPayments(store.state)))
                .font(DS.Fonts.text(38, .heavy, relativeTo: .largeTitle))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            if let next = ahead.first?.date {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { chips(next: next, week: week) }
                    VStack(alignment: .leading, spacing: 6) { chips(next: next, week: week) }
                }
                .padding(.top, 4)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block()
    }

    @ViewBuilder
    private func chips(next: String, week: Int64) -> some View {
        Chip(text: "следующее списание \(dayWord(next))", icon: "calendar", iconColor: accent)
        if week > 0 { Chip(text: "в ближайшие 7 дней \(FinanceText.money(week))") }
    }

    private func chargesBlock(_ charges: [Charge]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                BlockTitle("Регулярные платежи")
                MoneyRoundButton(icon: "plus", label: "Добавить платёж") { editor = .payment(nil) }
                    .padding(.trailing, -6)
            }
            if charges.isEmpty { hint("Аренда, связь, подписки: то, что уходит каждый месяц или каждую неделю.") }
            ForEach(charges) { charge in
                Rectangle().fill(DS.Colors.hairline).frame(height: 1)
                chargeRow(charge)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block()
    }

    private func chargeRow(_ charge: Charge) -> some View {
        let look = MoneyIcon.payment(charge.record.title)
        let isLate = charge.date.map { $0 < today } ?? false
        let when = charge.date.map { isLate ? "\(FinanceText.dayMonth($0)) · оплачен?" : dayWord($0) } ?? "день не указан"
        return HStack(spacing: 8) {
            Button { editor = .payment(charge.record) } label: {
                RegularRowLabel(icon: look.icon, color: look.color, title: charge.record.title,
                                note: (charge.record.frequency == "weekly" ? "каждую неделю · " : "") + when,
                                noteColor: isLate ? DS.Colors.warning : DS.Colors.textSecondary,
                                amountMinor: charge.record.amountMinor ?? 0)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Изменить платёж")
            if isLate {
                tick("Отметить оплату «\(charge.record.title)»") { editor = .paying(charge.record) }
            } else {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(DS.Colors.textSecondary)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Charged every month by the statements, not in the plan: one tap adds it with its sum and day.
    @ViewBuilder
    private var foundBlock: some View {
        let found = FinanceBudgeting.recurringCharges(store.state, today: today)
        if !found.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                BlockTitle("Похоже на подписку")
                ForEach(found) { charge in
                    let look = MoneyIcon.payment(charge.name)
                    HStack(spacing: 8) {
                        IconTile(icon: look.icon, color: look.color, size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(charge.name)
                                .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.textPrimary)
                            Text("\(FinanceText.money(charge.amountMinor)) в месяц, было \(FinanceText.shortDay(charge.lastDate))")
                                .font(DS.Fonts.text(12, .medium, relativeTo: .caption))
                                .foregroundColor(DS.Colors.textSecondary)
                        }
                        .lineLimit(2)
                        Spacer(minLength: 0)
                        MoneyRoundButton(icon: "plus", label: "Добавить «\(charge.name)» в платежи") {
                            error = apply("«\(charge.name)» теперь в платежах.") { try FinanceBudgeting.planRecurring($0, charge, today: today) }
                        }
                        MoneyRoundButton(icon: "xmark", label: "«\(charge.name)» не подписка") {
                            error = apply("«\(charge.name)» больше не предлагается.") { try FinanceBudgeting.dismissRecurring($0, charge) }
                        }
                    }
                    .padding(.leading, 6)
                    .padding(.trailing, 4)
                    .padding(.vertical, 4)
                    .dashedEdge(radius: 12, color: DS.Colors.warning)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .block()
        }
    }

    // MARK: Debts

    private var debtsBlock: some View {
        let debts = (store.state.budget?.debts ?? []).sorted {
            ($0.dueDate ?? "9") != ($1.dueDate ?? "9") ? ($0.dueDate ?? "9") < ($1.dueDate ?? "9") : $0.person < $1.person
        }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                BlockTitle("Долги")
                MoneyRoundButton(icon: "plus", label: "Записать долг") { editor = .debt(nil) }
                    .accessibilityIdentifier("money-add-debt")
                    .padding(.trailing, -6)
            }
            debtGroup("Мне должны", debts.filter(\.owedToMe))
            debtGroup("Мои долги", debts.filter { !$0.owedToMe })
            hint(debts.isEmpty ? "Кто должен вам и кому должны вы: сумма, имя и срок."
                               : "Долги не меняют «Свободно» и сумму на день. Кружок закрывает долг.")
                .padding(.top, debts.isEmpty ? 0 : 8)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block()
    }

    @ViewBuilder
    private func debtGroup(_ title: String, _ debts: [FinanceDebt]) -> some View {
        if !debts.isEmpty {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                Text(FinanceText.money(debts.reduce(Int64(0)) { $0 + $1.amountMinor }))
            }
            .font(DS.Fonts.text(14, .semibold, relativeTo: .subheadline))
            .foregroundColor(DS.Colors.textSecondary)
            .padding(.top, 6)
            .padding(.bottom, 4)
            .accessibilityElement(children: .combine)
            ForEach(debts) { debt in
                Rectangle().fill(DS.Colors.hairline).frame(height: 1)
                debtRow(debt)
            }
        }
    }

    private func debtRow(_ debt: FinanceDebt) -> some View {
        let isLate = debt.dueDate.map { $0 < today } ?? false
        let note = debt.dueDate.map { "вернуть \($0 == today ? "сегодня" : "до " + FinanceText.dayMonth($0))" + (isLate ? " · срок прошёл" : "") }
            ?? "с \(FinanceText.dayMonth(debt.date))"
        return HStack(spacing: 8) {
            Button { editor = .debt(debt) } label: {
                RegularRowLabel(icon: debt.owedToMe ? "arrow.down.left" : "arrow.up.right",
                                color: debt.owedToMe ? DS.Colors.money : DS.Colors.workout,
                                title: debt.person, note: note,
                                noteColor: isLate ? DS.Colors.warning : DS.Colors.textSecondary, amountMinor: debt.amountMinor)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Изменить долг")
            tick("Закрыть долг: \(debt.person)") {
                error = apply("Долг закрыт: \(debt.person), \(FinanceText.money(debt.amountMinor)).") { try FinanceBudgeting.removeDebt($0, id: debt.id) }
            }
        }
    }

    // MARK: Pieces

    private func tick(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "circle")
                .font(.system(size: 24, weight: .regular))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(width: 36, height: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .padding(.trailing, -6)
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(DS.Fonts.text(13, .medium, relativeTo: .footnote))
            .foregroundColor(DS.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.bottom, 10)
    }

    private func dayWord(_ day: String) -> String {
        if day == today { return "сегодня" }
        if day == MoneyDays.shift(today, by: 1) { return "завтра" }
        return FinanceText.dayMonth(day)
    }
}

/// A picture, a name with a small note under it, and the sum.
private struct RegularRowLabel: View {
    let icon: String
    let color: Color
    let title: String
    let note: String
    let noteColor: Color
    let amountMinor: Int64

    var body: some View {
        HStack(spacing: 10) {
            IconTile(icon: icon, color: color, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(DS.Fonts.text(16, .medium))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                Text(note)
                    .font(DS.Fonts.text(12, .medium, relativeTo: .caption))
                    .foregroundColor(noteColor)
                    .lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 2)
            Text(FinanceText.money(amountMinor))
                .font(DS.Fonts.text(16, .semibold))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
                .fixedSize()
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A new debt or a fix of one: whose it is, the name, the sum and the day to give it back.
struct DebtSheet: View {
    let debt: FinanceDebt?
    let today: String
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var owedToMe: Bool
    @State private var person: String
    @State private var amount: String
    @State private var hasDue: Bool
    @State private var due: Date
    @State private var error: String?
    @Environment(\.sectionAccent) private var accent

    init(debt: FinanceDebt?, today: String, apply: FinanceApply, onClose: @escaping () -> Void) {
        self.debt = debt
        self.today = today
        self.apply = apply
        self.onClose = onClose
        _owedToMe = State(initialValue: debt?.owedToMe ?? true)
        _person = State(initialValue: debt?.person ?? "")
        _amount = State(initialValue: FinanceText.field(debt?.amountMinor))
        _hasDue = State(initialValue: debt?.dueDate != nil)
        _due = State(initialValue: FinanceText.date(debt?.dueDate ?? MoneyDays.shift(today, by: 7)) ?? Date())
    }

    var body: some View {
        FinanceSheet(title: debt == nil ? "Новый долг" : "Долг", onClose: onClose) {
            Picker("Чей долг", selection: $owedToMe) {
                Text("Мне должны").tag(true)
                Text("Мой долг").tag(false)
            }
            .pickerStyle(.segmented)
            TextField(owedToMe ? "Кто должен" : "Кому отдать", text: $person)
                .moneyField()
                .accessibilityIdentifier("money-debt-person")
            TextField("Сумма, ₸", text: $amount)
                .keyboardType(.numberPad)
                .moneyField()
                .accessibilityIdentifier("money-debt-amount")
            Toggle("Вернуть к дате", isOn: $hasDue.animation())
                .font(DS.Fonts.text(16, .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .tint(accent)
            if hasDue {
                DatePicker("Дата", selection: $due, displayedComponents: .date)
                    .font(DS.Fonts.text(16, .medium))
                    .foregroundColor(DS.Colors.textPrimary)
                    .tint(accent)
                    .environment(\.locale, Locale(identifier: "ru_RU"))
                    .environment(\.timeZone, FinanceText.zone)
            }
            if let error {
                Text(error).font(DS.Fonts.text(13, .medium, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            MoneyPrimaryButton(debt == nil ? "Записать" : "Сохранить",
                               isEnabled: !person.trimmingCharacters(in: .whitespaces).isEmpty && !amount.isEmpty) { save() }
                .accessibilityIdentifier("money-debt-save")
            if let debt {
                MoneyTextButton("Удалить долг", role: .destructive) {
                    finish(apply("Долг удалён: \(debt.person).") { try FinanceBudgeting.removeDebt($0, id: debt.id) })
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let tenge = FinanceText.tenge(amount), tenge > 0, tenge < 1_000_000_000 else {
            error = "Введите сумму в тенге."
            return
        }
        let name = person.trimmingCharacters(in: .whitespacesAndNewlines)
        let next = FinanceDebt(id: debt?.id ?? UUID().uuidString, person: name, amountMinor: tenge * 100, owedToMe: owedToMe,
                               date: debt?.date ?? today, dueDate: hasDue ? FinanceText.day(due) : nil)
        finish(apply(debt == nil ? "Долг записан: \(name)." : "Долг сохранён: \(name).") { try FinanceBudgeting.saveDebt($0, next) })
    }

    private func finish(_ failure: String?) {
        if let failure { error = failure } else { onClose() }
    }
}
