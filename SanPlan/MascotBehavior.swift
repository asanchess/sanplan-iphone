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
    static func of(_ tab: MainTab) -> [String] {
        switch tab {
        case .today: return ["today.next", "today.hero"]
        case .plans: return ["plans.composer", "plans.days"]
        case .workout: return ["workout.hero", "workout.plan"]
        case .money: return ["money.canSpend", "money.composer"]
        case .notes: return ["notes.pinned", "notes.capture"]
        }
    }

    /// Buttons and inputs the mascot must never stand over.
    static let keepClear = ["header.title", "header.help", "header.progress", "header.profile", "shell.capture",
                            "plans.composer", "money.composer", "notes.capture", "notes.search"]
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
            .planDone: ["Миссия выполнена.", "Есть. Идём дальше.", "Свиток закрыт."],
            .workoutDone: ["Тренировка пройдена.", "Хорошая выдержка.", "На сегодня достаточно."],
            .limitKept: ["Вчера лимит удержан.", "Расходы под контролем."],
            .streakWeek: ["Ещё неделя. Держим строй.", "Серия крепнет."],
        ],
        "luffy": [
            .planDone: ["Есть, капитан! Готово.", "Ещё остров позади.", "Взяли на абордаж."],
            .workoutDone: ["Вот это шторм! Отдыхай.", "Палуба отдраена. Привал.", "Силища! Пора поесть."],
            .limitKept: ["Сундук цел со вчера.", "Вчера без пробоин."],
            .streakWeek: ["Ещё неделя на плаву!", "Попутный ветер, неделя есть."],
        ],
        "ichigo": [
            .planDone: ["Готово. Неплохо.", "Одной проблемой меньше.", "Закрыл. Следующая."],
            .workoutDone: ["Живой? Значит, норм.", "Отработал. Отдыхай.", "Не зря потел."],
            .limitKept: ["Вчера не растратился.", "Кошелёк выжил."],
            .streakWeek: ["Неделя есть. Не расслабляйся.", "Всё ещё держишься. Хм."],
        ],
        "tanjiro": [
            .planDone: ["Получилось! Молодец.", "Сделано. Я рядом.", "Ещё одно дело позади."],
            .workoutDone: ["Отдышись и выпей воды.", "Тяжело было? Отдохни.", "Тренировка есть. Береги себя."],
            .limitKept: ["Вчера уложились. Спасибо.", "Вчера всё в пределах."],
            .streakWeek: ["Ещё неделя! Я рад.", "Шаг за шагом, неделя есть."],
        ],
    ]
}
