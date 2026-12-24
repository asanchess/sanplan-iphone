import Foundation

// The monthly plan on top of the records (docs/personal-hub/FINANCE-BUDGET-SPEC.md):
// envelopes, category limits, «Свободно» and «в день», payment matching, the operations feed, rule-based hints and the chat export.
// Everything here is plain arithmetic on the device; nothing leaves the phone.

/// The owner's plan and the answers already given, so the same question is never asked twice.
/// Lives inside the encrypted FinanceState; references to records that are gone are dropped on validation.
public struct FinanceBudget: Codable, Equatable {
    /// Monthly limit per spending category, in minor units.
    public var limits: [String: Int64]?
    /// Share of each income suggested for the savings envelope, 0...100. Nil means the default.
    public var savePercent: Int?
    /// Averages and hints use operations from this day on. Nil means the default.
    public var analysisStart: String?
    /// The goal that receives set-asides.
    public var savingsGoalId: String?
    /// Normalised merchant → the obligation it pays, learned from confirmed payments.
    public var obligationMerchants: [String: String]?
    /// «obligationId|recordId» pairs the owner said are not that payment.
    public var dismissedMatches: [String]?
    /// Incomes already offered for setting aside, accepted or not.
    public var handledIncomes: [String]?
    /// Months whose review card the owner closed.
    public var reviewedMonths: [String]?
    /// Payments marked paid without an operation: «obligationId|yyyy-MM» for a monthly one,
    /// «obligationId|yyyy-MM-dd» for one weekly charge.
    public var manualPaid: [String]?
    /// Months in which the offer to set aside from the free balance was answered, accepted or not.
    public var freeOfferMonths: [String]?
    /// Every move into or out of an envelope, oldest first, so the envelope shows «отложил / забрал» and each line
    /// can be taken back. The web keeps this field untouched (it carries unknown budget fields over).
    public var envelopeLog: [EnvelopeLogEntry]?
    /// Set once the v2 reset has run (FinanceV2.reset): imported money started over, plans kept.
    public var financeV2: Bool?
    /// Which account an envelope's money lies on: envelope → account → minor units. It is kept here, not in the
    /// envelope's own record, because the web drops unknown fields of a record and carries those of the budget over.
    public var envelopeParts: [String: [String: Int64]]?
    /// The day of the month a payment is due, when the owner set one: payment → 1...31.
    public var paymentDays: [String: Int]?
    /// Merchants charging every month that the owner said are not a regular payment, normalised.
    public var notRecurring: [String]?
    /// Who owes whom. Kept here, not among the records: the website knows no such record and carries this over.
    public var debts: [FinanceDebt]?

    public init(
        limits: [String: Int64]? = nil,
        savePercent: Int? = nil,
        analysisStart: String? = nil,
        savingsGoalId: String? = nil,
        obligationMerchants: [String: String]? = nil,
        dismissedMatches: [String]? = nil,
        handledIncomes: [String]? = nil,
        reviewedMonths: [String]? = nil,
        manualPaid: [String]? = nil,
        freeOfferMonths: [String]? = nil,
        envelopeLog: [EnvelopeLogEntry]? = nil
    ) {
        self.envelopeLog = envelopeLog
        self.limits = limits
        self.savePercent = savePercent
        self.analysisStart = analysisStart
        self.savingsGoalId = savingsGoalId
        self.obligationMerchants = obligationMerchants
        self.dismissedMatches = dismissedMatches
        self.handledIncomes = handledIncomes
        self.reviewedMonths = reviewedMonths
        self.manualPaid = manualPaid
        self.freeOfferMonths = freeOfferMonths
    }

    static let maxLimits = 64
    static let maxAnswers = 1000
    static let maxLogEntries = 500
    static let maxDebts = 200

    /// Throws on values that cannot be right; quietly drops answers about records that no longer exist.
    static func validated(_ b: FinanceBudget, records: [FinanceRecord]) throws -> FinanceBudget? {
        var out = FinanceBudget()
        if let limits = b.limits {
            guard limits.count <= maxLimits else { throw FinanceError.invalidState("Too many limits") }
            var clean: [String: Int64] = [:]
            for entry in limits {
                let name = entry.key.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, name.count <= FinanceConstants.maxTitleLen, isValidMoney(entry.value) else {
                    throw FinanceError.invalidState("Invalid category limit")
                }
                clean[name] = entry.value
            }
            out.limits = clean.isEmpty ? nil : clean
        }
        if let percent = b.savePercent {
            guard (0...100).contains(percent) else { throw FinanceError.invalidState("Invalid save percent") }
            out.savePercent = percent
        }
        if let start = b.analysisStart {
            guard isValidDateString(start) else { throw FinanceError.invalidState("Invalid analysis start") }
            out.analysisStart = start
        }

        let ids = Set(records.map(\.id))
        let goals = Set(records.filter { $0.kind == "goal" }.map(\.id))
        let obligations = Set(records.filter { $0.kind == "obligation" }.map(\.id))
        out.savingsGoalId = b.savingsGoalId.flatMap { goals.contains($0) ? $0 : nil }
        let merchants = (b.obligationMerchants ?? [:]).filter { !$0.key.isEmpty && obligations.contains($0.value) }
        out.obligationMerchants = merchants.isEmpty ? nil : merchants
        out.dismissedMatches = answers(b.dismissedMatches) { pair in
            let parts = pair.split(separator: "|").map(String.init)
            return parts.count == 2 && obligations.contains(parts[0]) && ids.contains(parts[1])
        }
        out.handledIncomes = answers(b.handledIncomes) { ids.contains($0) }
        out.reviewedMonths = answers(b.reviewedMonths) { isValidMonthString($0) }
        out.freeOfferMonths = answers(b.freeOfferMonths) { isValidMonthString($0) }
        out.manualPaid = answers(b.manualPaid) { mark in
            let parts = mark.split(separator: "|").map(String.init)
            return parts.count == 2 && obligations.contains(parts[0]) && (isValidMonthString(parts[1]) || isValidDateString(parts[1]))
        }
        let days = (b.paymentDays ?? [:]).filter { obligations.contains($0.key) && (1...31).contains($0.value) }
        out.paymentDays = days.isEmpty ? nil : days
        out.notRecurring = answers(b.notRecurring) { !$0.isEmpty }
        // A malformed debt is dropped rather than blocking the money.
        var debtIds = Set<String>()
        let debts = (b.debts ?? []).compactMap { debt -> FinanceDebt? in
            var clean = debt
            clean.person = String(debt.person.trimmingCharacters(in: .whitespacesAndNewlines).prefix(FinanceConstants.maxTitleLen))
            clean.dueDate = debt.dueDate.flatMap { isValidDateString($0) ? $0 : nil }
            guard !debt.id.isEmpty, !clean.person.isEmpty, isValidMoney(debt.amountMinor), isValidDateString(debt.date),
                  debtIds.insert(debt.id).inserted else { return nil }
            return clean
        }
        out.debts = debts.isEmpty ? nil : Array(debts.prefix(maxDebts))
        // Lines of a deleted envelope go with it; a malformed line is dropped rather than blocking the money.
        var seenLines = Set<String>()
        let log = (b.envelopeLog ?? []).filter { e in
            goals.contains(e.goalId) && isValidDateString(e.date) && e.amountMinor != 0 && e.amountMinor != .min
                && isValidMoney(abs(e.amountMinor)) && (e.raisedTargetMinor ?? 0) >= 0 && !e.id.isEmpty && seenLines.insert(e.id).inserted
        }
        out.envelopeLog = log.isEmpty ? nil : Array(log.suffix(maxLogEntries))
        out.financeV2 = b.financeV2
        // The parts never hold more than the envelope does: the web may have lowered it without knowing about them.
        var parts: [String: [String: Int64]] = [:]
        for goal in records where goal.kind == "goal" {
            var left = (goal.savedMinor ?? 0) - (goal.outsideMinor ?? 0)
            for (account, minor) in (b.envelopeParts?[goal.id] ?? [:]).sorted(by: { $0.key < $1.key }) {
                let kept = min(minor, left)
                guard kept > 0 else { continue }
                parts[goal.id, default: [:]][account] = kept
                left -= kept
            }
        }
        out.envelopeParts = parts.isEmpty ? nil : parts
        return out == FinanceBudget() ? nil : out
    }

    /// The account is gone: the envelope money that lay on it waits for a new place.
    mutating func dropEnvelopeParts(on account: String) {
        guard let parts = envelopeParts else { return }
        envelopeParts = parts.mapValues { $0.filter { $0.key != account } }
    }

    /// Two accounts became one: the envelope money of the first lies on the second.
    mutating func moveEnvelopeParts(from source: String, to target: String) {
        for goal in envelopeParts?.keys.sorted() ?? [] {
            guard let minor = envelopeParts?[goal]?.removeValue(forKey: source) else { continue }
            envelopeParts?[goal]?[target, default: 0] += minor
        }
        for i in envelopeLog?.indices ?? (0..<0) where envelopeLog?[i].account == source { envelopeLog?[i].account = target }
    }

    private static func answers(_ list: [String]?, keep: (String) -> Bool) -> [String]? {
        var seen = Set<String>()
        let clean = (list ?? []).filter { keep($0) && seen.insert($0).inserted }
        return clean.isEmpty ? nil : Array(clean.suffix(maxAnswers))
    }
}

/// Money lent or borrowed. It never counts in «Свободно»: the move itself is an operation on an account.
public struct FinanceDebt: Codable, Equatable, Identifiable {
    public var id: String
    public var person: String
    public var amountMinor: Int64
    /// True: the person owes the owner. False: the owner owes them.
    public var owedToMe: Bool
    /// The day it was written down.
    public var date: String
    /// The day it should be given back, when agreed.
    public var dueDate: String?
}

/// One thing an envelope saves for, e.g. «Видеокарта 400 000 ₸» inside «Компьютер».
public struct EnvelopeItem: Codable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var amountMinor: Int64
    /// Marked bought by the owner: shown struck through and left out of the fill.
    public var bought: Bool?

    public init(id: String, title: String, amountMinor: Int64, bought: Bool? = nil) {
        self.id = id
        self.title = title
        self.amountMinor = amountMinor
        self.bought = bought
    }
}

/// How much of the envelope's money reaches one item.
public struct EnvelopeItemFill: Equatable, Identifiable {
    public var id: String { item.id }
    public let item: EnvelopeItem
    public let filledMinor: Int64
    /// The fill fully covers the item («Хватает»); never set on a bought one.
    public var isEnough: Bool { item.bought != true && filledMinor >= item.amountMinor }
}

