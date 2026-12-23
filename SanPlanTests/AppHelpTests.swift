import XCTest
@testable import SanPlan

/// What the phone answers itself, and what it says when the mascot cannot.
final class AppHelpTests: XCTestCase {
    private func onPhone(_ text: String) -> HelpAnswer? { AppHelp.onPhone(text, data: { AskData(today: "2026-11-12") }) }

    func testOwnDataIsAnsweredOnThePhone() {
        for question in ["Что у меня завтра?", "Сколько я потратил на еду в этом месяце?", "Сколько у меня денег?", "Сколько тренировок на этой неделе?"] {
            XCTAssertEqual(onPhone(question)?.onPhone, true, question)
        }
    }

    func testRequestsAndQuestionsAboutTheAppAreForTheMascot() {
        for question in ["Создай план на завтра", "Запиши на сегодня: купить хлеб", "Как назвать счёт?", "Что такое «Свободно»?", "Чем накачать грудь?"] {
            XCTAssertNil(onPhone(question), question)
        }
    }

    func testFailuresAreSaidPlainly() {
        XCTAssertEqual(AppHelp.failure(APIError.server(status: 429, message: "На сегодня хватит.")), "На сегодня хватит.")
        // A server without the new address yet.
        XCTAssertEqual(AppHelp.failure(APIError.server(status: 404, message: "Страница не найдена.")), "Сейчас ответить не получается. Попробуйте чуть позже.")
        XCTAssertTrue(AppHelp.failure(APIError.unauthorized).contains("войдите"))
        XCTAssertTrue(AppHelp.failure(APIError.transport("")).contains("Нет связи"))
    }

    func testEverySectionHasItsReadyQuestions() {
        for tab in MainTab.allCases {
            XCTAssertEqual(Set(AppHelp.suggestions(tab)).count, 3, tab.title)
            XCTAssertTrue(AppHelp.suggestions(tab).allSatisfy { $0.count <= 40 }, tab.title)
        }
    }
}
