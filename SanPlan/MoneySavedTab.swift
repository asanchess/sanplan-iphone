import SwiftUI

/// «Отложено» (sketch 06): everything outside «Свободно» — the accounts for saving and the envelopes with
/// the places their money lies in.
struct MoneySavedTab: View {
    @ObservedObject var store: FinanceStore
    let today: String
    let snapshot: BudgetSnapshot?
    let apply: FinanceApply

    private enum Sheet: Identifiable {
        case envelope(String)
        case newEnvelope
        case share(SetAsideSplit.Waiting)
        case places
        case account(FinanceAccount)

        var id: String {
            switch self {
            case .envelope(let id): return "envelope-" + id
            case .newEnvelope: return "new"
            case .share(let w): return "share-" + w.id
            case .places: return "places"
            case .account(let a): return "account-" + a.id
            }
        }
    }

    @State private var sheet: Sheet?
    @Environment(\.sectionAccent) private var accent

    private var split: SetAsideSplit { snapshot?.setAside ?? SetAsideSplit() }

    var body: some View {
        let goals = FinanceEnvelopes.goals(store.state)
        VStack(alignment: .leading, spacing: DS.Metrics.blockGap) {
            totalBlock
            asks(goals)
            offers(goals)
            if goals.isEmpty {
                Text("Конверт — отдельная цель: подушка, отпуск, техника. Деньги остаются на счёте или дома, но не входят в «Свободно».")
                    .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
            ForEach(goals) { goal in
                EnvelopeCard(goal: goal, places: FinanceBudgeting.envelopePlaces(goal, in: store.state),
                             state: store.state, today: today) { sheet = .envelope(goal.id) }
            }
            AddTile(title: "Новый конверт") { sheet = .newEnvelope }
                .accessibilityIdentifier("money-new-envelope")
            if !goals.isEmpty { percentStepper }
        }
        .sheet(item: $sheet) { item in
            content(item).environment(\.sectionAccent, accent)
        }
    }

    @ViewBuilder
    private func content(_ item: Sheet) -> some View {
        let close = { sheet = nil }
        switch item {
        case .envelope(let id):
            EnvelopeSheet(store: store, goalId: id, apply: apply, onClose: close)
        case .newEnvelope:
            NewEnvelopeSheet(state: store.state, today: today, apply: apply, onClose: close)
        case .share(let waiting):
            SetAsideChoiceSheet(
                goals: FinanceEnvelopes.goals(store.state), initialGoalId: FinanceEnvelopes.savingsGoal(store.state)?.id,
                suggestedMinor: waiting.minor,
                commit: { goalId, amount, _ in
                    guard amount <= waiting.minor else { return "Без конверта там только \(FinanceText.money(waiting.minor))." }
                    return apply("Разложено: \(FinanceText.money(amount)).") {
                        try FinanceBudgeting.setAside($0, amountMinor: amount, goalId: goalId, raiseTarget: true, place: .account(waiting.accountId))
                    }
                },
                onClose: close
            )
        case .places:
            EnvelopePlacesSheet(store: store, apply: apply, onClose: close)
        case .account(let account):
            AccountSheet(store: store, account: account, today: today, onClose: close)
        }
    }

    // MARK: Total

    private var totalBlock: some View {
        Card {
            HStack(spacing: 14) {
                IconTile(icon: "lock", color: DS.Colors.today, size: 52)
                MoneyRule(height: 64)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Отложено всего")
                        .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                        .foregroundColor(DS.Colors.textPrimary)
                    Text(FinanceText.money(split.totalMinor))
                        .font(DS.Fonts.text(34, .heavy, relativeTo: .title))
                        .foregroundColor(accent)
                        .minimumScaleFactor(0.5)
                    MoneyTag(text: "не входит в свободные")
                }
                .lineLimit(1)
            }
            let savings = store.state.accountList.filter(\.isSavings)
            if !savings.isEmpty {
                MoneyPlacePills(pills: savings.map { account in
                    let balance = FinanceLedger.balance(account, on: today, in: store.state)
                    return MoneyPlacePills.Pill(id: account.id, icon: MoneyIcon.chosen(account),
                                 text: account.title + " " + (balance.map(FinanceText.plain) ?? "— укажите остаток"), warns: balance == nil)
                }) { id in
                    if let account = savings.first(where: { $0.id == id }) { sheet = .account(account) }
                }
                // The pills look 28 pt high and take 44 pt of touch.
                .padding(.vertical, -8)
            }
        }
    }

    // MARK: Questions

