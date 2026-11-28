import SwiftUI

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
