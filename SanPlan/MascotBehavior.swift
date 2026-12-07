import SwiftUI

// How the walking mascot behaves (docs/design/MASCOT-ALIVE-BRIEF.md). Pure rules, so they can be tested;
// the movement itself is in MascotLayer.swift.

/// Walk frames follow the distance walked, not the clock: the feet do not slide while the walk speeds up and slows down.
enum MascotStride {
    /// Points of travel per frame; 12 frames make one two-step cycle of 60 points.
    static let pointsPerFrame: CGFloat = 5

    static func frame(distance: CGFloat) -> Int {
        Int(max(distance, 0) / pointsPerFrame) % MascotFrames.walkCount + 1
    }
}

/// Which elements a hint is about: the `tourTarget` ids of a tab, the first one on screen wins.
enum MascotTargets {
    /// The elements a line is about, by what it says; none means the hero speaks where it stands.
    static func of(line: String, tab: MainTab) -> [String] {
        // A quoted title is the person's own words: it must not decide where to walk.
        let text = line.lowercased().replacingOccurrences(of: "«[^»]*»", with: "«»", options: .regularExpression)
        func says(_ words: String...) -> Bool { words.contains { text.contains($0) } }
        let plans = tab == .today ? ["today.next"] : tab == .plans ? ["plans.composer", "plans.days"] : []
        // These two open with the plan's own title, which may hold any word.
        if text.hasPrefix("дальше") || text.hasPrefix("через ") { return plans }
        if says("заметка закреплена") { return tab == .notes ? ["notes.pinned", "notes.capture"] : [] }
        if says("серия «", "привычк") { return tab == .today ? ["today.habits"] : [] }
        if says("потрат", "лимит", "сегодня можно") {
            return tab == .money ? ["money.canSpend"] : tab == .today ? ["today.rings"] : []
        }
        if says("тренировк", "подход", "следующий:") {
            return tab == .workout ? ["workout.hero", "workout.plan"] : tab == .today ? ["today.hero"] : []
        }
        if says("план") { return plans }
        if says("заметк", "закреп") { return tab == .notes ? ["notes.pinned", "notes.capture"] : [] }
        return []
    }

    /// Buttons and inputs the mascot must never stand over.
    static let keepClear = ["header.title", "header.help", "header.progress", "header.profile", "shell.capture",
                            "plans.composer", "money.composer", "notes.capture", "notes.search",
                            // The card's own button and the rows of switches above the cards.
                            "today.heroButton", "today.rings", "workout.sections", "money.sections", "money.statements",
                            "plans.sections", "plans.days", "plans.modes", "workout.primary"]
}

/// Where the mascot stands next to an element without covering buttons: on its top edge, else under it.
enum MascotPerch {
    static func spot(target: CGRect, size: CGSize, bounds: CGRect, avoid: [CGRect]) -> CGPoint? {
        // The feet overlap the element by a few points, so it reads as standing on it.
        let overlap: CGFloat = 8
        let xs = [target.maxX - size.width - 8, target.minX + 8]
        let ys = [target.minY - size.height + overlap, target.maxY - overlap]
        for y in ys {
            for x in xs {
                let body = CGRect(origin: CGPoint(x: x, y: y), size: size)
                guard bounds.contains(body) else { continue }
                let core = body.insetBy(dx: 4, dy: overlap + 1)
                if avoid.contains(where: { $0.intersects(core) }) { continue }
                return body.origin
            }
        }
        return nil
    }
}

/// «5 591 ₸» stays on one line in the bubble: the spaces inside an amount do not break.
enum MascotText {
    static func unbroken(_ text: String) -> String {
        text.replacingOccurrences(of: "(?<=[0-9]) (?=[0-9₸])", with: "\u{00a0}", options: .regularExpression)
    }
}

/// One greeting a day, with a yawn, the first time the app is open in the morning.
enum MascotMorning {
    static let key = "mascot.morning.day"

    static func due(hour: Int, today: String, last: String?) -> Bool {
        (7..<11).contains(hour) && last != today
    }
}

/// How the mascot talks: in the worn skin's character, or plainly when «Нейтральный тон» is on.
/// No anime quotes; skins without their own line for an event use the common ones.
enum MascotVoice {
    static let neutralKey = "mascot.neutral"
    static let neutral = "neutral"

    static func current(skin: String, defaults: UserDefaults = .standard) -> String {
        defaults.bool(forKey: neutralKey) ? neutral : skin
    }

    static func pool(_ event: MascotEvent, voice: String) -> [String] {
        if voice == neutral { return neutralLines(event) }
        return skinLines[voice]?[event] ?? event.lines
    }

    /// A reminder in the skin's manner: a short opener of its own, the facts unchanged.
    static func framed(_ line: String, voice: String) -> String {
        let openers = ["naruto": "Доклад.", "luffy": "Капитан!", "ichigo": "Короче.", "tanjiro": "Смотри-ка."]
        guard let opener = openers[voice] else { return line }
        return "\(opener) \(line)"
    }

    static func greeting(voice: String) -> String {
        switch voice {
        case neutral: return "Доброе утро."
        case "naruto": return "Утро. Начнём по порядку."
        case "luffy": return "Подъём! Курс на новый день."
        case "ichigo": return "Утро. Только не шуми."
        case "tanjiro": return "Доброе утро! Как спалось?"
        default: return "Утро. Я почти проснулся."
        }
    }

