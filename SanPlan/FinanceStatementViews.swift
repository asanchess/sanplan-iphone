import SwiftUI
import UniformTypeIdentifiers

enum MoneyFormat {
    /// «1 операция», «3 операции», «5 операций».
    static func operations(_ count: Int) -> String {
        let tens = count % 100, ones = count % 10
        let word = (11...14).contains(tens) ? "операций" : ones == 1 ? "операция" : (2...4).contains(ones) ? "операции" : "операций"
        return "\(count) \(word)"
    }

    private static func formatter(digits: Int) -> NumberFormatter {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.groupingSeparator = " "
        f.maximumFractionDigits = digits
        f.minimumFractionDigits = digits
        return f
    }

    private static let whole = formatter(digits: 0)
    private static let withTiyn = formatter(digits: 2)

    static func kzt(_ minor: Int64) -> String {
        let formatter = minor % 100 == 0 ? whole : withTiyn
        let value = NSDecimalNumber(value: Double(minor) / 100)
        return (formatter.string(from: value) ?? "\(minor / 100)") + " ₸"
    }

    /// Строка легенды расходов: «20% · 48 000 ₸» (веб: legendShareText).
    static func legendShare(amountMinor: Int64, totalMinor: Int64) -> String {
        let percent = totalMinor > 0 ? Int((Double(amountMinor) / Double(totalMinor) * 100).rounded()) : 0
        return "\(percent)% · \(kzt(amountMinor))"
    }

    static func date(_ ymd: String?) -> String {
        guard let ymd, ymd.count == 10 else { return ymd ?? "" }
        let parts = ymd.split(separator: "-")
        return "\(parts[2]).\(parts[1]).\(parts[0])"
    }
}

// MARK: - Statements section

/// Statements picked or shared wait in one queue «Выписки к загрузке». «Загрузить все» reads the whole queue at
/// once and shows what it would bring; nothing is saved until the owner confirms. It sits on the root of the
/// Money screen, which stays when the first import swaps the empty screen for the tabs.
struct StatementImportFlow: ViewModifier {
    @ObservedObject var store: FinanceStore
    let today: String
    @Binding var pickedFiles: [URL]
    @Binding var isReading: Bool
    @Binding var suggestions: [StatementImport.MergeSuggestion]
    @Binding var errorMessage: String?

    @State private var queue: [URL] = []
    @State private var showsQueue = false
    @State private var result: BatchResult?
    @ObservedObject private var inbox = StatementInbox.shared

