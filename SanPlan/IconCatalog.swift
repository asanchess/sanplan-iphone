import SwiftUI

/// The six colours of a chosen icon: the sections' own and the rose of the habits. The raw value is stored in the account.
enum IconTint: String, CaseIterable, Identifiable {
    case violet, blue, green, yellow, red, rose
    var id: String { rawValue }

    var color: Color {
        switch self {
        case .violet: return DS.Colors.lilac
        case .blue: return DS.Colors.plans
        case .green: return DS.Colors.money
        case .yellow: return DS.Colors.notes
        case .red: return DS.Colors.workout
        case .rose: return DS.Colors.rose
        }
    }

    var title: String {
        switch self {
        case .violet: return "Фиолетовый"
        case .blue: return "Синий"
        case .green: return "Зелёный"
        case .yellow: return "Жёлтый"
        case .red: return "Красный"
        case .rose: return "Розовый"
        }
    }
}

/// Every line picture of the app by theme: the app picks one by the words of a title, the person finds one by its name.
enum IconCatalog {
    struct Entry: Identifiable, Equatable {
        let symbol: String
        let name: String
        let tint: IconTint
        /// Beginnings of the words in a title that mean this picture.
        let stems: [String]
        var id: String { symbol }

        init(_ symbol: String, _ name: String, _ tint: IconTint, _ stems: [String] = []) {
            self.symbol = symbol; self.name = name; self.tint = tint; self.stems = stems
        }
    }

    struct Theme: Identifiable {
        let title: String
        let entries: [Entry]
        var id: String { title }
    }

