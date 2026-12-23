import Foundation

/// An answer in the mascot's sheet.
struct HelpAnswer: Equatable {
    var text: String
    var lines: [String] = []
    /// Counted from the person's own data on the phone, nothing was sent.
    var onPhone = false
    /// Ready replies to it.
    var choices: [String] = []
    /// The papers behind an advice about training.
    var sources: [MascotSource] = []
    /// The exercises it speaks of: how to do them.
    var exercises: [MascotReply.Exercise] = []
    var disputed: String?
}

/// Questions to the mascot. Sums, plans and workouts are counted here by `AskEngine`; anything else goes to the server
/// (cloud/mascot-agent.mjs), which answers from its help pages and its base about training, or offers a card.
enum AppHelp {
    static let maxLength = 1000

    /// The section's name on the server.
    static func page(_ tab: MainTab) -> String {
        switch tab {
        case .today: return "today"
        case .plans: return "plans"
        case .notes: return "notes"
        case .money: return "money"
        case .workout: return "training"
        }
    }

    /// Ready questions beside the mascot, about the screen the person is on.
    static func suggestions(_ tab: MainTab) -> [String] {
        switch tab {
        case .today: return ["Напомни о встрече завтра в 9", "Что у меня завтра?", "Что за кольца сверху?"]
        case .plans: return ["Создай привычку читать", "Поставь цель на месяц", "Как поставить будильник?"]
        case .notes: return ["Составь список покупок", "Как закрепить заметку?", "Как вернуть удалённую заметку?"]
        case .money: return ["Что такое «Свободно»?", "Как отложить деньги?", "Как назвать счёт?"]
        case .workout: return ["Собери мне программу", "Какие мышцы отстают?", "Чем накачать грудь?"]
        }
    }

    /// The answer about one's own numbers and plans, without the network. Nil: this is for the server.
    static func onPhone(_ text: String, data: () -> AskData) -> HelpAnswer? {
        guard !isRequest(text), let query = AskParser.parse(text) else { return nil }
        let own = AskEngine.answer(query, data: data())
        return HelpAnswer(text: own.text, lines: own.lines, onPhone: true)
    }

    private static let requests: Set<String> = [
        "создай", "создать", "создайте", "сделай", "сделать", "добавь", "добавить", "запиши", "записать", "заведи", "завести",
        "поставь", "поставить", "напомни", "напомнить", "напоминай", "перенеси", "перенести", "сдвинь", "сдвинуть", "передвинь",
        "измени", "изменить", "поменяй", "поменять", "замени", "заменить", "удали", "удалить", "убери", "убрать", "собери", "собрать",
        "составь", "составить", "запланируй", "запланировать", "отмени", "отменить", "переименуй", "назначь", "назначить",
    ]

    /// «Создай план на завтра» asks for a card, not for tomorrow's plans.
    static func isRequest(_ text: String) -> Bool {
        AskParser.normalize(text).split(separator: " ").contains { requests.contains(String($0)) }
    }

    static func failure(_ error: Error) -> String {
        switch error {
        case APIError.unauthorized: return "Чтобы говорить с маскотом, войдите в аккаунт."
        case APIError.server(429, let message): return message
        case APIError.transport: return "Нет связи. Без интернета отвечаю только про ваши траты, планы и тренировки."
        default: return "Сейчас ответить не получается. Попробуйте чуть позже."
        }
    }
}