/// One line of an envelope's history: money set aside (positive) or taken out (negative).
public struct EnvelopeLogEntry: Codable, Equatable, Identifiable {
    public var id: String
    public var goalId: String
    public var amountMinor: Int64
    public var date: String
    /// The money was or is outside the accounts (cash, a deposit).
    public var outside: Bool?
    /// The account the money lies on; nil when it was not said or the money is outside the accounts.
    public var account: String?
    /// How much the envelope's target grew with this set-aside, so taking it back shrinks the target again.
    public var raisedTargetMinor: Int64?

    public init(id: String, goalId: String, amountMinor: Int64, date: String, outside: Bool? = nil, account: String? = nil,
                raisedTargetMinor: Int64? = nil) {
        self.account = account
        self.id = id
        self.goalId = goalId
        self.amountMinor = amountMinor
        self.date = date
        self.outside = outside
        self.raisedTargetMinor = raisedTargetMinor
    }
}

/// How one category limit stands this month.
public struct LimitStatus: Equatable, Identifiable {
    public var id: String { category }
    public let category: String
    public let limitMinor: Int64
    public let spentMinor: Int64
    /// Spending at the current pace by the end of the month.
    public let projectedMinor: Int64
    /// Day of the month the limit runs out at the current pace; nil when it lasts or is already spent.
    public let runsOutDay: Int?
    /// The 3-month average («авто»), not a limit the owner typed.
    public var isAuto = false

    public var remainingMinor: Int64 { max(0, limitMinor - spentMinor) }
    public var overMinor: Int64 { max(0, spentMinor - limitMinor) }
    public var usedPercent: Int { limitMinor > 0 ? Int(spentMinor * 100 / limitMinor) : 0 }
}

/// Where a part of an envelope lies.
public enum EnvelopePlace: Hashable {
    /// On the accounts, nobody said on which one.
    case unplaced
    case account(String)
    /// Cash at home or a deposit the app does not see.
    case outside
}

/// Where the set-aside money lies, worked out once for every sum of «Деньги».
public struct SetAsideSplit: Equatable {
    /// The balances of the accounts for saving.
    public var savingsMinor: Int64 = 0
    /// Envelope money lying on ordinary accounts: taken out of «Свободно».
    public var reservedMinor: Int64 = 0
    public var outsideMinor: Int64 = 0
    /// Envelope money nobody said where it lies.
    public var unplacedMinor: Int64 = 0
    /// Envelope money per account.
    public var held: [String: Int64] = [:]
    /// «Ждёт конверта»: money on an account for saving that no envelope claims.
    public var waiting: [Waiting] = []

    public struct Waiting: Equatable, Identifiable {
        public var id: String { accountId }
        public let accountId: String
        public let minor: Int64
    }

    /// «Отложено».
    public var totalMinor: Int64 { savingsMinor + reservedMinor + outsideMinor }
}

/// The header numbers of «Деньги», one calculation for the whole app.
public struct BudgetSnapshot: Equatable {
    /// Every account, the ones for saving included; nil while some balance is unknown.
    public let onAccountsMinor: Int64?
    /// Date of the balance the numbers start from: the latest statement or reconciliation.
    public let asOf: String?
    public let statementAgeDays: Int?
    public let setAside: SetAsideSplit
    /// Payments of the plan not yet paid this month.
    public let unpaidPaymentsMinor: Int64
    /// Days to the month's end, today included.
    public let daysLeft: Int

    /// «Свободно»: the ordinary accounts less the envelope money lying on them. Nil while a balance is unknown.
    public var freeMinor: Int64? { onAccountsMinor.map { $0 - setAside.savingsMinor - setAside.reservedMinor } }
    /// «В день»: (Свободно − unpaid payments) ÷ days left, never below zero.
    public var perDayMinor: Int64? { freeMinor.map { max(0, $0 - unpaidPaymentsMinor) / Int64(daysLeft) } }
    /// How much the free money is short of the payments left this month.
    public var missingMinor: Int64 { freeMinor.map { max(0, unpaidPaymentsMinor - $0) } ?? 0 }

    public var isStale: Bool { (statementAgeDays ?? 0) > 7 }
}

/// Where one payment of the plan stands this month. The header, the plan and the month review all read this.
public struct PaymentStatus: Equatable {
    /// Operations linked to it this month, up to today.
    public let paidMinor: Int64
    /// Monthly: paid this month. Weekly: today's charge is paid, or none falls today.
    public let isPaid: Bool
    public let markedByHand: Bool
    /// What is still to be paid until the month ends.
    public let unpaidMinor: Int64
    /// Weekly: charges still ahead this month, today's included while unpaid. Monthly: 1 while unpaid.
    public let chargesLeft: Int
    /// Weekly: a charge falls today, so it can be marked. Monthly: always.
    public let isDue: Bool
}

public struct PaymentMatch: Equatable, Identifiable {
    public var id: String { obligationId + "|" + recordId }
    public let obligationId: String
    public let obligationTitle: String
    public let recordId: String
    public let recordTitle: String
    public let amountMinor: Int64
    public let date: String
}

/// An offer to set aside part of what is free: on the accounts, not in envelopes, not owed to the plan this month.
public struct FreeBalanceOffer: Equatable {
    public let freeMinor: Int64
    public let suggestedMinor: Int64
    public let month: String
}

public struct SetAsideOffer: Equatable, Identifiable {
    public var id: String { incomeId }
    public let incomeId: String
    public let incomeTitle: String
    public let incomeMinor: Int64
    public let suggestedMinor: Int64
    public let date: String
}

public enum LedgerKind: String, CaseIterable {
    case all, expense, income, transfer
}

public struct LedgerFilter: Hashable {
    /// «yyyy-MM»; nil means all time.
    public var month: String?
    /// One of `FinanceBudgeting.ledgerSources`.
    public var source: String?
    public var kind: LedgerKind
    public var category: String?
    public var query: String

    public init(month: String? = nil, source: String? = nil, kind: LedgerKind = .all, category: String? = nil, query: String = "") {
        self.month = month
        self.source = source
        self.kind = kind
        self.category = category
        self.query = query
    }
}

public struct LedgerEntry: Equatable, Identifiable {
    public var id: String { record.id }
    public let record: FinanceRecord
    /// «Kaspi», «Halyk» or «Вручную».
    public let source: String
    /// A transfer between the owner's own accounts: shown grey, never in a total.
    public let isOwnTransfer: Bool
    /// False for anything left out of the totals.
    public let counts: Bool
}

public struct LedgerDay: Equatable, Identifiable {
    public var id: String { date }
    public let date: String
    public var entries: [LedgerEntry]
    /// Income minus spending of the day, counting only entries that count.
    public var netMinor: Int64
    /// Money put into envelopes or taken back that day.
    public var moves: [EnvelopeLogEntry] = []
}

public struct FinanceHint: Equatable, Identifiable {
    public enum Kind: String {
        case overLimit, pace, nearLimit, growth, recurring, smallFrequent, runway
    }
    public var id: String { kind.rawValue + ":" + subject }
    public let kind: Kind
    /// The category or merchant the hint is about; empty for the cushion.
    public let subject: String
    public let text: String
    public let priority: Int
}

/// A merchant that charges every month and is not in the plan.
struct RecurringCharge: Equatable, Identifiable {
    /// The merchant as the category rules know it.
    let id: String
    let name: String
    let amountMinor: Int64
    let lastRecordId: String
    let lastDate: String
}

public struct MonthReview: Equatable {
    public let month: String
    public let incomeMinor: Int64
    public let expenseMinor: Int64
    public let previousExpenseMinor: Int64
    /// Average monthly spending over whole months since the analysis start, this month left out.
    public let averageExpenseMinor: Int64?
    public let limits: [LimitStatus]
    /// Left unspent on the limits; the review offers to set it aside.
    public let savedOnLimitsMinor: Int64
    public let overspentMinor: Int64
    public let paidPayments: [String]
    public let unpaidPayments: [String]
}

public enum FinanceBudgeting {
    public static let defaultAnalysisStart = "2026-09-01"
    public static let defaultSavePercent = 10
    public static let manualSource = "Вручную"
    public static let reconcileTitle = "Сверка остатка"

    static let oneTenge: Int64 = 100
    /// A limit running out at least this many days before the month ends is worth a hint.
    static let earlyRunOutDays = 5
    /// Money coming in, never a spending category.
    static let incomeCategories: Set<String> = ["Зарплата", "Пополнения"]
    /// Categories whose merchants are people or cash, never named in hints or the export.
    static let personalCategories: Set<String> = ["Переводы", "Люди", "Наличные", "Пополнения", "Зарплата"]
    /// Money the owner moved in, not earned: no set-aside offer for it.
    static let personalIncomeCategories: Set<String> = ["Пополнения"]

    // MARK: Plan settings

    /// Applies a change to the plan and validates the result.
    public static func updateBudget(_ state: FinanceState, _ change: (inout FinanceBudget) -> Void) throws -> FinanceState {
        var next = try validateFinance(state)
        var budget = next.budget ?? FinanceBudget()
        change(&budget)
        next.budget = budget
        return try validateFinance(next)
    }

    public static func setLimits(_ state: FinanceState, _ limits: [String: Int64]) throws -> FinanceState {
        let clean = limits.filter { $0.value > 0 }
        return try updateBudget(state) { $0.limits = clean.isEmpty ? nil : clean }
    }

    public static func analysisStart(_ state: FinanceState) -> String {
        state.budget?.analysisStart ?? defaultAnalysisStart
    }

    // MARK: Limits

    public static func limitStatuses(_ state: FinanceState, month: String, today: String) -> [LimitStatus] {
        let manual = state.budget?.limits ?? [:]
        let limits = effectiveLimits(state, today: today)
        guard !limits.isEmpty, let days = dayInfo(month, today: today) else { return [] }
        let spentBy = totalsByCategory(flexibleExpenses(state, month: month, upTo: today))
        return limits.map { entry -> LimitStatus in
            let limit = entry.value
            let spent = max(0, spentBy[entry.key] ?? 0)
            let projected = days.elapsed > 0 ? spent * Int64(days.total) / Int64(days.elapsed) : spent
            var runsOut: Int?
            // Fewer than five days in, one purchase would set the pace for the whole month.
            if spent > 0, spent < limit, projected > limit, days.elapsed >= 5, days.elapsed < days.total {
                // The day the running total reaches the limit at today's pace, rounded up.
                let day = Int((limit * Int64(days.elapsed) + spent - 1) / spent)
                runsOut = day <= days.total ? day : nil
            }
            var status = LimitStatus(category: entry.key, limitMinor: limit, spentMinor: spent, projectedMinor: projected, runsOutDay: runsOut)
            status.isAuto = manual[entry.key] == nil
            return status
        }
        .sorted { $0.limitMinor != $1.limitMinor ? $0.limitMinor > $1.limitMinor : $0.category < $1.category }
    }

