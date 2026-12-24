import SwiftUI

/// A barbell from the front. `load` 0…1: pair after pair the plates slide on from the ends; a full bar is ready to lift.
struct TrainingBarbell: View {
    let load: Double
    /// The set is going on: the bar is up.
    var lifted = false
    /// Seconds a plate takes to reach its new place.
    var pace = 1.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The pictures share one scale: at 340 × 76 points the bar inside a plate is as thick as the bar itself.
    /// The glow is painted in, so a moving plate costs no more than a moving picture.
    private static let art = CGSize(width: 340, height: 76)
    /// From the middle outwards: the picture, its size with the glow, and its place on the bar from the centre.
    private static let plates: [(name: String, size: CGSize, slot: CGFloat)] = [
        ("barbell-plate", CGSize(width: 57.5, height: 95.6), 98),
        ("barbell-plate", CGSize(width: 57.5, height: 95.6), 121),
        ("barbell-plate-small", CGSize(width: 51.7, height: 86.1), 143),
    ]
    /// Where a plate starts: at the very tip of the bar.
    private static let far: CGFloat = 176

    var body: some View {
        GeometryReader { space in
            let unit = min(space.size.width / Self.art.width, space.size.height / Self.art.height)
            let width = Self.art.width * unit
            ZStack {
                Ellipse()
                    .fill(.black.opacity(lifted ? 0.16 : 0.34))
                    .frame(width: width * (lifted ? 0.66 : 0.8), height: 7)
                    .blur(radius: 4)
                    .offset(y: Self.art.height * unit / 2 + 2)
                ZStack {
                    Image("barbell-bar").resizable().frame(width: width, height: 36.7 * unit)
                    // The outer plates first: the inner ones stand closer to the eye.
                    ForEach(Self.plates.indices.reversed(), id: \.self) { index in
                        pair(index, at: Self.plates[index].slot, unit: unit)
                            .opacity(filled(index) < 1 ? 0.24 : 0)
                    }
                    ForEach(Self.plates.indices.reversed(), id: \.self) { index in
                        let on = filled(index)
                        pair(index, at: Self.far + (Self.plates[index].slot - Self.far) * CGFloat(on), unit: unit)
                            .opacity(min(on * 4, 1))
                    }
                }
                .offset(y: lifted ? -8 : 0)
            }
            .frame(width: space.size.width, height: space.size.height)
            .animation(reduceMotion ? nil : .linear(duration: pace), value: load)
            .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.35), value: lifted)
        }
        .accessibilityHidden(true)
    }

    /// How far pair `index` has come: 0 at the tip, 1 in its place.
    private func filled(_ index: Int) -> Double {
        min(max(load * Double(Self.plates.count) - Double(index), 0), 1)
    }

    private func pair(_ index: Int, at place: CGFloat, unit: CGFloat) -> some View {
        let plate = Self.plates[index]
        return ZStack {
            ForEach([-1, 1], id: \.self) { side in
                Image(plate.name)
                    .resizable()
                    .frame(width: plate.size.width * unit, height: plate.size.height * unit)
                    // Drawn for the left end; the right one is its mirror.
                    .scaleEffect(x: CGFloat(-side))
                    .offset(x: CGFloat(side) * place * unit)
            }
        }
    }
}

/// The loaded bar of a timed set: it stands dim and fills with light from the left as the goal gets closer.
struct TrainingLightBar: View {
    let fraction: Double
    var lifted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            TrainingBarbell(load: 1, lifted: lifted).saturation(0.35).opacity(0.4)
            TrainingBarbell(load: 1, lifted: lifted).mask {
                Rectangle()
                    // Taller than the bar: the glow of a lifted plate reaches over its frame.
                    .padding(.vertical, -24)
                    .scaleEffect(x: min(max(fraction, 0), 1), anchor: .leading)
                    .animation(reduceMotion ? nil : .linear(duration: 0.5), value: fraction)
            }
        }
        .aspectRatio(340 / 76, contentMode: .fit)
    }
}

/// «ДЗЫНЬ!» when the rest has run out: the skewed tag, gently pulsing unless motion is reduced.
struct TrainingDzyn: View {
    @Environment(\.sectionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isUp = false

    var body: some View {
        SkewTag("ДЗЫНЬ!", color: accent)
            .scaleEffect(isUp ? 1.12 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45).repeatForever(autoreverses: true), value: isUp)
            .onAppear { isUp = !reduceMotion }
            .accessibilityLabel("Дзынь, отдых окончен")
    }
}

