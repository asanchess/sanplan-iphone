import SwiftUI

/// Common gym and home exercises, grouped by the main muscle, for picking instead of typing.
public enum ExerciseLibrary {
    public struct Group: Identifiable, Equatable {
        public let id: String
        public let title: String
        public let exercises: [String]
    }

    public static let groups: [Group] = [
        Group(id: "chest", title: "Грудь", exercises: [
            "Жим штанги лёжа", "Жим гантелей лёжа", "Жим на наклонной скамье", "Жим гантелей на наклонной",
            "Разведение гантелей лёжа", "Сведение в кроссовере", "Отжимания", "Отжимания на брусьях", "Жим в тренажёре на грудь"
        ]),
        Group(id: "back", title: "Спина", exercises: [
            "Подтягивания", "Тяга верхнего блока", "Тяга штанги в наклоне", "Тяга гантели в наклоне",
            "Тяга горизонтального блока", "Становая тяга", "Гиперэкстензия", "Тяга Т-грифа", "Пуловер"
        ]),
        Group(id: "legs", title: "Ноги", exercises: [
            "Приседания со штангой", "Приседания", "Фронтальные приседания", "Жим ногами", "Выпады",
            "Болгарские сплит-приседания", "Румынская тяга", "Разгибание ног в тренажёре",
            "Сгибание ног в тренажёре", "Ягодичный мост", "Подъём на носки", "Зашагивания на платформу"
        ]),
        Group(id: "shoulders", title: "Плечи", exercises: [
            "Жим штанги стоя", "Жим гантелей сидя", "Махи гантелями в стороны", "Махи в наклоне",
            "Тяга штанги к подбородку", "Face pull", "Шраги"
        ]),
        Group(id: "arms", title: "Руки", exercises: [
            "Подъём штанги на бицепс", "Подъём гантелей на бицепс", "Молотки", "Концентрированный подъём",
            "Французский жим", "Разгибание на блоке", "Жим узким хватом", "Обратные отжимания от скамьи",
            "Сгибание запястий"
        ]),
        Group(id: "core", title: "Пресс и кор", exercises: [
            "Скручивания", "Подъём ног в висе", "Планка", "Боковая планка", "Русские скручивания",
            "Велосипед", "Ролик для пресса", "Мёртвый жук", "Обратные скручивания"
        ]),
        Group(id: "cardio", title: "Кардио и всё тело", exercises: [
            "Бег", "Ходьба", "Велотренажёр", "Гребной тренажёр",
            "Бёрпи", "Прыжки со скакалкой", "Махи гирей", "Трастеры", "Альпинист", "Прыжки на тумбу"
        ]),
    ]

    public static var allExercises: [String] {
        groups.flatMap(\.exercises)
    }

    /// How an exercise is usually measured, told by its name; one's own names work too («Планка на локтях», «Бег в парке»).
    public static func kind(of name: String) -> ExerciseKind {
        let key = " " + normalize(name)
        if ["планк", "скакалк"].contains(where: { key.contains($0) }) { return .time }
        if [" бег", "ходьб", "велотренаж", "гребной"].contains(where: { key.contains($0) }) { return .cardio }
        return .repsWeight
    }

    /// The goal a timed exercise starts with, in seconds.
    public static func defaultTarget(_ kind: ExerciseKind) -> Int? {
        switch kind {
        case .repsWeight: return nil
        case .time: return SessionExercise.defaultTargetSec
        case .cardio: return 20 * 60
        }
    }

    /// Groups filtered by a search query, case- and ё-insensitive. An empty query returns everything.
    public static func search(_ query: String) -> [Group] {
        let needle = normalize(query)
        guard !needle.isEmpty else { return groups }
        return groups.compactMap { group in
            let hits = group.exercises.filter { normalize($0).contains(needle) }
            return hits.isEmpty ? nil : Group(id: group.id, title: group.title, exercises: hits)
        }
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "ё", with: "е")
    }
}

/// The picture of an exercise: the movement gives the drawing, the muscle group gives the colour.
/// The drawings are the app's own, `ex-…` in the asset catalogue; `IconTile` tells them from system symbols by that prefix.
enum ExerciseLook {
    static let prefix = "ex-"