    /// A first draft of limits: the average monthly spending per category over whole months since the analysis
    /// start, rounded up to 1 000 ₸. Empty until one whole month is known.
    public static func suggestedLimits(_ state: FinanceState, today: String) -> [String: Int64] {
        let months = Array(fullMonths(state, today: today).suffix(3))
        guard !months.isEmpty else { return [:] }
        let inRange = Set(months)
        let expenses = counted(state).filter { $0.kind == "expense" && $0.obligationId == nil && inRange.contains(monthOf($0.date)) }
        let step = 1000 * oneTenge
        var out: [String: Int64] = [:]
        for entry in totalsByCategory(expenses) where !incomeCategories.contains(entry.key) {
            let average = entry.value / Int64(months.count)
            let rounded = (average + step - 1) / step * step
            if rounded > 0 { out[entry.key] = rounded }
        }
        return out
    }

    /// Limits in force: the owner's own, and for every other category the average of the last 3 full months («авто»).
    public static func effectiveLimits(_ state: FinanceState, today: String) -> [String: Int64] {
        suggestedLimits(state, today: today).merging(state.budget?.limits ?? [:]) { _, manual in manual }
    }

    // MARK: Header

    /// Where the set-aside money lies. Envelope money nobody placed is taken to lie on the accounts for saving first
    /// and on the ordinary ones after that, so no tenge is ever taken out twice.
    public static func setAsideSplit(_ state: FinanceState, today: String) -> SetAsideSplit {
        var split = SetAsideSplit()
        for goal in state.records where goal.kind == "goal" {
            for part in envelopePlaces(goal, in: state) {
                switch part.place {
                case .account(let id): split.held[id, default: 0] += part.minor
                case .outside: split.outsideMinor += part.minor
                case .unplaced: split.unplacedMinor += part.minor
                }
            }
        }
        var room: Int64 = 0
        let byAccounts = FinanceLedger.total(on: today, in: state) != nil
        for account in state.ledger?.accounts ?? [] {
            let held = split.held[account.id] ?? 0
            let known = FinanceLedger.balance(account, on: today, in: state)
            // An account without a balance is in no total, so its money is not taken out of one either.
            if known == nil, byAccounts { split.outsideMinor += held; continue }
            guard account.isSavings else { split.reservedMinor += held; continue }
            let balance = known ?? held
            split.savingsMinor += balance
            guard balance > held else { continue }
            room += balance - held
            split.waiting.append(.init(accountId: account.id, minor: balance - held))
        }
        split.reservedMinor += max(0, split.unplacedMinor - room)
        if split.unplacedMinor > 0 { split.waiting = [] }
        return split
    }

    public static func snapshot(_ state: FinanceState, today: String) throws -> BudgetSnapshot {
        let summary = try financeSummary(state, today: today)
        let days = dayInfo(String(today.prefix(7)), today: today) ?? (elapsed: 1, total: 30)
        // Accounts with a balance are as fresh as their anchor or the newest statement.
        let anchored = (state.ledger?.accounts ?? []).compactMap(\.anchorDate)
        let covered = anchored.isEmpty ? [] : anchored + (state.imports ?? []).compactMap(\.periodEnd)
        let asOf = (state.records
            .filter { $0.kind == "balance" && $0.excluded != true && ($0.date ?? "") <= today }
            .compactMap(\.date) + covered.filter { $0 <= today }).max()
        return BudgetSnapshot(
            onAccountsMinor: summary.balanceMinor,
            asOf: asOf,
            statementAgeDays: asOf.flatMap { daysBetween($0, today) },
            setAside: setAsideSplit(state, today: today),
            unpaidPaymentsMinor: summary.obligationsMinor,
            daysLeft: max(1, days.total - days.elapsed + 1)
        )
    }

    /// A new envelope or payment under an existing name would overwrite that one (`commitFinance` matches by title).
    static func isTitleTaken(_ title: String, kind: String, in state: FinanceState) -> Bool {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return state.records.contains { $0.kind == kind && $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == name }
    }

    /// The owner enters what is on the cards now; it becomes the newest balance, so the difference is neither
    /// income nor spending. A second reconciliation on the same day replaces the first.
    public static func reconcile(_ state: FinanceState, totalMinor: Int64, today: String, id: String) throws -> FinanceState {
        var next = try validateFinance(state)
        guard isValidDateString(today) else { throw FinanceError.invalidDate("Invalid reconciliation date") }
        next.records.removeAll { $0.kind == "balance" && $0.title == reconcileTitle && $0.date == today }
        next.records.append(FinanceRecord(id: id, kind: "balance", title: reconcileTitle, amountMinor: totalMinor, date: today))
        return try validateFinance(next)
    }

    // MARK: Payments of the plan

    /// Unlinked spending of this month that looks like an unpaid monthly payment: within 10 % of its amount and
    /// either from the merchant that paid it before or sharing a word with its title. One operation per payment.
    public static func paymentMatches(_ state: FinanceState, today: String) -> [PaymentMatch] {
        let month = String(today.prefix(7))
        let dismissed = Set(state.budget?.dismissedMatches ?? [])
        let learned = state.budget?.obligationMerchants ?? [:]
        let thisMonth = counted(state).filter { $0.kind == "expense" && monthOf($0.date) == month && ($0.date ?? "") <= today }
        let candidates = thisMonth.filter { $0.obligationId == nil && !isOwnTransfer($0) }

        var used = Set<String>()
        var out: [PaymentMatch] = []
        for ob in state.records where ob.kind == "obligation" && ob.frequency == "monthly" {
            // A mark by hand still looks for the real operation, so it leaves flexible spending and its merchant is learned.
            guard let amount = ob.amountMinor else { continue }
            let status = paymentStatus(state, obligation: ob, today: today)
            let paidByOperations = amount > 0 && status.paidMinor * 10 >= amount * 9
            guard !status.isPaid || (status.markedByHand && !paidByOperations) else { continue }
            let words = stems(ob.title)
            let fitting = candidates.filter { r in
                guard !used.contains(r.id), !dismissed.contains(ob.id + "|" + r.id), let a = r.amountMinor,
                      abs(a - amount) * 10 <= amount else { return false }
                if learned[MerchantCategories.key(r.merchant ?? r.title)] == ob.id { return true }
                let text = [r.merchant ?? "", r.title, r.category ?? ""].joined(separator: " ").lowercased()
                return words.contains { text.contains($0) }
            }
            guard let best = fitting.min(by: { abs(($0.amountMinor ?? 0) - amount) < abs(($1.amountMinor ?? 0) - amount) }) else { continue }
            used.insert(best.id)
            out.append(PaymentMatch(
                obligationId: ob.id, obligationTitle: ob.title, recordId: best.id, recordTitle: best.merchant ?? best.title,
                amountMinor: best.amountMinor ?? 0, date: best.date ?? today
            ))
        }
        return out
    }

    /// Marks an operation as the payment of a plan item (confirmed match or chosen by hand) and remembers its
    /// merchant for the next months. The summary then stops counting that payment as unpaid.
    public static func linkPayment(_ state: FinanceState, recordId: String, obligationId: String) throws -> FinanceState {
        var next = try validateFinance(state)
        guard let ob = next.records.first(where: { $0.id == obligationId && $0.kind == "obligation" }),
              let i = next.records.firstIndex(where: { $0.id == recordId && $0.kind == "expense" }) else {
            throw FinanceError.invalidState("Платёж или операция не найдены")
        }
        guard next.records[i].obligationId == nil else {
            throw FinanceError.invalidState("Эта операция уже отмечена как оплата другого платежа")
        }
        // One monthly payment is never closed twice: once operations pay its month, no more links. A mark by hand
        // gives way to the real operation, so its merchant is learned.
        if ob.frequency == "monthly", let day = next.records[i].date {
            let mark = obligationId + "|" + String(day.prefix(7))
            var withoutMark = next
            withoutMark.budget?.manualPaid?.removeAll { $0 == mark }
            if paymentStatus(withoutMark, obligation: ob, today: lastDay(of: day)).isPaid {
                throw FinanceError.invalidState("«\(ob.title)» за этот месяц уже оплачен")
            }
            next = withoutMark
        }
        next.records[i].obligationId = obligationId
        let key = MerchantCategories.key(next.records[i].merchant ?? next.records[i].title)
        var budget = next.budget ?? FinanceBudget()
        if !key.isEmpty {
            var merchants = budget.obligationMerchants ?? [:]
            merchants[key] = obligationId
            budget.obligationMerchants = merchants
        }
        next.budget = budget
        return try validateFinance(next)
    }

    /// Marks a payment paid when no operation shows it (cash, someone else paid). Monthly: for the month of today;
    /// weekly: today's charge. Marking again takes the mark back.
    public static func togglePaidByHand(_ state: FinanceState, obligationId: String, today: String) throws -> FinanceState {
        guard let ob = state.records.first(where: { $0.id == obligationId && $0.kind == "obligation" }) else {
            throw FinanceError.invalidState("Платёж не найден")
        }
        let mark = obligationId + "|" + (ob.frequency == "weekly" ? today : String(today.prefix(7)))
        return try updateBudget(state) { budget in
            var marks = budget.manualPaid ?? []
            if let i = marks.firstIndex(of: mark) { marks.remove(at: i) } else { marks.append(mark) }
            budget.manualPaid = marks.isEmpty ? nil : marks
        }
    }