    private static func neutralLines(_ event: MascotEvent) -> [String] {
        switch event {
        case .planDone: return ["Задача выполнена.", "Отмечено."]
        case .setDone: return ["Подход записан.", "Отмечено."]
        case .workoutDone: return ["Тренировка записана.", "Тренировка завершена."]
        case .limitKept: return ["Вчера без перерасхода.", "Лимит вчера выдержан."]
        case .planAdded: return ["Добавлено в список.", "План записан."]
        case .expense: return ["Трата записана.", "Расход учтён."]
        case .bigExpense: return ["Крупная трата записана.", "Это крупный расход."]
        case .noteSaved: return ["Заметка сохранена.", "Сохранено."]
        case .habitChecked: return ["Привычка отмечена.", "Отмечено."]
        case .envelopeEnough: return ["В конверте хватает.", "Сумма набрана."]
        case .envelopeBought: return ["Покупка отмечена.", "Отмечено: куплено."]
        case .streakWeek: return ["Неделя засчитана.", "Ещё одна неделя в серии."]
        }
    }

    private static let skinLines: [String: [MascotEvent: [String]]] = [
        "naruto": [
            .setDone: ["Подход есть.", "Ещё один в запас."],
            .planAdded: ["Новая миссия принята.", "Записал в свиток."],
            .expense: ["Расход отмечен.", "Монеты посчитаны."],
            .bigExpense: ["Серьёзная трата.", "Такое планируют заранее."],
            .noteSaved: ["В свиток записано.", "Сохранил."],
            .habitChecked: ["Тренировка воли есть.", "Ещё день в строю."],
            .envelopeEnough: ["Запас собран.", "Хватает. Цель близко."],
            .envelopeBought: ["Добыча получена.", "Цель взята."],
            .planDone: ["Миссия выполнена.", "Есть. Идём дальше.", "Свиток закрыт."],
            .workoutDone: ["Тренировка пройдена.", "Хорошая выдержка.", "На сегодня достаточно."],
            .limitKept: ["Вчера лимит удержан.", "Расходы под контролем."],
            .streakWeek: ["Ещё неделя. Держим строй.", "Серия крепнет."],
        ],
        "luffy": [
            .setDone: ["Ещё подход! Йо-хо!", "Жми, не бросай."],
            .planAdded: ["Новый курс на карте!", "Записал в судовой журнал."],
            .expense: ["Монеты за борт. Учтено.", "Записал расход, капитан."],
            .bigExpense: ["Ого, полсундука!", "Крупная пробоина в казне."],
            .noteSaved: ["В журнал записано!", "Сохранил, не утонет."],
            .habitChecked: ["Так держать курс!", "Привычка на борту."],
            .envelopeEnough: ["Сундук полон!", "Золота хватает!"],
            .envelopeBought: ["Сокровище наше!", "Купили! Ура!"],
            .planDone: ["Есть, капитан! Готово.", "Ещё остров позади.", "Взяли на абордаж."],
            .workoutDone: ["Вот это шторм! Отдыхай.", "Палуба отдраена. Привал.", "Силища! Пора поесть."],
            .limitKept: ["Сундук цел со вчера.", "Вчера без пробоин."],
            .streakWeek: ["Ещё неделя на плаву!", "Попутный ветер, неделя есть."],
        ],
        "ichigo": [
            .setDone: ["Ещё подход. Давай.", "Засчитано."],
            .planAdded: ["Записал. Не забудь.", "Ещё забота. Ладно."],
            .expense: ["Потратил. Записано.", "Учёл."],
            .bigExpense: ["Это было дорого.", "Ничего себе сумма."],
            .noteSaved: ["Записано.", "Не потеряется."],
            .habitChecked: ["Отметил. Продолжай.", "Нормально."],
            .envelopeEnough: ["Накопил. Неплохо.", "Хватает."],
            .envelopeBought: ["Купил-таки.", "Ну, поздравляю."],
            .planDone: ["Готово. Неплохо.", "Одной проблемой меньше.", "Закрыл. Следующая."],
            .workoutDone: ["Живой? Значит, норм.", "Отработал. Отдыхай.", "Не зря потел."],
            .limitKept: ["Вчера не растратился.", "Кошелёк выжил."],
            .streakWeek: ["Неделя есть. Не расслабляйся.", "Всё ещё держишься. Хм."],
        ],
        "tanjiro": [
            .setDone: ["Ещё подход, держись!", "Дыши ровно. Засчитано."],
            .planAdded: ["Записал, вместе справимся.", "Добавил в список."],
            .expense: ["Записал трату.", "Учёл, не переживай."],
            .bigExpense: ["Крупная трата. Всё в порядке?", "Сумма большая, я записал."],
            .noteSaved: ["Сохранил бережно.", "Записано."],
            .habitChecked: ["Молодец, что не бросаешь.", "Отметил привычку."],
            .envelopeEnough: ["Накопилось! Я рад.", "Теперь хватает."],
            .envelopeBought: ["Поздравляю с покупкой!", "Ты это заслужил."],
            .planDone: ["Получилось! Молодец.", "Сделано. Я рядом.", "Ещё одно дело позади."],
            .workoutDone: ["Отдышись и выпей воды.", "Тяжело было? Отдохни.", "Тренировка есть. Береги себя."],
            .limitKept: ["Вчера уложились. Спасибо.", "Вчера всё в пределах."],
            .streakWeek: ["Ещё неделя! Я рад.", "Шаг за шагом, неделя есть."],
        ],
    ]
}
