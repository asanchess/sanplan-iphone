import SwiftUI
import UniformTypeIdentifiers

/// Деньги: «Сводка / Отложено / План / Операции» as tiles, after the approved sketches docs/design/ui-2026-12.
/// The field «Кофе 1200 · Добавить» is the section's «+» (voice or text); what it adds lands in «Операции».
/// Everything takes the section colour from `sectionAccent`.
public struct FinanceScreen: View {
    @Binding var showSettings: Bool
    @ObservedObject private var store: FinanceStore
    /// Not observed here: a keystroke or a microphone level must redraw only what shows it (`Redraws`),
    /// not the screen with its whole-ledger figures.
    private let inputs: InputDrafts
    private let dictation: SpeechDictation
    /// The account's key session: the backup file is sealed with a key derived from its data key.
    @ObservedObject private var vault: VaultKeySession
    /// Reads phrases through the server's Gemini; nil keeps everything on the phone's own rules.
    private let client: APIClient?

    /// The composer text lives above the tabs, so it survives switching tabs during dictation.
    private var textInput: String { inputs.money }
    @State private var kindHint: String = ""
    @State private var drafts: [FinanceDraft] = []
    @State private var sourceText: String = ""
    @State private var sourceHint: String = ""
    @State private var draftEdited: Bool = false
    @State private var errorMessage: String? = nil
    @State private var statusMessage: String? = nil
    @State private var isParsing = false
    /// Only the answer to the latest request is shown.
    @State private var parseToken = UUID()
    /// How the last phrase was read, shown above the drafts.
    @State private var parseNote: String? = nil

    // Composer & stats
    @FocusState private var composerFocused: Bool
    /// The «+» of the bar opens and closes the field; the words in it stay either way.
    /// A value and an action, not a binding: a computed binding counts as new at every section change and rebuilt the whole screen.
    private let fieldOpen: Bool
    private let setField: (Bool) -> Void
    @State private var horizonDays: Int = 30
    @State private var recordToDelete: FinanceRecord? = nil
    @State private var recordToEdit: FinanceRecord? = nil
    @State private var recordToCategorize: FinanceRecord? = nil

    // Tabs and the operations feed
    @State private var tab: FinanceTab = .overview
    /// «Траты по дням»: week or month; a deep link can ask for either.
    @State private var period: DeepLink.Period = .week
    /// «Куда уходит» by days and categories.
    @State private var showSpending = false
    @State private var showReconcile = false
    @State private var addsAccount = false
    @State private var ledgerFilter = LedgerFilter(month: FinanceText.currentMonth())
    @State private var didApplyScreenshotRoute = false
    /// Read so «можно сегодня», the month and the week are drawn again when the day turns over.
    @Environment(\.dayKey) private var dayKey

    // Vault Import / Export
    @State private var showExportSheet: Bool = false
    @State private var showImportSheet: Bool = false
    /// What the single file importer is open for; SwiftUI presents only one importer per screen.
    @State private var importsStatement = false
    @State private var pickedStatements: [URL] = []
    @State private var readsStatement = false
    @State private var mergeSuggestions: [StatementImport.MergeSuggestion] = []
    @State private var confirmsClear = false
    /// Only for opening an older backup protected by a password.
    @State private var vaultPasswordPrompt: String = ""
    @State private var isExporting: Bool = false
    @State private var isImporting: Bool = false
    @State private var pendingImportEnvelope: FinanceVaultEnvelope? = nil
    @State private var pendingImportState: FinanceState? = nil
    @State private var exportedDocument: EncryptedVaultDocument? = nil

    @Environment(\.sectionAccent) private var accent

    public init(store: FinanceStore, inputs: InputDrafts, dictation: SpeechDictation, vault: VaultKeySession, client: APIClient? = nil, showSettings: Binding<Bool>, fieldOpen: Bool = true, setField: @escaping (Bool) -> Void = { _ in }) {
        self.store = store
        self.inputs = inputs
        self.dictation = dictation
        self.vault = vault
        self.client = client
        self._showSettings = showSettings
        self.fieldOpen = fieldOpen
        self.setField = setField
    }

    /// Gregorian day in Qyzylorda whatever calendar the phone uses.
    private var todayString: String { FinanceText.today() }

