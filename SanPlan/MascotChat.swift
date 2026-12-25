import SwiftUI

/// The talk in the mascot's sheet: it lives while the sheet is open and is kept nowhere. The server gets the talk, the
/// open cards and the person's things without money (`MascotRequest`); what the phone counts itself is not in it.
@MainActor
final class MascotChat: ObservableObject {
    /// A card on the screen, with what the owner has changed in it.
    struct Item: Identifiable {
        let id = UUID()
        /// The id of the record a new card becomes.
        let recordID = UUID().uuidString
        var card: MascotCard
        /// The papers behind an advice about training.
        var sources: [MascotSource] = []
        /// Only when the owner has picked one; otherwise the first of the card's own.
        var icon: IconChoice?
        var isSaving = false
        var error: String?
        /// Refused because of another event at that time; the next tap saves it anyway.
        var overlaps = false

        /// Whose picture the owner chooses on the card.
        var owner: IconOwner? {
            switch card {
            case .plan: return .plan(recordID)
            case .habit: return .habit(recordID)
            case .goal: return .goal(recordID)
            default: return nil
            }
        }
    }

    /// «План создан», with «Отменить».
    struct Done: Identifiable {
        let id = UUID()
        let saved: MascotSaved
        var isUndoing = false
        var error: String?
    }

    @Published private(set) var question: String?
    /// Nil while the answer is on its way.
    @Published private(set) var answer: HelpAnswer?
    @Published private(set) var items: [Item] = []
    @Published private(set) var done: [Done] = []

    let tab: MainTab
    let stores: MascotStores
    private let client: APIClient
    private(set) var log: [MascotRequest.Message] = []

    init(tab: MainTab, stores: MascotStores, client: APIClient = APIClient()) {
        self.tab = tab
        self.stores = stores
        self.client = client
    }

    var isWaiting: Bool { question != nil && answer == nil }
    var isBusy: Bool { isWaiting || items.contains(where: \.isSaving) }

    // MARK: Questions and answers