    /// The first row all of whose words are in the name; the names are one's own, so the words are stems.
    private static let drawings: [(words: [String], picture: String)] = [
        (["скакалк"], "jump-rope"), (["берпи"], "burpee"), (["трастер"], "thruster"), (["альпинист"], "mountain-climber"),
        (["прыж"], "box-jump"), ([" гир"], "kettlebell-swing"), (["дорожк"], "treadmill"), ([" бег"], "treadmill"), (["ходьб"], "treadmill"),
        (["велотрен"], "stationary-bike"), (["гребл"], "cable-row"), (["гребн"], "cable-row"),
        // Core
        (["планк", "боков"], "side-plank"), (["планк"], "plank"), (["русск"], "russian-twist"), (["велосипед"], "bicycle-crunch"),
        (["ролик"], "ab-wheel"), (["жук"], "dead-bug"), (["обратн", "скруч"], "reverse-crunch"), (["скруч"], "crunch"),
        (["подъем", " ног"], "hanging-leg-raise"), (["пресс"], "crunch"),
        // Legs
        (["фронтальн"], "front-squat"), (["болгар"], "split-squat"), (["сплит"], "split-squat"), (["присед", "штанг"], "back-squat"),
        (["присед"], "squat"), ([" жим", " ног"], "leg-press"), (["выпад"], "lunge"), (["румын"], "romanian-deadlift"),
        (["разгибан", " ног"], "leg-extension"), (["сгибан", " ног"], "leg-curl"), ([" мост"], "glute-bridge"), (["ягод"], "glute-bridge"),
        (["носк"], "calf-raise"), ([" икр"], "calf-raise"), (["зашаг"], "step-up"),
        // Arms
        (["молот"], "hammer-curl"), (["концентрир"], "concentration-curl"), (["французск"], "french-press"), ([" жим", "узк"], "close-grip-bench"),
        (["запяст"], "wrist-curl"), (["обратн", "отжим"], "bench-dips"), (["бицепс", "штанг"], "barbell-curl"), (["бицепс"], "dumbbell-curl"),
        (["трицепс"], "triceps-pushdown"), (["разгибан", "блок"], "triceps-pushdown"),
        // Shoulders
        (["шраг"], "shrug"), (["face"], "face-pull"), (["тяга", " лиц"], "face-pull"), (["подбород"], "upright-row"),
        ([" мах", "накл"], "rear-delt-raise"), ([" мах"], "lateral-raise"), ([" жим", "стоя"], "overhead-press"),
        ([" жим", "сидя"], "seated-press"), ([" жим", "плеч"], "seated-press"),
        // Back
        (["гиперэкст"], "back-extension"), (["пуловер"], "pullover"), (["станов"], "deadlift"), (["подтяг"], "pull-up"),
        (["т-гриф"], "t-bar-row"), (["тяга", "верхн"], "lat-pulldown"), (["тяга", "блок", "груд"], "lat-pulldown"), (["тяга", "блок"], "cable-row"),
        (["тяга", "гантел"], "dumbbell-row"), (["тяга"], "barbell-row"),
        // Chest
        (["кроссовер"], "cable-crossover"), (["сведен"], "cable-crossover"), (["развод"], "dumbbell-fly"), (["разведен"], "dumbbell-fly"),
        (["брус"], "dips"), (["отжим"], "push-up"), ([" жим", "накл", "гантел"], "incline-dumbbell"), ([" жим", "угл", "гантел"], "incline-dumbbell"),
        ([" жим", "накл"], "incline-barbell"), ([" жим", "угл"], "incline-barbell"), ([" жим", "гантел"], "dumbbell-bench"),
        ([" жим", "тренаж"], "machine-chest-press"), ([" жим"], "bench-press"),
    ]
    private static let colours: [(words: [String], group: String)] = [
        (["планк", "скручив", "пресс"], "core"),
        (["присед", "выпад", "румынск", " ног", "ягод", "икр"], "legs"),
        (["бицепс", "трицепс", "французск", "молотк"], "arms"),
        (["стоя", "плеч", "махи", "шраг"], "shoulders"),
        (["тяга", "подтяг", "спин"], "back"),
        (["жим", "отжим", "груд"], "chest"),
        ([" бег", "дорожк", "ходьб", "велотрен", "скакалк", "берпи", "прыжк", "альпинист", "трастер", "гребл", "гребн"], "cardio"),
    ]

