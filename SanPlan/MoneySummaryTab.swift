import SwiftUI

/// «Сводка» (sketch 01): how much is free, what lies on each account, what is set aside, where the month goes.
struct MoneySummaryTab: View {
    @ObservedObject var store: FinanceStore
    let today: String
    let snapshot: BudgetSnapshot?
    /// «Траты по дням» and every category; a deep link opens it too.
    @Binding var showsSpending: Bool
    @Binding var period: DeepLink.Period
    let onCategory: (String) -> Void
    let onSaved: () -> Void

    @State private var editing: FinanceAccount?
    @State private var adding = false
    @State private var showsCount = false
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Metrics.blockGap) {
            freeBlock
            accounts
            BalanceNotes(store: store, today: today)
            savedRow
            spendingBlock
        }
        .measuredWindows(["spending": { showsSpending = $0 }, "account": { adding = $0 }])
        .sheet(isPresented: $showsCount) {
            FreeCountSheet(snapshot: snapshot) { showsCount = false }
                .environment(\.sectionAccent, accent)
        }
        .sheet(item: $editing) { account in
            AccountSheet(store: store, account: account, today: today) { editing = nil }
                .environment(\.sectionAccent, accent)
        }
        .sheet(isPresented: $adding) {
            AccountSheet(store: store, account: nil, today: today) { adding = false }
                .environment(\.sectionAccent, accent)
        }
        .sheet(isPresented: $showsSpending) {
            FinanceSheet(title: "Куда уходит", onClose: { showsSpending = false }) {
                MoneyDailySpendCard(state: store.state, today: today, period: $period)
                Card {
                    MoneyCategoryList(state: store.state, today: today) { category in
                        showsSpending = false
                        onCategory(category)
                    }
                }
            }
            .environment(\.sectionAccent, accent)
        }
    }

    // MARK: Free money

    private var freeBlock: some View {
        let free = snapshot?.freeMinor
        let inner = UnevenRoundedRectangle(topLeadingRadius: 18, bottomLeadingRadius: DS.Metrics.cardRadius,
                                           bottomTrailingRadius: DS.Metrics.cardRadius, topTrailingRadius: 18, style: .continuous)
        return Button { showsCount = true } label: {
            VStack(alignment: .leading, spacing: 0) {
                BlockTitle("Свободные деньги")
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                VStack(alignment: .leading, spacing: 8) {
                    if let free {
                        Text(FinanceText.money(free))
                            .font(DS.Fonts.text(48, .heavy, relativeTo: .largeTitle))
                            .foregroundStyle(Self.sumFill(free < 0 ? DS.Colors.destructive : accent))
                            .shadow(color: accent.vivid.opacity(0.3), radius: 8, y: 2)
                            .contentTransition(.numericText(value: Double(free)))
                            .animation(DS.Motion.value, value: free)
                            .lineLimit(1)
                            .minimumScaleFactor(0.5)
                    }
                    if let note = warning {
                        Text(note)
                            .font(DS.Fonts.text(14, .semibold, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.warning)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let snapshot, let perDay = snapshot.perDayMinor {
                        HStack(spacing: 6) {
                            Chip(text: "\(FinanceText.money(perDay)) в день · \(snapshot.daysLeft) \(FinanceSummaries.dayWord(snapshot.daysLeft))")
                            if snapshot.isStale, let asOf = snapshot.asOf {
                                Chip(text: "остаток на \(FinanceText.shortDay(asOf))", icon: "clock", iconColor: DS.Colors.warning)
                            }
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(DS.Colors.surfaceRaised.opacity(0.4), in: inner)
                .overlay(inner.strokeBorder(Color.litEdge, lineWidth: 1))
            }
            .block()
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint("Показать, как это посчитано")
        .accessibilityIdentifier("can-spend-today")
        .tourTarget("money.canSpend")
    }

    /// Lit from above like the plates; by day it stays dark enough to read on white.
    private static func sumFill(_ color: Color) -> LinearGradient {
        LinearGradient(colors: [color.mix(with: .white, by: 0.22), color, color.mix(with: DS.Colors.ink, by: 0.12)], startPoint: .top, endPoint: .bottom)
    }

    /// Why the sum is unknown, or what it does not cover.
    private var warning: String? {
        guard let snapshot, snapshot.freeMinor != nil else {
            let missing = FinanceLedger.missingBalances(in: store.state)
            if !missing.isEmpty { return "Укажите остаток: " + missing.joined(separator: ", ") }
            if FinanceLedger.hasUnknownOwnAccount(in: store.state) {
                return "Часть денег ушла на ваш счёт, которого здесь нет: добавьте его или загрузите выписку"
            }
            return "Добавьте счёт и сколько на нём сейчас"
        }
        return snapshot.missingMinor > 0 ? "На платежи до конца месяца не хватает \(FinanceText.money(snapshot.missingMinor))" : nil
    }

    // MARK: Accounts

    @ViewBuilder
    private var accounts: some View {
        let all = store.state.accountList
        MoneyTileGrid(items: all.filter { !$0.isSavings }) { account in
            AccountTile(account: account, balance: FinanceLedger.balance(account, on: today, in: store.state),
                        heldMinor: snapshot?.setAside.held[account.id] ?? 0) { editing = account }
        } last: {
            AddTile(title: "Счёт", fillsRow: true) { adding = true }
                .accessibilityIdentifier("money-add-account")
        }
        // Wallet purchases and what was typed by hand belong to no account: without this line the tiles do not add up.
        let loose = (snapshot?.onAccountsMinor ?? 0) - all.compactMap { FinanceLedger.balance($0, on: today, in: store.state) }.reduce(0, +)
        if !all.isEmpty, snapshot?.onAccountsMinor != nil, loose != 0 {
            Text("Записи без счёта: \(FinanceText.signed(loose)). В «Свободные деньги» они уже входят.")
                .font(DS.Fonts.text(12, .medium, relativeTo: .caption))
                .foregroundColor(DS.Colors.textSecondary)
                .padding(.horizontal, 4)
        }
    }

    // MARK: Set aside

    private var savedRow: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Metrics.cardRadius, style: .continuous)
        return Button(action: onSaved) {
            HStack(spacing: 12) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(accent)
                    .frame(width: 42, height: 42)
                    .background(accent.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                MoneyRule(height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Отложено")
                        .font(DS.Fonts.text(16, .bold))
                        .foregroundColor(DS.Colors.textPrimary)
                    Text("не входит в свободные")
                        .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Text(FinanceText.money(snapshot?.setAside.totalMinor ?? 0))
                    .font(DS.Fonts.text(16, .bold))
                    .foregroundColor(accent)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(accent.opacity(0.7), lineWidth: 1))
            }
            .padding(12)
            .background(DS.Colors.surface.opacity(0.5), in: shape)
            .dashedEdge(radius: DS.Metrics.cardRadius)
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint("Открыть «Отложено»")
        .accessibilityIdentifier("money-saved-row")
    }

    // MARK: Where the month goes

    private var spendingBlock: some View {
        let rows = MoneyVisuals.topCategories(store.state, today: today)
        let spent = FinanceSummaries.period(store.state, from: String(today.prefix(7)) + "-01", to: today).spent
        return Card {
            BlockLink(title: "Куда уходит", destination: "Траты по дням и все категории") { showsSpending = true }
            if rows.isEmpty {
                Text("В этом месяце трат пока нет.")
                    .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
            } else {
                HStack(spacing: 8) {
                    ForEach(rows) { row in
                        categoryTile(row, share: Double(row.tenge) / Double(max(spent, 1)))
                    }
                }
            }
        }
    }

    private func categoryTile(_ row: MoneyVisuals.CategoryShare, share: Double) -> some View {
        let look = MoneyIcon.category(row.name)
        return Button { onCategory(row.name) } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    IconTile(icon: look.icon, color: look.color, size: 28, owner: .category(row.name))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(MoneyIcon.short(row.name))
                            .font(DS.Fonts.text(12, .medium, relativeTo: .caption))
                        Text(MoneyVisuals.short(row.tenge))
                            .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                    }
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                }
                FillBar(fraction: share, height: 6, color: accent)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .block(radius: 14, fill: DS.Colors.surfaceRaised)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.name): \(FinanceText.money(row.tenge * FinanceBudgeting.oneTenge))")
        .accessibilityHint("Показать операции категории")
    }
}

// MARK: - Account tile

struct AccountTile: View {
    let account: FinanceAccount
    let balance: Int64?
    /// Envelope money lying on this account: it is not part of the sum shown.
    let heldMinor: Int64
    let onTap: () -> Void
    @Environment(\.sectionAccent) private var accent

    private var under: String? { heldMinor > 0 ? "ещё \(FinanceText.plain(heldMinor)) в конвертах" : account.maskText }

    var body: some View {
        let look = MoneyIcon.account(account)
        let free = balance.map { $0 - heldMinor }
        Button(action: onTap) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    IconTile(icon: look.icon, color: look.color, size: 38, owner: .account(account.id))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 2) {
                            Text(account.title)
                                .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.textPrimary)
                                .minimumScaleFactor(0.75)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(DS.Colors.textSecondary)
                                .accessibilityHidden(true)
                        }
                        if let tag = account.shownTag { MoneyTag(text: tag, color: accent) }
                        if let under {
                            Text(under)
                                .font(DS.Fonts.text(11, .medium, relativeTo: .caption2))
                                .foregroundColor(DS.Colors.textSecondary)
                                .minimumScaleFactor(0.75)
                        }
                    }
                    .lineLimit(1)
                }
                Spacer(minLength: 8)
                Text(free.map(FinanceText.money) ?? "Указать остаток")
                    .font(DS.Fonts.text(free == nil ? 14 : 18, .bold))
                    .foregroundColor(free == nil ? DS.Colors.warning : (free ?? 0) < 0 ? DS.Colors.destructive : DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                    .background(DS.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .block(radius: 18)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint("Название, тег и остаток")
    }
}