    struct BatchResult {
        let items: [(statement: ParsedStatement, fileName: String)]
        let summary: StatementImport.BatchSummary
        let files: [URL]
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: pickedFiles) { _, urls in
                guard !urls.isEmpty else { return }
                pickedFiles = []
                var failed: [String] = []
                for url in urls {
                    do { try store.bankStatementInbox.add(fileAt: url) } catch { failed.append(url.lastPathComponent) }
                }
                if !failed.isEmpty { errorMessage = "Не удалось добавить: " + failed.joined(separator: ", ") }
                refresh(open: true)
            }
            // A PDF shared from the bank app («Поделиться → A-san») joins the queue.
            .onReceive(inbox.$files) { _ in
                while let url = inbox.next() {
                    try? store.bankStatementInbox.add(fileAt: url)
                    inbox.discard(url)
                }
                refresh(open: true)
            }
            .onAppear { refresh(open: true) }
            .sheet(isPresented: $showsQueue, onDismiss: { result = nil }) {
                StatementQueueSheet(queue: queue, isReading: isReading, result: result,
                                    onLoadAll: loadAll, onRemove: remove, onConfirm: confirm,
                                    onClose: { showsQueue = false })
            }
    }

    private func refresh(open: Bool) {
        queue = store.bankStatementInbox.pending()
        if open, !queue.isEmpty { showsQueue = true }
        if queue.isEmpty { showsQueue = false }
    }

    private func remove(_ url: URL) {
        store.bankStatementInbox.remove(url)
        result = nil
        refresh(open: false)
    }

    private func loadAll() {
        isReading = true
        let files = queue
        let state = store.state
        let today = today
        Task {
            let outcome = await Task.detached(priority: .userInitiated) { () -> Result<BatchResult, Error> in
                var items: [(statement: ParsedStatement, fileName: String)] = []
                var failures: [String] = []
                for url in files {
                    let name = BankStatementInbox.originalName(url)
                    do {
                        // One file can hold several accounts; each becomes its own import.
                        items += try BankStatementParser.parseAll(pdfAt: url).map { (statement: $0, fileName: name) }
                    } catch {
                        failures.append("\(name): \(error.localizedDescription)")
                    }
                }
                return Result {
                    var summary = try StatementImport.importBatch(items, into: state, today: today).summary
                    summary.problems = failures + summary.problems
                    return BatchResult(items: items, summary: summary, files: files)
                }
            }.value
            isReading = false
            switch outcome {
            case .success(let batch): result = batch
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }

    private func confirm() {
        guard let result else { return }
        do {
            // Into the state as it is now: a Wallet payment or a sync may have changed it since the preview.
            let old = Set(store.state.imports?.map(\.id) ?? [])
            let next = try StatementImport.importBatch(result.items, into: store.state, today: today).state
            try store.replaceStateUndoable(with: next, today: today, message: "Выписки загружены")
            for url in result.files { store.bankStatementInbox.remove(url) }
            let ids = Set(next.imports?.map(\.id) ?? []).subtracting(old)
            for id in ids { suggestions += StatementImport.mergeSuggestions(in: store.state, importId: id) }
        } catch {
            errorMessage = error.localizedDescription
        }
        self.result = nil
        refresh(open: false)
        showsQueue = false
    }
}

/// «Выписки к загрузке»: the queue, then what loading all of it would bring, then «Загрузить».
struct StatementQueueSheet: View {
    let queue: [URL]
    let isReading: Bool
    let result: StatementImportFlow.BatchResult?
    let onLoadAll: () -> Void
    let onRemove: (URL) -> Void
    let onConfirm: () -> Void
    let onClose: () -> Void

    var body: some View {
        FinanceSheet(title: "Выписки к загрузке", onClose: onClose) {
            if let result {
                summary(result.summary)
                PillButton("Загрузить", style: .primary, action: onConfirm)
                    .accessibilityIdentifier("statement-confirm")
            } else {
                Card {
                    ForEach(queue, id: \.self) { url in
                        HStack {
                            Text(BankStatementInbox.originalName(url))
                                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.textPrimary)
                                .lineLimit(1)
                            Spacer()
                            Button("Убрать") { onRemove(url) }
                                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                                .foregroundColor(DS.Colors.destructive)
                                .frame(minHeight: DS.Metrics.minHitTarget)
                        }
                    }
                }
                Text("Файлы читаются на телефоне и никуда не отправляются.")
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
                if isReading {
                    ProgressView("Читаю выписки…")
                } else {
                    PillButton("Загрузить все", style: .primary, action: onLoadAll)
                        .accessibilityIdentifier("statement-load-all")
                }
            }
        }
    }

    @ViewBuilder
    private func summary(_ s: StatementImport.BatchSummary) -> some View {
        Card {
            ForEach(Array(s.accounts.enumerated()), id: \.offset) { _, account in
                MoneyRow(label: account.name, value: account.balanceMinor.map(FinanceText.money) ?? "остаток спросим после загрузки")
            }
            MoneyRow(label: "Новых операций", value: "\(s.added)", emphasized: true)
            MoneyRow(label: "Уже были, заменены", value: "\(s.replaced)")
            MoneyRow(label: "Свои переводы", value: "\(s.transfers)")
            MoneyRow(label: "Комиссии", value: "\(s.fees)")
            MoneyRow(label: "На проверку", value: "\(s.review)")
        }
        ForEach(s.problems, id: \.self) { problem in
            Text(problem).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
        }
    }
}

// MARK: - Record editing

struct RecordEditSheet: View {
    let record: FinanceRecord
    let onSave: (StatementImport.RecordEdit) -> Void
    let onDelete: () -> Void
    let onCancel: () -> Void

    @State private var title: String = ""
    @State private var amount: String = ""
    @State private var date: Date = Date()
    @State private var category: String = ""
    @State private var note: String = ""
    @State private var excluded: Bool = false
    @State private var applyToMerchant: Bool = false
    @State private var amountError: String?