    /// «декабрь · +28 180 ₸»: what came minus what went this month.
    private var moneyKicker: String {
        let sums = FinanceBudgeting.ledgerTotals(FinanceBudgeting.ledger(store.state, filter: LedgerFilter(month: currentMonthString)))
        let name = FinanceText.monthName(currentMonthString)
        guard sums.count > 0 else { return name }
        return name + " · " + FinanceText.signed(sums.incomeMinor - sums.expenseMinor)
    }

    private var currentMonthString: String {
        String(todayString.prefix(7))
    }

    private var missingQuestions: [(draft: FinanceDraft, question: FinanceQuestion, index: Int)] {
        drafts.enumerated().flatMap { index, d in
            financeQuestions(d, drafts: drafts).map { (draft: d, question: $0, index: index) }
        }
    }

    private var firstQuestion: (draft: FinanceDraft, question: FinanceQuestion, index: Int)? {
        missingQuestions.first
    }

    private var isDraftStale: Bool {
        !drafts.isEmpty && (textInput != sourceText || kindHint != sourceHint)
    }

    /// Nothing entered yet: neither a record nor an account.
    private var isEmpty: Bool { store.state.records.isEmpty && store.state.accountList.isEmpty }

    private func snapshot() -> BudgetSnapshot? {
        isEmpty ? nil : try? FinanceBudgeting.snapshot(store.state, today: todayString)
    }