    @ViewBuilder
    private func asks(_ goals: [FinanceRecord]) -> some View {
        ForEach(split.waiting) { waiting in
            MoneyAskRow(icon: "hourglass", text: "Ждёт конверта",
                        note: split.waiting.count > 1 ? store.state.accountTitle(waiting.accountId) : nil,
                        amount: FinanceText.money(waiting.minor), button: goals.isEmpty ? "Создать" : "Разложить") {
                sheet = goals.isEmpty ? .newEnvelope : .share(waiting)
            }
        }
        if split.unplacedMinor > 0, !store.state.accountList.isEmpty {
            MoneyAskRow(icon: "questionmark.circle", text: "Где лежат деньги конвертов?",
                        note: "Без места: \(FinanceText.money(split.unplacedMinor))", button: "Указать") { sheet = .places }
        }
        ForEach(store.state.accountList) { account in
            if let held = split.held[account.id], let balance = FinanceLedger.balance(account, on: today, in: store.state), held > balance {
                Text("В конвертах на «\(account.title)» записано \(FinanceText.money(held)), а на счёте \(FinanceText.money(balance)).")
                    .font(DS.Fonts.text(14, .semibold, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.destructive)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// One offer at a time: an income that waits for an answer, else the money left free this month.
    @ViewBuilder
    private func offers(_ goals: [FinanceRecord]) -> some View {
        if !goals.isEmpty {
            let goal = FinanceEnvelopes.savingsGoal(store.state)
            if let offer = FinanceBudgeting.setAsideOffers(store.state, today: today).first {
                SetAsideOfferRow(
                    caption: "\(offer.incomeTitle) · \(FinanceText.money(offer.incomeMinor)) · \(FinanceText.dayMonth(offer.date))",
                    suggestedMinor: offer.suggestedMinor, goal: goal, goals: goals, accounts: store.state.accountList,
                    place: FinanceBudgeting.defaultPlace(store.state, incomeId: offer.incomeId, today: today),
                    onSetAside: { goalId, amount, place in
                        apply("Отложено \(FinanceText.money(amount)).") {
                            try FinanceBudgeting.setAside($0, amountMinor: amount, goalId: goalId, incomeId: offer.incomeId, raiseTarget: true, place: place)
                        }
                    },
                    onSkip: { apply(nil) { try FinanceBudgeting.skipSetAside($0, incomeId: offer.incomeId) } }
                )
                .id(offer.incomeId)
            } else if let offer = FinanceBudgeting.freeBalanceOffer(store.state, today: today) {
                SetAsideOfferRow(
                    caption: "После платежей свободно \(FinanceText.money(offer.freeMinor))",
                    suggestedMinor: offer.suggestedMinor, goal: goal, goals: goals, accounts: store.state.accountList,
                    place: FinanceBudgeting.defaultPlace(store.state, today: today),
                    onSetAside: { goalId, amount, place in
                        apply("Отложено \(FinanceText.money(amount)).") {
                            let saved = try FinanceBudgeting.setAside($0, amountMinor: amount, goalId: goalId, raiseTarget: true, place: place)
                            return try FinanceBudgeting.answerFreeOffer(saved, month: offer.month)
                        }
                    },
                    onSkip: { apply(nil) { try FinanceBudgeting.answerFreeOffer($0, month: offer.month) } }
                )
            }
        }
    }

    private var percentStepper: some View {
        let percent = store.state.budget?.savePercent ?? FinanceBudgeting.defaultSavePercent
        return Stepper(value: Binding(
            get: { percent },
            set: { value in apply(nil) { try FinanceBudgeting.updateBudget($0) { $0.savePercent = value } } }
        ), in: 0...50, step: 5) {
            Text(percent == 0 ? "С дохода не предлагать" : "Предлагать \(percent)% с дохода")
                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .tint(accent)
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(minHeight: 48)
        .block(radius: 16)
    }
}

// MARK: - Envelope card

/// A card with the folded flap: what it saves for, how much of the target, and where each part of the money lies.
struct EnvelopeCard: View {
    let goal: FinanceRecord
    let places: [(place: EnvelopePlace, minor: Int64)]
    let state: FinanceState
    let today: String
    let onTap: () -> Void
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let saved = goal.savedMinor ?? 0
        let target = goal.amountMinor ?? 0
        let share = Double(saved) / Double(max(target, 1))
        let look = MoneyIcon.envelope(goal.title)
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    IconTile(icon: look.icon, color: look.color, size: 48, owner: .envelope(goal.id))
                    MoneyRule(height: 56)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(goal.title)
                            .font(DS.Fonts.text(17, .bold))
                            .foregroundColor(DS.Colors.textPrimary)
                        (Text("\(FinanceText.plain(saved)) из \(FinanceText.money(target))").foregroundColor(DS.Colors.textPrimary) + due)
                            .font(DS.Fonts.text(14, .semibold, relativeTo: .subheadline))
                            .minimumScaleFactor(0.8)
                        HStack(spacing: 10) {
                            FillBar(fraction: share, height: 10, color: accent)
                            Text("\(Int((share * 100).rounded()))%")
                                .font(DS.Fonts.text(13, .semibold, relativeTo: .caption))
                                .foregroundColor(DS.Colors.textSecondary)
                                .fixedSize()
                        }
                    }
                    .lineLimit(1)
                }
                if !pills.isEmpty { MoneyPlacePills(pills: pills) }
            }
            .padding(14)
            .padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) {
                EnvelopeFlap()
                    .stroke(Color.litEdge, style: StrokeStyle(lineWidth: 1, lineJoin: .round))
                    .frame(height: 24)
                    .accessibilityHidden(true)
            }
            .block()
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint("Открыть конверт: история, отложить, забрать")
    }

