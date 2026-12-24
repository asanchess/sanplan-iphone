import Foundation

/// Why a card is not saved, in words for the card.
struct MascotRefusal: Error, Equatable {
    var text: String
    /// Another event at that time: the owner may save it anyway.
    var overlaps = false
}

struct MascotSaved {
    /// «План создан»: what the line with «Отменить» says.
    let text: String
    /// Nil: undone. Otherwise why it could not be.
    let undo: @MainActor () async -> String?
}

/// A card becomes a record only here, after the owner's tap, through the stores the usual editors use.
extension MascotStores {
    static let failed = "Не получилось сохранить. Попробуйте ещё раз."
    static let notUndone = "Не получилось отменить. Попробуйте ещё раз."
    static let gone = "Этой записи уже нет."
    static let signedOut = "Войдите в аккаунт, чтобы сохранять."

    /// `id` is the record a new card becomes; `force` saves an event over another one.
    func save(_ card: MascotCard, icon: IconChoice? = nil, id: String, force: Bool = false) async throws -> MascotSaved {
        // The owner may have changed the fields: they are checked once more.
        guard let checked = card.checked(by: self) else {
            switch card {
            case .change, .delete: throw MascotRefusal(text: Self.gone)
            default: throw MascotRefusal(text: "Чего-то не хватает: проверьте название и поля.")
            }
        }
        switch checked {
        case .plan(let new):
            try await write(plan(new, id: id), force: force)
            return created("План создан", owner: .plan(id), icon: icon ?? MascotStores.icon(new.icons)) {
                await plans.deletePlan(plan(new, id: id))
                UndoCenter.shared.dismiss()
                return plans.plans.contains { $0.id == id } ? planError() ?? Self.notUndone : nil
            }
        case .habit(let new):
            habits.add(habit(new, id: id))
            guard habits.habits.contains(where: { $0.id == id }) else { throw MascotRefusal(text: Self.signedOut) }
            return created("Привычка создана", owner: .habit(id), icon: icon ?? MascotStores.icon(new.icons)) {
                habits.delete(id: id)
                return nil
            }
        case .goal(let new):
            goals.add(goal(new, id: id))
            guard goals.goals.contains(where: { $0.id == id }) else { throw MascotRefusal(text: Self.signedOut) }
            return created("Цель создана", owner: .goal(id), icon: icon ?? MascotStores.icon(new.icons)) {
                goals.delete(id: id)
                return nil
            }
        case .note(let new):
            guard let noteID = notes.create(text: new.text) else { throw MascotRefusal(text: "Заметки ещё не открыты: зайдите в раздел «Заметки» и попробуйте снова.") }
            return MascotSaved(text: "Заметка создана") {
                notes.delete(noteID)
                notes.dismissUndo()
                return nil
            }
        case .exercise(let new):
            return try program("\(new.exercise): добавлено, \(HabitText.weekdayShort[new.weekday - 1])", label: "Упражнение добавлено") {
                try WorkoutProgram.updateExercise(WorkoutProgram.addExercise($0, weekday: new.weekday, name: new.exercise, id: id), weekday: new.weekday, id: id) {
                    $0.sets = new.sets
                    $0.take(load: new.reps, seconds: new.seconds, minutes: new.minutes)
                    $0.restSeconds = new.rest
                    $0.bodyweight = new.bodyweight
                }
            }
        case .program(let new):
            return try program("Программа заменена", label: "Программа заменена") { try replacement(new, for: $0) }
        case .change(let change):
            return try await save(change, force: force)
        case .delete(let removal):
            return try await delete(removal.record)
        case .swap, .balance, .choose:
            throw MascotRefusal(text: Self.failed) // these save through their own buttons, or nothing at all
        }
    }

    // MARK: Records from cards, also for «Все поля»

    /// The first picture the mascot offers, in its usual colour.
    static func icon(_ icons: [MascotCard.Icon]) -> IconChoice? {
        icons.lazy.compactMap { IconCatalog.entry($0.symbol) }.first.map { IconChoice(symbol: $0.symbol, tint: $0.tint) }
    }

