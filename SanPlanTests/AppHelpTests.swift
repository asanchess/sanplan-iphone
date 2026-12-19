import XCTest
@testable import SanPlan

/// What a question to the mascot may take with it out of the phone, and what the phone answers itself.
final class AppHelpTests: XCTestCase {
    private var sent: [String: String] = [:]
    private var path = ""

    override func tearDown() {
        MockURLProtocol.requestHandler = nil
        super.tearDown()
    }

    private func client(status: Int = 200, reply: String = #"{"answer":"Откройте «Сводку».","kind":"help"}"#) -> APIClient {
        MockURLProtocol.requestHandler = { [self] request in
            path = request.url!.path
            let body: Data? = request.httpBody ?? request.httpBodyStream.map { stream in
                stream.open()
                defer { stream.close() }
                var data = Data()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while stream.hasBytesAvailable {
                    let count = stream.read(&buffer, maxLength: buffer.count)
                    if count <= 0 { break }
                    data.append(buffer, count: count)
                }
                return data
            }
            sent = try JSONDecoder().decode([String: String].self, from: body ?? Data())
            return (HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, Data(reply.utf8))
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return APIClient(session: URLSession(configuration: configuration))
    }

    /// The same cases as test/mascot-ai.test.mjs: the phone and the server close the same things.
    func testPrivateNumbersAndAddressesAreClosed() {
        for (raw, out) in [
            ("карта 4400 4301 1234 5678 не видна", "карта [число] не видна"),
            ("звоните +7 (701) 123-45-67", "звоните [число]"),
            ("почему 150 000 ₸ не в Свободно", "почему [число] ₸ не в Свободно"),
            ("почему 150\u{00A0}000 ₸ не в Свободно", "почему [число] ₸ не в Свободно"),
            ("пишу с a.b@mail.kz вам", "пишу с [почта] вам"),
            ("открой https://x.io/a?b=1 тут", "открой [ссылка] тут"),
            ("счёт KZ86125KZT5004100100 пуст", "счёт [скрыто] пуст"),
            ("кофе 1200 и вода 8 стаканов", "кофе 1200 и вода 8 стаканов")
        ] {
            XCTAssertEqual(AppHelp.mask(raw), out)
        }
    }

    func testOnlyTheMaskedQuestionAndTheScreenAreSent() async {
        let data = AskData(today: "2026-11-12", plans: [PlanItem(id: "p", kind: "task", title: "Секретный план", date: "2026-11-12")])
        let answer = await AppHelp.answer("Почему 987 654 ₸ не в «Свободно»?", tab: .money, data: data, client: client())
        XCTAssertEqual(answer, HelpAnswer(text: "Откройте «Сводку»."))
        XCTAssertEqual(path, "/api/mascot/ask")
        XCTAssertEqual(sent, ["question": "Почему [число] ₸ не в «Свободно»?", "screen": "money"])
    }

    func testOwnDataIsAnsweredOnThePhone() async {
        MockURLProtocol.requestHandler = { _ in
            XCTFail("A question about the person's data was sent")
            throw URLError(.badURL)
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        let offline = APIClient(session: URLSession(configuration: configuration))
        for question in ["Что у меня завтра?", "Сколько я потратил на еду в этом месяце?", "Сколько у меня денег?", "Сколько тренировок на этой неделе?"] {
            let answer = await AppHelp.answer(question, tab: .today, data: AskData(today: "2026-11-12"), client: offline)
            XCTAssertTrue(answer.onPhone, question)
        }
    }

    func testFailuresAreSaidPlainly() async {
        let data = AskData(today: "2026-11-12")
        let limit = await AppHelp.answer("Как назвать счёт?", tab: .money, data: data, client: client(status: 429, reply: #"{"message":"На сегодня хватит."}"#))
        XCTAssertEqual(limit.text, "На сегодня хватит.")
        // A server without the new address yet.
        let old = await AppHelp.answer("Как назвать счёт?", tab: .money, data: data, client: client(status: 404, reply: #"{"message":"Страница не найдена."}"#))
        XCTAssertEqual(old.text, "Сейчас ответить не получается. Попробуйте чуть позже.")
        let out = await AppHelp.answer("Как назвать счёт?", tab: .money, data: data, client: client(status: 401, reply: "{}"))
        XCTAssertTrue(out.text.contains("войдите"))
    }

    func testEverySectionHasItsReadyQuestions() {
        for tab in MainTab.allCases {
            XCTAssertEqual(Set(AppHelp.suggestions(tab)).count, 3, tab.title)
            XCTAssertTrue(AppHelp.suggestions(tab).allSatisfy { $0.count <= 40 }, tab.title)
        }
    }
}