    func send(_ text: String) async {
        let text = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AppHelp.maxLength))
        guard !text.isEmpty, !isBusy else { return }
        question = text
        answer = nil
        if !items.contains(where: { $0.card.isDraft }), let own = AppHelp.onPhone(text, data: stores.ask) {
            items = []
            answer = own
            return
        }
        log.append(.init(role: "user", text: text))
        do {
            let reply = try await ask(text)
            let lost = take(reply.cards, sources: reply.sources)
            // The papers are shown once: on the card they are about, or under the words.
            let sources = items.contains { !$0.sources.isEmpty } ? [] : reply.sources
            var found = HelpAnswer(text: reply.text, choices: reply.choices, sources: sources, exercises: reply.exercises, disputed: reply.disputed)
            if items.isEmpty, lost || reply.lostCards { found = HelpAnswer(text: "Не получилось собрать карточку. Попробуйте сказать иначе.") }
            log.append(.init(role: "mascot", text: String(found.text.prefix(2000))))
            answer = found
        } catch {
            log.removeLast() // unanswered: the next question does not drag it along
            answer = HelpAnswer(text: AppHelp.failure(error))
        }
    }

    private func ask(_ text: String) async throws -> MascotReply {
        #if DEBUG
        // The cloud pictures and the interface tests have no account to ask with.
        if ScreenshotRoute.demoData { return try MascotDemo.reply(text, stores: stores) }
        #endif
        return try await client.post(path: "/api/mascot/chat", body: MascotRequest(messages: messages, screen: AppHelp.page(tab), stores: stores))
    }

    /// The talk with the open cards as they are now: «нет, в 12» is about them.
    var messages: [MascotRequest.Message] {
        var all = log
        var open = items.map(\.card)
        // The server takes 12 000 characters of cards.
        while let data = try? JSONEncoder().encode(open), String(decoding: data, as: UTF8.self).utf16.count > 12_000 { open.removeLast() }
        if !open.isEmpty, let last = all.lastIndex(where: { $0.role == "mascot" }) { all[last].cards = open }
        return all
    }

    /// Puts the new cards on the screen. A corrected card stays the same card; the other open ones stay too.
    /// True: some could not be shown.
    private func take(_ cards: [MascotCard], sources: [MascotSource]) -> Bool {
        var open = items.filter { $0.card.isDraft }
        var next: [Item] = []
        for raw in cards {
            var card = raw
            let index = open.firstIndex { card.corrects($0.card) }
            // «Нет, в 12» says nothing about the reminders chosen on the card.
            if case .plan(var new) = card, new.reminders == nil, let index, case .plan(let old) = open[index].card, old.time != nil {
                new.reminders = old.reminders
                card = .plan(new)
            }
            guard let checked = card.checked(by: stores) else { continue }
            var item = index.map { open.remove(at: $0) } ?? Item(card: checked)
            item.card = checked
            switch checked {
            case .exercise, .program, .balance: item.sources = sources
            default: break
            }
            item.error = nil
            item.overlaps = false
            next.append(item)
        }
        items = Array((next + open).prefix(6))
        return next.count < cards.count
    }

    // MARK: Cards

    /// The card under the owner's fingers. By id: a card may leave the list while its view still reads it.
    func binding<Fields>(_ id: Item.ID, _ fields: Fields, _ read: @escaping (MascotCard) -> Fields?, _ card: @escaping (Fields) -> MascotCard) -> Binding<Fields> {
        Binding {
            self.items.first { $0.id == id }.flatMap { read($0.card) } ?? fields
        } set: { fields in
            self.edit(id) {
                $0.card = card(fields)
                $0.error = nil
                $0.overlaps = false
            }
        }
    }

    func pick(_ icon: IconChoice?, for id: Item.ID) { edit(id) { $0.icon = icon } }

    /// «Все иконки» and the usual editors read the picture from the store: it is lent to them while they are open.
    func lend(_ icon: IconChoice?, of item: Item) {
        guard let owner = item.owner else { return }
        stores.icons.choose(icon, for: owner)
    }

    func takeBack(iconOf item: Item) {
        guard let owner = item.owner else { return }
        pick(stores.icons.choice(owner), for: item.id)
        stores.icons.choose(nil, for: owner)
    }

    private func edit(_ id: Item.ID, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
    }

    func save(_ id: Item.ID) async {
        await finish(id) { try await self.stores.save($0.card, icon: $0.icon, id: $0.recordID, force: $0.overlaps) }
    }

    func take(_ option: MascotCard.Swap.Option, for id: Item.ID) async {
        await finish(id) {
            guard case .swap(let swap) = $0.card else { throw MascotRefusal(text: MascotStores.failed) }
            return try self.stores.take(option, for: swap)
        }
    }

    private func finish(_ id: Item.ID, _ save: @MainActor (Item) async throws -> MascotSaved) async {
        guard !isWaiting, let item = items.first(where: { $0.id == id }), !item.isSaving else { return }
        edit(id) {
            $0.isSaving = true
            $0.error = nil
        }
        do {
            complete(id, try await save(item))
        } catch {
            let refusal = error as? MascotRefusal ?? MascotRefusal(text: MascotStores.failed)
            edit(id) {
                $0.isSaving = false
                $0.error = refusal.text
                $0.overlaps = refusal.overlaps
            }
        }
    }

    private func complete(_ id: Item.ID, _ saved: MascotSaved) {
        items.removeAll { $0.id == id }
        done = Array((done + [Done(saved: saved)]).suffix(3))
        remember("Сохранено: \(saved.text)")
        if items.isEmpty { answer = HelpAnswer(text: "Готово.") }
    }

    /// «Не создавать» and ✕.
    func close(_ id: Item.ID) {
        guard let item = items.first(where: { $0.id == id }), !item.isSaving else { return }
        items.removeAll { $0.id == id }
        if item.card.isDraft { remember("Карточка закрыта, ничего не сохранено") }
        if items.isEmpty { answer = HelpAnswer(text: item.card.isDraft ? "Хорошо, ничего не сохраняю." : "Хорошо.") }
    }

    /// The usual editor was open over the card with the same record: «Сохранить» there is «Создать» here.
    func returned(to id: Item.ID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        let record = item.recordID, stores = self.stores, owner = item.owner
        if stores.habits.habits.contains(where: { $0.id == record }) {
            complete(id, MascotSaved(text: "Привычка создана") {
                stores.habits.delete(id: record)
                if let owner { stores.icons.choose(nil, for: owner) }
                return nil
            })
        } else if stores.goals.goals.contains(where: { $0.id == record }) {
            complete(id, MascotSaved(text: "Цель создана") {
                stores.goals.delete(id: record)
                if let owner { stores.icons.choose(nil, for: owner) }
                return nil
            })
        } else {
            takeBack(iconOf: item)
        }
    }

    func undo(_ id: Done.ID) async {
        guard let index = done.firstIndex(where: { $0.id == id }), !done[index].isUndoing else { return }
        done[index].isUndoing = true
        let saved = done[index].saved
        let why = await saved.undo()
        guard let index = done.firstIndex(where: { $0.id == id }) else { return }
        if let why {
            done[index].isUndoing = false
            done[index].error = why
        } else {
            done.remove(at: index)
            remember("Отменено: \(saved.text)")
            if items.isEmpty, !isWaiting { answer = HelpAnswer(text: "Вернул всё как было.") }
        }
    }

    /// What has happened to the cards, for the next question.
    private func remember(_ event: String) {
        guard let last = log.lastIndex(where: { $0.role == "mascot" }) else { return }
        log[last].text = String(log[last].text.prefix(1800)) + " [\(event)]"
    }
}

extension MascotCard {
    /// Something to save. A list to choose from and the week's balance are only shown.
    var isDraft: Bool {
        switch self {
        case .balance, .choose: return false
        default: return true
        }
    }

    /// The same card after «нет, в 12». When in doubt it is another one: an extra card is closed with ✕, a lost one is lost.
    func corrects(_ old: MascotCard) -> Bool {
        switch (self, old) {
        case (.plan(let new), .plan(let old)): return new.title == old.title || (new.date == old.date && new.time == old.time)
        case (.habit(let new), .habit(let old)): return new.title == old.title || (new.days == old.days && new.timesPerWeek == old.timesPerWeek)
        case (.goal(let new), .goal(let old)): return new.title == old.title || (new.steps != nil && new.steps == old.steps)
        case (.exercise(let new), .exercise(let old)): return new.exercise == old.exercise
        case (.change(let new), .change(let old)): return new.record.id == old.record.id
        case (.delete(let new), .delete(let old)): return new.record.id == old.record.id
        case (.note, .note), (.program, .program), (.swap, .swap): return true
        default: return false
        }
    }
}
