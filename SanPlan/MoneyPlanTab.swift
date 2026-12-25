import SwiftUI

/// «План» (sketch 08): the payments left this month with a tick, the limits as tiles, the month's results.
struct MoneyPlanTab: View {
    @ObservedObject var store: FinanceStore
    let today: String
    let apply: FinanceApply

    private enum Sheet: Identifiable {
        case payment(FinanceRecord?)
        case paying(FinanceRecord)
        case regular
        case limits
        case review(String)

        var id: String {
            switch self {
            case .payment(let ob): return "payment-" + (ob?.id ?? "new")
            case .paying(let ob): return "paying-" + ob.id
            case .regular: return "regular"
            case .limits: return "limits"
            case .review(let month): return "review-" + month
            }
        }
    }

    @State private var sheet: Sheet?
    @State private var showsAllLimits = false
    @Environment(\.sectionAccent) private var accent

    private static let shortLimits = 5
    private var month: String { String(today.prefix(7)) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Metrics.blockGap) {
            paymentsBlock
            regularRow
            limitsBlock
            if let pending = FinanceBudgeting.pendingReviewMonth(store.state, today: today) {
                pendingReviewCard(pending)
            }
            reviewRow
        }
        .sheet(item: $sheet) { item in
            content(item).environment(\.sectionAccent, accent)
        }
        #if DEBUG
        .onAppear { if ScreenshotRoute.screen == "money-regular" { sheet = .regular } }
        #endif
    }

    @ViewBuilder
    private func content(_ item: Sheet) -> some View {
        let close = { sheet = nil }
        switch item {
        case .payment(let ob): PaymentSheet(payment: ob, state: store.state, today: today, apply: apply, onClose: close)
        case .paying(let ob): PaymentLinkSheet(store: store, today: today, obligation: ob, apply: apply, onClose: close)
        case .regular: MoneyRegularSheet(store: store, today: today, apply: apply, onClose: close)
        case .limits: LimitsEditSheet(store: store, today: today, apply: apply, onClose: close)
        case .review(let month): MonthReviewSheet(store: store, today: today, month: month, apply: apply, onClose: close)
        }
    }

    // MARK: Payments

    private struct Payment: Identifiable {
        var id: String { record.id }
        let record: FinanceRecord
        let status: PaymentStatus
        let date: String?
    }

    /// Unpaid first, the nearest day on top; what has no day goes after, the paid ones last.
    private var payments: [Payment] {
        store.state.records.filter { $0.kind == "obligation" }
            .map { Payment(record: $0, status: FinanceBudgeting.paymentStatus(store.state, obligation: $0, today: today),
                           date: FinanceBudgeting.paymentDate(store.state, obligation: $0, today: today)) }
            .sorted { a, b in
                if a.status.isPaid != b.status.isPaid { return !a.status.isPaid }
                return (a.date ?? "9") != (b.date ?? "9") ? (a.date ?? "9") < (b.date ?? "9") : a.record.title < b.record.title
            }
    }

    private var paymentsBlock: some View {
        let list = payments
        let left = list.reduce(Int64(0)) { $0 + $1.status.unpaidMinor }
        let lastDay = MoneyDays.month(of: today).last ?? today
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                BlockTitle("Платежи до \(FinanceText.dayMonth(lastDay))")
                    .minimumScaleFactor(0.75)
                if !list.isEmpty {
                    Text(FinanceText.money(left))
                        .font(DS.Fonts.text(17, .bold))
                        .foregroundColor(accent)
                        .lineLimit(1)
                        .fixedSize()
                }
                MoneyRoundButton(icon: "plus", label: "Добавить платёж") { sheet = .payment(nil) }
                    .accessibilityIdentifier("money-add-payment")
                    .padding(.trailing, -6)
            }
            if list.isEmpty {
                Text("Аренда, связь, подписки — то, что уходит каждый месяц. Они вычитаются из суммы на день.")
                    .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 10)
            }
            let matches = FinanceBudgeting.paymentMatches(store.state, today: today)
            ForEach(list) { payment in
                Rectangle().fill(DS.Colors.hairline).frame(height: 1)
                PaymentRow(
                    obligation: payment.record, status: payment.status, date: payment.date,
                    onOpen: { sheet = .payment(payment.record) },
                    onMark: { sheet = .paying(payment.record) },
                    onUnmark: {
                        apply("Отметка об оплате «\(payment.record.title)» снята.") {
                            try FinanceBudgeting.togglePaidByHand($0, obligationId: payment.id, today: today)
                        }
                    }
                )
                ForEach(matches.filter { $0.obligationId == payment.id }) { matchRow($0) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .block()
    }

    /// «Похоже, это оплата»: an operation close to the payment, confirmed or refused in place.
    private func matchRow(_ m: PaymentMatch) -> some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Это оплата «\(m.obligationTitle)»?")
                    .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textPrimary)
                Text("\(m.recordTitle) · \(FinanceText.money(m.amountMinor)) · \(FinanceText.shortDay(m.date))")
                    .font(DS.Fonts.text(12, .medium, relativeTo: .caption2))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            .lineLimit(2)
            Spacer(minLength: 0)
            MoneyRoundButton(icon: "checkmark", label: "Да, это оплата «\(m.obligationTitle)»") {
                apply("«\(m.obligationTitle)» оплачен.") {
                    try FinanceBudgeting.linkPayment($0, recordId: m.recordId, obligationId: m.obligationId)
                }
            }
            MoneyRoundButton(icon: "xmark", label: "Нет, это другое") {
                apply(nil) { try FinanceBudgeting.dismissMatch($0, m) }
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .dashedEdge(radius: 12, color: DS.Colors.warning)
        .padding(.bottom, 8)
    }

    // MARK: Limits

    /// The limits are one list for every month: on the 1st each starts again from zero.
    private var limitsBlock: some View {
        let limits = FinanceBudgeting.limitStatuses(store.state, month: month, today: today)
        // Over the limit first, so that a fold never hides it.
        let sorted = limits.filter { $0.overMinor > 0 } + limits.filter { $0.overMinor == 0 }
        let shown = showsAllLimits ? sorted : Array(sorted.prefix(Self.shortLimits))
        return Card {
            HStack(spacing: 8) {
                BlockTitle("Лимиты на \(FinanceText.monthName(month))")
                MoneyRoundButton(icon: "pencil", label: "Изменить лимиты") { sheet = .limits }
                    .padding(.trailing, -6)
            }
            .padding(.vertical, -8)
            if limits.isEmpty {
                Text("Сколько готовы потратить на категорию за месяц. Приложение предложит суммы по средним тратам.")
                    .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            MoneyTileGrid(items: shown) { LimitTile(status: $0) } last: {
                AddTile(title: "Лимит", fillsRow: true) { sheet = .limits }
            }
            if limits.count > Self.shortLimits {
                MoneyTextButton(showsAllLimits ? "Свернуть" : "Все лимиты · \(limits.count)") {
                    withAnimation(DS.Motion.quick) { showsAllLimits.toggle() }
                }
            }
        }
    }

    // MARK: Ways further

    private var regularRow: some View {
        let found = FinanceBudgeting.recurringCharges(store.state, today: today).count
        return linkRow("Подписки и долги", icon: "arrow.triangle.2.circlepath",
                       tag: found > 0 ? "\(found) \(TrainingWords.plural(found, "новая", "новые", "новых"))" : nil) { sheet = .regular }
            .accessibilityIdentifier("money-regular")
    }

    private var reviewRow: some View {
        let hints = FinanceBudgeting.hints(store.state, today: today).count
        return linkRow("Итоги месяца", icon: "chart.bar",
                       tag: hints > 0 ? "\(hints) \(TrainingWords.plural(hints, "подсказка", "подсказки", "подсказок"))" : nil) { sheet = .review(month) }
    }

    private func linkRow(_ title: String, icon: String, tag: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium)).accessibilityHidden(true)
                Text(title).font(DS.Fonts.text(16, .bold))
                Spacer(minLength: 4)
                if let tag { MoneyTag(text: tag, color: DS.Colors.warning) }
                Image(systemName: "arrow.right").font(.system(size: 15, weight: .semibold)).accessibilityHidden(true)
            }
            .foregroundColor(DS.Colors.textPrimary)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 50)
            .block(radius: 16)
        }
        .buttonStyle(PressScaleStyle())
    }

    private func pendingReviewCard(_ pending: String) -> some View {
        let review = FinanceBudgeting.review(store.state, month: pending, today: today)
        let goal = FinanceEnvelopes.savingsGoal(store.state)
        let offer = goal == nil ? 0 : review.savedOnLimitsMinor
        return Card {
            SectionHeader("Итоги \(FinanceText.monthGenitive(pending))")
            MoneyRow(label: "Доходы", value: FinanceText.money(review.incomeMinor))
            MoneyRow(label: "Расходы", value: FinanceText.money(review.expenseMinor))
            if !review.limits.isEmpty {
                let kept = review.limits.filter { $0.overMinor == 0 }.count
                MoneyRow(label: "Уложились в лимиты", value: "\(kept) из \(review.limits.count)")
                if review.overspentMinor > 0 {
                    MoneyRow(label: "Перерасход", value: FinanceText.money(review.overspentMinor), valueColor: DS.Colors.destructive)
                }
            }
            if let goal, offer > 0 {
                let place = FinanceBudgeting.defaultPlace(store.state, today: today)
                MoneyPrimaryButton("Отложить \(FinanceText.money(offer)) в «\(goal.title)»") {
                    apply("Отложено \(FinanceText.money(offer)).") { state in
                        let saved = try FinanceBudgeting.setAside(state, amountMinor: offer, goalId: goal.id, raiseTarget: true, place: place)
                        return try FinanceBudgeting.markReviewed(saved, month: pending)
                    }
                }
            }
            HStack(spacing: DS.Metrics.spacing12) {
                PillButton("Подробнее", style: .secondary) { sheet = .review(pending) }
                PillButton("Закрыть", style: .secondary) {
                    apply(nil) { try FinanceBudgeting.markReviewed($0, month: pending) }
                }
            }
        }
    }
}

