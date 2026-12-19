import Foundation

/// An answer in the mascot's sheet.
struct HelpAnswer: Equatable {
    var text: String
    var lines: [String] = []
    /// Counted from the person's own data on the phone, nothing was sent.
    var onPhone = false
}

/// Questions to the mascot. Sums, plans and workouts are counted here by `AskEngine`; a question about the app itself goes
/// to the server (cloud/mascot-ai.mjs), which answers from its help pages. The phone holds no key and adds no data of its own.
enum AppHelp {
    static let maxLength = 300

    /// Sums, cards, phones, mail, links and long codes are closed before the question leaves; the server does it once more.
    static func mask(_ text: String) -> String {
        [(#"\S+@\S+"#, "[почта]"),
         (#"(?i)(https?://|www\.)\S+"#, "[ссылка]"),
         (#"[A-Za-z0-9_-]{16,}"#, "[скрыто]"),
         (#"\+?\d(?:[\s().-]{0,2}\d){4,}"#, "[число]")]
            .reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
    }

    private struct Question: Encodable { let question: String, screen: String }
    private struct Reply: Decodable { let answer: String }

    /// The help page's name on the server.
    static func page(_ tab: MainTab) -> String {
        switch tab {
        case .today: return "today"
        case .plans: return "plans"
        case .notes: return "notes"
        case .money: return "money"
        case .workout: return "training"
        }
    }

    /// Ready questions under the field, about the screen the person is on.
    static func suggestions(_ tab: MainTab) -> [String] {
        switch tab {
        case .today: return ["Что за кольца сверху?", "Как отметить дело?", "Что у меня завтра?"]
        case .plans: return ["Как поставить будильник?", "Как добавить привычку?", "Как подключить Google Календарь?"]
        case .notes: return ["Как закрепить заметку?", "Как сделать карточки мельче?", "Как вернуть удалённую заметку?"]
        case .money: return ["Что такое «Свободно»?", "Как отложить деньги?", "Как назвать счёт?"]
        case .workout: return ["Как пропустить отдых?", "Как изменить программу?", "Сколько тренировок на этой неделе?"]
        }
    }

    static func answer(_ text: String, tab: MainTab, data: AskData, client: APIClient = APIClient()) async -> HelpAnswer {
        if let query = AskParser.parse(text) {
            let own = AskEngine.answer(query, data: data)
            return HelpAnswer(text: own.text, lines: own.lines, onPhone: true)
        }
        // The cloud pictures and the interface tests have no account to ask with.
        if ScreenshotRoute.demoData { return HelpAnswer(text: "Нажмите на плитку счёта в «Сводке»: откроются название, тег и остаток.") }
        do {
            let reply: Reply = try await client.post(path: "/api/mascot/ask", body: Question(question: mask(String(text.prefix(maxLength))), screen: page(tab)))
            return HelpAnswer(text: reply.answer)
        } catch APIError.unauthorized {
            return HelpAnswer(text: "Чтобы спрашивать о приложении, войдите в аккаунт.")
        } catch APIError.server(429, let message) {
            return HelpAnswer(text: message)
        } catch APIError.transport {
            return HelpAnswer(text: "Нет связи. Без интернета отвечаю только про ваши траты, планы и тренировки.")
        } catch {
            return HelpAnswer(text: "Сейчас ответить не получается. Попробуйте чуть позже.")
        }
    }
}
