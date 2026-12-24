import SwiftUI

// Экраны учёта по счетам (docs/finance/ACCOUNTS-SPEC-2026-11-27.md §4, §7, §8): отчёт после загрузки,
// «Проверь», мастер после очистки.

extension FinanceStore {
    /// One change by the owner, with «Отменить». Returns why it was not saved.
    func applyLedger(_ message: String, today: String, _ change: (FinanceState) throws -> FinanceState) -> String? {
        do {
            try replaceStateUndoable(with: change(state), today: today, message: message)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}

private extension FinanceState {
    func accountName(_ id: String?) -> String { accountTitle(id) ?? "" }
}

/// The alarm of a negative total and the statements whose closing balance differs from ours.
struct BalanceNotes: View {
    @ObservedObject var store: FinanceStore
    let today: String
    @State private var error: String?

    var body: some View {
        if (FinanceLedger.total(on: today, in: store.state) ?? 0) < 0 {
            Text("Сумма на счетах меньше нуля. Проверь введённые остатки.")
                .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.destructive)
        }
        ForEach(FinanceLedger.diffs(in: store.state)) { diff in
            Card {
                Text("\(store.state.accountName(diff.accountId)) на \(MoneyFormat.date(diff.date)): банк \(FinanceText.money(diff.bank)), у нас \(FinanceText.money(diff.ours)), разница \(FinanceText.money(abs(diff.bank - diff.ours)))")
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textPrimary)
                PillButton("Принять остаток банка", style: .secondary) {
                    error = store.applyLedger("Остаток банка принят: на счёте строка «Корректировка».", today: today) {
                        try FinanceLedger.accept(diff, in: $0)
                    }
                }
            }
        }
        if let error {
            Text(error).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
        }
    }
}

// MARK: - «Проверь»

/// Transfers the rules are not sure about, one tap each.
struct AccountReviewSheet: View {
    @ObservedObject var store: FinanceStore
    let today: String
    let onClose: () -> Void
    @State private var error: String?

    var body: some View {
        let waiting = store.state.records.filter { $0.status == "review" }.sorted { ($0.date ?? "") > ($1.date ?? "") }
        FinanceSheet(title: "Проверь", onClose: onClose) {
            if let error {
                Text(error).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
            }
            if waiting.isEmpty {
                Text("Проверять нечего.")
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            // shortcut: a long first load draws every card inside a ScrollView; page the list if it stutters.
            LazyVStack(spacing: DS.Metrics.spacing12) {
                ForEach(waiting) { record in row(record) }
            }
        }
    }

    private func row(_ record: FinanceRecord) -> some View {
        let incoming = record.kind == "income"
        return Card {
            MoneyRow(label: record.title,
                     value: FinanceText.signed(incoming ? record.amountMinor ?? 0 : -(record.amountMinor ?? 0)), emphasized: true)
            Text("\(MoneyFormat.date(record.date)) · \(store.state.accountName(record.accountId))")
                .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                .foregroundColor(DS.Colors.textSecondary)
            HStack(spacing: DS.Metrics.spacing12) {
                Menu("Мой перевод") {
                    ForEach(FinanceLedger.candidates(for: record, in: store.state)) { other in
                        Button("Пара: \(MoneyFormat.date(other.date)) · \(store.state.accountName(other.accountId)) · \(MoneyFormat.kzt(other.amountMinor ?? 0))") {
                            answer(record, .pair(other.id))
                        }
                    }
                    ForEach(store.state.accountList.filter { $0.id != record.accountId }) { account in
                        Button("\(incoming ? "Со счёта" : "На счёт") «\(account.title)»") { answer(record, .transfer(account.id)) }
                    }
                    Button("Счёт вне приложения") { answer(record, .transfer(nil)) }
                }
                Menu(incoming ? "Доход" : "Трата") {
                    ForEach(MerchantCategories.all, id: \.self) { category in
                        Button(category) { answer(record, .expense(category)) }
                    }
                }
                if record.hint?.hasPrefix("name:") == true {
                    Menu("Человек") {
                        ForEach(FinanceLedger.people, id: \.rule) { person in
                            Button(person.label) { answer(record, .person(person.rule)) }
                        }
                    }
                }
            }
            .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
            .frame(minHeight: DS.Metrics.minHitTarget)
        }
    }

    private func answer(_ record: FinanceRecord, _ answer: FinanceLedger.Answer) {
        error = store.applyLedger("Решение запомнено.", today: today) {
            try FinanceLedger.decide(record.id, answer, in: $0)
        }
    }
}

// MARK: - «Очистить финансы»

/// The confirmation that lists what goes, then the steps of starting over.
struct ClearFinancesFlow: ViewModifier {
    @Binding var isAsking: Bool
    /// False when nothing was cleared.
    let clear: () -> Bool
    let pick: () -> Void

    @State private var showsWizard = false
    /// The file importer opens only after the wizard is closed.
    @State private var wantsFiles = false

    func body(content: Content) -> some View {
        content
            .alert("Очистить финансы?", isPresented: $isAsking) {
                Button("Очистить", role: .destructive) { showsWizard = clear() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Удалятся все операции, выписки, счета и остатки, платежи плана, лимиты, плановые доходы и покупки из Wallet. Останутся конверты с отложенными суммами, долги и правила категорий. Отменить нельзя.")
            }
            .sheet(isPresented: $showsWizard, onDismiss: {
                guard wantsFiles else { return }
                wantsFiles = false
                pick()
            }) {
                ClearWizardSheet(onPick: {
                    wantsFiles = true
                    showsWizard = false
                }, onClose: { showsWizard = false })
            }
    }
}

struct ClearWizardSheet: View {
    let onPick: () -> Void
    let onClose: () -> Void

    var body: some View {
        FinanceSheet(title: "Начать заново", onClose: onClose) {
            Group {
                Text("1. Выбери выписки за год: Kaspi Gold, Kaspi Депозит и отчёт Halyk по всем счетам. Можно сразу несколько файлов.")
                Text("2. Счета появятся из выписок сами.")
                Text("3. Введи, сколько сейчас на каждом счёте.")
                Text("4. Посмотри отчёт и «Проверь».")
            }
            .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
            .foregroundColor(DS.Colors.textPrimary)
            PillButton("Выбрать выписки", style: .primary, action: onPick)
        }
        .presentationDetents([.medium, .large])
    }
}
