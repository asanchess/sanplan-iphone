import SwiftUI

/// One training day in full: its name, weekday and exercises as cards with steppers. A new day comes with all seven weekdays to choose from.
struct WorkoutBuilderView: View {
    @ObservedObject var store: WorkoutStore
    /// Opened by a day's own pencil: only that day, without the row of weekdays.
    private let isOneDay: Bool
    /// «Готово», once the program has at least one training day.
    private let onDone: () -> Void

    @State private var weekday: Int
    @State private var showLibrary = false
    @State private var renaming: RenameTarget?
    @State private var renameText = ""
    @State private var titleDraft = ""
    @State private var beforeMove: (from: Int, days: [WorkoutDayPlan])?
    /// Exercises start folded: number, name and chevron. A tap opens the steppers.
    @State private var expanded: Set<String> = []
    /// The exercise being dragged (by ≡ or a long press on its head), how far, and the cards' frames.
    @State private var dragID: String?
    @State private var dragY: CGFloat = 0
    @State private var cardFrames: [String: CGRect] = [:]
    @Environment(\.sectionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dayKey) private var dayKey

    /// `day` is the day to edit; nil starts a new one on the nearest free weekday.
    init(store: WorkoutStore, day: Int?, onDone: @escaping () -> Void) {
        self.store = store
        self.onDone = onDone
        isOneDay = day != nil
        let today = WorkoutProgram.weekday(of: Date())
        let free = (0..<7).map { (today - 1 + $0) % 7 + 1 }.first { WorkoutProgram.day(store.program, weekday: $0) == nil }
        _weekday = State(initialValue: day ?? free ?? today)
    }

    /// 1 = Monday … 7 = Sunday for a "yyyy-MM-dd" key.
    private static func weekday(of key: String) -> Int {
        let parser = FormatterCache.date("yyyy-MM-dd", locale: "en_US_POSIX", timeZone: TimeZone(identifier: "UTC"), gregorian: true)
        guard let date = parser.date(from: key) else { return 1 }
        return WorkoutProgram.weekday(of: date, timeZone: TimeZone(identifier: "UTC") ?? .current)
    }

    private struct RenameTarget: Identifiable {
        let id: String
        let name: String
    }

    private static let shortNames = ["Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс"]
    private static let fullNames = ["Понедельник", "Вторник", "Среда", "Четверг", "Пятница", "Суббота", "Воскресенье"]

    private var day: WorkoutDayPlan? {
        WorkoutProgram.day(store.program, weekday: weekday)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Metrics.spacing16) {
                if let error = store.errorMessage {
                    ErrorBanner(message: error) { store.errorMessage = nil }
                }

                if !isOneDay { dayChips }

                if let day {
                    dayTitleField(day)
                    exerciseList(day)
                } else {
                    Card {
                        Text("\(Self.fullNames[weekday - 1]) — день отдыха")
                            .font(DS.Fonts.text(17, .semibold, relativeTo: .headline))
                            .foregroundColor(DS.Colors.textPrimary)
                        Text("Добавьте упражнение, и день станет тренировочным.")
                            .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.textSecondary)
                    }
                }