    func plan(_ card: MascotCard.NewPlan, id: String) -> PlanItem {
        let isEvent = card.kind == "event" && card.time != nil
        let plan = PlanItem(id: id, kind: isEvent ? "event" : "task", title: card.title, date: card.date, time: card.time,
                            durationMinutes: isEvent ? card.durationMinutes ?? 60 : card.durationMinutes, timeZone: plans.timeZone)
        return PlanDomain.withReminderOffsets(plan, offsets: card.time == nil ? [] : card.reminders ?? [])
    }

    func habit(_ card: MascotCard.NewHabit, id: String) -> Habit {
        let days = Set(card.days ?? [])
        return Habit(id: id, title: card.title, schedule: days.isEmpty ? .timesPerWeek(card.timesPerWeek ?? 1) : .onWeekdays(days),
                     target: HabitTarget(amount: card.amount, unit: card.unit), sphere: sphere(card.sphere), createdDay: today)
    }

    func goal(_ card: MascotCard.NewGoal, id: String) -> Goal {
        let kind: GoalProgressKind
        switch card.progress {
        case "workouts": kind = .trainingCount(target: Int(card.target ?? 1))
        case "weight": kind = .trainingWeight(exercise: card.exercise ?? "", target: card.target ?? 1)
        default: kind = .milestones((card.steps ?? []).map { GoalMilestone(title: $0) })
        }
        return Goal(id: id, title: card.title, sphereId: sphere(card.sphere), dueDay: card.due, createdDay: today, kind: kind)
    }

    /// The person may have removed a sphere from their list.
    private func sphere(_ id: String?) -> String? { goals.spheres.contains { $0.id == id } ? id : nil }

