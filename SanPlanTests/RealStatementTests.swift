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
        XCTAssertEqual(deposit.transactions.count, count(#"\d{2}\.\d{2}\.\d{2} [+\-] ?\d{1,3}(?: \d{3})*,\d{2} ?₸"#, in: text), "строки депозита")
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
}
