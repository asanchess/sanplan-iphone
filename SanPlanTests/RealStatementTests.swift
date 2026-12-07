import XCTest
import PDFKit
@testable import SanPlan

/// The owner's real statements (Kaspi Gold, Kaspi Deposit, Halyk report over all accounts), decrypted by CI into
/// STATEMENTS_DIR. Read through PDFKit as on the phone. Only counts and sums are compared and nothing private is
/// printed: the CI log is public.
final class RealStatementTests: XCTestCase {
    private func url(_ name: String) throws -> URL {
        let dir = ProcessInfo.processInfo.environment["STATEMENTS_DIR"] ?? ""
        let url = URL(fileURLWithPath: dir).appendingPathComponent(name)
        guard !dir.isEmpty, FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("Нет расшифрованных выписок (STATEMENTS_DIR)")
        }
        return url
    }

    private func read(_ name: String) throws -> [ParsedStatement] {
        let statements = try BankStatementParser.parseAll(pdfAt: url(name))
        XCTAssertFalse(statements.isEmpty, name)
        return statements
    }

    /// The PDF's text the way the parser cleans it.
    private func flatText(_ name: String) throws -> String {
        let document = try XCTUnwrap(PDFDocument(url: url(name)))
        return BankStatementParser.flat(BankStatementParser.normalise(try BankStatementParser.text(of: document)))
    }

    private func count(_ pattern: String, in text: String) -> Int {
        (try? NSRegularExpression(pattern: pattern).numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))) ?? 0
    }

    private func amount(_ pattern: String, in text: String) -> Int64? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let r = Range(m.range(at: 1), in: text) else { return nil }
        return BankStatementParser.minor(String(text[r]))
    }

    func testKaspiGoldReadsEveryLineAndAddsUpToTheClosingBalance() throws {
        let gold = try XCTUnwrap(read("gold.pdf").first)
        let text = try flatText("gold.pdf")
        XCTAssertEqual(gold.bank, .kaspi)
        XCTAssertFalse(gold.isDeposit)
        // Every «dd.mm.yy ± amount ₸» row of the table is one line.
        XCTAssertEqual(gold.transactions.count, count(#"(?<!на )\d{2}\.\d{2}\.\d{2} [+\-] ?\d{1,3}(?: \d{3})*,\d{2} ?₸"#, in: text), "строки Gold")
        let start = try XCTUnwrap(gold.periodStart)
        let opening = try XCTUnwrap(amount(#"Доступно на "# + start.suffix(2) + "." + start.dropFirst(5).prefix(2) + "." + start.dropFirst(2).prefix(2) + #":? ?\+ ?(\d[\d ]*,\d{2})"#, in: text), "начальный остаток Gold")
        let closing = try XCTUnwrap(gold.closingBalance)
        XCTAssertEqual(opening + gold.transactions.reduce(0) { $0 + $1.amountMinor }, closing.amountMinor, "Gold: начало + операции = конец")
    }

    func testKaspiDepositReadsEveryLineAndAddsUpToTheClosingBalance() throws {
        let deposit = try XCTUnwrap(read("deposit.pdf").first)
        let text = try flatText("deposit.pdf")
        XCTAssertTrue(deposit.isDeposit)
        // Every line is checked against the running «На Депозите» column by the parser itself.
        XCTAssertGreaterThan(deposit.transactions.count, 0)
        let opening = try XCTUnwrap(amount(#"Краткое содержание операций по депозиту:? На Депозите \d{2}\.\d{2}\.\d{2} (\d[\d ]*,\d{2})"#, in: text))
        let closing = try XCTUnwrap(deposit.closingBalance)
        XCTAssertEqual(opening + deposit.transactions.reduce(0) { $0 + $1.amountMinor }, closing.amountMinor, "депозит: начало + операции = конец")
    }

    func testHalykReportReadsEveryRowAndMatchesItsHeaderTotals() throws {
        let parts = try read("halyk.pdf")
        XCTAssertEqual(parts.count, 1)
        let report = try XCTUnwrap(parts.first)
        XCTAssertEqual(report.account, ParsedStatement.allAccounts)
        let document = try XCTUnwrap(PDFDocument(url: url("halyk.pdf")))
        // Rows start with «2026-11-» or «2026-»; count them in whichever text the parser read.
        let page = BankStatementParser.normalise(try BankStatementParser.text(of: document))
        let rows = BankStatementParser.normalise(BankStatementParser.rowsText(of: document))
        let starts = max(count(#"\d{4}-\s?\d{2}-"#, in: page), 0)
        let startsByRow = count(#"\d{4}-\s?\d{2}-"#, in: rows)
        XCTAssertTrue([starts, startsByRow].contains(report.transactions.count),
                      "строки Halyk: прочитано \(report.transactions.count), в тексте \(starts), по позициям \(startsByRow)")
        // The header totals are checked by the parser itself (it throws on a mismatch); here: both are there.
        let flat = BankStatementParser.flat(page)
        XCTAssertTrue(flat.contains("Expenses amount") || flat.contains("Сумма расходов"), "итоги в шапке")
        XCTAssertGreaterThan(Set(report.transactions.compactMap(\.account)).count, 1, "несколько счетов")
    }
    /// What PDFKit gives for the Halyk report, as shapes only (digits 9, letters a): for reading the CI log.
    func testPrintHalykLayoutShape() throws {
        let document = try XCTUnwrap(PDFDocument(url: url("halyk.pdf")))
        func shape(_ s: String) -> String {
            String(s.map { $0.isNumber ? "9" : $0.isLetter ? "a" : $0 })
        }
        let page = (try? BankStatementParser.text(of: document)) ?? ""
        for (n, line) in page.split(separator: "\n").prefix(40).enumerated() { print("SHAPE page \(n): \(shape(String(line)))") }
        for (n, line) in BankStatementParser.rowsText(of: document).split(separator: "\n").prefix(40).enumerated() {
            print("SHAPE rows \(n): \(shape(String(line)))")
        }
    }

    // MARK: - All three together

    private func batch() throws -> (gold: ParsedStatement, deposit: ParsedStatement, report: ParsedStatement, today: String) {
        let gold = try XCTUnwrap(read("gold.pdf").first)
        let deposit = try XCTUnwrap(read("deposit.pdf").first)
        let report = try XCTUnwrap(read("halyk.pdf").first)
        let today = try XCTUnwrap([gold, deposit, report].compactMap(\.periodEnd).max())
        return (gold, deposit, report, today)
    }

    private func load(_ statements: [ParsedStatement], into state: FinanceState, today: String) throws -> FinanceState {
        let (next, summary) = try StatementImport.importBatch(statements.map { (statement: $0, fileName: "x.pdf") }, into: state, today: today)
        XCTAssertEqual(summary.problems.count, 0, "ошибки загрузки: \(summary.problems.count)")
        return next
    }

    private func account(_ state: FinanceState, kind: String, bank: String) throws -> FinanceAccount {
        let found = (state.ledger?.accounts ?? []).filter { $0.bank == bank && $0.kind == kind }
        XCTAssertEqual(found.count, 1, "\(bank) \(kind)")
        return try XCTUnwrap(found.first)
    }

    private func fresh() -> FinanceState {
        var state = FinanceState()
        state.budget = FinanceBudget()
        state.budget?.financeV2 = true
        return state
    }

    func testAllThreeTogetherGiveBalancesTransfersAndNoDoubles() throws {
        let (gold, deposit, report, today) = try batch()
        let total = gold.transactions.count + deposit.transactions.count + report.transactions.count
        let state = try load([report, deposit, gold], into: fresh(), today: today)
        XCTAssertEqual(FinanceLedger.operationCount(state.records), total, "все строки загружены")

        let card = try account(state, kind: "card", bank: "Kaspi")
        let dep = try account(state, kind: "deposit", bank: "Kaspi")
        let goldClose = try XCTUnwrap(gold.closingBalance), depClose = try XCTUnwrap(deposit.closingBalance)
        XCTAssertEqual(FinanceLedger.balance(card, on: goldClose.date, in: state), goldClose.amountMinor, "остаток Gold = выписка")
        XCTAssertEqual(FinanceLedger.balance(dep, on: depClose.date, in: state), depClose.amountMinor, "остаток депозита = выписка")

        // Own transfers: both sides out of every total, each side paired with exactly one line, both ways.
        let byId = Dictionary(uniqueKeysWithValues: state.records.map { ($0.id, $0) })
        for r in state.records where r.pairedWith != nil {
            let partner = try XCTUnwrap(byId[r.pairedWith ?? ""], "партнёр перевода есть")
            XCTAssertEqual(partner.pairedWith, r.id, "пара взаимная")
            XCTAssertNotEqual(partner.accountId, r.accountId, "пара между разными счетами")
            XCTAssertEqual(r.excluded, true, "перевод не в итогах")
        }
        // Every deposit line but interest is a transfer with Kaspi Gold.
        let depositLines = state.records.filter { $0.accountId == dep.id && !$0.id.hasPrefix("adj-") }
        let interest = deposit.transactions.filter { $0.operation == "Вознаграждение" }.count
        let paired = depositLines.filter { byId[$0.pairedWith ?? ""]?.accountId == card.id }.count
        XCTAssertEqual(paired, deposit.transactions.count - interest, "переводы Gold ↔ депозит сведены")
        XCTAssertEqual(depositLines.filter { $0.excluded != true }.count, interest, "проценты по депозиту — доход")
        // Between own Halyk cards: every such line paired.
        let ownCard = state.records.filter { $0.hint == "own-card" }
        XCTAssertGreaterThan(ownCard.count, 0)
        XCTAssertEqual(ownCard.filter { $0.pairedWith != nil }.count, ownCard.count, "переводы между картами Halyk сведены")
        // Halyk → Kaspi Gold from the owner: matched with the Halyk side.
        let halykAccounts = Set((state.ledger?.accounts ?? []).filter { $0.bank == "Halyk" }.map(\.id))
        let crossBank = state.records.filter { $0.accountId == card.id && halykAccounts.contains(byId[$0.pairedWith ?? ""]?.accountId ?? "") }
        XCTAssertGreaterThan(crossBank.count, 0, "переводы Halyk → Kaspi сведены")
        print("REAL: operations \(total), pairs \(state.records.filter { $0.pairedWith != nil }.count / 2), cross-bank \(crossBank.count), review \(state.records.filter { $0.status == "review" }.count), fees \(state.records.filter { $0.hint == "fee" }.count)")

        // The same batch again: nothing doubles, balances stay, an owner's category carries over.
        let line = try XCTUnwrap(state.records.first { $0.accountId == card.id && $0.kind == "expense" && $0.hint == nil })
        let edited = try StatementImport.edit(line.id, .init(title: line.title, amountMinor: line.amountMinor ?? 0, date: line.date ?? "",
                                                              category: "Подарки", note: "моё", excluded: false), in: state)
        let again = try load([gold, report, deposit], into: edited, today: today)
        XCTAssertEqual(FinanceLedger.operationCount(again.records), total, "повторная загрузка без дублей")
        XCTAssertEqual(again.imports?.count, state.imports?.count, "старые загрузки заменены")
        XCTAssertEqual(FinanceLedger.balance(try account(again, kind: "card", bank: "Kaspi"), on: goldClose.date, in: again), goldClose.amountMinor)
        XCTAssertEqual(again.records.filter { $0.pairedWith != nil }.count, state.records.filter { $0.pairedWith != nil }.count)
        let carried = again.records.filter { $0.category == "Подарки" && $0.note == "моё" }
        XCTAssertEqual(carried.count, 1, "категория и заметка владельца перенесены")
    }

    func testANewerOverlappingStatementReplacesTheOlderOne() throws {
        let (gold, _, _, today) = try batch()
        let start = try XCTUnwrap(gold.periodStart), end = try XCTUnwrap(gold.periodEnd)
        let dates = gold.transactions.map(\.date).sorted()
        let mid = dates[dates.count / 2]
        XCTAssertTrue(start < mid && mid < end)
        // The same account cut at the middle: an older statement that overlaps the newer one.
        var older = gold
        older.transactions = gold.transactions.filter { $0.date <= mid }
        older.periodEnd = mid
        let later = gold.transactions.filter { $0.date > mid }.reduce(Int64(0)) { $0 + $1.amountMinor }
        older.closingBalance = (date: mid, amountMinor: (gold.closingBalance?.amountMinor ?? 0) - later)

        for order in [[older, gold], [gold, older]] {
            var state = fresh()
            for s in order { state = try load([s], into: state, today: today) }
            XCTAssertEqual(FinanceLedger.operationCount(state.records), gold.transactions.count, "перекрытие без дублей")
            let card = try account(state, kind: "card", bank: "Kaspi")
            XCTAssertEqual(card.anchorDate, gold.closingBalance?.date, "остаток — из самой новой выписки")
            XCTAssertEqual(FinanceLedger.balance(card, on: end, in: state), gold.closingBalance?.amountMinor)
        }
    }
}