    /// The new program over the old one. Weights already found for the same exercises stay.
    func replacement(_ card: MascotCard.NewProgram, for old: WorkoutTrainingPlan) throws -> WorkoutTrainingPlan {
        let known = Dictionary(old.days.flatMap(\.exercises).map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let between = WorkoutProgram.defaults(of: old).restBetweenExercises
        var next = old
        next.days = []
        for day in card.days {
            next = try WorkoutProgram.replaceDay(next, with: WorkoutDayPlan(weekday: day.weekday, exercises: day.exercises.map {
                var exercise = WorkoutExercisePlan(name: $0.name, sets: $0.sets, reps: WorkoutProgram.defaultReps, restSeconds: $0.rest, restAfterExercise: between,
                                                   weightKg: known[$0.name]?.weightKg, bodyweight: $0.bodyweight, weightStepKg: known[$0.name]?.weightStepKg)
                exercise.take(load: $0.reps, seconds: $0.seconds, minutes: $0.minutes)
                return exercise
            }))
            next = WorkoutProgram.setDayTitle(next, weekday: day.weekday, title: day.title)
        }
        return next
    }

    func changed(_ plan: PlanItem, _ after: MascotCard.Fields) -> PlanItem {
        var next = plan
        next.title = after.title ?? plan.title
        next.date = after.date ?? plan.date
        next.time = after.time ?? plan.time
        next.durationMinutes = after.durationMinutes ?? plan.durationMinutes
        guard next.time != nil else { return next }
        // A plan that gets its first time gets reminders with it, as in the editor.
        let first = plan.time == nil ? SectionPrefs.newPlanOffsets() : nil
        return (after.reminders ?? first).map { PlanDomain.withReminderOffsets(next, offsets: $0) } ?? next
    }

    // MARK: Changes and deletions

    private func save(_ change: MascotCard.Change, force: Bool) async throws -> MascotSaved {
        let id = change.record.id, after = change.after
        switch change.record.type {
        case .plan:
            guard let old = plans.plans.first(where: { $0.id == id }) else { throw MascotRefusal(text: Self.gone) }
            try await write(changed(old, after), force: force)
            let text = after.date.map { "План перенесён на \(GoalText.dateLabel($0))" } ?? after.time.map { "План перенесён на \($0)" }
            return MascotSaved(text: text ?? "План изменён") {
                await plans.savePlans([old], keepConflicts: true) ? nil : planError() ?? Self.notUndone
            }
        case .habit:
            guard let old = habits.habits.first(where: { $0.id == id }) else { throw MascotRefusal(text: Self.gone) }
            var next = old
            next.title = after.title ?? old.title
            if let days = after.days { next.schedule = .onWeekdays(Set(days)) } else if let times = after.timesPerWeek { next.schedule = .timesPerWeek(times) }
            next.target.amount = after.amount ?? old.target.amount
            habits.update(next)
            return MascotSaved(text: "Привычка изменена") {
                habits.update(old)
                return nil
            }
        case .goal:
            guard let old = goals.goals.first(where: { $0.id == id }) else { throw MascotRefusal(text: Self.gone) }
            var next = old
            next.title = after.title ?? old.title
            next.dueDay = after.due ?? old.dueDay
            goals.update(next)
            return MascotSaved(text: "Цель изменена") {
                goals.update(old)
                return nil
            }
        case .note:
            guard let old = notes.note(id), let text = after.text else { throw MascotRefusal(text: Self.gone) }
            notes.update(id, text: text)
            return MascotSaved(text: "Заметка изменена") {
                notes.update(id, text: old.text)
                return nil
            }
        case .exercise:
            guard let old = exercise(id) else { throw MascotRefusal(text: Self.gone) }
            return try program("\(old.plan.name): изменено", label: "План изменён") { plan in
                var next = try WorkoutProgram.updateExercise(plan, weekday: old.weekday, id: id) {
                    $0.sets = after.sets ?? $0.sets
                    if let load = after.reps { $0.take(load: load, seconds: $0.isTimed, minutes: $0.kind == .cardio) }
                    $0.restSeconds = after.rest ?? $0.restSeconds
                }
                guard let weekday = after.weekday, weekday != old.weekday,
                      let moved = WorkoutProgram.day(next, weekday: old.weekday)?.exercises.first(where: { $0.id == id }) else { return next }
                next = try WorkoutProgram.deleteExercise(next, weekday: old.weekday, id: id)
                var day = WorkoutProgram.day(next, weekday: weekday) ?? WorkoutDayPlan(weekday: weekday, exercises: [])
                day.exercises.append(moved)
                return try WorkoutProgram.replaceDay(next, with: day)
            }
        }
    }

    private func delete(_ record: MascotCard.Target) async throws -> MascotSaved {
        let id = record.id
        switch record.type {
        case .plan:
            guard let old = plans.plans.first(where: { $0.id == id }) else { throw MascotRefusal(text: Self.gone) }
            plans.errorMessage = nil
            await plans.deletePlan(old)
            UndoCenter.shared.dismiss() // the line under the card offers the same
            guard !plans.plans.contains(where: { $0.id == id }) else { throw MascotRefusal(text: planError() ?? Self.failed) }
            return MascotSaved(text: "План удалён") {
                await plans.restorePlan(id: id) ? nil : planError() ?? Self.notUndone
            }
        case .habit:
            habits.deleteKeepingTrash(id: id)
            UndoCenter.shared.dismiss()
            return MascotSaved(text: "Привычка удалена") {
                habits.restoreDeleted(id: "habit:" + id)
                return nil
            }
        case .goal:
            goals.deleteKeepingTrash(id: id)
            UndoCenter.shared.dismiss()
            return MascotSaved(text: "Цель удалена") {
                goals.restoreDeleted(id: "goal:" + id)
                return nil
            }
        case .note:
            notes.delete(id)
            notes.dismissUndo()
            return MascotSaved(text: "Заметка удалена") {
                notes.restore(id)
                return nil
            }
        case .exercise:
            guard let old = exercise(id) else { throw MascotRefusal(text: Self.gone) }
            return try program("\(old.plan.name): удалено", label: "Упражнение удалено") {
                try WorkoutProgram.deleteExercise($0, weekday: old.weekday, id: id)
            }
        }
    }

    // MARK: A swap

    /// Where «Взять» works: the running workout first, then the program.
    enum SwapPlace: Equatable { case workout(index: Int), program, nowhere }

    func place(of swap: MascotCard.Swap) -> SwapPlace {
        if let session = workouts.activeSession, session.phase != .complete {
            func fits(_ index: Int) -> Bool {
                let exercise = session.exercises[index]
                return [swap.inWorkout, swap.from].contains(exercise.title ?? exercise.name)
            }
            let all = session.exercises.indices
            if let index = ([session.exerciseIndex] + all).first(where: { all.contains($0) && fits($0) }) { return .workout(index: index) }
        }
        return workouts.program.days.contains { $0.exercises.contains { $0.name == swap.from } } ? .program : .nowhere
    }

    func take(_ option: MascotCard.Swap.Option, for swap: MascotCard.Swap) throws -> MascotSaved {
        let bodyweight = option.needs.allSatisfy { ["свой вес", "турник", "брусья"].contains($0) }
        switch place(of: swap) {
        case .workout(let index):
            guard let before = workouts.activeSession else { throw MascotRefusal(text: Self.failed) }
            workouts.errorMessage = nil
            workouts.editSession("Упражнение заменено") {
                let old = $0.exercises[index]
                let new = try WorkoutSessionEdit.newExercise(name: option.name, sets: old.rests.count, reps: old.reps ?? WorkoutProgram.defaultReps,
                                                             restSeconds: old.rests.first ?? 90, restAfterExercise: old.rests.last ?? 90, bodyweight: bodyweight)
                return try WorkoutSessionEdit.replaceExercise($0, index: index, with: WorkoutHistory.prepared([new], history: workouts.records).first ?? new)
            }
            guard let after = workouts.activeSession, after != before else { throw MascotRefusal(text: workoutError() ?? Self.failed) }
            return MascotSaved(text: "Взяли: \(option.name)") {
                guard workouts.activeSession?.revision == after.revision, workouts.canUndo else {
                    return "Тренировка уже пошла дальше. Заменить упражнение можно в ней самой."
                }
                workouts.undoLast()
                return nil
            }
        case .program:
            return try program("В программе теперь \(option.name)", label: "Упражнение заменено") { plan in
                var next = plan
                for day in plan.days {
                    for exercise in day.exercises where exercise.name == swap.from {
                        guard let id = exercise.id else { continue }
                        // A new id: the history of the old exercise is not the history of this one.
                        next = try WorkoutProgram.updateExercise(next, weekday: day.weekday, id: id) {
                            let kind = ExerciseLibrary.kind(of: option.name)
                            $0 = WorkoutExercisePlan(name: option.name, sets: $0.sets, reps: $0.reps, perSide: $0.perSide, restSeconds: $0.restSeconds,
                                                     id: UUID().uuidString, restAfterExercise: $0.restAfterExercise, bodyweight: bodyweight,
                                                     groupId: $0.groupId, kind: kind, targetSec: ExerciseLibrary.defaultTarget(kind))
                        }
                    }
                }
                return next
            }
        case .nowhere:
            throw MascotRefusal(text: "Этого упражнения уже нет в тренировке.")
        }
    }

    // MARK: Stores

    private func write(_ plan: PlanItem, force: Bool) async throws {
        plans.errorMessage = nil
        guard await plans.savePlans([plan], keepConflicts: force) else {
            let why = planError()
            guard why == PlanAPI.conflictMessage else { throw MascotRefusal(text: why ?? Self.failed) }
            throw MascotRefusal(text: "В это время уже есть другое событие.", overlaps: true)
        }
    }

    /// An error is shown on the card, so its section does not show it again.
    private func planError() -> String? {
        defer { plans.errorMessage = nil }
        return plans.errorMessage
    }

    private func workoutError() -> String? {
        defer { workouts.errorMessage = nil }
        return workouts.errorMessage
    }

    private func created(_ text: String, owner: IconOwner, icon: IconChoice?, undo: @escaping @MainActor () async -> String?) -> MascotSaved {
        if let icon { icons.choose(icon, for: owner) }
        return MascotSaved(text: text) {
            if let why = await undo() { return why }
            icons.choose(nil, for: owner)
            return nil
        }
    }

    private func program(_ text: String, label: String, _ edit: (WorkoutTrainingPlan) throws -> WorkoutTrainingPlan) throws -> MascotSaved {
        let before = workouts.program.days
        workouts.errorMessage = nil
        workouts.updateProgram(label: label, edit)
        let after = workouts.program.days
        guard after != before else { throw MascotRefusal(text: workoutError() ?? Self.failed) }
        return MascotSaved(text: text) {
            guard workouts.program.days == after else { return "Программа с тех пор изменилась, поэтому прежняя не вернётся." }
            workouts.updateProgram(label: nil) {
                var next = $0
                next.days = before
                return next
            }
            return nil
        }
    }
}