// MARK: - A payment

struct PaymentRow: View {
    let obligation: FinanceRecord
    let status: PaymentStatus
    let date: String?
    let onOpen: () -> Void
    let onMark: () -> Void
    let onUnmark: () -> Void
    @Environment(\.sectionAccent) private var accent

    /// Paid this month; a weekly payment also when no charge falls today.
    private var isPaid: Bool { status.isPaid && status.unpaidMinor == 0 }
    private var canMark: Bool { status.isDue && !status.isPaid }

    private var tag: String {
        if obligation.frequency == "weekly", status.chargesLeft > 0 { return "ещё \(status.chargesLeft) " + (date.map { "· " + FinanceText.shortDay($0) } ?? "") }
        if isPaid { return "оплачено" }
        if status.paidMinor > 0 { return "часть \(FinanceText.plain(status.paidMinor))" }
        return date.map(FinanceText.shortDay) ?? "указать день"
    }

    var body: some View {
        let look = MoneyIcon.payment(obligation.title)
        HStack(spacing: 8) {
            Button(action: onOpen) {
                HStack(spacing: 10) {
                    IconTile(icon: look.icon, color: look.color, size: 34)
                    Text(obligation.title)
                        .font(DS.Fonts.text(16, .medium))
                        .foregroundColor(isPaid ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 2)
                    MoneyTag(text: tag, color: isPaid ? DS.Colors.textSecondary : DS.Colors.textPrimary).fixedSize()
                    if !isPaid {
                        MoneyRule(height: 22)
                        Text(FinanceText.money(obligation.amountMinor ?? 0))
                            .font(DS.Fonts.text(16, .semibold))
                            .foregroundColor(DS.Colors.textPrimary)
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Изменить платёж")
            Button(action: canMark ? onMark : onUnmark) {
                Image(systemName: isPaid ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24, weight: .regular))
                    .foregroundColor(isPaid ? accent : DS.Colors.textPrimary)
                    .frame(width: 36, height: DS.Metrics.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .allowsHitTesting(canMark || status.markedByHand)
            .accessibilityLabel(canMark ? "Отметить оплату «\(obligation.title)»"
                                : status.markedByHand ? "Снять отметку об оплате «\(obligation.title)»" : "«\(obligation.title)»: \(tag)")
            .padding(.trailing, -6)
        }
    }
}

/// A new payment or a fix of one: its name, sum, how often and on which day.
struct PaymentSheet: View {
    let payment: FinanceRecord?
    let state: FinanceState
    let today: String
    let apply: FinanceApply
    let onClose: () -> Void

    @State private var title: String
    @State private var amount: String
    @State private var weekly: Bool
    /// 0: not set.
    @State private var day: Int
    @State private var error: String?
    /// The payment just made must not read as a taken name while the sheet closes.
    @State private var isSaved = false

    private var isTaken: Bool { payment == nil && !isSaved && FinanceBudgeting.isTitleTaken(title, kind: "obligation", in: state) }

    init(payment: FinanceRecord?, state: FinanceState, today: String, apply: FinanceApply, onClose: @escaping () -> Void) {
        self.payment = payment
        self.state = state
        self.today = today
        self.apply = apply
        self.onClose = onClose
        _title = State(initialValue: payment?.title ?? "")
        _amount = State(initialValue: FinanceText.field(payment?.amountMinor))
        _weekly = State(initialValue: payment?.frequency == "weekly")
        let known = payment.flatMap { FinanceBudgeting.paymentDate(state, obligation: $0, today: today) }
        _day = State(initialValue: known.flatMap { Int($0.suffix(2)) } ?? 0)
    }

    var body: some View {
        FinanceSheet(title: payment == nil ? "Новый платёж" : "Платёж", onClose: onClose) {
            TextField("Название, например «Аренда»", text: $title)
                .moneyField()
            if isTaken {
                Text("Такой платёж уже есть").font(DS.Fonts.text(13, .medium, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            TextField("Сумма, ₸", text: $amount)
                .keyboardType(.numberPad)
                .moneyField()
            Picker("Как часто", selection: $weekly) {
                Text("Каждый месяц").tag(false)
                Text("Каждую неделю").tag(true)
            }
            .pickerStyle(.segmented)
            if !weekly {
                HStack {
                    Text("День оплаты").font(DS.Fonts.text(16, .medium)).foregroundColor(DS.Colors.textPrimary)
                    Spacer()
                    Picker("День оплаты", selection: $day) {
                        Text("Не указан").tag(0)
                        ForEach(1...31, id: \.self) { Text("\($0)-го").tag($0) }
                    }
                    .pickerStyle(.menu)
                }
                .padding(.leading, 14)
                .frame(minHeight: 48)
                .block(radius: 14, fill: DS.Colors.surfaceRaised)
            }
            if let error {
                Text(error).font(DS.Fonts.text(13, .medium, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            MoneyPrimaryButton(payment == nil ? "Добавить" : "Сохранить",
                               isEnabled: !title.trimmingCharacters(in: .whitespaces).isEmpty && !amount.isEmpty && !isTaken) { save() }
                .accessibilityIdentifier("money-payment-save")
            if let payment {
                MoneyTextButton("Удалить платёж", role: .destructive) {
                    finish(apply("Платёж «\(payment.title)» удалён.") { try removeFinanceRecord(state: $0, id: payment.id) })
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let tenge = FinanceText.tenge(amount), tenge > 0, tenge < 1_000_000_000 else {
            error = "Введите сумму в тенге."
            return
        }
        let frequency = weekly ? "weekly" : "monthly"
        let chosenDay = weekly || day == 0 ? nil : day
        let message = payment == nil ? "Платёж «\(name)» добавлен." : "Платёж «\(name)» сохранён."
        finish(apply(message) { state in
            var next: FinanceState
            let id: String
            if let payment {
                id = payment.id
                next = try FinanceBudgeting.editManual(state, id: payment.id, .init(
                    kind: payment.kind, title: name, amountMinor: tenge * 100, date: nil, category: nil,
                    frequency: frequency, note: payment.note ?? "", excluded: nil))
            } else {
                let added = try FinanceBudgeting.addPayment(state, title: name, amountMinor: tenge * 100, frequency: frequency, today: today)
                next = added.state
                id = added.id
            }
            next = try FinanceBudgeting.updateBudget(next) { $0.paymentDays = ($0.paymentDays ?? [:]).merging([id: chosenDay ?? 0]) { _, new in new } }
            return next
        })
    }

    private func finish(_ failure: String?) {
        if let failure {
            error = failure
        } else {
            isSaved = true
            onClose()
        }
    }
}

// MARK: - A limit

/// What is left of a limit; yellow when it will not last, framed in red when it is over.
struct LimitTile: View {
    let status: LimitStatus
    @Environment(\.sectionAccent) private var accent

    private var share: Double { Double(status.spentMinor) / Double(max(status.limitMinor, 1)) }
    private var isOver: Bool { status.overMinor > 0 }
    private var tint: Color {
        if isOver { return DS.Colors.destructive }
        return status.runsOutDay != nil || share >= 0.8 ? DS.Colors.notes : accent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                IconTile(icon: MoneyIcon.category(status.category).icon, color: tint, size: 34, owner: .category(status.category))
                VStack(alignment: .leading, spacing: 2) {
                    Text(MoneyIcon.short(status.category))
                        .font(DS.Fonts.text(14, .semibold, relativeTo: .subheadline))
                        .minimumScaleFactor(0.75)
                    (Text(isOver ? "перебор " : "осталось ").font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                        + Text(FinanceText.money(isOver ? status.overMinor : status.remainingMinor)).font(DS.Fonts.text(12, .bold, relativeTo: .caption)))
                        .minimumScaleFactor(0.7)
                }
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
            }
            HStack(spacing: 8) {
                FillBar(fraction: share, height: 8, color: tint.vivid)
                if !isOver {
                    Text((status.isAuto ? "авто " : "") + "\(Int((share * 100).rounded()))%")
                        .font(DS.Fonts.text(12, .semibold, relativeTo: .caption))
                        .foregroundColor(DS.Colors.textSecondary)
                        .fixedSize()
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .block(radius: 14, fill: DS.Colors.surfaceRaised)
        .overlay {
            if isOver { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(DS.Colors.destructive, lineWidth: 1.2) }
        }
        .accessibilityElement(children: .combine)
    }
}
