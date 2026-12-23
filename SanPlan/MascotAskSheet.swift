import SwiftUI

/// What a tap on the mascot opens: a talk over the darkened screen. The mascot speaks in bubbles, the person answers with
/// ready bubbles, by typing or by voice. Each question stands alone, so only the last one is shown.
/// A clear full-screen cover, not a sheet: iOS puts its own glass card under a sheet and cuts the mascot off at its edge.
struct MascotAskSheet: View {
    let tab: MainTab
    @ObservedObject var inputs: InputDrafts
    @ObservedObject var dictation: SpeechDictation
    let data: () -> AskData
    /// Takes the cover away; true: «Да», explain the screen.
    let onClose: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var question: String?
    /// nil while the answer is on its way.
    @State private var answer: HelpAnswer?
    @State private var height: CGFloat = 420
    @State private var shown = false
    /// The bubbles come out once the mascot is there to say them.
    @State private var talks = false
    @State private var blinks = false
    @State private var pulled: CGFloat = 0
    /// Everything fits, so a drag pulls the window down instead of scrolling it.
    @State private var fits = true

    private var draft: String { inputs.ask.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var listening: Bool { dictation.isListening(to: .ask) }
    private var waiting: Bool { question != nil && answer == nil }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(shown ? 0.68 : 0)
                .ignoresSafeArea()
                .onTapGesture { close() }
                .accessibilityHidden(true)
            VStack(spacing: 10) {
                // Scrolls only when a long answer, large text or the keyboard leaves no room.
                ScrollView {
                    talk
                        .background(Color.clear.contentShape(Rectangle()).onTapGesture { close() }.accessibilityHidden(true))
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .frame(maxHeight: height)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fits = $0 > height - 1 }
                field
                if let error = dictation.errorMessage, !listening {
                    Text(error).font(DS.Fonts.text(13, .medium, relativeTo: .footnote)).foregroundColor(.white)
                }
                footer
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 14)
            .offset(y: shown || reduceMotion ? pulled : height + 160)
            .opacity(shown || !reduceMotion ? 1 : 0)
            .highPriorityGesture(DragGesture(minimumDistance: 14)
                .onChanged { pulled = max($0.translation.height, 0) }
                .onEnded { value in
                    if value.predictedEndTranslation.height > 140 { close() } else { withAnimation(DS.Motion.quick) { pulled = 0 } }
                }, including: fits && !focused ? .all : .subviews)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .presentationBackground(.clear)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: focused)
        .accessibilityAction(.escape) { close() }
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.38, bounce: 0.12)) { shown = true }
            withAnimation(reduceMotion ? nil : Animation.spring(duration: 0.34, bounce: 0.28).delay(0.2)) { talks = true }
        }
        .onDisappear { if listening { dictation.stop() } }
        .task { if let asked = ScreenshotRoute.question { send(asked) } }
        .task {
            while !reduceMotion, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(MascotFrames.blinkEvery))
                blinks = true
                try? await Task.sleep(for: .seconds(MascotFrames.blinkLasts))
                blinks = false
            }
        }
    }

    private func close(explain: Bool = false) {
        guard shown else { return }
        focused = false
        withAnimation(.easeIn(duration: reduceMotion ? 0.15 : 0.22)) { shown = false } completion: { onClose(explain) }
    }

    // MARK: The talk

    /// The words above the mascot's head, the mascot on the field, and beside it what one can answer.
    private var talk: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let question { asked(question) }
            said
                .scaleEffect(talks ? 1 : 0.6, anchor: UnitPoint(x: 0.15, y: 1))
                .opacity(talks ? 1 : 0)
            HStack(alignment: .bottom, spacing: 6) {
                hero
                replies
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.bottom, 8)
                    .scaleEffect(talks ? 1 : 0.8, anchor: .trailing)
                    .opacity(talks ? 1 : 0)
            }
        }
        .padding(.top, 12)
    }

    /// Full height: the face is what one talks to. It waits, thinks over the question and points at the answer.
    private var hero: some View {
        let pose: MascotPoseKey = answer == nil ? .think : .point
        let frame = question == nil ? (blinks ? "blink" : "idle") : pose.rawValue
        let tall: CGFloat = focused ? 150 : 260
        return Image(MascotWardrobe.shared.frame(frame) ?? MascotWardrobe.shared.heroImage(pose))
            .resizable()
            // Its own size first: the narrower frame below would shrink it to fit.
            .frame(width: tall * 480 / 688, height: tall)
            // The picture has empty sides and an empty top.
            .frame(width: tall * 0.46, height: tall * 0.8, alignment: .bottom)
            .padding(.bottom, -tall * 0.045)
            .shadow(color: .black.opacity(0.5), radius: 8, y: 4)
            .contentShape(Rectangle())
            .onTapGesture { close() }
            .accessibilityHidden(true)
    }

    /// The person's own bubble.
    private func asked(_ question: String) -> some View {
        Text(question)
            .font(DS.Fonts.text(16, .medium))
            .foregroundColor(DS.Colors.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .plate(tab.accent, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .padding(.leading, 70)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// What the mascot says now.
    private var said: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let answer {
                Text(answer.text)
                    .font(DS.Fonts.text(17, .medium))
                    .foregroundColor(DS.Colors.textPrimary)
                    .accessibilityIdentifier("pet-answer")
                ForEach(answer.lines, id: \.self) { line in
                    Text(line).font(DS.Fonts.text(15, .regular, relativeTo: .subheadline)).foregroundColor(DS.Colors.textSecondary)
                }
                if answer.onPhone {
                    Label("Посчитано на телефоне", systemImage: "iphone")
                        .font(DS.Fonts.text(13, .medium, relativeTo: .footnote))
                        .foregroundColor(tab.accent)
                }
            } else if question != nil {
                PhaseAnimator(reduceMotion ? [0] : [0, 1, 2]) { lit in
                    HStack(spacing: 7) {
                        ForEach(0..<3, id: \.self) { dot in
                            Circle().fill(tab.accent).frame(width: 9, height: 9)
                                .opacity(dot == lit ? 1 : 0.4)
                                .scaleEffect(dot == lit ? 1.2 : 1)
                        }
                    }
                } animation: { _ in .easeInOut(duration: 0.25) }
                    .frame(height: 24)
                    .accessibilityElement()
                    .accessibilityLabel("Ищу ответ")
            } else {
                Text("Объяснить этот экран?")
                    .font(DS.Fonts.display(22, relativeTo: .title2))
                    .foregroundColor(DS.Colors.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text("Или спросите сами, текстом или голосом.")
                    .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .padding(.bottom, SpeechBubble.tail)
        .background {
            SpeechBubble().fill(DS.Colors.surface)
                .overlay(SpeechBubble().fill(LinearGradient(colors: [.white.opacity(0.1), .clear], startPoint: .top, endPoint: .center)))
                .overlay(SpeechBubble().stroke(Color.litEdge, lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
        }
        .animation(reduceMotion ? nil : DS.Motion.quick, value: answer != nil)
    }

    /// Ready answers: before a question the explanation and examples, after it the same without the one just asked.
    @ViewBuilder
    private var replies: some View {
        let ready = AppHelp.suggestions(tab).filter { $0 != question }
        VStack(alignment: .trailing, spacing: 8) {
            if question == nil {
                if !focused {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { explain("Да"); leave("Нет") }
                        VStack(alignment: .trailing, spacing: 8) { explain("Да"); leave("Нет") }
                    }
                    ForEach(ready, id: \.self) { text in reply(text) { send(text) } }
                }
            } else if answer != nil {
                explain("Объяснить экран")
                if !focused { ForEach(ready.prefix(2), id: \.self) { text in reply(text) { send(text) } } }
                leave("Закрыть")
            }
        }
    }

    private func explain(_ title: String) -> some View {
        reply(title, main: question == nil) { close(explain: true) }.accessibilityIdentifier("pet-help-yes")
    }

    private func leave(_ title: String) -> some View {
        reply(title) { close() }.accessibilityIdentifier("pet-help-no")
    }

    private func reply(_ text: String, main: Bool = false, action: @escaping () -> Void) -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Button(action: action) {
            Text(text)
                .font(DS.Fonts.text(15, main ? .bold : .medium, relativeTo: .subheadline))
                .foregroundColor(main ? DS.Colors.ink : DS.Colors.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, main ? 24 : 16)
                .padding(.vertical, 8)
                .frame(minHeight: 44)
                .background {
                    if main {
                        Plate(color: tab.accent, shape: shape, glow: 5)
                    } else {
                        shape.fill(DS.Colors.surfaceRaised).overlay(shape.strokeBorder(tab.accent.opacity(0.7), lineWidth: 1))
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
    }

    private func send(_ text: String) {
        guard !text.isEmpty, !waiting else { return }
        if listening { dictation.stop() }
        inputs.clear(.ask)
        focused = false
        question = text
        answer = nil
        Task {
            let found = await AppHelp.answer(text, tab: tab, data: data())
            answer = found
            UIAccessibility.post(notification: .announcement, argument: ([found.text] + found.lines).joined(separator: ". "))
        }
    }

    // MARK: The field

    private var field: some View {
        HStack(spacing: 2) {
            TextField("Вопрос о приложении", text: Binding(get: { inputs.ask }, set: { inputs.edit(String($0.prefix(AppHelp.maxLength)), for: .ask) }),
                      prompt: Text("Вопрос о приложении").foregroundColor(DS.Colors.textSecondary))
                .font(DS.Fonts.text(17, .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .submitLabel(.send)
                .focused($focused)
                .onSubmit { send(draft) }
                .accessibilityIdentifier("pet-question")
            Button {
                if listening { dictation.stop() } else { Task { await dictation.start(into: .ask) } }
            } label: {
                Image(systemName: listening ? "stop.fill" : "mic")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundColor(listening ? tab.accent : DS.Colors.textPrimary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(listening ? "Остановить диктовку" : "Диктовать вопрос")
            Rectangle().fill(DS.Colors.hairline).frame(width: 1, height: 26).padding(.trailing, 4)
            // With nothing to send it opens the keyboard.
            Button { if draft.isEmpty { focused = true } else { send(draft) } } label: {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(DS.Colors.ink)
                    .frame(width: 42, height: 42)
                    .plate(tab.accent, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(waiting)
            .accessibilityLabel("Спросить")
            .accessibilityIdentifier("pet-send")
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(minHeight: 56)
        .pill()
        .overlay(Capsule().strokeBorder(tab.accent, lineWidth: focused || listening ? 2 : 0).allowsHitTesting(false))
    }

    private var footer: some View {
        Label("Про траты, планы и тренировки отвечает сам телефон. Вопрос о приложении уходит в Gemini (Google): почта, ссылки и длинные числа скрываются.", systemImage: "lock")
            .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
            .foregroundColor(.white.opacity(0.85))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}

/// A rounded bubble with a tail at the lower left, towards the head of the one who speaks.
private struct SpeechBubble: Shape {
    static let tail: CGFloat = 12

    func path(in rect: CGRect) -> Path {
        let floor = rect.maxY - Self.tail, x = rect.minX + 60
        let r = min(24, (floor - rect.minY) / 2)
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: floor), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: floor), tangent2End: CGPoint(x: rect.minX, y: floor), radius: r)
        path.addLine(to: CGPoint(x: x + 16, y: floor))
        path.addQuadCurve(to: CGPoint(x: x - 6, y: rect.maxY), control: CGPoint(x: x + 8, y: floor + 8))
        path.addQuadCurve(to: CGPoint(x: x - 6, y: floor), control: CGPoint(x: x - 2, y: floor + 6))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: floor), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: r)
        path.closeSubpath()
        return path
    }
}