    /// The shared rule for «paid»: linked operations reach 90 % of the amount, or the owner marked it by hand.
    /// Weekly payments keep only the charges still ahead this month; the ones already past are in the balance.
    public static func paymentStatus(_ state: FinanceState, obligation ob: FinanceRecord, today: String) -> PaymentStatus {
        let month = String(today.prefix(7))
        let amount = ob.amountMinor ?? 0
        let marks = Set(state.budget?.manualPaid ?? [])
        var paid: Int64 = 0
        var paidToday: Int64 = 0
        for r in state.records where r.kind == "expense" && r.excluded != true && r.obligationId == ob.id {
            guard let day = r.date, day <= today, day.hasPrefix(month) else { continue }
            paid += r.amountMinor ?? 0
            if day == today { paidToday += r.amountMinor ?? 0 }
        }
        func covers(_ sum: Int64) -> Bool { amount > 0 && sum * 10 >= amount * 9 }

        if ob.frequency == "weekly" {
            let start = ob.date ?? today
            guard let anchor = parseYmd(start), let t = parseYmd(today) else {
                return PaymentStatus(paidMinor: paid, isPaid: true, markedByHand: false, unpaidMinor: 0, chargesLeft: 0, isDue: false)
            }
            let weekday = weekdayFromEpochDays(daysSinceEpoch(year: anchor.year, month: anchor.month, day: anchor.day))
            let end = String(format: "%04d-%02d-%02d", t.year, t.month, getDaysInMonth(year: t.year, month: t.month))
            var left = countWeekdayDates(fromYmd: max(start, today), toYmd: end, targetWeekday: weekday)
            let todayWeekday = weekdayFromEpochDays(daysSinceEpoch(year: t.year, month: t.month, day: t.day))
            let isDue = start <= today && todayWeekday == weekday
            let byHand = isDue && marks.contains(ob.id + "|" + today)
            let todayPaid = isDue && (byHand || covers(paidToday))
            if todayPaid { left = max(0, left - 1) }
            return PaymentStatus(paidMinor: paid, isPaid: !isDue || todayPaid, markedByHand: byHand,
                                 unpaidMinor: amount * Int64(left), chargesLeft: left, isDue: isDue)
        }
        // A monthly payment starts in the month of its date, like a weekly one starts on its date.
        guard ob.frequency == "monthly", String((ob.date ?? "").prefix(7)) <= month else {
            return PaymentStatus(paidMinor: paid, isPaid: true, markedByHand: false, unpaidMinor: 0, chargesLeft: 0, isDue: false)
        }
        let byHand = marks.contains(ob.id + "|" + month)
        let isPaid = byHand || covers(paid)
        return PaymentStatus(paidMinor: paid, isPaid: isPaid, markedByHand: byHand,
                             unpaidMinor: isPaid ? 0 : max(0, amount - paid), chargesLeft: isPaid ? 0 : 1, isDue: true)
    }

    /// The day of the month a monthly payment is due: set by the owner, else the day it was paid last time.
    static func paymentDay(_ state: FinanceState, obligation ob: FinanceRecord) -> Int? {
        let last = state.records.filter { $0.obligationId == ob.id && $0.kind == "expense" }.compactMap(\.date).max()
        return state.budget?.paymentDays?[ob.id] ?? last.flatMap { Int($0.suffix(2)) }
    }

    /// The day this month the payment is due. Nil when it is not known.
    public static func paymentDate(_ state: FinanceState, obligation ob: FinanceRecord, today: String) -> String? {
        if ob.frequency == "weekly" {
            guard let start = ob.date else { return nil }
            return (0..<7).map { MoneyDays.shift(today, by: $0) }.first { $0 >= start && MoneyDays.days(from: start, to: $0) % 7 == 0 }
        }
        return paymentDay(state, obligation: ob).flatMap { dayOfMonth($0, String(today.prefix(7))) }
    }

    /// «2026-02-28» for the 31st of February: a payment never slips into the next month.
    private static func dayOfMonth(_ day: Int, _ month: String) -> String? {
        let days = MoneyDays.month(of: month + "-01")
        return days.isEmpty ? nil : days[min(day, days.count) - 1]
    }

    /// When the payment is charged next: this month's day while it is unpaid, even one already past, else the next one.
    public static func nextCharge(_ state: FinanceState, obligation ob: FinanceRecord, today: String) -> String? {
        let status = paymentStatus(state, obligation: ob, today: today)
        if ob.frequency == "weekly" {
            guard let day = paymentDate(state, obligation: ob, today: today) else { return nil }
            return day == today && status.isPaid ? MoneyDays.shift(day, by: 7) : day
        }
        let month = String(today.prefix(7))
        // Neither due nor owed: it starts in a month still ahead.
        let next = !status.isPaid ? month : status.isDue ? nextMonth(month) : monthOf(ob.date)
        return paymentDay(state, obligation: ob).flatMap { dayOfMonth($0, next) }
    }

    // MARK: Regular payments and debts

    /// A new payment of the plan and its id.
    static func addPayment(_ state: FinanceState, title: String, amountMinor: Int64, frequency: String, today: String) throws -> (state: FinanceState, id: String) {
        let before = Set(state.records.map(\.id))
        let draft = FinanceDraft(kind: "obligation", title: title, amountMinor: amountMinor, date: today, frequency: frequency)
        let next = try commitFinance(state: state, drafts: [draft], batchId: UUID().uuidString, nowDate: today)
        guard let id = next.records.first(where: { !before.contains($0.id) && $0.kind == "obligation" })?.id else {
            throw FinanceError.invalidState("Платёж не добавился")
        }
        return (next, id)
    }

    /// Puts a found charge into the plan: its day is known, this month's operation pays it, the next ones are recognised.
    static func planRecurring(_ state: FinanceState, _ charge: RecurringCharge, today: String) throws -> FinanceState {
        let name = charge.name.lowercased()
        var next = state
        let id: String
        if let known = state.records.first(where: { $0.kind == "obligation" && $0.title.lowercased() == name }) {
            id = known.id
        } else {
            let added = try addPayment(state, title: charge.name, amountMinor: charge.amountMinor, frequency: "monthly", today: today)
            next = added.state
            id = added.id
        }
        // Already paid this month some other way: the operation stays as it is.
        if monthOf(charge.lastDate) == monthOf(today), let linked = try? linkPayment(next, recordId: charge.lastRecordId, obligationId: id) {
            next = linked
        }
        return try updateBudget(next) { budget in
            budget.obligationMerchants = (budget.obligationMerchants ?? [:]).merging([charge.id: id]) { _, new in new }
            if let day = Int(charge.lastDate.suffix(2)) {
                budget.paymentDays = (budget.paymentDays ?? [:]).merging([id: day]) { old, _ in old }
            }
        }
    }

    /// «Это не подписка»: the merchant is not offered again.
    static func dismissRecurring(_ state: FinanceState, _ charge: RecurringCharge) throws -> FinanceState {
        try updateBudget(state) { $0.notRecurring = ($0.notRecurring ?? []) + [charge.id] }
    }

    /// Adds a debt or replaces the one with the same id.
    public static func saveDebt(_ state: FinanceState, _ debt: FinanceDebt) throws -> FinanceState {
        var debts = state.budget?.debts ?? []
        if let i = debts.firstIndex(where: { $0.id == debt.id }) {
            debts[i] = debt
        } else {
            guard debts.count < FinanceBudget.maxDebts else { throw FinanceError.invalidState("Записано слишком много долгов") }
            debts.append(debt)
        }
        return try updateBudget(state) { $0.debts = debts }
    }

    public static func removeDebt(_ state: FinanceState, id: String) throws -> FinanceState {
        try updateBudget(state) { $0.debts?.removeAll { $0.id == id } }
    }

    /// Spending of this month not linked to any payment, the closest in amount first, for choosing by hand.
    public static func paymentCandidates(_ state: FinanceState, obligation ob: FinanceRecord, today: String) -> [FinanceRecord] {
        let month = String(today.prefix(7))
        let amount = ob.amountMinor ?? 0
        let list = counted(state).filter {
            $0.kind == "expense" && ($0.amountMinor ?? 0) > 0 && $0.obligationId == nil && !isOwnTransfer($0)
                && monthOf($0.date) == month && ($0.date ?? "") <= today
        }
        return list.sorted { a, b in
            let da = abs((a.amountMinor ?? 0) - amount)
            let db = abs((b.amountMinor ?? 0) - amount)
            return da != db ? da < db : (a.date ?? "") > (b.date ?? "")
        }
    }

    static func lastDay(of date: String) -> String {
        guard let d = parseYmd(date) else { return date }
        return String(format: "%04d-%02d-%02d", d.year, d.month, getDaysInMonth(year: d.year, month: d.month))
    }

    public static func dismissMatch(_ state: FinanceState, _ match: PaymentMatch) throws -> FinanceState {
        try updateBudget(state) { $0.dismissedMatches = ($0.dismissedMatches ?? []) + [match.id] }
    }

    // MARK: Envelopes

    /// Incomes of this month not yet offered for setting aside, with the share the owner chose.
    public static func setAsideOffers(_ state: FinanceState, today: String) -> [SetAsideOffer] {
        let percent = Int64(state.budget?.savePercent ?? defaultSavePercent)
        guard percent > 0 else { return [] }
        let handled = Set(state.budget?.handledIncomes ?? [])
        let month = String(today.prefix(7))
        let step = 100 * oneTenge
        return counted(state)
            .filter {
                $0.kind == "income" && monthOf($0.date) == month && ($0.date ?? "") <= today && !handled.contains($0.id)
                    && !isOwnTransfer($0) && !personalIncomeCategories.contains($0.category ?? "")
            }
            .compactMap { r -> SetAsideOffer? in
                let amount = r.amountMinor ?? 0
                let suggested = amount * percent / 100 / step * step
                guard suggested > 0 else { return nil }
                return SetAsideOffer(incomeId: r.id, incomeTitle: r.merchant ?? r.title, incomeMinor: amount, suggestedMinor: suggested, date: r.date ?? today)
            }
    }

    /// The free balance must be at least this much before anything is offered.
    public static let freeOfferThresholdMinor: Int64 = 10_000 * oneTenge

    /// A third of what is free, rounded down to 1 000 ₸; nothing below the threshold or when the third is under 1 000 ₸.
    public static func freeOfferAmount(freeMinor: Int64) -> Int64 {
        guard freeMinor >= freeOfferThresholdMinor else { return 0 }
        let step = 1000 * oneTenge
        let amount = freeMinor / 3 / step * step
        return amount >= step ? amount : 0
    }

    /// Free = «Свободно» − payments of the plan not yet paid this month (the limits are not taken out).
    /// Offered once a month; nil without a known balance, below the threshold or after an answer.
    public static func freeBalanceOffer(_ state: FinanceState, today: String) -> FreeBalanceOffer? {
        let month = String(today.prefix(7))
        guard !(state.budget?.freeOfferMonths ?? []).contains(month),
              let snap = try? snapshot(state, today: today), let onHand = snap.freeMinor else { return nil }
        let free = onHand - snap.unpaidPaymentsMinor
        let amount = freeOfferAmount(freeMinor: free)
        return amount > 0 ? FreeBalanceOffer(freeMinor: free, suggestedMinor: amount, month: month) : nil
    }

    /// Remembers that this month's free-balance offer was answered.
    public static func answerFreeOffer(_ state: FinanceState, month: String) throws -> FinanceState {
        try updateBudget(state) { $0.freeOfferMonths = ($0.freeOfferMonths ?? []) + [month] }
    }