    public var body: some View {
        #if DEBUG
        let _ = RedrawCount.body("FinanceScreen") { Self._printChanges() }
        #endif
        ZStack {
            SectionBackdrop()

            ScrollViewReader { proxy in
                VStack(spacing: 0) {
                    ScrollView {
                        let snapshot = self.snapshot()
                        VStack(alignment: .leading, spacing: DS.Metrics.blockGap) {
                            ScreenHeader("Деньги", kicker: moneyKicker) {}

                            if !isEmpty {
                                MoneyTabTiles(selection: $tab)
                                    .tourTarget("money.sections")
                                if tab != .overview, snapshot?.freeMinor != nil {
                                    MoneyFreeStrip(snapshot: snapshot, showsPerDay: tab != .saved) { tab = .overview }
                                }
                            }
                            messages

                            if !drafts.isEmpty {
                                Redraws(model: inputs) { reviewSection }.id("review")
                            }

                            if isEmpty {
                                if drafts.isEmpty {
                                    emptyStateView
                                }
                                vaultActionsSection
                            } else {
                                tabContent(snapshot)
                                    .id(tab)
                                    .transition(DS.Motion.swap)
                            }
                        }
                        .animation(DS.Motion.page, value: tab)
                        .padding(.horizontal, DS.Metrics.screenGutter)
                        .padding(.top, 8)
                        .padding(.bottom, 24)
                    }
                    .tourScrollHost()
                    // Scrolled content stops at the status bar instead of passing over the clock.
                    .safeAreaInset(edge: .top, spacing: 0) {
                        Color.clear.frame(height: 0).background(SectionBackdrop(floor: false))
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onChange(of: drafts.isEmpty) { _, isEmpty in
                        guard !isEmpty else { return }
                        withAnimation { proxy.scrollTo("review", anchor: .top) }
                    }

                    Redraws(model: dictation) {
                        if fieldShown {
                            Redraws(model: inputs) { composerBar }
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
            }
        }
        .onAppear {
            applyScreenshotRoute()
            store.refreshSummary(today: todayString, horizonDays: horizonDays)
        }
        .onChange(of: dayKey) { old, new in
            store.refreshSummary(today: todayString, horizonDays: horizonDays)
            // A new month: the ledger that showed «this month» shows the new one; a month picked on purpose stays.
            if let month = ledgerFilter.month {
                ledgerFilter.month = DayTurn.follow(selected: month, oldToday: String(old.prefix(7)), newToday: String(new.prefix(7)))
            }
        }
        .onReceive(DeepLinks.shared.$pending) { link in
            guard let link else { return }
            switch link {
            case .moneyOverview(let p):
                tab = .overview
                period = p
                showSpending = !isEmpty
            case .moneySaved:
                tab = .saved
            case .moneyPlan:
                tab = .plan
            case .moneyOperations:
                tab = .operations
            default:
                return
            }
            DeepLinks.shared.consume()
        }
        .fileExporter(
            isPresented: $showExportSheet,
            document: exportedDocument,
            contentType: .json,
            defaultFilename: "A-san-финансы-\(todayString).json"
        ) { result in
            switch result {
            case .success:
                statusMessage = "Зашифрованная копия сохранена."
            case .failure(let err):
                errorMessage = err.localizedDescription
            }
        }
        .fileImporter(
            isPresented: $showImportSheet,
            allowedContentTypes: importsStatement ? [.pdf] : [.json],
            allowsMultipleSelection: importsStatement
        ) { result in
            if importsStatement {
                importsStatement = false
                switch result {
                case .success(let urls): pickedStatements = urls
                case .failure(let error): errorMessage = error.localizedDescription
                }
            } else {
                handleImportResult(result)
            }
        }
        .modifier(StatementImportFlow(
            store: store, today: todayString, pickedFiles: $pickedStatements, isReading: $readsStatement,
            suggestions: $mergeSuggestions, errorMessage: $errorMessage
        ))
        .modifier(ClearFinancesFlow(isAsking: $confirmsClear, clear: clearFinances, pick: pickStatements))
        .alert("Удалить запись?", isPresented: Binding(
            get: { recordToDelete != nil },
            set: { if !$0 { recordToDelete = nil } }
        )) {
            Button("Отмена", role: .cancel) { recordToDelete = nil }
            Button("Удалить", role: .destructive) {
                if let rec = recordToDelete {
                    do {
                        let next = try removeFinanceRecord(state: store.state, id: rec.id)
                        try store.replaceStateUndoable(with: next, today: todayString, message: "Удалено: \(rec.title)")
                        statusMessage = nil
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    recordToDelete = nil
                }
            }
        } message: {
            Text("Статистика пересчитается. Сразу после удаления можно нажать «Отменить».")
        }
        .confirmationDialog(
            "Категория операции",
            isPresented: Binding(get: { recordToCategorize != nil }, set: { if !$0 { recordToCategorize = nil } }),
            titleVisibility: .visible,
            presenting: recordToCategorize
        ) { record in
            ForEach(MerchantCategories.all, id: \.self) { category in
                Button(category) { setCategory(category, for: record) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { record in
            Text(record.title)
        }
        .sheet(item: $recordToEdit) { record in
            Group {
                if record.importId == nil {
                    ManualEditSheet(
                        record: record,
                        onSave: { edit in
                            let failure = applyChange("Запись обновлена.") { try FinanceBudgeting.editManual($0, id: record.id, edit) }
                            if failure == nil { recordToEdit = nil }
                            return failure
                        },
                        onDelete: {
                            recordToEdit = nil
                            recordToDelete = record
                        },
                        onCancel: { recordToEdit = nil }
                    )
                } else {
                    RecordEditSheet(
                        record: record,
                        onSave: { edit in
                            do {
                                try store.replaceStateUndoable(with: StatementImport.edit(record.id, edit, in: store.state), today: todayString, message: "Запись обновлена")
                                statusMessage = nil
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                            recordToEdit = nil
                        },
                        onDelete: {
                            recordToEdit = nil
                            recordToDelete = record
                        },
                        onCancel: { recordToEdit = nil }
                    )
                }
            }
            .environment(\.sectionAccent, accent)
            .tint(accent)
        }
        .sheet(isPresented: $showReconcile) {
            ReconcileSheet(today: todayString, apply: financeApply) { showReconcile = false }
                .environment(\.sectionAccent, accent)
        }
        .onChange(of: isEmpty) { _, isEmpty in
            // Sign-out or a reset empties the state: nothing typed into the feed may outlive it.
            if isEmpty {
                ledgerFilter = LedgerFilter(month: currentMonthString)
                tab = .overview
                period = .week
            }
        }
    }

    /// Debug screenshots: made-up money in memory and the asked-for tab (money-overview / money-saved / money-plan / money-ops).
    private func applyScreenshotRoute() {
        #if DEBUG
        guard !didApplyScreenshotRoute else { return }
        didApplyScreenshotRoute = true
        if ScreenshotRoute.demoData {
            store.showScreenshotDemo(MoneyDemo.state(today: todayString), today: todayString)
        }
        switch ScreenshotRoute.screen ?? "" {
        case "money-overview": tab = .overview
        case "money-saved": tab = .saved
        case "money-plan": tab = .plan
        case "money-ops": tab = .operations
        default: break
        }
        #endif
    }

    // MARK: - Tabs

    @ViewBuilder
    private func tabContent(_ snapshot: BudgetSnapshot?) -> some View {
        switch tab {
        case .overview:
            MoneySummaryTab(
                store: store, today: todayString, snapshot: snapshot,
                showsSpending: $showSpending, period: $period,
                onCategory: { category in
                    ledgerFilter = LedgerFilter(month: currentMonthString, kind: .expense, category: category == "Остальное" ? nil : category)
                    tab = .operations
                },
                onSaved: { tab = .saved }
            )
        case .saved:
            MoneySavedTab(store: store, today: todayString, snapshot: snapshot, apply: financeApply)
        case .plan:
            MoneyPlanTab(store: store, today: todayString, apply: financeApply)
        case .operations:
            MoneyOperationsTab(
                store: store, today: todayString, filter: $ledgerFilter, suggestions: $mergeSuggestions, errorMessage: $errorMessage,
                isReading: readsStatement, onPick: pickStatements,
                onEdit: { recordToEdit = $0 }, onDelete: { recordToDelete = $0 }, onCategory: { recordToCategorize = $0 }
            )
            ManualEntriesCard(state: store.state) { recordToEdit = $0 }
            // With accounts the total comes from their balances («Сводка»).
            if store.state.accountList.isEmpty {
                ReconcileCard(snapshot: snapshot) { showReconcile = true }
            }
            ImportsHistory(store: store, today: todayString, errorMessage: $errorMessage, suggestions: $mergeSuggestions)
            vaultActionsSection
        }
    }

    @ViewBuilder
    private var messages: some View {
        if let notice = store.notice {
            ErrorBanner(message: notice) {
                store.notice = nil
            }
        }

        if let err = errorMessage {
            ErrorBanner(message: err) {
                errorMessage = nil
            }
        }

        if let stat = statusMessage {
            Card {
                Text(stat)
                    .font(DS.Fonts.text(15, .medium))
                    .foregroundColor(accent)
            }
        }
    }

    private func pickStatements() {
        importsStatement = true
        showImportSheet = true
    }

    private func clearFinances() -> Bool {
        do {
            try store.clearFinances(today: todayString)
            mergeSuggestions = []
            tab = .operations
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Every budget change goes through here: one pure function on the state, then the encrypted save.
    /// Nil when the change is saved, else the reason, so a sheet can stay open and show it.
    private func applyChange(_ message: String?, _ change: (FinanceState) throws -> FinanceState) -> String? {
        errorMessage = nil
        do {
            let next = try change(store.state)
            if let message {
                try store.replaceStateUndoable(with: next, today: todayString, message: message)
            } else {
                try store.replaceState(with: next, today: todayString)
            }
            statusMessage = message
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return error.localizedDescription
        }
    }

    private var financeApply: FinanceApply { FinanceApply(run: applyChange) }

    private func setCategory(_ category: String, for record: FinanceRecord) {
        recordToCategorize = nil
        if applyChange("Категория: \(category).", { try StatementImport.recategorize(record.id, to: category, in: $0) }) == nil {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
    }

    // MARK: - Bottom composer (the section's «+»)

    private var fieldShown: Bool {
        fieldOpen || isParsing || dictation.isListening(to: .money)
    }

    private var composerBar: some View {
        VStack(spacing: 0) {
            if let speechError = dictation.errorMessage {
                Text(speechError)
                    .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                    .foregroundColor(DS.Colors.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
            }
            MoneyComposerBar(
                text: Binding(get: { inputs.money }, set: { inputs.edit($0, for: .money) }),
                focus: $composerFocused,
                isListening: dictation.isListening(to: .money),
                level: dictation.level,
                isBusy: isParsing,
                onMic: {
                    if dictation.isListening(to: .money) {
                        dictation.stop()
                    } else {
                        // Speech becomes text on the phone (Apple Speech); only the text is read by the server.
                        Task { await dictation.start(into: .money) }
                    }
                },
                onAdd: {
                    // Empty field: «Добавить» opens the keyboard; with text it reads the phrase into drafts.
                    if textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        composerFocused = true
                    } else {
                        dictation.stop()
                        composerFocused = false
                        parseEnteredText()
                    }
                },
                onClear: {
                    dictation.stop()
                    inputs.clear(.money)
                }
            )
        }
        .background(DS.Colors.canvas)
        .task(id: fieldOpen) { if fieldOpen && textInput.isEmpty { composerFocused = true } }
    }

    // MARK: - Empty State

    private var emptyStateView: some View {
        Card {
            VStack(spacing: DS.Metrics.spacing12) {
                EmptyState(
                    title: "Сколько у вас денег сейчас?",
                    message: "Добавьте счета: карту, депозит, наличные. Или загрузите выписку, счета появятся сами.",
                    icon: "creditcard"
                )

                MoneyPrimaryButton("Добавить счёт") { addsAccount = true }
                    .accessibilityIdentifier("money-first-account")
                MoneyOutlineButton("Загрузить выписку", icon: "doc.text.magnifyingglass", isLoading: readsStatement, action: pickStatements)
                    .accessibilityHint("Импорт PDF-выписки")
                    .accessibilityIdentifier("statement-import")
                    .tourTarget("money.statements")
                Text("Kaspi и Halyk в PDF, можно несколько сразу. Файлы читаются на телефоне и никуда не отправляются.")
                    .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
                MoneyTextButton("Записать трату или доход словами") { setField(true) }
                    .accessibilityIdentifier("money-first-record")
            }
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $addsAccount) {
            AccountSheet(store: store, account: nil, today: todayString) { addsAccount = false }
                .environment(\.sectionAccent, accent)
        }
    }

    // MARK: - Parsing

    /// Gemini reads the phrase first, like in plans; without the network or quota the phone's own rules do.
    private func parseEnteredText() {
        errorMessage = nil
        statusMessage = nil
        let text = textInput
        let hint = kindHint
        let today = todayString
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Расскажи хотя бы об одной сумме."
            return
        }
        guard !isParsing else { return }
        isParsing = true
        // Old drafts go away while the new phrase is read, so nothing stale can be confirmed meanwhile.
        drafts = []
        parseNote = nil
        let token = UUID()
        parseToken = token
        Task { @MainActor in
            defer { if parseToken == token { isParsing = false } }
            var result: [FinanceDraft] = []
            var note: String? = nil
            if let client {
                do {
                    result = try await FinanceAPI.parse(client: client, text: text, today: today, kindHint: hint.isEmpty ? nil : hint)
                    if result.isEmpty { note = "Gemini не нашёл сумм, разобрано по правилам на телефоне." }
                } catch {
                    note = "Gemini недоступен, разобрано по правилам на телефоне. Проверь поля."
                }
            }
            // The phrase changed or was confirmed while Gemini was answering: drop the answer.
            guard parseToken == token, textInput == text else { return }
            if result.isEmpty {
                do {
                    result = try parseFinanceText(text, today: today, kindHint: hint.isEmpty ? nil : hint)
                } catch {
                    errorMessage = error.localizedDescription
                    return
                }
            }
            guard !result.isEmpty else {
                errorMessage = "Не нашёл суммы. Напиши, например: «потратил 2500 на обед»."
                return
            }
            guard result.count <= 50 else {
                errorMessage = "Добавляй не больше 50 записей за один раз."
                return
            }
            self.drafts = result
            self.sourceText = text
            self.sourceHint = hint
            self.draftEdited = false
            self.parseNote = note
        }
    }

    // MARK: - Review Section

    private var reviewSection: some View {
        Card {
            VStack(alignment: .leading, spacing: DS.Metrics.spacing16) {
                SectionHeader("Проверь перед добавлением")

                if let parseNote {
                    Text(parseNote)
                        .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                        .foregroundColor(DS.Colors.textSecondary)
                }

                Picker("Определить по фразе", selection: $kindHint) {
                    Text("Определить по фразе").tag("")
                    Text("Остаток сейчас").tag("balance")
                    Text("Полученный доход").tag("income")
                    Text("Расход").tag("expense")
                    Text("Регулярный платёж").tag("obligation")
                    Text("Цель накопления").tag("goal")
                    Text("Ожидаемый доход").tag("planned_income")
                }
                .pickerStyle(.menu)
                .tint(accent)

                if isDraftStale {
                    Text("Текст изменён после разбора.")
                        .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                        .foregroundColor(DS.Colors.warning)
                    MoneyOutlineButton("Разобрать заново", icon: "arrow.clockwise", isLoading: isParsing) {
                        dictation.stop()
                        parseEnteredText()
                    }
                }

                if let f = firstQuestion {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Уточни запись \(f.index + 1): \(f.question.label)")
                            .font(DS.Fonts.text(15, .semibold))
                            .foregroundColor(DS.Colors.warning)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DS.Colors.surfaceRaised)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                ForEach(drafts.indices, id: \.self) { index in
                    draftCard(index: index)
                }

                MoneyPrimaryButton(
                    "Подтвердить и добавить (\(drafts.count))",
                    isEnabled: !drafts.isEmpty && missingQuestions.isEmpty && !isDraftStale
                ) {
                    confirmDrafts()
                }

                Text(client == nil
                     ? "Текст разбирается на устройстве."
                     : "Фразу читает Gemini (Google) через сервер A-san. Сервер её не хранит, Google может хранить по своим правилам. Остатки и история остаются на телефоне.")
                    .font(DS.Fonts.text(12, .medium, relativeTo: .caption2))
                    .foregroundColor(DS.Colors.textSecondary)
            }
        }
    }

    private func draftCard(index: Int) -> some View {
        let d = drafts[index]
        return VStack(alignment: .leading, spacing: DS.Metrics.spacing8) {
            HStack {
                Text("Запись \(index + 1)")
                    .font(DS.Fonts.text(13, .semibold, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
                Spacer()
                Button("Убрать") {
                    drafts.remove(at: index)
                    draftEdited = true
                }
                .font(DS.Fonts.text(13, .semibold, relativeTo: .caption))
                .foregroundColor(DS.Colors.destructive)
                .frame(minHeight: DS.Metrics.minHitTarget)
            }

            // Kind selector
            Picker("Тип записи", selection: Binding(
                get: { d.kind ?? "" },
                set: { patchDraft(index: index, keyPath: \.kind, value: $0.isEmpty ? nil : $0) }
            )) {
                Text("Что означает сумма?").tag("")
                Text("Остаток сейчас").tag("balance")
                Text("Полученный доход").tag("income")
                Text("Расход").tag("expense")
                Text("Регулярный платёж").tag("obligation")
                Text("Цель накопления").tag("goal")
                Text("Ожидаемый доход").tag("planned_income")
            }
            .pickerStyle(.menu)
            .tint(accent)

            // Title field
            TextField(d.kind == "expense" ? "На что потрачено" : d.kind == "income" ? "Источник дохода" : "Название", text: Binding(
                get: { d.title ?? "" },
                set: { patchDraft(index: index, keyPath: \.title, value: $0.isEmpty ? nil : $0) }
            ))
            .moneyField()

            // Amount field
            TextField("Сумма в ₸", text: Binding(
                get: { d.amountMinor != nil ? String(format: "%.2f", Double(d.amountMinor!) / 100.0) : "" },
                set: { raw in
                    if let minor = try? parseKzt(raw) {
                        patchDraft(index: index, keyPath: \.amountMinor, value: minor)
                    } else if raw.isEmpty {
                        patchDraft(index: index, keyPath: \.amountMinor, value: nil)
                    }
                }
            ))
            .keyboardType(.numbersAndPunctuation)
            .moneyField()

            // Date field
            if d.kind == "balance" || d.kind == "income" || d.kind == "expense" {
                TextField("Дата (ГГГГ-ММ-ДД)", text: Binding(
                    get: { d.date ?? "" },
                    set: { patchDraft(index: index, keyPath: \.date, value: $0.isEmpty ? nil : $0) }
                ))
                .moneyField()
            }

            // Frequency field
            if d.kind == "obligation" || d.kind == "planned_income" {
                ArnaSegmented("Периодичность", selection: Binding(
                    get: { d.frequency ?? "" },
                    set: { patchDraft(index: index, keyPath: \.frequency, value: $0.isEmpty ? nil : $0) }
                ), options: [("monthly", "Каждый месяц"), ("weekly", "Каждую неделю")])
            }

            // Goal fields
            if d.kind == "goal" {
                TextField("Сколько уже отложено, ₸", text: Binding(
                    get: { d.savedMinor != nil ? String(format: "%.2f", Double(d.savedMinor!) / 100.0) : "" },
                    set: { raw in
                        if let minor = try? parseKzt(raw) {
                            patchDraft(index: index, keyPath: \.savedMinor, value: minor)
                        } else if raw.isEmpty {
                            patchDraft(index: index, keyPath: \.savedMinor, value: nil)
                        }
                    }
                ))
                .keyboardType(.numbersAndPunctuation)
                .moneyField()

                TextField("Срок (ГГГГ-ММ-ДД) — необязательно", text: Binding(
                    get: { d.dueDate ?? "" },
                    set: { patchDraft(index: index, keyPath: \.dueDate, value: $0.isEmpty ? nil : $0) }
                ))
                .moneyField()
            }

            // Balance relation
            if balanceRelationNeeded(d, drafts: drafts) {
                Picker("Операция уже учтена в остатке?", selection: Binding(
                    get: { d.balanceRelation ?? "" },
                    set: { patchDraft(index: index, keyPath: \.balanceRelation, value: $0.isEmpty ? nil : $0) }
                )) {
                    Text("Уточни связь с остатком").tag("")
                    Text("Да, входит в остаток").tag("included")
                    Text("Нет, после остатка").tag("after")
                }
                .pickerStyle(.menu)
                .tint(accent)
            }
        }
        .padding(12)
        .background(DS.Colors.surfaceRaised)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func patchDraft<T>(index: Int, keyPath: WritableKeyPath<FinanceDraft, T>, value: T) {
        draftEdited = true
        drafts[index][keyPath: keyPath] = value
    }

    private func confirmDrafts() {
        errorMessage = nil
        do {
            let count = drafts.count
            try store.commit(drafts: drafts, today: todayString)
            self.drafts = []
            self.parseNote = nil
            // What was just added shows in the feed, and first in «Добавлено вручную».
            self.tab = .operations
            inputs.clear(.money)
            setField(false)
            self.sourceText = ""
            self.kindHint = ""
            self.sourceHint = ""
            self.draftEdited = false
            statusMessage = count == 1
                ? "Добавлено. Чтобы изменить запись, нажмите на неё."
                : "Добавлено записей: \(count). Чтобы изменить запись, нажмите на неё."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Vault Actions Section

    private var vaultActionsSection: some View {
        Card {
            VStack(alignment: .leading, spacing: DS.Metrics.spacing16) {
                SectionHeader("Сохранение и копия")

                Text(storageText + " " + backupText)
                    .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)

                VStack(spacing: DS.Metrics.spacing12) {
                    if !store.state.records.isEmpty {
                        PillButton(
                            "Сохранить копию в Файлы",
                            style: .secondary,
                            isEnabled: hasAccountKey
                        ) {
                            exportVault()
                        }
                    }

                    PillButton("Восстановить из копии", style: .secondary) {
                        importsStatement = false
                        showImportSheet = true
                    }

                    if !store.state.records.isEmpty || store.state.ledger != nil {
                        PillButton("Очистить финансы", style: .destructive) { confirmsClear = true }
                    }
                }

                // An older copy protected by a password: ask for it as before.
                if let envelope = pendingImportEnvelope, pendingImportState == nil {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Эта копия защищена паролем. Введите пароль, которым её сохранили.")
                            .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.textSecondary)

                        SecureField("Пароль от копии", text: $vaultPasswordPrompt)
                            .moneyField()

                        HStack(spacing: DS.Metrics.spacing12) {
                            PillButton("Открыть копию", style: .secondary, isEnabled: vaultPasswordPrompt.count >= 8) {
                                openPasswordBackup(envelope)
                            }

                            PillButton("Отмена", style: .secondary) {
                                self.pendingImportEnvelope = nil
                                self.vaultPasswordPrompt = ""
                            }
                        }
                    }
                    .padding(12)
                    .background(DS.Colors.surfaceRaised)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Metrics.innerRadius))
                }

                if let pendingState = pendingImportState {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("В выбранной копии \(pendingState.records.count) записей. Текущие данные будут заменены.")
                            .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.warning)

                        HStack(spacing: DS.Metrics.spacing12) {
                            PillButton("Заменить записи", style: .destructive) {
                                do {
                                    try store.replaceState(with: pendingState, today: todayString)
                                    self.pendingImportState = nil
                                    self.pendingImportEnvelope = nil
                                    statusMessage = "Данные восстановлены из резервной копии."
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }

                            PillButton("Отмена", style: .secondary) {
                                self.pendingImportState = nil
                                self.pendingImportEnvelope = nil
                            }
                        }
                    }
                    .padding(12)
                    .background(DS.Colors.surfaceRaised)
                    .clipShape(RoundedRectangle(cornerRadius: DS.Metrics.innerRadius))
                }
            }
        }
    }

    /// The account's key is on this phone (signed in and loaded).
    private var hasAccountKey: Bool {
        vault.phase == .ready && vault.dataKey != nil
    }

    /// Where money lives now, from the store's storage state.
    private var storageText: String {
        switch store.storage {
        case .cloud: return "Данные хранятся в облаке в зашифрованном виде и на этом телефоне."
        case .migrating: return "Данные переносятся в облако в зашифрованном виде и пока хранятся на этом телефоне."
        case .local: return "Данные хранятся только на этом телефоне."
        }
    }

    private var backupText: String {
        if store.state.records.isEmpty {
            return "Если есть копия с другого устройства, её можно восстановить."
        }
        if hasAccountKey {
            return "Копия зашифрована ключом вашего аккаунта: открыть её можно, войдя в этот же аккаунт Google."
        }
        return "Сохранить копию можно после входа в аккаунт Google: она шифруется ключом аккаунта."
    }

    private func exportVault() {
        // No unencrypted fallback: without the account key there is no copy.
        guard hasAccountKey, let key = vault.dataKey else {
            errorMessage = "Сохранить копию можно после входа в аккаунт Google."
            return
        }
        do {
            let backup = try FinanceVault.sealAccountBackup(state: store.state, accountKey: key)
            let data = try JSONEncoder().encode(backup)
            self.exportedDocument = EncryptedVaultDocument(data: data)
            self.showExportSheet = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openPasswordBackup(_ envelope: FinanceVaultEnvelope) {
        let password = vaultPasswordPrompt
        Task {
            do {
                let opened = try await FinanceVault.openFinance(envelope: envelope, password: password)
                self.pendingImportState = opened
                self.pendingImportEnvelope = nil
                self.vaultPasswordPrompt = ""
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func handleImportResult(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            guard url.startAccessingSecurityScopedResource() else {
                errorMessage = "Нет доступа к файлу."
                return
            }
            defer { url.stopAccessingSecurityScopedResource() }

            do {
                let data = try Data(contentsOf: url)
                guard let json = String(data: data, encoding: .utf8) else {
                    throw FinanceVaultError.invalidEnvelope("Некорректный файл финансов.")
                }
                self.pendingImportState = nil
                self.pendingImportEnvelope = nil
                self.vaultPasswordPrompt = ""
                switch try FinanceVault.backupKind(of: json) {
                case .accountKey:
                    let backup = try FinanceVault.readAccountBackup(from: json)
                    guard hasAccountKey, let key = vault.dataKey else {
                        throw FinanceVaultError.decryptionFailed(FinanceVault.accountKeyMissingMessage)
                    }
                    self.pendingImportState = try FinanceVault.openAccountBackup(backup, accountKey: key)
                case .password:
                    // An older copy: the password field appears in the section.
                    self.pendingImportEnvelope = try FinanceVault.readVaultEnvelope(from: json)
                }
            } catch {
                errorMessage = error.localizedDescription
            }

        case .failure(let err):
            errorMessage = err.localizedDescription
        }
    }
}

// MARK: - File Document for Export

public struct EncryptedVaultDocument: FileDocument {
    public static var readableContentTypes: [UTType] { [.json] }
    public var data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    public func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

/// Draws its content again when `model` changes, and nothing around it.
private struct Redraws<Model: ObservableObject, Content: View>: View {
    @ObservedObject var model: Model
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}