    static let themes: [Theme] = [
        Theme(title: "Дела", entries: [
            Entry("checkmark", "Готово", .blue),
            Entry("checklist", "Список", .blue),
            Entry("calendar", "Календарь", .violet),
            Entry("clock", "Время", .violet),
            Entry("bell", "Напоминание", .yellow, ["напомин"]),
            Entry("repeat", "Повтор", .rose),
            Entry("target", "Цель", .violet),
            Entry("flag", "Флаг", .red),
            Entry("star", "Важное", .yellow, ["важн"]),
            Entry("lightbulb", "Идея", .blue, ["идея", "идеи", "идей"]),
            Entry("pencil", "Письмо от руки", .violet, ["дневник", "эссе", "реферат", "сочинен"]),
            Entry("doc.text", "Документ", .violet, ["документ", "справк", "договор", "отчёт", "отчет", "заявлен"]),
            Entry("folder", "Папка", .blue, ["архив"]),
            Entry("key", "Ключ", .violet, ["парол", "ключи"]),
            Entry("lock", "Замок", .violet),
            Entry("shippingbox", "Посылка", .violet, ["посылк", "доставк"]),
            Entry("gift", "Подарок", .red, ["подар"]),
        ]),
        Theme(title: "Люди и связь", entries: [
            Entry("phone", "Звонок", .violet, ["звон", "позвон", "созвон", "набрать"]),
            Entry("bubble.left", "Сообщение", .blue, ["сообщен", "ответить"]),
            Entry("paperplane", "Отправить", .violet, ["отправ", "письм", "почта", "почту", "почты"]),
            Entry("person", "Человек", .violet),
            Entry("person.2", "Встреча", .violet, ["встреч", "собран", "совещан"]),
            Entry("figure.and.child.holdinghands", "Семья", .rose, ["семья", "семьи", "семье", "семью", "дети", "детск", "ребён", "ребен"]),
            Entry("heart", "Любимое", .rose, ["свидан"]),
            Entry("party.popper", "Праздник", .rose, ["праздн", "вечерин"]),
            Entry("birthday.cake", "День рождения", .violet, ["рожден"]),
            Entry("wifi", "Интернет", .blue, ["интернет", "wifi"]),
            Entry("iphone", "Телефон", .blue, ["телефон", "айфон"]),
            Entry("battery.100", "Зарядка телефона", .violet, ["батаре", "заряди", "заряж"]),
        ]),
        Theme(title: "Дом", entries: [
            Entry("house", "Дом", .green, ["уборк", "убрать", "помыть", "стирк", "ремонт"]),
            Entry("cart", "Покупки", .violet, ["купи", "покуп", "магаз", "продукт", "заказ"]),
            Entry("basket", "Корзина", .green),
            Entry("bag", "Пакет", .violet),
            Entry("washer", "Стиральная машина", .blue),
            Entry("shower", "Душ", .blue, ["душ", "ванн"]),
            Entry("bed.double", "Сон", .violet, ["сон", "спать", "лечь"]),
            Entry("sofa", "Мебель", .yellow, ["мебел", "диван"]),
            Entry("lamp.desk", "Лампа", .yellow),
            Entry("hammer", "Инструменты", .red, ["починить", "почин"]),
            Entry("leaf", "Растения", .green, ["цвет", "растен", "полить"]),
            Entry("pawprint", "Питомец", .yellow, ["кошк", "кота", "коту", "собак", "корм", "ветерин"]),
            Entry("trash", "Мусор", .violet, ["мусор"]),
            Entry("tshirt", "Одежда", .blue, ["одежд", "погладить"]),
            Entry("scissors", "Стрижка", .rose, ["стриж", "парикмах", "барбер", "маникюр"]),
        ]),
        Theme(title: "Еда", entries: [
            Entry("fork.knife", "Еда", .red, ["рецепт", "приготов", "ужин", "обед", "завтрак"]),
            Entry("cup.and.saucer", "Кофе и чай", .yellow, ["кофе", "кафе"]),
            Entry("takeoutbag.and.cup.and.straw", "Еда с собой", .red),
            Entry("carrot", "Овощи", .green, ["овощ", "фрукт", "салат"]),
            Entry("frying.pan", "Готовка", .red, ["готовк"]),
            Entry("drop", "Вода", .blue, ["вода", "воды", "воду", "пить", "выпить"]),
        ]),
        Theme(title: "Здоровье", entries: [
            Entry("cross.case", "Врач", .green, ["врач", "стомат", "аптек", "анализ", "больниц"]),
            Entry("pills", "Таблетки", .green, ["витамин", "таблет", "лекарств"]),
            Entry("stethoscope", "Осмотр", .blue, ["осмотр", "обследов"]),
            Entry("figure.mind.and.body", "Медитация", .violet, ["медит", "дыхан"]),
            Entry("brain", "Голова", .rose, ["психолог"]),
            Entry("eye", "Глаза", .blue, ["окулист"]),
            Entry("scalemass", "Вес", .green, ["взвес"]),
            Entry("ruler", "Замеры", .green, ["размер", "замер"]),
            Entry("nosign", "Без вредного", .red),
        ]),
        Theme(title: "Спорт", entries: [
            Entry("dumbbell", "Тренировка", .red, ["трениров", "спортзал", "зала", "зале", "зарядк", "отжим"]),
            Entry("figure.run", "Бег", .red, ["бег", "пробеж"]),
            Entry("figure.walk", "Прогулка", .violet, ["шаги", "шагов", "прогул", "ходьб"]),
            Entry("figure.yoga", "Растяжка", .rose, ["йога", "йоги", "йогу", "растяж"]),
            Entry("figure.pool.swim", "Плавание", .blue, ["бассейн", "плава"]),
            Entry("bicycle", "Велосипед", .green, ["велосип", "велопрог"]),
            Entry("soccerball", "Футбол", .green, ["футбол"]),
            Entry("basketball", "Баскетбол", .red, ["баскетбол"]),
            Entry("trophy", "Победа", .yellow, ["соревнов", "турнир"]),
            Entry("flame", "Огонь", .yellow),
            Entry("bolt", "Энергия", .yellow),
        ]),
        Theme(title: "Деньги", entries: [
            Entry("creditcard", "Карта", .yellow, ["оплат", "заплат", "счёт", "счет", "кредит"]),
            Entry("banknote", "Наличные", .green, ["наличн"]),
            Entry("wallet.bifold", "Кошелёк", .violet),
            Entry("envelope", "Конверт", .violet),
            Entry("building.columns", "Банк", .blue, ["банк"]),
            Entry("chart.line.uptrend.xyaxis", "Рост", .green, ["инвест"]),
            Entry("percent", "Процент", .yellow),
            Entry("tag", "Метка", .violet),
            Entry("umbrella", "Подушка", .blue),
            Entry("shield", "Защита", .blue),
            Entry("arrow.down", "Доход", .green),
            Entry("arrow.left.arrow.right", "Перевод", .violet),
            Entry("play", "Подписка", .green, ["подписк"]),
        ]),
        Theme(title: "Учёба и работа", entries: [
            Entry("book", "Книга", .yellow, ["чита", "чтен", "прочит", "книг"]),
            Entry("graduationcap", "Учёба", .yellow, ["учёб", "учеб", "лекц", "урок", "экзам", "семинар", "домашк"]),
            Entry("character.book.closed", "Язык", .blue, ["английск", "казахск", "язык"]),
            Entry("briefcase", "Работа", .blue, ["работ", "офис"]),
            Entry("laptopcomputer", "Ноутбук", .violet, ["презентац", "ноутбук"]),
            Entry("chart.bar", "График", .blue),
            Entry("globe", "Мир", .green),
        ]),
        Theme(title: "Досуг", entries: [
            Entry("ticket", "Билет", .blue, ["билет", "кино", "концерт", "театр"]),
            Entry("film", "Фильм", .violet, ["фильм", "сериал"]),
            Entry("music.note", "Музыка", .rose, ["музык"]),
            Entry("guitars", "Гитара", .yellow, ["гитар"]),
            Entry("headphones", "Наушники", .violet, ["подкаст", "наушник"]),
            Entry("gamecontroller", "Игры", .violet, ["игра", "играть"]),
            Entry("paintpalette", "Рисование", .rose, ["рисова", "рисун"]),
            Entry("camera", "Камера", .blue, ["фотосесс", "съёмк", "съемк"]),
            Entry("photo", "Фото", .blue),
            Entry("sun.max", "Солнце", .yellow),
        ]),
        Theme(title: "Дорога", entries: [
            Entry("car", "Машина", .violet, ["машин", "заправ"]),
            Entry("bus", "Автобус", .blue, ["автобус"]),
            Entry("fuelpump", "Заправка", .red, ["бензин"]),
            Entry("airplane", "Самолёт", .blue, ["поездк", "рейс", "самолёт", "самолет", "отпуск"]),
            Entry("suitcase", "Чемодан", .yellow, ["чемодан", "вещи"]),
            Entry("map", "Карта местности", .green, ["маршрут"]),
            Entry("mountain.2", "Горы", .green, ["горы", "поход"]),
            Entry("beach.umbrella", "Пляж", .yellow, ["пляж"]),
            Entry("tent", "Палатка", .green),
        ]),
    ]

