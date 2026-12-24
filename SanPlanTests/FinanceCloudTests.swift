import XCTest
@testable import SanPlan

final class FinanceCloudTests: XCTestCase {

    // Выдуманные данные, суммы в тенге.
    private func op(_ id: String, _ kind: String, _ tenge: Int64, _ date: String, category: String? = nil) -> FinanceRecord {
        FinanceRecord(id: id, kind: kind, title: id, amountMinor: tenge * 100, date: date, category: category)
    }

    private func sample() -> FinanceState {
        var transfer = op("t1", "expense", 9_000, "2026-10-31", category: "Переводы")
        transfer.excluded = true
        return FinanceState(
            records: [
                op("a1", "expense", 1_500, "2026-10-30", category: "Кафе"),
                transfer,
                op("i1", "income", 300_000, "2026-11-01", category: "Зарплата"),
                op("a2", "expense", 2_500, "2026-11-02", category: "Кафе"),
                FinanceRecord(id: "g1", kind: "goal", title: "Отпуск", amountMinor: 500_000_00, savedMinor: 40_000_00),
                FinanceRecord(id: "statement-balance", kind: "balance", title: "Остаток", amountMinor: 120_000_00, date: "2026-11-02"),
            ],
            committedBatches: ["batch-1"],
            merchantCategories: ["magnum": "Продукты"],
            budget: {
                var budget = FinanceBudget(limits: ["Кафе": 10_000_00])
                budget.debts = [FinanceDebt(id: "d1", person: "Коллега", amountMinor: 15_000_00, owedToMe: true, date: "2026-11-01")]
                budget.notRecurring = ["magnum"]
                return budget
            }()
        )
    }

    private func items(_ entries: [(id: String, data: FinancePayload)]) -> [VaultItem<FinancePayload>] {
        entries.map { VaultItem(id: $0.id, updatedAt: 1, data: $0.data) }
    }

    /// The same vector as test/finance-cloud.test.mjs; 20 000 new records take one pass, not a rescan each.
    func testPlacesStayWhereOrderAllowsAndNewOnesGoBetween() {
        let ids = (0..<6).map { "f-rec-\($0)" }
        let places: [Double?] = [nil, 5, nil, 3, nil, 10]
        var existing: [String: FinancePayload] = [:]
        for (id, place) in zip(ids, places) where place != nil { existing[id] = FinancePayload(k: "rec", seq: place) }
        XCTAssertEqual(FinanceCloud.assignSeq(ids: ids, existing: existing, kind: "rec"), [2.5, 5, 7.5, 8.75, 9.375, 10])
        let many = FinanceCloud.assignSeq(ids: (0..<20_000).map { "f-new-\($0)" }, existing: [:], kind: "rec")
        XCTAssertEqual(many.count, 20_000)
        XCTAssertEqual(many.last, 20_000)
    }

    /// Answers and lines deleted one by one go one record per month; a phone that kept them all in one record moves
    /// them out on the next save and changes nothing else.
    func testLedgerAnswersGoOneRecordPerMonth() {
        var s = sample()
        var ledger = FinanceLedgerState()
        ledger.people = ["анна": "family"]
        ledger.removed = ["acc-kaspi-card-1234:2026-10-30:-150000:1", "acc-cash::-100:1"]
        for day in 1...28 {
            ledger.decisions["acc-kaspi-card-1234:2026-11-\(String(format: "%02d", day)):-100000:1"] = FinanceDecision(excluded: false, category: "Кафе")
        }
        ledger.decisions["acc-kaspi-card-1234:2026-12-01:-9000000:1"] = FinanceDecision(excluded: true, other: "acc-halyk-card-5678:2026-12-01:9000000:1")
        ledger.decisions["acc-kaspi-card-1234:2026-12-01:-9000000:1:fee"] = FinanceDecision(excluded: true)
        s.ledger = ledger

        let puts = FinanceCloud.plan(existing: [:], state: s).puts
        let ids = puts.map(\.id).filter { $0.hasPrefix(FinanceCloud.ledgerID) }.sorted()
        XCTAssertEqual(ids, ["f-meta-ledger", "f-meta-ledger-2026-10", "f-meta-ledger-2026-11", "f-meta-ledger-2026-12"])
        XCTAssertTrue(ids.allSatisfy { VaultCollection<FinancePayload>.isValidID($0) })
        let shared = puts.first { $0.id == FinanceCloud.ledgerID }?.data.ledger
        XCTAssertEqual(shared?.removed, ["acc-cash::-100:1"])
        XCTAssertEqual(shared?.decisions, [:])
        XCTAssertEqual(shared?.people, ["анна": "family"])
        XCTAssertEqual(puts.first { $0.id == "f-meta-ledger-2026-12" }?.data.month?.decisions.count, 2)
        let back = FinanceCloud.state(from: items(puts.reversed()))
        XCTAssertEqual(back.ledger?.decisions, ledger.decisions)
        XCTAssertEqual(Set(back.ledger?.removed ?? []), Set(ledger.removed))
        XCTAssertEqual(back.ledger?.people, ledger.people)

        var old = items(puts.filter { !$0.id.hasPrefix(FinanceCloud.ledgerID) })
        old.append(VaultItem(id: FinanceCloud.ledgerID, updatedAt: 1, data: FinancePayload(k: "ledger", ledger: FinanceLedgerMeta(
            removed: ledger.removed, people: ledger.people, owners: [], decisions: ledger.decisions))))
        let next = FinanceCloud.plan(existing: FinanceCloud.existing(old), state: FinanceCloud.state(from: old))
        XCTAssertEqual(next.puts.map(\.id).sorted(), ids)
        XCTAssertEqual(next.removes, [])
    }

