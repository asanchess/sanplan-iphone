import AppIntents
import Foundation

/// The Shortcuts action for the Wallet automation («When I tap» a card). It runs without opening A-san and only leaves
/// the payment in a folder on the phone; money takes it in the next time A-san is open (BankFeed.swift).
/// Setup for the owner: docs/finance/BANK-AUTO-IMPORT.md.
struct RecordWalletPaymentIntent: AppIntent {
    static var title: LocalizedStringResource = "Записать покупку из Wallet"
    static var description = IntentDescription("Для автоматизации «Wallet» в «Командах»: сумма, магазин и карта оплаты попадут в «Деньги».")
    static var openAppWhenRun = false

    @Parameter(title: "Сумма") var amount: String
    @Parameter(title: "Магазин") var merchant: String?
    @Parameter(title: "Карта") var card: String?

    func perform() async throws -> some IntentResult {
        if BankFeed.isForeignCurrency(amount) { throw BankFeed.TapError.currency }
        guard BankFeed.amountMinor(amount) != nil else { throw BankFeed.TapError.amount }
        let tap = BankFeed.Tap(amount: amount, merchant: merchant ?? "", card: card ?? "", time: BankFeed.localTime(Date()))
        try BankFeedInbox.standard().add(tap)
        return .result()
    }
}