    /// « · к 1 июн», amber with «отстаёт» when the pace is behind.
    private var due: Text {
        guard let due = goal.dueDate else { return Text("") }
        let late = (MoneyVisuals.paceGap(goal: goal, today: today) ?? 0) < 0
        return Text(" · к \(FinanceText.shortDay(due))" + (late ? ", отстаёт" : "")).foregroundColor(late ? DS.Colors.warning : DS.Colors.textSecondary)
    }

    private var pills: [MoneyPlacePills.Pill] {
        places.sorted { $0.minor > $1.minor }.enumerated().map { index, part in
            let look = state.placeLook(part.place)
            return MoneyPlacePills.Pill(id: "\(index)", icon: look.icon, text: look.title + " " + FinanceText.plain(part.minor),
                                        warns: part.place == .unplaced && !state.accountList.isEmpty)
        }
    }
}

/// The two folds of an envelope's flap, from the top corners to the middle.
struct EnvelopeFlap: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + 5, y: r.minY + 5))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX - 5, y: r.minY + 5))
        return p
    }
}

/// «Депозит 150 000 · Наличка 32 000»: a row of pills that slides when it is longer than the card.
struct MoneyPlacePills: View {
    struct Pill: Identifiable {
        let id: String
        let icon: String
        let text: String
        var warns = false
    }

    let pills: [Pill]
    /// Nil when the card around opens as a whole.
    var onTap: ((String) -> Void)? = nil

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(pills) { pill in
                    let chip = Chip(text: pill.text, icon: pill.icon, iconColor: pill.warns ? DS.Colors.warning : DS.Colors.textPrimary,
                                    opens: onTap != nil)
                    if let onTap {
                        Button { onTap(pill.id) } label: {
                            chip.frame(minHeight: DS.Metrics.minHitTarget).contentShape(Rectangle())
                        }
                        .buttonStyle(PressScaleStyle())
                    } else {
                        chip
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .allowsHitTesting(onTap != nil || pills.count > 2)
    }
}

// MARK: - Where the money lies

extension FinanceState {
    var accountList: [FinanceAccount] { ledger?.accounts ?? [] }

    func accountTitle(_ id: String?) -> String? { accountList.first { $0.id == id }?.title }

    @MainActor
    func placeLook(_ place: EnvelopePlace) -> (icon: String, title: String) {
        switch place {
        case .account(let id):
            guard let account = accountList.first(where: { $0.id == id }) else { return ("questionmark", "Счёт удалён") }
            return (MoneyIcon.chosen(account), account.title)
        case .outside: return ("tray", "Вне счетов")
        case .unplaced: return ("questionmark", accountList.isEmpty ? "На счетах" : "Без места")
        }
    }

    /// What setting aside there, or taking back, does to «Свободно».
    func placeNote(_ place: EnvelopePlace, isWithdraw: Bool) -> String {
        switch place {
        case .outside:
            return "Наличные или вклад, которых нет среди счетов. «Свободно» не изменится."
        case .account(let id) where accountList.contains(where: { $0.id == id && $0.isSavings }):
            return "На этом счёте деньги и так отложены. «Свободно» не изменится."
        default:
            return isWithdraw ? "Сумма вернётся в «Свободно»." : "Деньги останутся на месте, но перестанут быть свободными."
        }
    }
}

/// «Где лежат деньги»: one of the accounts, or somewhere the app does not see.
struct PlacePicker: View {
    let title: String
    @Binding var place: EnvelopePlace
    let options: [(place: EnvelopePlace, label: String)]

    /// Every account, then «Вне счетов»; without accounts just «На счетах».
    static func all(_ accounts: [FinanceAccount]) -> [(place: EnvelopePlace, label: String)] {
        var list: [(place: EnvelopePlace, label: String)] = accounts.map { (place: .account($0.id), label: $0.title) }
        if list.isEmpty { list.append((place: .unplaced, label: "На счетах")) }
        list.append((place: .outside, label: "Вне счетов"))
        return list
    }