    /// The app's own drawings of exercises, by muscle group.
    static let exercises: [Theme] = ExerciseLibrary.groups.map { group in
        var entries = group.exercises.map { Entry(ExerciseLook.symbol($0), $0, ExerciseLook.tint($0)) }
        if group.id == "cardio" {
            entries += [Entry(ExerciseLook.prefix + "treadmill", "Беговая дорожка", .red), Entry(ExerciseLook.prefix + "stationary-bike", "Велотренажёр", .red)]
        }
        return Theme(title: group.title, entries: entries)
    }

    static let entries: [Entry] = (themes + exercises).flatMap(\.entries)
    private static let bySymbol = Dictionary(entries.map { ($0.symbol, $0) }, uniquingKeysWith: { first, _ in first })

    static func entry(_ symbol: String) -> Entry? { bySymbol[symbol] }

    /// By the beginning of any word of the name, or by a word that the app itself knows («созвон» finds the phone).
    static func find(_ query: String, in entries: [Entry] = IconCatalog.entries) -> [Entry] {
        let typed = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return entries }
        return entries.filter { entry in
            entry.name.lowercased().split(separator: " ").contains { $0.hasPrefix(typed) } || entry.name.lowercased().hasPrefix(typed)
                || entry.stems.contains { $0.hasPrefix(typed) || typed.hasPrefix($0) }
        }
    }
}

/// A picture for a plan, a habit, a goal or a note by the words of its title; nil: the caller's own default.
enum TitleIcon {
    /// «Купить билеты» is about the tickets: these give way to anything more exact in the title.
    private static let weak: Set<String> = ["cart", "creditcard", "star"]
    private static let known = IconCatalog.entries.filter { !$0.stems.isEmpty }

    static func color(_ icon: String) -> Color { (IconCatalog.entry(icon)?.tint ?? .violet).color }

    /// Every row asks on every redraw, and the search walks a few hundred words. Empty: nothing fits.
    private static let found = NSCache<NSString, NSString>()

    static func symbol(_ title: String) -> String? {
        if let known = found.object(forKey: title as NSString) { return known.length == 0 ? nil : known as String }
        let symbol = search(title)
        found.setObject((symbol ?? "") as NSString, forKey: title as NSString)
        return symbol
    }

    private static func search(_ title: String) -> String? {
        var fallback: String?
        for word in title.lowercased().split(whereSeparator: { !$0.isLetter }) {
            guard let hit = known.first(where: { $0.stems.contains { word.hasPrefix($0) } }) else { continue }
            if !weak.contains(hit.symbol) { return hit.symbol }
            fallback = fallback ?? hit.symbol
        }
        return fallback
    }
}