/// The phase, the set in progress, the set or rest clock and the barbell that gets loaded while one rests;
/// the rest's own buttons are right under it. Ticks the store when a countdown runs out while the screen is open.
struct WorkoutTimerCard: View {
    @ObservedObject var store: WorkoutStore
    let session: WorkoutSessionState
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.5)) { context in
            let now = max(session.lastNow, Int64(context.date.timeIntervalSince1970 * 1000))
            let remaining = (try? WorkoutDomain.remainingSeconds(state: session, now: now)) ?? 0
            let elapsed = WorkoutDomain.elapsedWorkSeconds(state: session, now: now)
            let waits = session.phase == .preparing || session.phase == .resting || session.phase == .paused
            // A timed set in progress: its goal, and what is left of it once the countdown runs.
            let goal = session.phase == .working ? session.timerTarget : nil
            let left = WorkoutDomain.setTimerRemaining(state: session, now: now)
            let isOver = left.map { $0 <= 0 } ?? false
            let face = goal.map { goal in Face(seconds: left ?? goal, countsDown: true) }
                ?? Face(seconds: elapsed ?? remaining, countsDown: elapsed == nil)

            VStack(spacing: DS.Metrics.spacing12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        phaseLabel(isOver: isOver)
                        Circle().fill(DS.Colors.textMuted).frame(width: 4, height: 4).accessibilityHidden(true)
                        setLabel
                    }
                    VStack(spacing: 2) { phaseLabel(isOver: isOver); setLabel }
                }
                let bar = Group {
                    if let goal {
                        TrainingLightBar(fraction: Double(session.heldMs(now: now) ?? 0) / Double(goal * 1000), lifted: session.timer?.startedAt != nil)
                    } else {
                        TrainingBarbell(load: waits ? WorkoutProgress.fraction(session, remainingSeconds: remaining) : 1, lifted: session.phase == .working)
                    }
                }
                if session.round.count > 1 {
                    // Side by side: the exercises of a shared set need the room below.
                    HStack(spacing: 16) {
                        clock(face, size: 46)
                        bar.frame(height: 48)
                    }
                } else {
                    clock(face, size: 66)
                    bar.frame(height: 76).frame(maxWidth: 340)
                }
                if let goal, let index = session.timedIndex {
                    HStack(spacing: DS.Metrics.spacing8) {
                        Chip(text: "Цель \(WorkoutFormat.time(goal))", icon: "flag.checkered")
                        if let best = store.recordText(session.exercises[index]) { Chip(text: "Рекорд \(best)", icon: "trophy", iconColor: accent) }
                    }
                }
                if session.phase == .alerting {
                    HStack(spacing: 10) {
                        TrainingDzyn()
                        Text(WorkoutDomain.isLastSet(session) ? "Можно завершать" : "Следующий подход уже идёт")
                            .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                            .foregroundColor(DS.Colors.textSecondary)
                    }
                }
                if session.phase == .resting || session.phase == .paused || session.phase == .alerting || goal != nil {
                    WorkoutActionButtons(store: store, session: session)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .block(radius: 24)
            .sensoryFeedback(trigger: isOver) { _, over in over ? .success : nil }
            .onChange(of: context.date) { _, _ in
                if session.phase == .preparing || session.phase == .resting,
                   let deadline = session.deadline, now >= deadline {
                    store.dispatch(command: .tick(), now: now)
                }
            }
        }
    }

    /// What the big clock shows.
    private struct Face {
        let seconds: Int
        let countsDown: Bool
    }

    private func clock(_ face: Face, size: CGFloat) -> some View {
        Text(timerText(face))
            .font(DS.Fonts.display(size, relativeTo: .largeTitle))
            .monospacedDigit()
            .foregroundColor(DS.Colors.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .shadow(color: DS.Colors.drop, radius: 3, y: 2)
            .contentTransition(.numericText(countsDown: face.countsDown))
            .animation(.snappy, value: face.seconds)
            .accessibilityIdentifier("workout.clock")
            .padding(.vertical, -6)
    }

    private func phaseLabel(isOver: Bool) -> some View {
        let title = phaseTitle(isOver: isOver)
        return Text(title)
            .textCase(.uppercase)
            .font(DS.Fonts.text(14, .heavy, relativeTo: .caption))
            .tracking(0.8)
            .lineLimit(1)
            .foregroundColor(isOver ? DS.Colors.positive : phaseColor(session.phase))
            .accessibilityLabel(title)
    }

    private var setLabel: some View {
        Text(setHeader(session.exercises[session.exerciseIndex]))
            .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
            .foregroundColor(DS.Colors.textSecondary)
            .lineLimit(1)
    }

    /// «Подход 2 из 4». Once the rest has run out the clock already counts the next set, so the header names that one.
    private func setHeader(_ exercise: SessionExercise) -> String {
        guard session.phase == .alerting, let next = WorkoutDomain.nextSet(session) else {
            return "Подход \(session.setIndex + 1) из \(exercise.rests.count)"
        }
        guard next.exercise == session.exerciseIndex else {
            return "Далее: \(WorkoutGroups.round(session.exercises, at: next.exercise).map { session.exercises[$0].baseName }.joined(separator: " + "))"
        }
        return "Подход \(next.set + 1) из \(exercise.rests.count)"
    }

    /// Past the goal of a timed set the clock goes on: «+00:05».
    private func timerText(_ face: Face) -> String {
        if session.phase == .working && face.countsDown && session.timedIndex == nil { return "—:—" }
        let seconds = abs(face.seconds)
        return (face.seconds < 0 ? "+" : "") + String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func phaseTitle(isOver: Bool) -> String {
        if isOver { return "Цель достигнута" }
        switch session.phase {
        case .preparing: return "Подготовка"
        case .working where session.timer?.heldMs != nil: return "Отсчёт на паузе"
        case .working where session.isTimerStarted: return "Отсчёт идёт"
        case .working: return "Рабочий подход"
        case .resting: return "Отдых"
        case .paused: return "Отдых на паузе"
        case .alerting: return "Отдых окончен"
        case .complete: return "Завершено"
        }
    }

    private func phaseColor(_ phase: WorkoutPhase) -> Color {
        switch phase {
        case .paused: return DS.Colors.warning
        case .working: return DS.Colors.textPrimary
        default: return accent
        }
    }
}