    var body: some View {
        HStack {
            Text(title).font(DS.Fonts.text(16, .medium)).foregroundColor(DS.Colors.textPrimary)
            Spacer()
            Picker(title, selection: $place) {
                ForEach(options, id: \.place) { Text($0.label).tag($0.place) }
            }
            .pickerStyle(.menu)
        }
        .padding(.leading, 14)
        .frame(minHeight: 48)
        .block(radius: 14, fill: DS.Colors.surfaceRaised)
    }
}

/// Asked once for envelopes made before their places were known: which account holds each one's money.
struct EnvelopePlacesSheet: View {
    @ObservedObject var store: FinanceStore
    let apply: FinanceApply
    let onClose: () -> Void
    @State private var error: String?

    var body: some View {
        let waiting = Self.unplaced(store.state)
        FinanceSheet(title: "Где лежат деньги", onClose: onClose) {
            Text("Выберите счёт для каждого конверта. Со счетов, кроме «Откладываю», эти деньги вычтутся из свободных.")
                .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                .foregroundColor(DS.Colors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(waiting, id: \.goal.id) { item in
                let look = MoneyIcon.envelope(item.goal.title)
                HStack(spacing: 10) {
                    IconTile(icon: look.icon, color: look.color, size: 36, owner: .envelope(item.goal.id))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.goal.title).font(DS.Fonts.text(16, .bold))
                        Text(FinanceText.money(item.minor)).font(DS.Fonts.text(14, .medium, relativeTo: .subheadline))
                    }
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    Menu {
                        ForEach(PlacePicker.all(store.state.accountList), id: \.place) { option in
                            Button(option.label) { move(item.goal, to: option.place) }
                        }
                    } label: {
                        FilterChip(title: "Выбрать счёт")
                    }
                }
                .padding(12)
                .block(radius: 16)
            }
            if let error {
                Text(error).font(DS.Fonts.text(13, .medium, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
        }
        .presentationDetents([.medium, .large])
    }

    private static func unplaced(_ state: FinanceState) -> [(goal: FinanceRecord, minor: Int64)] {
        FinanceEnvelopes.goals(state).compactMap { goal in
            FinanceBudgeting.envelopePlaces(goal, in: state).first { $0.place == .unplaced }.map { (goal: goal, minor: $0.minor) }
        }
    }

    private func move(_ goal: FinanceRecord, to place: EnvelopePlace) {
        error = apply(nil) { try FinanceBudgeting.relocate($0, goalId: goal.id, from: .unplaced, to: place) }
        if error == nil, Self.unplaced(store.state).isEmpty { onClose() }
    }
}

// MARK: - Offer to set aside

/// «Стипендия · 60 000 ₸ · 18 декабря»: one tap puts the suggested sum into the envelope, «Изменить» picks others.
struct SetAsideOfferRow: View {
    let caption: String
    let suggestedMinor: Int64
    let goal: FinanceRecord?
    let goals: [FinanceRecord]
    let accounts: [FinanceAccount]
    let place: EnvelopePlace
    /// Returns why it was not saved.
    let onSetAside: (_ goalId: String, _ amountMinor: Int64, _ place: EnvelopePlace) -> String?
    let onSkip: () -> Void

    @State private var choosing = false
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "envelope")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(DS.Colors.today)
                    .accessibilityHidden(true)
                Text(caption)
                    .font(DS.Fonts.text(14, .semibold, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                Button(action: onSkip) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(DS.Colors.textSecondary)
                        .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Не сейчас")
                .padding(.vertical, -8)
                .padding(.trailing, -10)
            }
            if let goal, suggestedMinor > 0 {
                HStack(spacing: 8) {
                    Button { _ = onSetAside(goal.id, suggestedMinor, place) } label: {
                        Text("В «\(goal.title)» \(FinanceText.money(suggestedMinor))")
                            .font(DS.Fonts.text(14, .bold, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .padding(.horizontal, 14)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .plate(accent, in: Capsule())
                            .frame(minHeight: DS.Metrics.minHitTarget)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("set-aside-offer")
                    Button { choosing = true } label: {
                        Text("Изменить")
                            .font(DS.Fonts.text(14, .semibold, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.textPrimary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .pill()
                            .frame(minHeight: DS.Metrics.minHitTarget)
                            .contentShape(Rectangle())
                    }
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        .padding(12)
        .dashedEdge(radius: 16)
        .sheet(isPresented: $choosing) {
            SetAsideChoiceSheet(goals: goals, initialGoalId: goal?.id, suggestedMinor: suggestedMinor, accounts: accounts, initialPlace: place,
                                commit: onSetAside, onClose: { choosing = false })
                .environment(\.sectionAccent, accent)
        }
    }
}
