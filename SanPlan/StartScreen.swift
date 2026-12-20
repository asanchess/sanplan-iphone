import SwiftUI

/// What the person sees while the app starts. The system's launch screen (Info.plist, `UILaunchScreen`) draws the hero
/// on the same colour at the same place, so the two read as one; here the hero gets its worn skin and walks.
/// It leaves as soon as the first section is on the screen: nothing holds it longer.
struct StartScreen: View {
    /// Of `LaunchMascot`, so that nothing jumps when the app takes over from the launch screen.
    private static let hero = CGSize(width: 96, height: 413.0 / 3)

    @ObservedObject private var wardrobe = MascotWardrobe.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date()
    @State private var shown = false

    var body: some View {
        ZStack {
            DS.Colors.canvas
            RadialGradient(colors: [DS.Colors.today.vivid.opacity(0.4), DS.Colors.today.vivid.opacity(0)],
                           center: .center, startRadius: 0, endRadius: 230)
                .opacity(shown ? 1 : 0)
            TimelineView(.periodic(from: start, by: MascotFrames.walkStep)) { context in
                let step = Int(context.date.timeIntervalSince(start) / MascotFrames.walkStep)
                picture(step: step)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Self.hero.width, height: Self.hero.height)
                    .background(alignment: .bottom) {
                        Ellipse().fill(.black.opacity(0.3)).frame(width: 64, height: 9).blur(radius: 4).offset(y: 5)
                            .opacity(shown ? 1 : 0)
                    }
                    .overlay(alignment: .top) { caption(step: step) }
            }
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.easeOut(duration: 0.25)) { shown = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("A-san открывается")
        .accessibilityIdentifier("start-screen")
    }

    /// Stands for the first half-second, as on the launch screen, then walks.
    private func picture(step: Int) -> Image {
        let still = wardrobe.skinID == MascotArcs.baseSkin ? "LaunchMascot" : wardrobe.frame("idle") ?? "LaunchMascot"
        guard !reduceMotion, step >= 6 else { return Image(still) }
        return Image(wardrobe.frame("walk-\(step % MascotFrames.walkCount + 1)") ?? still)
    }

    private func caption(step: Int) -> some View {
        VStack(spacing: 14) {
            Text("A-san")
                .font(DS.Fonts.display(30))
                .foregroundColor(DS.Colors.textPrimary)
            // The five sections, lit one after another.
            HStack(spacing: 9) {
                ForEach(Array(MainTab.ordered.enumerated()), id: \.element) { index, tab in
                    let isOn = !reduceMotion && step / 3 % MainTab.ordered.count == index
                    Circle()
                        .fill(tab.accent.vivid)
                        .frame(width: 9, height: 9)
                        .scaleEffect(isOn ? 1.35 : 1)
                        .opacity(isOn || reduceMotion ? 1 : 0.4)
                        .animation(.easeOut(duration: 0.2), value: isOn)
                }
            }
        }
        .fixedSize()
        .offset(y: Self.hero.height + 26)
        .opacity(shown ? 1 : 0)
    }
}