    func testRoundTripKeepsStateAndOrder() {
        let s = sample()
        let entries = FinanceCloud.plan(existing: [:], state: s).puts
        // Порядок записей в коллекции не важен: собираем из перемешанного списка.
        let back = FinanceCloud.state(from: items(entries.reversed()))
        XCTAssertEqual(back.records, s.records)
        XCTAssertEqual(back.committedBatches, s.committedBatches)
        XCTAssertEqual(back.merchantCategories, s.merchantCategories)
        XCTAssertEqual(back.budget, s.budget)
    }

    func testIdsAreValidAndLongestFitsServerLimit() {
        let odd = ["a1", "a b", "запись", "x/y", String(repeating: "z", count: 80), "meta-budget", "ok_id-1"]
        for id in odd {
            let c = FinanceCloud.collectionID(forLocal: id)
            XCTAssertTrue(VaultCollection<FinancePayload>.isValidID(c), c)
            XCTAssertLessThanOrEqual(c.count, 64)
        }
        XCTAssertEqual(FinanceCloud.collectionID(forLocal: "record-1"), "f-record-1")
        XCTAssertEqual(FinanceCloud.collectionID(forLocal: "a1").count, 43)
        XCTAssertEqual(FinanceCloud.collectionID(forLocal: String(repeating: "z", count: 80)).count, 43)
        XCTAssertNotEqual(FinanceCloud.collectionID(forLocal: "meta-budget"), FinanceCloud.budgetID)
        XCTAssertEqual(FinanceCloud.collectionID(forLocal: "a b"), FinanceCloud.collectionID(forLocal: "a b"))
        XCTAssertNotEqual(FinanceCloud.collectionID(forLocal: "a b"), FinanceCloud.collectionID(forLocal: "a  b"))
    }

    func testPlanWritesOnlyDifferences() {
        var s = sample()
        let first = FinanceCloud.plan(existing: [:], state: s)
        XCTAssertTrue(first.removes.isEmpty)
        let existing = FinanceCloud.existing(items(first.puts))
        XCTAssertTrue(FinanceCloud.plan(existing: existing, state: s).puts.isEmpty)

        s.records[0].category = "Такси"
        s.records.remove(at: 3)
        s.records.insert(op("new", "expense", 700, "2026-11-01", category: "Кафе"), at: 2)
        let next = FinanceCloud.plan(existing: existing, state: s)
        XCTAssertEqual(Set(next.puts.map(\.id)), [FinanceCloud.collectionID(forLocal: "a1"), FinanceCloud.collectionID(forLocal: "new")])
        XCTAssertEqual(next.removes, [FinanceCloud.collectionID(forLocal: "a2")])
        // Вставка в середину не переписывает соседей, а порядок сохраняется.
        var merged = existing
        for p in next.puts { merged[p.id] = p.data }
        for id in next.removes { merged[id] = nil }
        let back = FinanceCloud.state(from: merged.map { VaultItem(id: $0.key, updatedAt: 1, data: $0.value) })
        XCTAssertEqual(back.records.map(\.id), s.records.map(\.id))
    }

    func testFingerprintMatchesAfterRoundTrip() {
        let s = sample()
        let back = FinanceCloud.state(from: items(FinanceCloud.plan(existing: [:], state: s).puts))
        let f = FinanceCloud.fingerprint(s)
        XCTAssertEqual(f, FinanceCloud.fingerprint(back))
        XCTAssertEqual(f.operations, 4)
        XCTAssertEqual(f.byMonthCategory["2026-11|expense|Кафе"], 2_500_00)
        XCTAssertNil(f.byMonthCategory["2026-10|expense|Переводы"])
        XCTAssertEqual(f.goalsSavedMinor, 40_000_00)
        XCTAssertEqual(f.balanceMinor, 120_000_00)
        XCTAssertTrue(FinanceCloud.isVerified(local: s, remote: back))
    }

    func testVerificationFailsOnMissingOrChangedRecords() {
        let s = sample()
        var missing = s
        missing.records.removeLast()
        XCTAssertFalse(FinanceCloud.isVerified(local: s, remote: missing))
        var changed = s
        changed.records[0].amountMinor = 1
        XCTAssertFalse(FinanceCloud.isVerified(local: s, remote: changed))
        // Облако знает больше (второе устройство): локальное всё равно на месте.
        var richer = s
        richer.records.append(op("other", "expense", 100, "2026-11-03", category: "Кафе"))
        XCTAssertTrue(FinanceCloud.isVerified(local: s, remote: richer))
    }

    func testRerunAndInterruptedMigrationAddNothing() {
        let s = sample()
        let all = FinanceCloud.entries(s, updatedAt: 5)
        // Прерванный перенос: часть записей уже есть, остальные досылаются, лишнего нет.
        let half = FinanceCloud.existing(items(all.prefix(3).map { ($0.id, $0.data) }))
        let rest = FinanceCloud.plan(existing: half, state: s)
        XCTAssertEqual(rest.puts.count, all.count - 3)
        XCTAssertTrue(rest.removes.isEmpty)
        // Повтор после полной выгрузки: ни одной новой записи.
        let full = FinanceCloud.existing(items(all.map { ($0.id, $0.data) }))
        XCTAssertTrue(FinanceCloud.plan(existing: full, state: s).puts.isEmpty)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
    }
}