    private var hasCategory: Bool { record.kind == "income" || record.kind == "expense" }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Описание", text: $title)
                    TextField("Сумма, ₸", text: $amount)
                        .keyboardType(.decimalPad)
                    if let amountError {
                        Text(amountError).font(DS.Fonts.text(12, .regular, relativeTo: .caption)).foregroundColor(DS.Colors.destructive)
                    }
                    DatePicker("Дата", selection: $date, displayedComponents: .date)
                        .environment(\.locale, Locale(identifier: "ru_RU"))
                }
                if hasCategory {
                    Section("Категория") {
                        Picker("Категория", selection: $category) {
                            ForEach(categoryOptions, id: \.self) { Text($0).tag($0) }
                        }
                        if let merchant = record.merchant {
                            Toggle("Для всех операций «\(merchant)»", isOn: $applyToMerchant)
                        }
                    }
                }
                Section {
                    TextField("Заметка", text: $note, axis: .vertical)
                    if hasCategory {
                        Toggle("Не учитывать в итогах", isOn: $excluded)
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
        title = record.title
        amount = record.amountMinor.map { String(format: "%.2f", Double($0) / 100).replacingOccurrences(of: ".00", with: "") } ?? ""
        if let ymd = record.date, let parsed = PlanDateTime.formatter("yyyy-MM-dd", timeZone: "Asia/Qyzylorda").date(from: ymd) {
            date = parsed
        }
        category = record.category ?? "Без категории"
        note = record.note ?? ""
        excluded = record.excluded == true
    }

    private func save() {
        guard let minor = try? parseKzt(amount.replacingOccurrences(of: ",", with: ".")) else {
            amountError = "Введите сумму числом"
            return
        }
        let ymd = PlanDateTime.formatter("yyyy-MM-dd", timeZone: "Asia/Qyzylorda").string(from: date)
        onSave(.init(title: title, amountMinor: minor, date: ymd, category: category, note: note, excluded: excluded, applyCategoryToMerchant: applyToMerchant))
    }
}

// MARK: - Month insights (was MoneyChartsSection on «Обзор»)

/// Comparison with last month, the forecast and the top merchants. «Обзор» now shows the canvas blocks
/// («Траты по дням», «Куда уходит»), so these numbers live in «Итоги месяца».
struct MonthInsightsCard: View {
    let insights: FinanceInsights
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                SectionHeader("Расходы за месяц")
                comparisonRow("Этот месяц", insights.expenseMinor, color: accent)
                comparisonRow("Прошлый месяц", insights.previousExpenseMinor, color: DS.Colors.textMuted)
                if insights.previousExpenseMinor > 0 {
                    let delta = Double(insights.expenseMinor - insights.previousExpenseMinor) / Double(insights.previousExpenseMinor) * 100
                    let percent = Int(abs(delta).rounded())
                    Text(percent == 0 ? "Столько же, сколько в прошлом месяце"
                         : delta > 0 ? "На \(percent) % больше, чем в прошлом месяце" : "На \(percent) % меньше, чем в прошлом месяце")
                        .font(DS.Fonts.text(14, .medium, relativeTo: .caption))
                        .foregroundColor(DS.Colors.textSecondary)
                }
                if let forecast = insights.forecastExpenseMinor, insights.expenseMinor > 0 {
                    MoneyRow(label: "Прогноз к концу месяца", value: MoneyFormat.kzt(forecast), emphasized: true)
                }
                if !insights.topMerchants.isEmpty {
                    Text("Где больше всего")
                        .font(DS.Fonts.text(14, .semibold, relativeTo: .footnote))
                        .foregroundColor(DS.Colors.textSecondary)
                        .padding(.top, DS.Metrics.spacing4)
                    ForEach(insights.topMerchants) { merchant in
                        MoneyRow(label: merchant.name, value: MoneyFormat.kzt(merchant.amountMinor))
                    }
                }
            }
        }
    }

    private func comparisonRow(_ title: String, _ minor: Int64, color: Color) -> some View {
        let top = max(insights.expenseMinor, insights.previousExpenseMinor, 1)
        return VStack(alignment: .leading, spacing: 6) {
            MoneyRow(label: title, value: MoneyFormat.kzt(minor))
            FillBar(fraction: Double(minor) / Double(top), height: 8, color: color)
        }
    }
}