// MARK: - How «Свободно» is counted

struct FreeCountSheet: View {
    let snapshot: BudgetSnapshot?
    let onClose: () -> Void

    var body: some View {
        FinanceSheet(title: "Как посчитано", onClose: onClose) {
            if let s = snapshot, let accounts = s.onAccountsMinor, let free = s.freeMinor, let perDay = s.perDayMinor {
                Card {
                    MoneyRow(label: "На счетах, кроме «Откладываю»", value: FinanceText.money(accounts - s.setAside.savingsMinor))
                    if s.setAside.reservedMinor > 0 {
                        MoneyRow(label: "− В конвертах на этих счетах", value: FinanceText.money(s.setAside.reservedMinor))
                    }
                    MoneyRow(label: "= Свободно", value: FinanceText.money(free), emphasized: true,
                             valueColor: free < 0 ? DS.Colors.destructive : DS.Colors.textPrimary)
                }
                Card {
                    MoneyRow(label: "Свободно", value: FinanceText.money(free))
                    MoneyRow(label: "− Платежи до конца месяца", value: FinanceText.money(s.unpaidPaymentsMinor))
                    MoneyRow(label: "÷ Дней до конца месяца, с сегодняшним", value: "\(s.daysLeft)")
                    MoneyRow(label: "= В день", value: FinanceText.money(perDay), emphasized: true)
                }
                if let asOf = s.asOf {
                    Text("Остатки известны на \(FinanceText.dayMonth(asOf)).")
                        .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                        .foregroundColor(s.isStale ? DS.Colors.warning : DS.Colors.textSecondary)
                }
            } else {
                Text("Сумма появится, когда у каждого счёта указан остаток. Пустой счёт — 0.")
                    .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - One account

/// The owner's name, tag and balance of an account; nil makes a new one («+ Счёт»).
struct AccountSheet: View {
    @ObservedObject var store: FinanceStore
    let account: FinanceAccount?
    let today: String
    let onClose: () -> Void

    @State private var kind = "card"
    @State private var bank = "Kaspi"
    @State private var otherBank = ""
    @State private var name: String
    @State private var tag: String
    @State private var ownTag: String
    @State private var amount: String
    @State private var date = Date()
    @State private var gluing: FinanceAccount?
    @State private var error: String?
    /// What the balance field opened with: untouched, it changes nothing.
    private let shownAmount: String

    private static let own = "Свой…"
    private static let noTag = "Без тега"
    private static let ymd = PlanDateTime.formatter("yyyy-MM-dd", timeZone: "Asia/Qyzylorda")

    init(store: FinanceStore, account: FinanceAccount?, today: String, onClose: @escaping () -> Void) {
        self.store = store
        self.account = account
        self.today = today
        self.onClose = onClose
        shownAmount = account.flatMap { FinanceLedger.balance($0, on: today, in: store.state) }.map { Self.field($0) } ?? ""
        let shown = account == nil ? FinanceAccount.tags[0] : account?.shownTag ?? Self.noTag
        let known = shown == Self.noTag || FinanceAccount.tags.contains(shown)
        _name = State(initialValue: account?.title ?? "")
        _tag = State(initialValue: known ? shown : Self.own)
        _ownTag = State(initialValue: known ? "" : shown)
        _amount = State(initialValue: shownAmount)
    }

    var body: some View {
        FinanceSheet(title: account?.title ?? "Новый счёт", onClose: onClose) {
            if account == nil { kindPickers }
            HStack(spacing: 12) {
                if let account { IconPickButton(owner: .account(account.id), auto: MoneyIcon.account(account)) }
                TextField("Название, например «Основная»", text: $name)
                    .moneyField()
            }
            menuRow("Тег", selection: $tag, options: FinanceAccount.tags + [Self.noTag, Self.own])
            if tag == Self.own {
                TextField("Свой тег", text: $ownTag).moneyField()
            }
            if tag == FinanceAccount.savingsTag {
                caption("Деньги этого счёта считаются отложенными и не входят в «Свободно».")
            }
            TextField("Сколько на нём сейчас, ₸", text: $amount)
                .keyboardType(.numbersAndPunctuation)
                .moneyField()
                .accessibilityLabel("Остаток, тенге")
            if account != nil, amount != shownAmount {
                DatePicker("На дату", selection: $date, in: ...Date(), displayedComponents: .date)
                    .font(DS.Fonts.text(16, .medium))
                    .environment(\.locale, Locale(identifier: "ru_RU"))
            }
            if kind == "card" { caption("Пустой счёт — 0. Долг по кредитной карте — со знаком минус.") }
            if let error {
                Text(error)
                    .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                    .foregroundColor(DS.Colors.destructive)
            }
            MoneyPrimaryButton("Сохранить") { save() }
                .accessibilityIdentifier("money-account-save")
            if let account { others(account) }
        }
        .presentationDetents([.medium, .large])
        .alert("Это один счёт?", isPresented: Binding(get: { gluing != nil }, set: { if !$0 { gluing = nil } }), presenting: gluing) { target in
            Button("Объединить") { glue(into: target) }
            Button("Отмена", role: .cancel) {}
        } message: { target in
            Text("Операции «\(account?.title ?? "")» перейдут на «\(target.title)», и следующие выписки тоже.")
        }
    }

    @ViewBuilder
    private var kindPickers: some View {
        Picker("Что это", selection: $kind) {
            Text("Карта").tag("card")
            Text("Депозит").tag("deposit")
            Text("Наличные").tag("cash")
        }
        .pickerStyle(.segmented)
        .onChange(of: kind) { _, new in
            tag = new == "deposit" ? FinanceAccount.savingsTag : new == "cash" ? "Запасной" : FinanceAccount.tags[0]
        }
        if kind != "cash" {
            menuRow("Банк", selection: $bank, options: ["Kaspi", "Halyk", "Другой"])
            if bank == "Другой" {
                TextField("Название банка", text: $otherBank).moneyField()
            }
        }
    }

    /// Merging two accounts that are one, and deleting one nothing refers to.
    @ViewBuilder
    private func others(_ account: FinanceAccount) -> some View {
        let rest = store.state.accountList.filter { $0.id != account.id }
        HStack {
            if !rest.isEmpty {
                Menu {
                    ForEach(rest) { target in Button(target.title) { gluing = target } }
                } label: {
                    Text("Объединить с…")
                        .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                        .frame(minHeight: DS.Metrics.minHitTarget)
                }
            }
            Spacer()
            if FinanceLedger.canDelete(account.id, in: store.state) {
                MoneyTextButton("Удалить счёт", role: .destructive) {
                    finish(store.applyLedger("Счёт удалён", today: today) { try FinanceLedger.deleteAccount(account.id, in: $0) })
                }
            }
        }
    }

    private func menuRow(_ title: String, selection: Binding<String>, options: [String]) -> some View {
        HStack {
            Text(title).font(DS.Fonts.text(16, .medium)).foregroundColor(DS.Colors.textPrimary)
            Spacer()
            Picker(title, selection: selection) {
                ForEach(options, id: \.self) { Text($0).tag($0) }
            }
            .pickerStyle(.menu)
        }
        .padding(.leading, 14)
        .frame(minHeight: 48)
        .block(radius: 14, fill: DS.Colors.surfaceRaised)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
            .foregroundColor(DS.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        let chosenTag = tag == Self.noTag ? "" : tag == Self.own ? ownTag : tag
        var minor: Int64?
        if account == nil || amount != shownAmount {
            guard let typed = Self.minor(amount) else {
                error = "Впишите, сколько сейчас на счёте. Если пусто, поставьте 0."
                return
            }
            minor = typed
        }
        guard let account else {
            let typedBank = otherBank.trimmingCharacters(in: .whitespacesAndNewlines)
            let bankName = kind == "cash" ? "Cash" : bank == "Другой" ? typedBank : bank
            guard !bankName.isEmpty else {
                error = "Введите название банка."
                return
            }
            let title = name.trimmingCharacters(in: .whitespaces).isEmpty ? (kind == "cash" ? "Наличка" : kind == "deposit" ? "Депозит" : bankName) : name
            finish(store.applyLedger("Счёт добавлен", today: today) {
                try FinanceLedger.addAccount(bank: bankName, kind: kind, name: title, tag: chosenTag, minor: minor ?? 0, today: today, in: $0)
            })
            return
        }
        let day = min(Self.ymd.string(from: date), today)
        // The default tag of a deposit stays a default until the owner picks something.
        let newTag = chosenTag == (account.shownTag ?? "") ? account.tag : chosenTag
        finish(store.applyLedger("Счёт сохранён", today: today) {
            let next = try FinanceLedger.editAccount(account.id, name: name, tag: newTag, in: $0)
            guard let minor else { return next }
            return try FinanceLedger.setAnchor(account.id, minor: minor, date: day, today: today, in: next)
        })
    }

    private func glue(into target: FinanceAccount) {
        guard let account else { return }
        finish(store.applyLedger("Счета объединены", today: today) { try FinanceLedger.glue(account.id, into: target.id, in: $0) })
    }

    private func finish(_ failure: String?) {
        if let failure { error = failure } else { onClose() }
    }

    /// «152 300,50» or «−5000»; zero is a balance too.
    static func minor(_ raw: String) -> Int64? {
        var text = raw.replacingOccurrences(of: ",", with: ".").filter { !$0.isWhitespace }
        let negative = text.hasPrefix("-") || text.hasPrefix("−")
        if negative { text.removeFirst() }
        guard let value = try? parseKzt(text) else { return nil }
        return negative ? -value : value
    }

    /// The balance as it is typed: «94200», «-5000,50».
    static func field(_ minor: Int64) -> String {
        let tenge = "\(abs(minor) / 100)" + (minor % 100 == 0 ? "" : String(format: ",%02d", Int(abs(minor) % 100)))
        return (minor < 0 ? "-" : "") + tenge
    }
}
