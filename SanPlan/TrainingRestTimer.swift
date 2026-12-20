import SwiftUI

/// A barbell from the front. `load` 0…1: pair after pair the plates slide on from the ends; a full bar is ready to lift.
struct TrainingBarbell: View {
    let load: Double
    /// The set is going on: the bar is up.
    var lifted = false
    /// Seconds a plate takes to reach its new place.
    var pace = 1.0
    @Environment(\.sectionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Heights from the middle outwards.
    private static let plates: [CGFloat] = [1, 1, 0.8]
    private static let steel = LinearGradient(colors: [0xF2ECFF, 0xB4A6D6, 0x75659C, 0x4A3C6E].map { DS.Colors.hex($0) },
                                              startPoint: .top, endPoint: .bottom)

    var body: some View {
        GeometryReader { space in
            let width = space.size.width, tall = space.size.height
            ZStack {
                Ellipse()
                    .fill(.black.opacity(lifted ? 0.16 : 0.34))
                    .frame(width: width * (lifted ? 0.66 : 0.8), height: 7)
                    .blur(radius: 4)
                    .offset(y: tall / 2 + 2)
                ZStack {
                    bar(width: width, tall: tall)
                    ForEach(Self.plates.indices, id: \.self) { index in
                        pair(index, width: width, tall: tall)
                    }
                }
                .offset(y: lifted ? -8 : 0)
            }
            .frame(width: width, height: tall)
            .animation(reduceMotion ? nil : .linear(duration: pace), value: load)
            .animation(reduceMotion ? nil : .spring(duration: 0.5, bounce: 0.35), value: lifted)
        }
        .accessibilityHidden(true)
    }

    private func bar(width: CGFloat, tall: CGFloat) -> some View {
        ZStack {
            Capsule().fill(Self.steel).frame(height: max(tall * 0.13, 7))
            HStack(spacing: 6) {
                ForEach(0..<9, id: \.self) { _ in
                    Capsule().fill(DS.Colors.hex(0x3A2C5A).opacity(0.7)).frame(width: 1.2, height: tall * 0.09).rotationEffect(.degrees(-28))
                }
            }
            ForEach([-1, 1], id: \.self) { side in
                RoundedRectangle(cornerRadius: 3, style: .continuous)
                    .fill(Self.steel)
                    .frame(width: 9, height: tall * 0.36)
                    .offset(x: CGFloat(side) * width * 0.15)
            }
        }
    }

    /// One pair: a dashed place on the bar, and the plates on their way to it.
    private func pair(_ index: Int, width: CGFloat, tall: CGFloat) -> some View {
        let thick = min(width * 0.054, 19)
        let slot = width * 0.2 + CGFloat(index) * (thick + 4)
        let far = (width - thick) / 2
        let on = min(max(load * Double(Self.plates.count) - Double(index), 0), 1)
        let x = far + (slot - far) * CGFloat(on)
        let shape = RoundedRectangle(cornerRadius: thick * 0.34, style: .continuous)
        return ForEach([-1, 1], id: \.self) { side in
            shape.strokeBorder(DS.Colors.edgeLit, style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                .opacity(on < 1 ? 0.8 : 0)
                .frame(width: thick, height: tall * Self.plates[index])
                .offset(x: CGFloat(side) * slot)
            Plate(color: accent, shape: shape, glow: 6)
                .overlay(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.35)).frame(width: 3).padding(.vertical, 7).padding(.leading, 3)
                }
                .frame(width: thick, height: tall * Self.plates[index])
                .opacity(min(on * 8, 1))
                .offset(x: CGFloat(side) * x)
        }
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

            VStack(spacing: DS.Metrics.spacing12) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        phaseLabel
                        Circle().fill(DS.Colors.textMuted).frame(width: 4, height: 4).accessibilityHidden(true)
                        setLabel
                    }
                    VStack(spacing: 2) { phaseLabel; setLabel }
                }
                Text(timerText(seconds: elapsed ?? remaining, hasStopwatch: elapsed != nil))
                    .font(DS.Fonts.display(66, relativeTo: .largeTitle))
                    .monospacedDigit()
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .shadow(color: DS.Colors.drop, radius: 3, y: 2)
                    .contentTransition(.numericText(countsDown: elapsed == nil))
                    .animation(.snappy, value: elapsed ?? remaining)
                    .accessibilityIdentifier("workout.clock")
                    .padding(.vertical, -6)
                TrainingBarbell(load: waits ? WorkoutProgress.fraction(session, remainingSeconds: remaining) : 1, lifted: session.phase == .working)
                    .frame(height: 76)
                    .frame(maxWidth: 340)
                if session.phase == .alerting {
                    HStack(spacing: 10) {
                        TrainingDzyn()
                        Text(WorkoutDomain.isLastSet(session) ? "Можно завершать" : "Следующий подход уже идёт")
                            .font(DS.Fonts.text(14, .medium, relativeTo: .footnote))
                            .foregroundColor(DS.Colors.textSecondary)
                    }
                }
                if session.phase == .resting || session.phase == .paused || session.phase == .alerting {
                    WorkoutActionButtons(store: store, session: session)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity)
            .block(radius: 24)
            .onChange(of: context.date) { _, _ in
                if session.phase == .preparing || session.phase == .resting,
                   let deadline = session.deadline, now >= deadline {
                    store.dispatch(command: .tick(), now: now)
                }
            }
        }
    }

    private var phaseLabel: some View {
        Text(phaseTitle(session.phase))
            .textCase(.uppercase)
            .font(DS.Fonts.text(14, .heavy, relativeTo: .caption))
            .tracking(0.8)
            .lineLimit(1)
            .foregroundColor(phaseColor(session.phase))
            .accessibilityLabel(phaseTitle(session.phase))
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
            return "Далее: \(session.exercises[next.exercise].baseName)"
        }
        return "Подход \(next.set + 1) из \(exercise.rests.count)"
    }

    private func timerText(seconds: Int, hasStopwatch: Bool) -> String {
        if session.phase == .working && !hasStopwatch { return "—:—" }
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    private func phaseTitle(_ phase: WorkoutPhase) -> String {
        switch phase {
        case .preparing: return "Подготовка"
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