                PillButton("Добавить упражнение", icon: "plus", style: day == nil ? .primary : .secondary) {
                    showLibrary = true
                }
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.vertical, DS.Metrics.spacing16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !store.program.days.isEmpty {
                VStack(spacing: 0) {
                    WorkoutUndoToast(store: store)
                    PillButton("Готово", icon: "checkmark", action: onDone)
                        .padding(.horizontal, DS.Metrics.screenGutter)
                        .padding(.vertical, DS.Metrics.spacing8)
                        .frame(maxWidth: .infinity)
                        .background(DS.Colors.canvas)
                }
            }
        }
        .sensoryFeedback(.selection, trigger: weekday)
        .onAppear { titleDraft = day?.title ?? "" }
        .onChange(of: weekday) { _, _ in
            titleDraft = day?.title ?? ""
            expanded = []
        }
        .onChange(of: store.program.days) { _, days in
            // «Отменить» put the training back on its old weekday: the screen goes with it.
            guard let move = beforeMove, days == move.days else { return }
            beforeMove = nil
            weekday = move.from
        }
        .onChange(of: dayKey) { old, new in
            // The day under the pencil is the one being edited, whatever the date.
            guard !isOneDay else { return }
            weekday = DayTurn.follow(weekday: weekday, oldToday: Self.weekday(of: old), newToday: Self.weekday(of: new))
        }
        .sheet(isPresented: $showLibrary) {
            ExerciseLibrarySheet { name in
                store.updateProgram(label: "Упражнение добавлено") { try WorkoutProgram.addExercise($0, weekday: weekday, name: name) }
                // The new one opens so its sets and weight can be set at once; the rest stay folded.
                if let added = day?.exercises.last?.id { expanded.insert(added) }
            }
        }
        .alert("Название упражнения", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Название", text: $renameText)
            Button("Сохранить") {
                if let target = renaming {
                    let name = renameText
                    IconStore.shared.carry(from: .exercise(target.name), to: .exercise(name))
                    store.updateProgram(label: "Упражнение переименовано") { try WorkoutProgram.updateExercise($0, weekday: weekday, id: target.id) { $0.name = name } }
                }
                renaming = nil
            }
            Button("Отмена", role: .cancel) { renaming = nil }
        }
    }

    // MARK: - Parts

    private var dayChips: some View {
        HStack(spacing: DS.Metrics.spacing4) {
            ForEach(1...7, id: \.self) { value in
                let isSelected = value == weekday
                let isTraining = WorkoutProgram.day(store.program, weekday: value) != nil
                Button {
                    weekday = value
                } label: {
                    VStack(spacing: 3) {
                        Text(Self.shortNames[value - 1])
                            .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                        Circle()
                            .fill(isSelected ? DS.Colors.canvas : accent)
                            .frame(width: 5, height: 5)
                            .opacity(isTraining ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: DS.Metrics.minHitTarget)
                    .foregroundColor(isSelected ? DS.Colors.canvas : DS.Colors.textPrimary)
                    .background(
                        RoundedRectangle(cornerRadius: DS.Metrics.innerRadius)
                            .fill(isSelected ? accent : DS.Colors.surface)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(Self.fullNames[value - 1])\(isTraining ? ", тренировка" : ", отдых")")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func dayTitleField(_ day: WorkoutDayPlan) -> some View {
        VStack(alignment: .leading, spacing: DS.Metrics.spacing8) {
            HStack {
                TrainingKicker(text: "Название тренировки")
                Spacer(minLength: DS.Metrics.spacing8)
                weekdayMenu
            }
            HStack(spacing: DS.Metrics.spacing8) {
                // Without a name of its own the day is called by its muscle groups: that name shows as the hint.
                TextField(WorkoutDayNames.title(own: nil, exercises: day.exercises.map(\.name)), text: $titleDraft)
                    .font(DS.Fonts.text(20, .semibold, relativeTo: .title3))
                    .foregroundColor(DS.Colors.textPrimary)
                    .submitLabel(.done)
                    .accessibilityLabel("Название тренировки")
                    .accessibilityIdentifier("workout-day-title")
                if titleDraft.isEmpty {
                    Image(systemName: "pencil")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(DS.Colors.textSecondary)
                        .accessibilityHidden(true)
                } else {
                    Button { titleDraft = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundColor(DS.Colors.textSecondary)
                            .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Стереть название")
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, titleDraft.isEmpty ? 14 : 2)
            .frame(minHeight: 50)
            .pill()
            .onChange(of: titleDraft) { _, text in
                // Each typed letter is too small a change to offer «Отменить».
                store.updateProgram(label: nil) { WorkoutProgram.setDayTitle($0, weekday: weekday, title: text) }
            }
        }
    }

    /// «Четверг ▾»: the training goes to another weekday, or away.
    private var weekdayMenu: some View {
        Menu {
            Section("Перенести на другой день") {
                ForEach(1...7, id: \.self) { value in
                    if value != weekday {
                        let other = WorkoutProgram.day(store.program, weekday: value)
                        Button(other.map { "\(Self.fullNames[value - 1]): поменять с «\(WorkoutDayNames.title($0))»" } ?? Self.fullNames[value - 1]) {
                            let from = weekday
                            beforeMove = (from, store.program.days)
                            store.updateProgram(label: "Тренировка перенесена") { WorkoutProgram.moveDay($0, from: from, to: value) }
                            weekday = value
                        }
                    }
                }
            }
            Button(role: .destructive) {
                let gone = weekday
                store.updateProgram(label: "День убран") { plan in
                    var next = plan
                    next.days.removeAll { $0.weekday == gone }
                    return next
                }
                onDone()
            } label: { Label("Убрать этот день", systemImage: "trash") }
        } label: {
            HStack(spacing: 5) {
                Text(Self.fullNames[weekday - 1])
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .bold))
            }
            .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
            .foregroundColor(accent)
            .frame(minHeight: DS.Metrics.minHitTarget)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("День недели: \(Self.fullNames[weekday - 1])")
        .accessibilityHint("Перенести тренировку или убрать день")
    }

    // MARK: - Exercises: folded, dragged into place, joined into one set

    /// Between two cards: room for the «В одном подходе» button.
    private static let gap: CGFloat = 32

    /// On the seam above a card: joins it with the one before into one set, or parts them.
    private func joinButton(_ exercises: [WorkoutExercisePlan], at index: Int) -> some View {
        let above = exercises[index - 1]
        let isJoined = WorkoutGroups.round(exercises, at: index).contains(index - 1)
        return Button {
            guard let id = above.id else { return }
            store.updateProgram(label: isJoined ? "Упражнения разделены" : "Теперь в одном подходе") {
                try WorkoutProgram.setJoined($0, weekday: weekday, id: id, !isJoined)
            }
        } label: {
            Label(isJoined ? "В одном подходе" : "Объединить", systemImage: "link")
                .font(DS.Fonts.text(12, .bold, relativeTo: .caption))
                .foregroundColor(isJoined ? TrainingPalette.onAccent : DS.Colors.textSecondary)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background {
                    if isJoined { Plate(color: accent, shape: Capsule(), glow: 4) }
                }
                .frame(minWidth: 120, minHeight: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel(isJoined ? "Разделить: \(above.name) и \(exercises[index].name)" : "Делать в одном подходе: \(above.name) и \(exercises[index].name)")
        .accessibilityIdentifier("workout-join-\(index)")
    }

    private func exerciseList(_ day: WorkoutDayPlan) -> some View {
        let ids = day.exercises.compactMap(\.id)
        return VStack(spacing: Self.gap) {
            ForEach(Array(day.exercises.enumerated()), id: \.element.id) { offset, exercise in
                if let id = exercise.id {
                    exerciseCard(exercise, id: id, number: offset + 1, isFirst: offset == 0, isLast: offset == day.exercises.count - 1)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                            // Frozen while dragging: the offsets below must not feed back into the targets.
                            if dragID == nil { cardFrames[id] = frame }
                        }
                        .scaleEffect(dragID == id ? 1.03 : 1)
                        .shadow(color: .black.opacity(dragID == id ? 0.45 : 0), radius: 14, y: 8)
                        .offset(y: shift(of: id, ids: ids))
                        // The card under the finger follows it exactly; only the others glide.
                        .transaction(value: dragID == id ? dragY : 0) { $0.animation = nil }
                        .overlay(alignment: .top) {
                            if offset > 0, dragID == nil {
                                joinButton(day.exercises, at: offset).offset(y: -(Self.gap + DS.Metrics.minHitTarget) / 2)
                            }
                        }
                        .zIndex(dragID == id ? 1 : 0)
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.78), value: dropIndex(ids))
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: dragID)
    }

    /// Where the dragged card would land: the number of other cards whose middle is above its middle now.
    private func dropIndex(_ ids: [String]) -> Int? {
        guard let dragID, let frame = cardFrames[dragID] else { return nil }
        let center = frame.midY + dragY
        return ids.filter { $0 != dragID && (cardFrames[$0]?.midY ?? .infinity) < center }.count
    }

    private func shift(of id: String, ids: [String]) -> CGFloat {
        guard let dragID, let from = ids.firstIndex(of: dragID), let to = dropIndex(ids),
              let index = ids.firstIndex(of: id) else { return 0 }
        if id == dragID { return dragY }
        let pitch = (cardFrames[dragID]?.height ?? 0) + Self.gap
        if from < index && index <= to { return -pitch }
        if to <= index && index < from { return pitch }
        return 0
    }

    private func dragChanged(_ id: String, _ translation: CGFloat, ids: [String]) {
        if dragID == nil {
            dragID = id
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        let before = dropIndex(ids)
        dragY = translation
        if dropIndex(ids) != before { UISelectionFeedbackGenerator().selectionChanged() }
    }

    private func dragEnded(ids: [String]) {
        guard let id = dragID, let from = ids.firstIndex(of: id) else {
            dragID = nil
            dragY = 0
            return
        }
        let to = dropIndex(ids) ?? from
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            if to != from {
                store.updateProgram(label: "Упражнение перемещено") { try WorkoutProgram.moveExercise($0, weekday: weekday, id: id, by: to - from) }
            }
            dragID = nil
            dragY = 0
        }
    }

    private func exerciseCard(_ exercise: WorkoutExercisePlan, id: String, number: Int, isFirst: Bool, isLast: Bool) -> some View {
        let ids = day?.exercises.compactMap(\.id) ?? []
        let isOpen = expanded.contains(id)
        let drag = DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { dragChanged(id, $0.translation.height, ids: ids) }
            .onEnded { _ in dragEnded(ids: ids) }
        let longPressDrag = LongPressGesture(minimumDuration: 0.35)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
            .onChanged { value in
                if case .second(true, let moved) = value {
                    dragChanged(id, moved?.translation.height ?? 0, ids: ids)
                }
            }
            .onEnded { _ in dragEnded(ids: ids) }
        return Card {
            HStack(alignment: .center, spacing: DS.Metrics.spacing8) {
                Image(systemName: "line.3.horizontal")
                    .font(DS.Fonts.text(17, .semibold, relativeTo: .body))
                    .foregroundColor(dragID == id ? accent : DS.Colors.textSecondary.opacity(0.7))
                    .frame(width: 28, height: DS.Metrics.minHitTarget)
                    .contentShape(Rectangle())
                    .highPriorityGesture(drag)
                    .accessibilityElement()
                    .accessibilityLabel("Переместить: \(exercise.name)")
                    .accessibilityAction(named: "Выше") {
                        step(id, by: -1)
                    }
                    .accessibilityAction(named: "Ниже") {
                        step(id, by: 1)
                    }
                IconPickButton(owner: .exercise(exercise.name), auto: ExerciseLook.look(exercise.name), size: 36)
                HStack(spacing: DS.Metrics.spacing8) {
                    // Folded: the number, the name and the chevron only (owner, 19.11); the target is read aloud.
                    Text("\(number). \(exercise.name)")
                        .font(DS.Fonts.text(17, .semibold, relativeTo: .headline))
                        .foregroundColor(DS.Colors.textPrimary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(DS.Fonts.text(13, .bold, relativeTo: .footnote))
                        .foregroundColor(DS.Colors.textSecondary)
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .frame(minHeight: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
                .onTapGesture { toggle(id) }
                .gesture(longPressDrag)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel("\(number). \(exercise.name)")
                .accessibilityValue(isOpen ? "раскрыто" : WorkoutFormat.exerciseSummary(exercise))
                .accessibilityHint(isOpen ? "Свернуть" : "Показать подходы, повторы и вес")
                Menu {
                    Button { renameText = exercise.name; renaming = RenameTarget(id: id, name: exercise.name) } label: {
                        Label("Переименовать", systemImage: "pencil")
                    }
                    Button { store.updateProgram(label: "Упражнение продублировано") { try WorkoutProgram.duplicateExercise($0, weekday: weekday, id: id) } } label: {
                        Label("Дублировать", systemImage: "plus.square.on.square")
                    }
                    if !isFirst {
                        Button { step(id, by: -1) } label: {
                            Label("Выше", systemImage: "arrow.up")
                        }
                    }
                    if !isLast {
                        Button { step(id, by: 1) } label: {
                            Label("Ниже", systemImage: "arrow.down")
                        }
                    }
                    // No question first: the toast offers «Отменить».
                    Button(role: .destructive) {
                        store.updateProgram(label: "Упражнение удалено") { try WorkoutProgram.deleteExercise($0, weekday: weekday, id: id) }
                    } label: {
                        Label("Удалить", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(DS.Fonts.text(17, .semibold, relativeTo: .body))
                        .foregroundColor(DS.Colors.textSecondary)
                        .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
                }
                .accessibilityLabel("Действия с упражнением")
            }

            if isOpen {
                exerciseDetails(exercise, id: id)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// «Выше» and «Ниже»: over a whole shared set at once.
    private func step(_ id: String, by offset: Int) {
        store.updateProgram(label: "Упражнение перемещено") { plan in
            guard let exercises = WorkoutProgram.day(plan, weekday: weekday)?.exercises, let index = exercises.firstIndex(where: { $0.id == id }) else { return plan }
            return try WorkoutProgram.moveExercise(plan, weekday: weekday, id: id, by: WorkoutGroups.step(exercises, from: index, by: offset))
        }
    }

    private func toggle(_ id: String) {
        guard dragID == nil else { return }
        withAnimation(DS.Motion.quick) {
            if expanded.contains(id) { expanded.remove(id) } else { expanded.insert(id) }
        }
    }

    @ViewBuilder
    private func exerciseDetails(_ exercise: WorkoutExercisePlan, id: String) -> some View {
            if exercise.groupId != nil {
                Text("Число подходов и отдых общие у упражнений в одном подходе, повторы и вес свои.")
                    .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: DS.Metrics.spacing8) {
                Text("Как считаем")
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
                ArnaSegmented("Как считаем", selection: Binding(
                    get: { exercise.kind ?? .repsWeight },
                    set: { kind in
                        edit(id) {
                            guard kind != ($0.kind ?? .repsWeight) else { return }
                            $0.kind = kind
                            $0.targetSec = ExerciseLibrary.defaultTarget(kind)
                        }
                    }
                ), options: [(.repsWeight, "Повторы"), (.time, "Время"), (.cardio, "Кардио")])
            }
            ValueStepperRow(
                title: "Подходы",
                value: "\(exercise.sets)",
                canDecrease: exercise.sets > WorkoutProgram.setsRange.lowerBound,
                canIncrease: exercise.sets < WorkoutProgram.setsRange.upperBound,
                onDecrease: { edit(id) { $0.sets -= 1 } },
                onIncrease: { edit(id) { $0.sets += 1 } }
            )
            if exercise.isTimed {
                TimeStepperRow(title: exercise.perSide ? "Время на сторону" : "Время", seconds: exercise.target, inMinutes: exercise.kind == .cardio) { value in
                    edit(id) { $0.targetSec = value }
                }
                if exercise.kind == .cardio {
                    Text("Дистанцию можно записать после подхода, по желанию.")
                        .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                        .foregroundColor(DS.Colors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                ValueStepperRow(
                    title: exercise.perSide ? "Повторы на сторону" : "Повторы",
                    value: "\(exercise.reps)",
                    canDecrease: exercise.reps > WorkoutProgram.repsRange.lowerBound,
                    canIncrease: exercise.reps < WorkoutProgram.repsRange.upperBound,
                    onDecrease: { edit(id) { $0.reps -= 1 } },
                    onIncrease: { edit(id) { $0.reps += 1 } }
                )
            }
            ValueStepperRow(
                title: "Отдых между подходами",
                value: WorkoutFormat.rest(exercise.restSeconds),
                canDecrease: exercise.restSeconds > WorkoutProgram.restRange.lowerBound,
                canIncrease: exercise.restSeconds < WorkoutProgram.restRange.upperBound,
                onDecrease: { edit(id) { $0.restSeconds -= WorkoutProgram.restStep } },
                onIncrease: { edit(id) { $0.restSeconds += WorkoutProgram.restStep } }
            )
            let afterExercise = exercise.restAfterExercise ?? exercise.restSeconds
            ValueStepperRow(
                title: "Отдых после упражнения",
                value: WorkoutFormat.rest(afterExercise),
                canDecrease: afterExercise > WorkoutProgram.restRange.lowerBound,
                canIncrease: afterExercise < WorkoutProgram.restRange.upperBound,
                onDecrease: { edit(id) { $0.restAfterExercise = afterExercise - WorkoutProgram.restStep } },
                onIncrease: { edit(id) { $0.restAfterExercise = afterExercise + WorkoutProgram.restStep } }
            )
            Toggle("На каждую сторону", isOn: Binding(
                get: { exercise.perSide },
                set: { value in edit(id) { $0.perSide = value } }
            ))
            .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
            .foregroundColor(DS.Colors.textPrimary)
            .tint(DS.Colors.workout)
            if !exercise.isTimed {
                Toggle("Свой вес", isOn: Binding(
                    get: { exercise.bodyweight ?? false },
                    set: { value in edit(id) { $0.bodyweight = value } }
                ))
                .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .tint(DS.Colors.workout)
                weightRows(exercise, id: id)
            }
    }

    /// Working weight (added load for a bodyweight exercise) and the step the progression hint adds.
    @ViewBuilder
    private func weightRows(_ exercise: WorkoutExercisePlan, id: String) -> some View {
        let bodyweight = exercise.bodyweight ?? false
        let step = exercise.weightStepKg ?? WorkoutSessionEdit.defaultStepKg
        let weight = exercise.weightKg
        ValueStepperRow(
            title: bodyweight ? "Доп. вес" : "Вес",
            value: WorkoutFormat.weight(weight, bodyweight: bodyweight),
            canDecrease: (weight ?? 0) > 0,
            canIncrease: (weight ?? 0) < WorkoutSessionEdit.weightRange.upperBound,
            onDecrease: {
                edit(id) {
                    let next = WorkoutSessionEdit.roundWeight(($0.weightKg ?? 0) - step)
                    $0.weightKg = next <= 0 ? (bodyweight ? nil : 0) : next
                }
            },
            onIncrease: {
                edit(id) { $0.weightKg = WorkoutSessionEdit.roundWeight(min(($0.weightKg ?? 0) + step, WorkoutSessionEdit.weightRange.upperBound)) }
            }
        )
        ValueStepperRow(
            title: "Шаг прибавки",
            value: WorkoutFormat.kilograms(step),
            canDecrease: step > (WorkoutFormat.steps.first ?? step),
            canIncrease: step < (WorkoutFormat.steps.last ?? step),
            onDecrease: { edit(id) { $0.weightStepKg = WorkoutFormat.steps.last(where: { $0 < step }) ?? step } },
            onIncrease: { edit(id) { $0.weightStepKg = WorkoutFormat.steps.first(where: { $0 > step }) ?? step } }
        )
    }

    private func edit(_ id: String, _ change: @escaping (inout WorkoutExercisePlan) -> Void) {
        store.updateProgram { try WorkoutProgram.updateExercise($0, weekday: weekday, id: id, change) }
    }
}

/// «Подходы   −  3  +»: a label, the value and two round buttons, with a tick on every change.
struct ValueStepperRow: View {
    let title: String
    let value: String
    let canDecrease: Bool
    let canIncrease: Bool
    let onDecrease: () -> Void
    let onIncrease: () -> Void
    /// When set, a tap on the value opens a field for typing it; the closure returns false for a number it cannot take.
    var onEnter: ((String) -> Bool)? = nil
    var allowsDecimal = false
    /// What may be typed when it is more than a number: «секунды или 1:30».
    var entryHint: String? = nil
    /// Two of these stand side by side: the title moves above the value.
    var compact = false

    @State private var entering = false
    @State private var typed = ""
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        HStack(spacing: compact ? 0 : DS.Metrics.spacing8) {
            if !compact {
                Text(title)
                    .font(DS.Fonts.text(15, .regular, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            stepButton("minus", label: "Меньше: \(title)", enabled: canDecrease, action: onDecrease)
            valueView.frame(maxWidth: compact ? .infinity : nil)
            stepButton("plus", label: "Больше: \(title)", enabled: canIncrease, action: onIncrease)
        }
        .background { if compact { Capsule().fill(DS.Colors.surfaceRaised) } }
        .sensoryFeedback(.selection, trigger: value)
        .accessibilityElement(children: .contain)
        .alert(title, isPresented: $entering) {
            TextField(entryHint ?? title, text: $typed)
                .keyboardType(allowsDecimal ? .decimalPad : entryHint == nil ? .numberPad : .numbersAndPunctuation)
            Button("Готово") { _ = onEnter?(typed) }
            Button("Отмена", role: .cancel) {}
        }
    }

    @ViewBuilder private var valueView: some View {
        let text = VStack(spacing: 0) {
            if compact {
                Text(title)
                    .font(DS.Fonts.text(11, .semibold, relativeTo: .caption2))
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(DS.Fonts.text(17, .semibold, relativeTo: .body))
                .foregroundColor(DS.Colors.textPrimary)
                .lineLimit(compact ? 1 : nil)
                .contentTransition(.numericText())
                .animation(.snappy, value: value)
        }
        .frame(minWidth: 52)
        if onEnter != nil {
            Button {
                typed = ""
                entering = true
            } label: {
                text
                    .padding(.vertical, DS.Metrics.spacing4)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(DS.Colors.textSecondary.opacity(0.35)).frame(height: 1)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title): \(value)")
            .accessibilityHint("Ввести число")
        } else {
            text
        }
    }

    /// «62,5» or «62.5» → 62.5; nil for anything that is not a number.
    static func number(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
    }

    private func stepButton(_ icon: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                .frame(width: 36, height: 36)
                .background(Circle().fill(DS.Colors.surfaceRaised))
                .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
        }
        .buttonStyle(.plain)
        .foregroundColor(enabled ? accent : DS.Colors.textSecondary.opacity(0.4))
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// A time with «−» and «+»: the step grows with it, and a tap on the value takes «1:30».
struct TimeStepperRow: View {
    let title: String
    let seconds: Int
    /// A plain typed number is minutes (a run) rather than seconds (a plank).
    let inMinutes: Bool
    var compact = false
    let onChange: (Int) -> Void

    var body: some View {
        let range = SessionExercise.targetRange
        ValueStepperRow(
            title: title,
            value: WorkoutFormat.time(seconds),
            canDecrease: seconds > range.lowerBound,
            canIncrease: seconds < range.upperBound,
            onDecrease: { onChange(max(range.lowerBound, seconds - WorkoutFormat.timeStep(seconds, down: true))) },
            onIncrease: { onChange(min(range.upperBound, seconds + WorkoutFormat.timeStep(seconds))) },
            onEnter: { text in
                guard let value = WorkoutFormat.seconds(text, inMinutes: inMinutes), range.contains(value) else { return false }
                onChange(value)
                return true
            },
            entryHint: inMinutes ? "минуты или 20:30" : "секунды или 1:30",
            compact: compact
        )
    }
}

/// Picks an exercise from the library or takes the typed name as a new one.
struct ExerciseLibrarySheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    let onPick: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                let typed = query.trimmingCharacters(in: .whitespacesAndNewlines)
                if !typed.isEmpty && !ExerciseLibrary.allExercises.contains(where: { $0.caseInsensitiveCompare(typed) == .orderedSame }) {
                    Section {
                        Button {
                            pick(typed)
                        } label: {
                            Label("Добавить «\(typed)»", systemImage: "plus.circle.fill")
                                .foregroundColor(DS.Colors.workout)
                        }
                    }
                }
                ForEach(ExerciseLibrary.search(query)) { group in
                    Section(group.title) {
                        ForEach(group.exercises, id: \.self) { name in
                            Button { pick(name) } label: {
                                HStack(spacing: 12) {
                                    ExerciseTile(name: name)
                                    Text(name).foregroundColor(DS.Colors.textPrimary)
                                }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(DS.Colors.canvas.ignoresSafeArea())
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Найти или ввести своё")
            .navigationTitle("Упражнение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
        }
    }

    private func pick(_ name: String) {
        onPick(name)
        dismiss()
    }
}

enum WorkoutFormat {
    /// 45 → «45 с», 90 → «1:30», 120 → «2:00».
    static func rest(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) с" }
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// A held set: 45 → «45 с», 75 → «1:15», 1200 → «20 мин».
    static func time(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) с" }
        return seconds >= 300 && seconds < 3600 && seconds % 60 == 0 ? "\(seconds / 60) мин" : clock(seconds)
    }

    /// 800 → «800 м», 3200 → «3,2 км».
    static func distance(_ metres: Int) -> String {
        metres < 1000 ? "\(metres) м" : number(Double(metres) / 1000) + " км"
    }

    /// «1:15», «20 мин · 3,2 км».
    static func timed(_ seconds: Int?, distanceM: Int?) -> String {
        let parts = [seconds.map(time), distanceM.map(distance)].compactMap { $0 }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    /// What one press of «+» or «−» does to a time: finer for a plank than for a run.
    static func timeStep(_ seconds: Int, down: Bool = false) -> Int {
        let at = down ? seconds - 1 : seconds
        return at < 60 ? 5 : at < 600 ? 15 : 60
    }

    /// The typed time in seconds: «1:30»; a plain number is seconds, or minutes for cardio.
    static func seconds(_ text: String, inMinutes: Bool) -> Int? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count <= 3, parts.allSatisfy({ ($0 ?? -1) >= 0 && ($0 ?? 0) < 100_000 }) else { return nil }
        let value = parts.reduce(0) { $0 * 60 + ($1 ?? 0) }
        return parts.count == 1 && inMinutes ? value * 60 : value
    }

    static func exerciseSummary(_ exercise: WorkoutExercisePlan) -> String {
        if exercise.isTimed {
            let goal = "\(exercise.sets) × \(time(exercise.target))\(exercise.perSide ? " на сторону" : "")"
            return exercise.sets == 1 ? time(exercise.target) : goal + " · отдых \(rest(exercise.restSeconds))"
        }
        var text = "\(exercise.sets) × \(exercise.reps)\(exercise.perSide ? " на сторону" : "")"
        if let weight = exercise.weightKg, weight > 0 {
            text += (exercise.bodyweight == true ? " · +" : " · ") + kilograms(weight)
        }
        return text + " · отдых \(rest(exercise.restSeconds))"
    }

    /// Steps the progression hint can add, in kilograms.
    static let steps: [Double] = [0.5, 1, 1.25, 2.5, 5, 10]

    /// 60 → «60 кг», 57.5 → «57,5 кг».
    static func kilograms(_ value: Double) -> String {
        number(value) + " кг"
    }

    private static let numberFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter
    }()

    static func number(_ value: Double) -> String {
        numberFormatter.string(from: NSNumber(value: value)) ?? String(value)
    }

    /// The weight of a target: «свой вес», «+10 кг» on top of it, «60 кг», or «—» when not set.
    static func weight(_ value: Double?, bodyweight: Bool) -> String {
        if bodyweight {
            guard let value, value > 0 else { return "свой вес" }
            return "+" + kilograms(value)
        }
        guard let value else { return "—" }
        return kilograms(value)
    }

    /// One logged set: «60 кг × 8», «+10 кг × 8», «12 повт.».
    /// Several sets in one line: «4 × 8 по 60 кг» when they are all alike, else each set in turn.
    static func sets(_ sets: [(weightKg: Double?, reps: Int?)], bodyweight: Bool) -> String {
        guard let first = sets.first else { return "" }
        let alike = sets.allSatisfy { $0.weightKg == first.weightKg && $0.reps == first.reps }
        guard alike, sets.count > 1 else {
            return sets.map { set(weight: $0.weightKg, reps: $0.reps, bodyweight: bodyweight) }.joined(separator: " · ")
        }
        let reps = first.reps.map(String.init) ?? "—"
        let load = weight(first.weightKg, bodyweight: bodyweight)
        if first.weightKg == nil && !bodyweight { return "\(sets.count) × \(reps)" }
        return "\(sets.count) × \(reps) · \(load)"
    }

    /// The same for sets of any kind.
    static func sets(_ sets: [SetLog], of exercise: SessionExercise) -> String {
        guard exercise.isTimed else { return Self.sets(sets.map { ($0.weightKg, $0.reps) }, bodyweight: exercise.bodyweight ?? false) }
        let texts = sets.map { timed($0.durationSec, distanceM: $0.distanceM) }
        return texts.count > 1 && Set(texts).count == 1 ? "\(texts.count) × \(texts[0])" : texts.joined(separator: " · ")
    }

    static func set(_ entry: SetLog, of exercise: SessionExercise) -> String {
        exercise.isTimed ? timed(entry.durationSec, distanceM: entry.distanceM)
            : set(weight: entry.weightKg, reps: entry.reps, bodyweight: exercise.bodyweight ?? false)
    }

    static func set(weight: Double?, reps: Int?, bodyweight: Bool) -> String {
        let repsText = reps.map(String.init) ?? "—"
        if bodyweight {
            guard let weight, weight > 0 else { return "\(repsText) повт." }
            return "+\(number(weight)) кг × \(repsText)"
        }
        guard let weight else { return "\(repsText) повт." }
        return "\(number(weight)) кг × \(repsText)"
    }

    /// 754 s → «12:34», 4000 s → «1:06:40».
    static func clock(_ seconds: Int) -> String {
        let s = max(0, seconds)
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// 754 s → «13 мин», 4000 s → «1 ч 7 мин».
    static func duration(_ seconds: Int) -> String {
        let minutes = Int((Double(max(0, seconds)) / 60).rounded())
        if minutes < 60 { return "\(minutes) мин" }
        return minutes % 60 == 0 ? "\(minutes / 60) ч" : "\(minutes / 60) ч \(minutes % 60) мин"
    }

    /// 1234.5 → «1,2 т», 850 → «850 кг».
    static func tonnage(_ kg: Double) -> String {
        kg >= 1000 ? number((kg / 100).rounded() / 10) + " т" : number(kg.rounded()) + " кг"
    }

    static let weekdayNames = ["Понедельник", "Вторник", "Среда", "Четверг", "Пятница", "Суббота", "Воскресенье"]
}