    /// The muscle group of an exercise; nil when the name tells nothing.
    static func group(_ name: String) -> String? {
        let key = plain(name)
        return ExerciseLibrary.groups.first { $0.exercises.contains { plain($0) == key } }?.id
            ?? colours.first { $0.words.contains { key.contains($0) } }?.group
    }

    static func symbol(_ name: String) -> String {
        let key = plain(name)
        if let row = drawings.first(where: { $0.words.allSatisfy { key.contains($0) } }) { return prefix + row.picture }
        return key.contains("растяж") || key.contains("разминк") || key.contains("йог") ? "figure.yoga" : "dumbbell"
    }

    static func tint(_ name: String) -> IconTint {
        switch group(name) {
        case "back": return .blue
        case "legs": return .violet
        case "shoulders": return .yellow
        case "arms": return .rose
        case "core": return .green
        default: return .red
        }
    }

    static func color(_ name: String) -> Color { tint(name).color }

    /// What an exercise wears until the person has picked something else.
    static func look(_ name: String) -> MoneyIcon.Look { (symbol(name), color(name)) }

    /// The space in front lets « ног» match a whole word only.
    private static func plain(_ name: String) -> String { " " + name.lowercased().replacingOccurrences(of: "ё", with: "е") }
}

/// What a training day is called wherever it is shown: the owner's own title, otherwise its muscle groups.
/// The generated name is only shown, never saved into the plan.
enum WorkoutDayNames {
    static let noExercises = "Без упражнений"

    private static let words = [
        "chest": "Грудь", "back": "Спина", "legs": "Ноги", "shoulders": "Плечи",
        "arms": "Руки", "core": "Пресс", "cardio": "Кардио",
    ]

    static func title(own: String?, exercises: [String], empty: String = noExercises) -> String {
        let text = (own ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        if exercises.isEmpty { return empty }
        var counts: [String: Int] = [:]
        var order: [String] = []
        for exercise in exercises {
            guard let word = muscle(exercise) else { continue }
            if counts[word] == nil { order.append(word) }
            counts[word, default: 0] += 1
        }
        // Most exercises first; equal ones keep the order of the day.
        let top = order.enumerated()
            .sorted { a, b in
                let first = counts[a.element] ?? 0, second = counts[b.element] ?? 0
                return first != second ? first > second : a.offset < b.offset
            }
            .prefix(2)
            .map(\.element)
        guard let first = top.first else { return "Тренировка" }
        return top.count > 1 ? "\(first) и \(top[1].lowercased())" : first
    }

    static func title(_ day: WorkoutDayPlan, empty: String = noExercises) -> String {
        title(own: day.title, exercises: day.exercises.map(\.name), empty: empty)
    }

    static func title(_ record: WorkoutRecord) -> String {
        title(own: record.title, exercises: record.exercises.map(\.name), empty: "Тренировка")
    }

    private static func muscle(_ name: String) -> String? {
        let base = name.components(separatedBy: " · ").first ?? name
        guard let group = ExerciseLook.group(base) else { return nil }
        if group == "arms" {
            let key = base.lowercased().replacingOccurrences(of: "ё", with: "е")
            if ["бицепс", "молотк", "концентрированный подъем"].contains(where: { key.contains($0) }) { return "Бицепс" }
            if ["трицепс", "французск", "разгибание на блоке", "узким хватом", "обратные отжимания"].contains(where: { key.contains($0) }) {
                return "Трицепс"
            }
        }
        return words[group]
    }
}

struct ExerciseTile: View {
    let name: String
    var size: CGFloat = 34

    var body: some View { IconTile(icon: ExerciseLook.symbol(name), color: ExerciseLook.color(name), size: size, owner: .exercise(name)) }
}