    /// The parts of one envelope: its accounts in their own order, then outside them, then the rest nobody placed.
    /// A part on an account that is not here (its record may still be loading) counts as not placed.
    public static func envelopePlaces(_ goal: FinanceRecord, in state: FinanceState) -> [(place: EnvelopePlace, minor: Int64)] {
        let parts = state.budget?.envelopeParts?[goal.id] ?? [:]
        var list: [(place: EnvelopePlace, minor: Int64)] = (state.ledger?.accounts ?? [])
            .compactMap { a in parts[a.id].map { (place: EnvelopePlace.account(a.id), minor: $0) } }
        if let outside = goal.outsideMinor, outside > 0 { list.append((.outside, outside)) }
        let rest = (goal.savedMinor ?? 0) - list.reduce(0) { $0 + $1.minor }
        if rest > 0 { list.append((.unplaced, rest)) }
        return list
    }

    /// Where new envelope money goes unless the owner says otherwise: the account the income came to, else the
    /// «Основной» one, else the ordinary account with the most money.
    public static func defaultPlace(_ state: FinanceState, incomeId: String? = nil, today: String) -> EnvelopePlace {
        let ordinary = (state.ledger?.accounts ?? []).filter { !$0.isSavings }
        if let incomeId, let id = state.records.first(where: { $0.id == incomeId })?.accountId, ordinary.contains(where: { $0.id == id }) {
            return .account(id)
        }
        if let main = ordinary.first(where: { $0.shownTag == FinanceAccount.tags[0] }) { return .account(main.id) }
        let richest = ordinary.max { (FinanceLedger.balance($0, on: today, in: state) ?? 0) < (FinanceLedger.balance($1, on: today, in: state) ?? 0) }
        return richest.map { .account($0.id) } ?? .unplaced
    }

    /// Adds to one part of the envelope (or takes from it); the envelope's total moves with it.
    private static func shift(_ state: inout FinanceState, _ i: Int, _ place: EnvelopePlace, by delta: Int64) {
        state.records[i].savedMinor = (state.records[i].savedMinor ?? 0) + delta
        switch place {
        case .unplaced: break
        case .outside: state.records[i].outsideMinor = (state.records[i].outsideMinor ?? 0) + delta
        case .account(let id):
            var budget = state.budget ?? FinanceBudget()
            var parts = budget.envelopeParts ?? [:]
            parts[state.records[i].id, default: [:]][id, default: 0] += delta
            budget.envelopeParts = parts
            state.budget = budget
        }
    }

    private static func held(_ state: FinanceState, _ i: Int, _ place: EnvelopePlace) -> Int64 {
        envelopePlaces(state.records[i], in: state).first { $0.place == place }?.minor ?? 0
    }

    private static func logEntry(_ goalId: String, _ amount: Int64, _ place: EnvelopePlace, date: String?, id: String? = nil) -> EnvelopeLogEntry {
        var entry = EnvelopeLogEntry(id: id ?? "env-" + UUID().uuidString.lowercased(), goalId: goalId, amountMinor: amount, date: date ?? logDate())
        if place == .outside { entry.outside = true }
        if case .account(let account) = place { entry.account = account }
        return entry
    }

    /// Where the money of one history line lies; an account that is gone leaves it without a place.
    private static func linePlace(_ line: EnvelopeLogEntry, in state: FinanceState) -> EnvelopePlace {
        if let account = line.account, (state.ledger?.accounts ?? []).contains(where: { $0.id == account }) { return .account(account) }
        return line.outside == true ? .outside : .unplaced
    }

    /// Says where a part of the envelope lies now; its total stays, and its history lines follow, so they can still be undone.
    public static func relocate(_ state: FinanceState, goalId: String, from: EnvelopePlace, to: EnvelopePlace) throws -> FinanceState {
        var next = try validateFinance(state)
        guard let i = next.records.firstIndex(where: { $0.id == goalId && $0.kind == "goal" }) else {
            throw FinanceError.invalidState("Конверта больше нет")
        }
        let minor = held(next, i, from)
        if var log = next.budget?.envelopeLog {
            for k in log.indices where log[k].goalId == goalId && linePlace(log[k], in: next) == from {
                log[k].outside = to == .outside ? true : nil
                if case .account(let id) = to { log[k].account = id } else { log[k].account = nil }
            }
            next.budget?.envelopeLog = log
        }
        if from == .unplaced {
            let known = Set((next.ledger?.accounts ?? []).map(\.id))
            let parts = next.budget?.envelopeParts?[goalId]?.filter { known.contains($0.key) }
            next.budget?.envelopeParts?[goalId] = parts
        }
        shift(&next, i, from, by: -minor)
        shift(&next, i, to, by: minor)
        return try validateFinance(next)
    }

    /// Moves money into an envelope. Nothing moves in the bank; the amount only stops being «Свободно».
    /// With `raiseTarget` an envelope that is full or nearly full grows its target instead of refusing.
    public static func setAside(_ state: FinanceState, amountMinor: Int64, goalId: String, incomeId: String? = nil,
                                raiseTarget: Bool = false, place: EnvelopePlace = .unplaced,
                                date: String? = nil, lineId: String? = nil) throws -> FinanceState {
        var next = try validateFinance(state)
        guard amountMinor > 0, let i = next.records.firstIndex(where: { $0.id == goalId && $0.kind == "goal" }) else {
            throw FinanceError.invalidAmount("Нечего откладывать: сумма должна быть больше нуля")
        }
        if let incomeId, (next.budget?.handledIncomes ?? []).contains(incomeId) {
            throw FinanceError.invalidState("С этого дохода уже отложено")
        }
        let (saved, overflow) = (next.records[i].savedMinor ?? 0).addingReportingOverflow(amountMinor)
        guard !overflow, isValidMoney(saved) else { throw FinanceError.invalidAmount("Слишком большая сумма") }
        var raised: Int64 = 0
        if saved > (next.records[i].amountMinor ?? 0) {
            guard raiseTarget else { throw FinanceError.invalidAmount("Больше, чем осталось до цели") }
            raised = saved - (next.records[i].amountMinor ?? 0)
            next.records[i].amountMinor = saved
        }
        shift(&next, i, place, by: amountMinor)
        var budget = next.budget ?? FinanceBudget()
        budget.savingsGoalId = goalId
        if let incomeId { budget.handledIncomes = (budget.handledIncomes ?? []) + [incomeId] }
        var entry = logEntry(goalId, amountMinor, place, date: date, id: lineId)
        if raised > 0 { entry.raisedTargetMinor = raised }
        budget.envelopeLog = (budget.envelopeLog ?? []) + [entry]
        next.budget = budget
        return try validateFinance(next)
    }

