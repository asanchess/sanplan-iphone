#if DEBUG
import Foundation

/// Made-up answers of the server, in its own words and JSON, for the cloud pictures and the interface tests: they have no
/// account to ask with. The first word found in the question picks one.
@MainActor
enum MascotDemo {
    static func reply(_ question: String, stores: MascotStores) throws -> MascotReply {
        let asked = question.lowercased()
        let json = answers(stores).first { asked.contains($0.word) }?.json
            ?? #"{"kind":"help","text":"Нажмите на плитку счёта в «Сводке»: откроются название, тег и остаток."}"#
        return try JSONDecoder().decode(MascotReply.self, from: Data(json.utf8))
    }

    static func answers(_ stores: MascotStores) -> [(word: String, json: String)] {
        let day = { PlanDomain.addDays(dateStr: stores.today, days: $0) }
        let plans = stores.plans.plans.filter { $0.date != nil }
        func record(_ plan: PlanItem?) -> String {
            #"{"type":"plan","id":"\#(plan?.id ?? "")","title":"\#(plan?.title ?? "")"}"#
        }
        let three = plans.prefix(3).map { record($0) }.joined(separator: ",")
        let gym = plans.first { $0.id == "demo-gym" } ?? plans.first
        let papers = #"""
        [{"title":"Bench Press at Full Range of Motion","year":2022,"kind":"рандомизированное исследование","strength":"средняя","read":"аннотация","finding":"Полная амплитуда дала больший прирост силы, чем частичная.","url":"https://pubmed.ncbi.nlm.nih.gov/31567719/"},
         {"title":"Muscle activation in bench press variations","year":2017,"kind":"измерение мышц","strength":"средняя","read":"аннотация","finding":"Жим гантелей нагружает грудь не хуже жима штанги.","url":"https://pubmed.ncbi.nlm.nih.gov/28170449/"}]
        """#
        return [
            ("стоматолог", #"""
            {"kind":"act","text":"Вот карточка. Всё верно?","cards":[{"do":"create_plan","title":"Стоматолог","kind":"event","date":"\#(day(2))","time":"09:00","durationMinutes":60,"reminders":[],"icons":[{"name":"Врач","symbol":"stethoscope"},{"name":"Здоровье","symbol":"cross.case"},{"name":"Календарь","symbol":"calendar"},{"name":"Важное","symbol":"star"}]}],"choices":["Напомни за час","Не в 9, а в 10"],"sources":[]}
            """#),
            ("привычк", #"""
            {"kind":"act","text":"Собрал привычку. Дни и норму можно поменять.","cards":[{"do":"create_habit","title":"Читать книгу","days":[1,2,3,4,5],"amount":30,"unit":"минут","sphere":"growth","icons":[{"name":"Книга","symbol":"book"},{"name":"Учёба","symbol":"graduationcap"},{"name":"Идея","symbol":"lightbulb"}]}],"choices":["Каждый день","Сделай 15 минут"],"sources":[]}
            """#),
            ("цел", #"""
            {"kind":"act","text":"Вот цель с этапами.","cards":[{"do":"create_goal","title":"Выучить 500 слов","sphere":"growth","due":"\#(day(60))","progress":"steps","steps":["Первые 100 слов","250 слов","Все 500 слов"],"icons":[{"name":"Цель","symbol":"target"},{"name":"Книга","symbol":"book"},{"name":"Флаг","symbol":"flag"}]}],"choices":["Без срока"],"sources":[]}
            """#),
            ("заметк", #"""
            {"kind":"act","text":"Записал списком.","cards":[{"do":"create_note","text":"Купить\n- [ ] Молоко\n- [ ] Хлеб\n- [ ] Кофе"}],"choices":["Добавь сыр"],"sources":[]}
            """#),
            ("перенеси", #"""
            {"kind":"act","text":"Проверьте, что изменится.","cards":[{"do":"change","record":\#(record(gym)),"before":{"date":"\#(gym?.date ?? "")"},"after":{"date":"\#(day(4))"}}],"choices":[],"sources":[]}
            """#),
            ("встреч", #"""
            {"kind":"ask","text":"Нашлось несколько записей. Какая нужна?","cards":[{"do":"choose","records":[\#(three)]}],"choices":[],"sources":[]}
            """#),
            ("удали", #"""
            {"kind":"act","text":"Удалить эту запись?","cards":[{"do":"delete","record":\#(record(gym))}],"choices":[],"sources":[]}
            """#),
            ("вместо", #"""
            {"kind":"act","text":"Вот замены на те же мышцы.","cards":[{"do":"swap","from":"Жим штанги лёжа","main":["грудь"],"inWorkout":"Жим лёжа","options":[{"name":"Жим в тренажёре на грудь","muscles":["грудь"],"needs":["тренажёр"]},{"name":"Отжимания","muscles":["грудь"],"needs":["свой вес"]},{"name":"Сведение в кроссовере","muscles":["грудь"],"needs":["блок"]}]}],"choices":[],"sources":[]}
            """#),
            ("грудь", #"""
            {"kind":"act","text":"Для груди хорошо подходит жим гантелей лёжа. Могу поставить его в понедельник.","cards":[{"do":"add_exercise","exercise":"Жим гантелей лёжа","main":["грудь"],"also":["трицепс","передняя дельта"],"how":["Лопатки прижаты, гантели по бокам груди","Выжимайте вверх, не ударяя гантели друг о друга","Опускайте до лёгкого растяжения груди"],"wrong":["Локти разведены прямо в стороны","Гантели падают вниз без контроля"],"weekday":1,"sets":3,"reps":10,"rest":90}],"choices":["Другое упражнение"],"sources":\#(papers)}
            """#),
            ("программ", #"""
            {"kind":"act","text":"Собрал три дня без штанги.","cards":[{"do":"make_program","days":[{"weekday":1,"title":"Верх","exercises":[{"name":"Жим гантелей лёжа","main":["грудь"],"sets":3,"reps":10,"rest":90},{"name":"Тяга гантели в наклоне","main":["широчайшие"],"sets":3,"reps":10,"rest":90}]},{"weekday":3,"title":"Ноги","exercises":[{"name":"Приседания","main":["квадрицепс"],"sets":4,"reps":10,"rest":120},{"name":"Планка","main":["пресс"],"sets":3,"reps":30,"rest":60,"seconds":true,"bodyweight":true}]},{"weekday":5,"title":"Всё тело","exercises":[{"name":"Отжимания","main":["грудь"],"sets":3,"reps":12,"rest":60,"bodyweight":true},{"name":"Подтягивания","main":["широчайшие"],"sets":3,"reps":8,"rest":120,"bodyweight":true}]}],"balance":[]}],"choices":["Два дня вместо трёх"],"sources":\#(papers)}
            """#),
            ("мышц", #"""
            {"kind":"act","text":"Вот нагрузка по мышцам за неделю.","cards":[{"do":"balance","muscles":[{"muscle":"грудь","group":"chest","sets":12,"level":"хорошо"},{"muscle":"широчайшие","group":"back","sets":10,"level":"хорошо"},{"muscle":"трицепс","group":"arms","sets":8.5,"level":"средне"},{"muscle":"квадрицепс","group":"legs","sets":6,"level":"средне"},{"muscle":"пресс","group":"core","sets":4,"level":"средне"},{"muscle":"ягодицы","group":"legs","sets":3,"level":"мало"},{"muscle":"икры","group":"legs","sets":0,"level":"мало"}]}],"choices":[],"sources":\#(papers)}
            """#),
            ("отдых", #"""
            {"kind":"training","text":"Между тяжёлыми подходами отдыхайте 2–3 минуты, между лёгкими хватит минуты.","choices":["Почему так долго?"],"disputed":"В части работ короткий отдых не мешал росту мышц.","sources":\#(papers),"exercises":[]}
            """#),
        ]
    }
}
#endif