    /// Today in the money's time zone, for history lines made without an explicit date.
    static func logDate() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Qyzylorda") ?? TimeZone(secondsFromGMT: 5 * 3600)!
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }

    /// The saved money fills the items in order: the first fully, then the next. Bought items take nothing.
    public static func itemFills(_ goal: FinanceRecord) -> [EnvelopeItemFill] {
        var left = goal.savedMinor ?? 0
        return (goal.items ?? []).map { item in
            guard item.bought != true else { return EnvelopeItemFill(item: item, filledMinor: 0) }
            let fill = min(left, item.amountMinor)
            left -= fill
            return EnvelopeItemFill(item: item, filledMinor: fill)
        }
    }

    public static func renameEnvelope(_ state: FinanceState, goalId: String, title: String) throws -> FinanceState {
        var next = try validateFinance(state)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= FinanceConstants.maxTitleLen,
              let i = next.records.firstIndex(where: { $0.id == goalId && $0.kind == "goal" }) else {
            throw FinanceError.invalidState("Нужно название")
        }
        next.records[i].title = name
        return try validateFinance(next)
    }

    /// Replaces the envelope's items (added, edited, deleted or reordered on one sheet).
    public static func setEnvelopeItems(_ state: FinanceState, goalId: String, items: [EnvelopeItem]) throws -> FinanceState {
        var next = try validateFinance(state)
        guard let i = next.records.firstIndex(where: { $0.id == goalId && $0.kind == "goal" }) else {
            throw FinanceError.invalidState("Конверта больше нет")
        }
        next.records[i].items = items.isEmpty ? nil : items
        return try validateFinance(next)
    }

    /// «Куплено»: what the envelope held for the item leaves it as withdrawals (the accounts first, outside money
    /// last), the target shrinks by the item, and the item stays in the list struck through.
    public static func markItemBought(_ state: FinanceState, goalId: String, itemId: String,
                                      date: String? = nil) throws -> FinanceState {
        var next = try validateFinance(state)
        guard let i = next.records.firstIndex(where: { $0.id == goalId && $0.kind == "goal" }),
              let fill = itemFills(next.records[i]).first(where: { $0.item.id == itemId }), fill.item.bought != true else {
            throw FinanceError.invalidState("Этой позиции уже нет")
        }
        var left = fill.filledMinor
        let places = envelopePlaces(next.records[i], in: next)
        for part in places.filter({ $0.place != .outside }) + places.filter({ $0.place == .outside }) where left > 0 {
            let amount = min(left, part.minor)
            next = try withdraw(next, amountMinor: amount, goalId: goalId, place: part.place, date: date)
            left -= amount
        }
        let saved = next.records[i].savedMinor ?? 0
        next.records[i].amountMinor = max((next.records[i].amountMinor ?? 0) - fill.item.amountMinor, saved, 1)
        var items = next.records[i].items ?? []
        if let k = items.firstIndex(where: { $0.id == itemId }) { items[k].bought = true }
        next.records[i].items = items
        return try validateFinance(next)
    }

    /// The history of one envelope, newest first.
    public static func envelopeHistory(_ state: FinanceState, goalId: String) -> [EnvelopeLogEntry] {
        (state.budget?.envelopeLog ?? []).filter { $0.goalId == goalId }.reversed()
    }

    /// Takes one history line back: a set-aside leaves the envelope (and its target shrinks back if it grew), a
    /// withdrawal returns. Fails, changing nothing, when the envelope no longer holds what the line put in.
    public static func undoEnvelopeLine(_ state: FinanceState, lineId: String) throws -> FinanceState {
        var next = try validateFinance(state)
        guard var log = next.budget?.envelopeLog, let li = log.firstIndex(where: { $0.id == lineId }),
              let i = next.records.firstIndex(where: { $0.id == log[li].goalId && $0.kind == "goal" }) else {
            throw FinanceError.invalidState("Этой записи уже нет")
        }
        let line = log[li]
        var place = linePlace(line, in: next)
        let amount = abs(line.amountMinor)
        let saved = next.records[i].savedMinor ?? 0
        if line.amountMinor > 0 {
            // Money put in before its place was chosen may lie on an account by now.
            if place == .unplaced, held(next, i, place) < amount,
               let other = envelopePlaces(next.records[i], in: next).first(where: { $0.place != .outside && $0.minor >= amount }) {
                place = other.place
            }
            guard held(next, i, place) >= amount else {
                throw FinanceError.invalidAmount("В конверте уже меньше, чем было отложено этой записью")
            }
            shift(&next, i, place, by: -amount)
            if let raised = line.raisedTargetMinor, raised > 0 {
                let target = next.records[i].amountMinor ?? 0
                next.records[i].amountMinor = max(target - raised, saved - amount, 1)
            }
        } else {
            let (back, overflow) = saved.addingReportingOverflow(amount)
            guard !overflow, isValidMoney(back) else { throw FinanceError.invalidAmount("Слишком большая сумма") }
            if back > (next.records[i].amountMinor ?? 0) { next.records[i].amountMinor = back }
            shift(&next, i, place, by: amount)
        }
        log.remove(at: li)
        next.budget?.envelopeLog = log.isEmpty ? nil : log
        return try validateFinance(next)
    }

    /// Takes money back out of one part of an envelope.
    public static func withdraw(_ state: FinanceState, amountMinor: Int64, goalId: String,
                                place: EnvelopePlace = .unplaced, date: String? = nil) throws -> FinanceState {
        var next = try validateFinance(state)
        guard amountMinor > 0, let i = next.records.firstIndex(where: { $0.id == goalId && $0.kind == "goal" }) else {
            throw FinanceError.invalidAmount("Нельзя забрать больше, чем отложено")
        }
        guard held(next, i, place) >= amountMinor else { throw FinanceError.invalidAmount("Здесь отложено меньше") }
        shift(&next, i, place, by: -amountMinor)
        var budget = next.budget ?? FinanceBudget()
        budget.envelopeLog = (budget.envelopeLog ?? []) + [logEntry(goalId, -amountMinor, place, date: date)]
        next.budget = budget
        return try validateFinance(next)
    }

    public static func skipSetAside(_ state: FinanceState, incomeId: String) throws -> FinanceState {
        try updateBudget(state) { $0.handledIncomes = ($0.handledIncomes ?? []) + [incomeId] }
    }

    // MARK: Operations feed

    public static func isOwnTransfer(_ r: FinanceRecord) -> Bool {
        r.pairedWith != nil || r.transfer != nil || r.note == StatementImport.ownTransferNote
    }

    public static func source(of r: FinanceRecord, imports: [String: FinanceImport]) -> String {
        guard let importId = r.importId else { return manualSource }
        return imports[importId]?.bank ?? "Выписка"
    }

    /// Sources present in the records, banks first, hand-entered last.
    public static func ledgerSources(_ state: FinanceState) -> [String] {
        let imports = importsById(state)
        let all = Set(state.records.filter { $0.kind == "income" || $0.kind == "expense" }.map { source(of: $0, imports: imports) })
        return all.filter { $0 != manualSource }.sorted() + (all.contains(manualSource) ? [manualSource] : [])
    }

    /// One feed across all banks and hand-entered records, newest day first, grouped by day.
    public static func ledger(_ state: FinanceState, filter: LedgerFilter = LedgerFilter()) -> [LedgerDay] {
        let imports = importsById(state)
        let query = filter.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let spending = Set(state.records.filter { $0.kind == "expense" }.map(\.id))
        var picked: [(index: Int, entry: LedgerEntry)] = []
        for (index, r) in state.records.enumerated() where r.kind == "income" || r.kind == "expense" {
            guard let date = r.date else { continue }
            if let month = filter.month, !date.hasPrefix(month) { continue }
            let src = source(of: r, imports: imports)
            if let wanted = filter.source, wanted != src { continue }
            let own = isOwnTransfer(r)
            // A transfer between two own accounts is one line, the side it left from; with one bank picked, its own side.
            if own, filter.source == nil, r.kind == "income", r.transfer != nil, let other = r.pairedWith, spending.contains(other) { continue }
            switch filter.kind {
            case .all: break
            case .expense: if r.kind != "expense" || own { continue }
            case .income: if r.kind != "income" || own { continue }
            case .transfer: if !own && r.category != "Переводы" && r.category != "Люди" { continue }
            }
            if let category = filter.category, (r.category ?? "Без категории") != category { continue }
            if !query.isEmpty {
                let text = [r.title, r.merchant ?? "", r.note ?? "", r.category ?? ""].joined(separator: " ").lowercased()
                if !text.contains(query) { continue }
            }
            picked.append((index: index, entry: LedgerEntry(record: r, source: src, isOwnTransfer: own, counts: r.excluded != true)))
        }
        // Newest date first; on one day the record added later comes first.
        picked.sort { a, b in
            let da = a.entry.record.date ?? "", db = b.entry.record.date ?? ""
            return da != db ? da > db : a.index > b.index
        }
        var days: [LedgerDay] = []
        for item in picked {
            let date = item.entry.record.date ?? ""
            if days.last?.date != date { days.append(LedgerDay(date: date, entries: [], netMinor: 0)) }
            let last = days.count - 1
            days[last].entries.append(item.entry)
            if item.entry.counts {
                let amount = item.entry.record.amountMinor ?? 0
                days[last].netMinor += item.entry.record.kind == "income" ? amount : -amount
            }
        }
        guard filter.kind == .all, filter.category == nil, filter.source == nil, query.isEmpty else { return days }
        for move in (state.budget?.envelopeLog ?? []).reversed() where filter.month.map({ move.date.hasPrefix($0) }) ?? true {
            if !days.contains(where: { $0.date == move.date }) {
                days.insert(LedgerDay(date: move.date, entries: [], netMinor: 0), at: days.firstIndex { $0.date < move.date } ?? days.endIndex)
            }
            if let i = days.firstIndex(where: { $0.date == move.date }) { days[i].moves.append(move) }
        }
        return days
    }

    /// Income and spending of what a filter found, for the line under the search field.
    public static func ledgerTotals(_ days: [LedgerDay]) -> (incomeMinor: Int64, expenseMinor: Int64, count: Int) {
        var income: Int64 = 0, expense: Int64 = 0, count = 0
        for entry in days.flatMap(\.entries) {
            count += 1
            guard entry.counts else { continue }
            if entry.record.kind == "income" { income += entry.record.amountMinor ?? 0 } else { expense += entry.record.amountMinor ?? 0 }
        }
        return (income, expense, count)
    }

    // MARK: Hints

    /// Facts worth a look, most urgent first. No judgement, only numbers.
    public static func hints(_ state: FinanceState, today: String) -> [FinanceHint] {
        let month = String(today.prefix(7))
        guard let days = dayInfo(month, today: today) else { return [] }
        var out: [FinanceHint] = []

        // Only what matters: a limit already gone, or one that runs out more than five days early. Early run-outs
        // are one hint, so three tight limits do not crowd the overview; the plan's bars show the rest.
        var early: [LimitStatus] = []
        for s in limitStatuses(state, month: month, today: today) {
            if s.spentMinor > s.limitMinor {
                out.append(FinanceHint(kind: .overLimit, subject: s.category, text: "«\(s.category)»: лимит превышен на \(money(s.overMinor))", priority: 100))
            } else if let day = s.runsOutDay, day <= days.total - earlyRunOutDays {
                early.append(s)
            }
        }
        early.sort { ($0.runsOutDay ?? 0) != ($1.runsOutDay ?? 0) ? ($0.runsOutDay ?? 0) < ($1.runsOutDay ?? 0) : $0.category < $1.category }
        if let first = early.first, let day = first.runsOutDay {
            let text = early.count == 1
                ? "«\(first.category)»: при таком темпе лимит закончится \(day)-го"
                : "При таком темпе раньше срока закончатся: " + early.map { "«\($0.category)» \($0.runsOutDay ?? 0)-го" }.joined(separator: ", ")
            out.append(FinanceHint(kind: .pace, subject: early.map(\.category).joined(separator: ","), text: text, priority: 90))
        }

        // Growth against the usual month; too early in the month the pace is noise.
        let months = fullMonths(state, today: today)
        if !months.isEmpty, days.elapsed >= 10 {
            let inRange = Set(months)
            let base = totalsByCategory(counted(state).filter { $0.kind == "expense" && $0.obligationId == nil && inRange.contains(monthOf($0.date)) })
            let current = totalsByCategory(flexibleExpenses(state, month: month, upTo: today))
            for entry in current where !incomeCategories.contains(entry.key) {
                let average = (base[entry.key] ?? 0) / Int64(months.count)
                let projected = entry.value * Int64(days.total) / Int64(days.elapsed)
                guard average > 0, projected * 100 >= average * 130, projected - average >= 5000 * oneTenge else { continue }
                let percent = (projected - average) * 100 / average
                out.append(FinanceHint(
                    kind: .growth, subject: entry.key,
                    text: "«\(entry.key)»: к концу месяца выйдет около \(money(projected)), обычно \(money(average)) (+\(percent)%)",
                    priority: 60
                ))
            }
        }

        out += recurringHints(state, today: today)
        out += smallFrequentHints(state, month: month, today: today)
        if let cushion = runwayHint(state, today: today) { out.append(cushion) }
        return out.sorted { $0.priority != $1.priority ? $0.priority > $1.priority : $0.id < $1.id }
    }

    static func recurringHints(_ state: FinanceState, today: String) -> [FinanceHint] {
        recurringCharges(state, today: today).map {
            FinanceHint(kind: .recurring, subject: $0.name, text: "«\($0.name)» списывается каждый месяц, около \(money($0.amountMinor)), — этого нет в плане", priority: 50)
        }
    }

    /// The same merchant charging about the same amount once a month, two or three months running, outside the plan.
    static func recurringCharges(_ state: FinanceState, today: String) -> [RecurringCharge] {
        let current = String(today.prefix(7))
        let previous = FinanceInsights.previousMonth(current)
        let window: Set<String> = [current, previous, FinanceInsights.previousMonth(previous)]
        let answered = Set((state.budget?.obligationMerchants ?? [:]).keys).union(state.budget?.notRecurring ?? [])
        let ops = counted(state).filter {
            $0.kind == "expense" && ($0.amountMinor ?? 0) > 0 && $0.obligationId == nil && !isOwnTransfer($0) && !personalCategories.contains($0.category ?? "")
                && window.contains(monthOf($0.date)) && ($0.date ?? "") <= today
        }
        var out: [RecurringCharge] = []
        for entry in Dictionary(grouping: ops, by: { MerchantCategories.key($0.merchant ?? $0.title) }) {
            guard !entry.key.isEmpty, !answered.contains(entry.key) else { continue }
            let perMonth = Dictionary(grouping: entry.value, by: { monthOf($0.date) })
            guard perMonth.count >= 2, perMonth.values.allSatisfy({ $0.count == 1 }) else { continue }
            let monthsSeen = perMonth.keys.sorted()
            guard zip(monthsSeen, monthsSeen.dropFirst()).allSatisfy({ nextMonth($0.0) == $0.1 }) else { continue }
            let amounts = entry.value.compactMap(\.amountMinor).sorted()
            let median = amounts[amounts.count / 2]
            guard median > 0, amounts.allSatisfy({ abs($0 - median) * 100 <= median * 15 }) else { continue }
            let first = entry.value[0]
            guard let name = safeName(first.merchant ?? first.title), let last = entry.value.max(by: { ($0.date ?? "") < ($1.date ?? "") }) else { continue }
            out.append(RecurringCharge(id: entry.key, name: name, amountMinor: median, lastRecordId: last.id, lastDate: last.date ?? today))
        }
        return out.sorted { $0.amountMinor != $1.amountMinor ? $0.amountMinor > $1.amountMinor : $0.id < $1.id }
    }

    /// Many small purchases at one place that add up.
    static func smallFrequentHints(_ state: FinanceState, month: String, today: String) -> [FinanceHint] {
        let ops = flexibleExpenses(state, month: month, upTo: today)
            .filter { ($0.amountMinor ?? 0) > 0 && !isOwnTransfer($0) && !personalCategories.contains($0.category ?? "") }
        var out: [FinanceHint] = []
        for entry in Dictionary(grouping: ops, by: { MerchantCategories.key($0.merchant ?? $0.title) }) where !entry.key.isEmpty {
            let amounts = entry.value.compactMap(\.amountMinor)
            let total = amounts.reduce(0, +)
            guard amounts.count >= 8, amounts.allSatisfy({ $0 <= 3000 * oneTenge }), total >= 15000 * oneTenge else { continue }
            guard let name = safeName(entry.value[0].merchant ?? entry.value[0].title) else { continue }
            out.append(FinanceHint(kind: .smallFrequent, subject: name, text: "«\(name)»: \(amounts.count) покупок в этом месяце, всего \(money(total))", priority: 40))
        }
        return out
    }

    /// What the plan's payments take in an average month.
    static func monthlyPayments(_ state: FinanceState) -> Int64 {
        state.records.filter { $0.kind == "obligation" }.reduce(Int64(0)) { sum, r in
            let amount = r.amountMinor ?? 0
            return sum + (r.frequency == "weekly" ? amount * 52 / 12 : amount)
        }
    }

    /// What a month of living costs: the plan's payments, or with none, the average spending of whole months.
    /// The basis names which one, in the genitive («обязательных трат»). Nil when neither is known.
    static func monthlyLivingCost(_ state: FinanceState, today: String) -> (minor: Int64, basis: String)? {
        var base = monthlyPayments(state)
        var basis = "обязательных трат"
        if base == 0 {
            let months = fullMonths(state, today: today)
            guard !months.isEmpty else { return nil }
            let inRange = Set(months)
            let spent = counted(state).filter { $0.kind == "expense" && inRange.contains(monthOf($0.date)) }.reduce(Int64(0)) { $0 + ($1.amountMinor ?? 0) }
            base = spent / Int64(months.count)
            basis = "обычных расходов"
        }
        return base > 0 ? (base, basis) : nil
    }

    /// How many months the envelopes cover the plan's payments (or, with no payments, the usual spending).
    static func runwayHint(_ state: FinanceState, today: String) -> FinanceHint? {
        guard let cost = monthlyLivingCost(state, today: today) else { return nil }
        let base = cost.minor, basis = cost.basis
        // All of it, on the accounts or not: the cushion is what there is to live on.
        let reserved = state.records.filter { $0.kind == "goal" }.reduce(Int64(0)) { $0 + ($1.savedMinor ?? 0) }
        let tenths = reserved * 10 / base
        let text = reserved == 0
            ? "Ничего не отложено: подушки нет"
            : "Отложенного хватит на \(tenths / 10),\(tenths % 10) мес. \(basis)"
        return FinanceHint(kind: .runway, subject: "", text: text, priority: tenths < 10 ? 75 : 30)
    }

    // MARK: Month review

    public static func review(_ state: FinanceState, month: String, today: String) -> MonthReview {
        let ops = counted(state).filter { monthOf($0.date) == month && ($0.date ?? "") <= today }
        func sum(_ list: [FinanceRecord]) -> Int64 { list.reduce(0) { $0 + ($1.amountMinor ?? 0) } }
        let previous = FinanceInsights.previousMonth(month)
        let previousSpent = sum(counted(state).filter { $0.kind == "expense" && monthOf($0.date) == previous })
        let others = fullMonths(state, today: today).filter { $0 != month }
        var average: Int64?
        if !others.isEmpty {
            let inRange = Set(others)
            average = sum(counted(state).filter { $0.kind == "expense" && inRange.contains(monthOf($0.date)) }) / Int64(others.count)
        }
        let limits = limitStatuses(state, month: month, today: today)
        var paid: [String] = [], unpaid: [String] = []
        let asOf = month < String(today.prefix(7)) ? lastDay(of: month + "-01") : today
        for ob in state.records where ob.kind == "obligation" && ob.frequency == "monthly" {
            if paymentStatus(state, obligation: ob, today: asOf).isPaid { paid.append(ob.title) } else { unpaid.append(ob.title) }
        }
        return MonthReview(
            month: month,
            incomeMinor: sum(ops.filter { $0.kind == "income" }),
            expenseMinor: sum(ops.filter { $0.kind == "expense" }),
            previousExpenseMinor: previousSpent,
            averageExpenseMinor: average,
            limits: limits,
            savedOnLimitsMinor: limits.reduce(0) { $0 + $1.remainingMinor },
            overspentMinor: limits.reduce(0) { $0 + $1.overMinor },
            paidPayments: paid,
            unpaidPayments: unpaid
        )
    }

    /// Last month, when it has operations, falls inside the analysis period and its card was not closed yet.
    public static func pendingReviewMonth(_ state: FinanceState, today: String) -> String? {
        let last = FinanceInsights.previousMonth(String(today.prefix(7)))
        guard last >= monthOf(analysisStart(state)),
              !(state.budget?.reviewedMonths ?? []).contains(last),
              counted(state).contains(where: { monthOf($0.date) == last }) else { return nil }
        return last
    }

    public static func markReviewed(_ state: FinanceState, month: String) throws -> FinanceState {
        try updateBudget(state) { $0.reviewedMonths = ($0.reviewedMonths ?? []) + [month] }
    }

    // MARK: Export for a chat

    public static let exportPrompt = """
    Ты — объективный финансовый советник. Мой доход нестабилен примерно с сентября 2026. Ниже сводка моих финансов \
    в тенге, посчитанная приложением (без имён людей и номеров счетов). Разбери её: куда уходит больше всего, что можно \
    сократить без вреда, какие риски ты видишь, сколько реально откладывать и какой лимит на месяц разумен. \
    Отвечай конкретно, с цифрами из сводки, без общих советов. Если данных не хватает для вывода — скажи, чего именно.
    """

    /// Text the owner copies into Claude or ChatGPT: totals only, no names of people, no account or card numbers.
    public static func exportText(_ state: FinanceState, today: String) -> String {
        let start = analysisStart(state)
        let ops = counted(state).filter { ($0.date ?? "") >= start && ($0.date ?? "") <= today && !isOwnTransfer($0) }
        var lines = [exportPrompt, "", "Период: с \(start) по \(today)."]

        var month = monthOf(start)
        let current = String(today.prefix(7))
        while month <= current {
            let list = ops.filter { monthOf($0.date) == month }
            let income = list.filter { $0.kind == "income" }.reduce(Int64(0)) { $0 + ($1.amountMinor ?? 0) }
            let spending = list.filter { $0.kind == "expense" }
            let expense = spending.reduce(Int64(0)) { $0 + ($1.amountMinor ?? 0) }
            let partial = month == current ? " (месяц ещё идёт)" : ""
            lines.append("")
            lines.append("\(month)\(partial): доходы \(money(income)), расходы \(money(expense)).")
            let byCategory = totalsByCategory(spending).sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            for entry in byCategory.filter({ $0.value > 0 }).prefix(8) {
                lines.append("  - \(entry.key): \(money(entry.value))")
            }
            month = nextMonth(month)
        }

        let named = ops.filter { $0.kind == "expense" && !personalCategories.contains($0.category ?? "") }
        var byMerchant: [(name: String, total: Int64, count: Int)] = []
        for group in Dictionary(grouping: named, by: { MerchantCategories.key($0.merchant ?? $0.title) }).values {
            guard let name = safeName(group[0].merchant ?? group[0].title) else { continue }
            let total = group.reduce(Int64(0)) { $0 + ($1.amountMinor ?? 0) }
            guard total > 0 else { continue }
            byMerchant.append((name: name, total: total, count: group.count))
        }
        byMerchant.sort { $0.total != $1.total ? $0.total > $1.total : $0.name < $1.name }
        if !byMerchant.isEmpty {
            lines.append("")
            lines.append("Больше всего потрачено у:")
            for m in byMerchant.prefix(10) { lines.append("  - \(m.name): \(money(m.total)), \(m.count) раз") }
        }
        let toPeople = ops.filter { $0.kind == "expense" && ["Переводы", "Люди"].contains($0.category ?? "") }.reduce(Int64(0)) { $0 + ($1.amountMinor ?? 0) }
        if toPeople > 0 { lines.append("Переводы людям за период: \(money(toPeople)) (без имён).") }

        let obligations = state.records.filter { $0.kind == "obligation" }
        if !obligations.isEmpty {
            lines.append("")
            lines.append("Обязательные платежи:")
            for o in obligations {
                lines.append("  - \(o.title): \(money(o.amountMinor ?? 0)) \(o.frequency == "weekly" ? "в неделю" : "в месяц")")
            }
        }
        if let limits = state.budget?.limits, !limits.isEmpty {
            let parts: [String] = limits.keys.sorted().map { "\($0) \(money(limits[$0] ?? 0))" }
            lines.append("Лимиты на месяц: " + parts.joined(separator: "; ") + ".")
        }
        if let snap = try? snapshot(state, today: today) {
            lines.append("")
            if let onAccounts = snap.onAccountsMinor { lines.append("На счетах: \(money(onAccounts)) (на \(snap.asOf ?? today)).") }
            let outside = snap.setAside.outsideMinor
            let outsideNote = outside > 0 ? ", из них \(money(outside)) вне счетов (наличные, вклад)" : ""
            lines.append("Отложено: \(money(snap.setAside.totalMinor))\(outsideNote). Откладываю \(state.budget?.savePercent ?? defaultSavePercent)% от каждого дохода.")
            if let free = snap.freeMinor, let perDay = snap.perDayMinor {
                lines.append("Свободно: \(money(free)), до конца месяца платежей на \(money(snap.unpaidPaymentsMinor)), в день выходит \(money(perDay)).")
            }
        }
        let found = hints(state, today: today)
        if !found.isEmpty {
            lines.append("")
            lines.append("Что заметило приложение:")
            for h in found { lines.append("  - \(h.text)") }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Helpers

    /// Whole tenge with spaces between thousands: «12 400 ₸», «-3 000 ₸».
    public static func money(_ minor: Int64) -> String {
        let tenge = (abs(minor) + oneTenge / 2) / oneTenge
        var digits = String(tenge)
        var groups: [String] = []
        while digits.count > 3 {
            groups.insert(String(digits.suffix(3)), at: 0)
            digits.removeLast(3)
        }
        groups.insert(digits, at: 0)
        return (minor < 0 && tenge > 0 ? "-" : "") + groups.joined(separator: " ") + " ₸"
    }

    /// How banks show a person: «Иван И.», «Aigerim K», «Иванов А.А.», «А. Иванов», «ИП Сейткали», «ИВАНОВ АЛЕКСЕЙ»,
    /// «Айгерим Кайратовна». Such names never go into hints or the export.
    static func looksLikePerson(_ name: String) -> Bool {
        let text = name.trimmingCharacters(in: .whitespaces)
        let patterns = [
            // A name and one initial, or two initials with a dot between: «Apple TV» and «Beeline KZ» are not people.
            #"^[А-ЯЁӘҒҚҢӨҰҮҺІA-Z][а-яёәғқңөұүһіa-z]+\s+[А-ЯЁӘҒҚҢӨҰҮҺІA-Z](\.?|\.\s?[А-ЯЁӘҒҚҢӨҰҮҺІA-Z]\.?)$"#,
            #"^[А-ЯЁӘҒҚҢӨҰҮҺІA-Z]\.\s?([А-ЯЁӘҒҚҢӨҰҮҺІA-Z]\.\s?)?[А-ЯЁӘҒҚҢӨҰҮҺІA-Z][а-яёәғқңөұүһіa-z]+$"#,
            #"^(ИП|IP|И\.П\.)\s"#,
            // An all-caps Cyrillic pair or triple is a person unless it carries a company form or a shop word.
            #"^(?!.*\b(ТОО|АО|ОАО|ООО|ЗАО|ГКП|РГП|КГП|ОФ|ПК|АПТЕКА|МАГАЗИН|КАФЕ|ТАКСИ|ЯНДЕКС|РЕСТОРАН|САЛОН|МАРКЕТ|СУПЕРМАРКЕТ|ФИТНЕС|ЦЕНТР|АЗС|ДОСТАВКА|ПЛЮС|ШОП|КЛИНИКА|БАР)\b)[А-ЯЁӘҒҚҢӨҰҮҺІ]{2,}\s+[А-ЯЁӘҒҚҢӨҰҮҺІ]{2,}(\s+[А-ЯЁӘҒҚҢӨҰҮҺІ]{2,})?$"#,
            #"^[A-Z]{2,}\s+[A-Z]\.?$"#,
            #"^[А-ЯЁӘҒҚҢӨҰҮҺІ][а-яёәғқңөұүһі]+\s+[А-ЯЁӘҒҚҢӨҰҮҺІ][а-яёәғқңөұүһі]+(вич|вна|ична|улы|ұлы|кызы|қызы)$"#,
        ]
        return patterns.contains { text.range(of: $0, options: .regularExpression) != nil }
    }

    /// A merchant name fit for a hint or the export: nil for a person, card and account digits cut out.
    static func safeName(_ name: String) -> String? {
        guard !looksLikePerson(name) else { return nil }
        let cut = name
            .replacingOccurrences(of: #"[\d*][\d*\s-]{2,}[\d*]"#, with: "…", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        guard !cut.isEmpty, cut != "…" else { return nil }
        return cut
    }

    /// Refunds come as negative spending, so a list of single purchases also asks for an amount above zero.
    static func counted(_ state: FinanceState) -> [FinanceRecord] {
        state.records.filter { $0.excluded != true && ($0.kind == "income" || $0.kind == "expense") && $0.date != nil }
            .map(FinanceLedger.netted)
    }

    /// Everyday spending the limits watch: not the payments of the plan.
    static func flexibleExpenses(_ state: FinanceState, month: String, upTo today: String) -> [FinanceRecord] {
        counted(state).filter { $0.kind == "expense" && $0.obligationId == nil && monthOf($0.date) == month && ($0.date ?? "") <= today }
    }

    static func totalsByCategory(_ records: [FinanceRecord]) -> [String: Int64] {
        var out: [String: Int64] = [:]
        for r in records { out[r.category ?? "Без категории", default: 0] += r.amountMinor ?? 0 }
        return out
    }

    /// Whole calendar months from the analysis start up to, not including, the month of today.
    static func fullMonths(_ state: FinanceState, today: String) -> [String] {
        let start = analysisStart(state)
        var month = start.hasSuffix("-01") ? monthOf(start) : nextMonth(monthOf(start))
        let current = String(today.prefix(7))
        var out: [String] = []
        while month < current && out.count < 120 {
            out.append(month)
            month = nextMonth(month)
        }
        return out
    }

    static func monthOf(_ date: String?) -> String { String((date ?? "").prefix(7)) }

    static func nextMonth(_ month: String) -> String {
        guard let year = Int(month.prefix(4)), let m = Int(month.suffix(2)) else { return month }
        return m == 12 ? String(format: "%04d-01", year + 1) : String(format: "%04d-%02d", year, m + 1)
    }

    /// Days passed in the month by today (all of them for a past month, none for a future one) and its length.
    static func dayInfo(_ month: String, today: String) -> (elapsed: Int, total: Int)? {
        guard isValidMonthString(month), let year = Int(month.prefix(4)), let m = Int(month.suffix(2)) else { return nil }
        let total = getDaysInMonth(year: year, month: m)
        let current = String(today.prefix(7))
        if month < current { return (total, total) }
        if month > current { return (0, total) }
        guard let day = Int(today.suffix(2)) else { return nil }
        return (min(day, total), total)
    }

    static func daysBetween(_ from: String, _ to: String) -> Int? {
        guard let a = parseYmd(from), let b = parseYmd(to) else { return nil }
        return daysSinceEpoch(year: b.year, month: b.month, day: b.day) - daysSinceEpoch(year: a.year, month: a.month, day: a.day)
    }

    /// Word stems of a plan title, so «Аренда» finds «аренду» and «Связь» finds «Связь и интернет».
    static func stems(_ title: String) -> [String] {
        let words: [Substring] = title.lowercased().split(whereSeparator: { (c: Character) -> Bool in
            !c.isLetter && !c.isNumber
        })
        var out: [String] = []
        for word in words where word.count >= 4 {
            let keep: Int = max(4, word.count - 2)
            out.append(String(word.prefix(keep)))
        }
        return out
    }

    static func importsById(_ state: FinanceState) -> [String: FinanceImport] {
        Dictionary((state.imports ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
}

// MARK: - Hand-entered records

extension FinanceBudgeting {
    /// Everything the owner typed or dictated, the last added first. Statement operations, the statement balance
    /// and reconciliations have their own places and are left out.
    public static func manualEntries(_ state: FinanceState) -> [FinanceRecord] {
        state.records.filter { r in
            r.importId == nil
                && r.id != StatementImport.balanceRecordId
                && !r.id.hasPrefix("adj-")
                && !(r.kind == "balance" && r.title == reconcileTitle)
        }.reversed()
    }

    /// A change to a hand-entered record. Spending and income can swap; other kinds keep theirs.
    public struct ManualEdit: Equatable {
        public var kind: String
        public var title: String
        public var amountMinor: Int64
        public var date: String?
        public var category: String?
        public var frequency: String?
        public var note: String
        /// Income, expense and balance only; nil keeps the record as it is.
        public var excluded: Bool?

        public init(kind: String, title: String, amountMinor: Int64, date: String? = nil, category: String? = nil, frequency: String? = nil, note: String = "", excluded: Bool? = nil) {
            self.kind = kind
            self.title = title
            self.amountMinor = amountMinor
            self.date = date
            self.category = category
            self.frequency = frequency
            self.note = note
            self.excluded = excluded
        }
    }

    public static func editManual(_ state: FinanceState, id: String, _ edit: ManualEdit) throws -> FinanceState {
        var next = try validateFinance(state)
        guard let index = next.records.firstIndex(where: { $0.id == id }), next.records[index].importId == nil else {
            throw FinanceError.invalidDraft("Запись не найдена.")
        }
        var r = next.records[index]
        let title = edit.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw FinanceError.invalidDraft("Введите название.") }
        let flows: Set<String> = ["income", "expense"]
        let kind = flows.contains(r.kind) && flows.contains(edit.kind) ? edit.kind : r.kind
        guard isValidMoney(edit.amountMinor, allowZero: kind == "balance") else {
            throw FinanceError.invalidDraft(kind == "balance" ? "Введите сумму числом." : "Введите сумму больше нуля.")
        }
        switch kind {
        case "balance", "income", "expense":
            guard let date = edit.date, isValidDateString(date) else { throw FinanceError.invalidDraft("Неверная дата.") }
            r.date = date
        case "obligation", "planned_income":
            if let frequency = edit.frequency {
                guard FinanceConstants.allowedFrequencies.contains(frequency) else { throw FinanceError.invalidDraft("Выберите, как часто.") }
                r.frequency = frequency
            }
        case "goal":
            let saved = r.savedMinor ?? 0
            guard edit.amountMinor >= saved else {
                throw FinanceError.invalidDraft("Цель не может быть меньше уже отложенного: \(money(saved)).")
            }
        default:
            break
        }
        r.kind = kind
        r.title = String(title.prefix(FinanceConstants.maxTitleLen))
        r.amountMinor = edit.amountMinor
        if flows.contains(kind) {
            let category = edit.category?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            r.category = category.isEmpty ? (r.category ?? "Без категории") : category
        }
        // Only spending can pay a planned payment; income turned from spending unmarks it.
        if kind != "expense" { r.obligationId = nil }
        let note = edit.note.trimmingCharacters(in: .whitespacesAndNewlines)
        r.note = note.isEmpty ? nil : note
        if let excluded = edit.excluded, ["income", "expense", "balance"].contains(kind) {
            r.excluded = excluded ? true : nil
            if !excluded { r.pairedWith = nil }
        }
        next.records[index] = r
        if next.ledger != nil { FinanceLedger.link(&next) }
        return try validateFinance(next)
    }
}
