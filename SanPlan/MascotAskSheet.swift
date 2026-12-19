import SwiftUI

/// What a tap on the mascot opens (docs/design/ui-2026-12/07-mascot.webp): the mascot sits on the edge of a panel that offers
/// to explain the screen or takes a question. Each question stands alone, so only the last one is shown.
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
    @State private var height: CGFloat = 520
    @State private var shown = false
    @State private var pulled: CGFloat = 0
    /// Everything fits, so a drag pulls the window down instead of scrolling it.
    @State private var fits = true

    private var draft: String { inputs.ask.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var listening: Bool { dictation.isListening(to: .ask) }
    private var waiting: Bool { question != nil && answer == nil }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(shown ? 0.55 : 0)
                .ignoresSafeArea()
                .onTapGesture { close() }
                .accessibilityHidden(true)
            // Scrolls only when large text or the keyboard leaves no room.
            ScrollView {
                VStack(spacing: 0) {
                    hero
                    panel
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 12)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .scrollClipDisabled()
            .frame(maxHeight: height)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fits = $0 > height - 1 }
            .offset(y: shown || reduceMotion ? pulled : height + 80)
            .opacity(shown || !reduceMotion ? 1 : 0)
            .highPriorityGesture(DragGesture(minimumDistance: 14)
                .onChanged { pulled = max($0.translation.height, 0) }
                .onEnded { value in
                    if value.predictedEndTranslation.height > 140 { close() } else { withAnimation(.spring(duration: 0.3)) { pulled = 0 } }
                }, including: fits && !focused ? .all : .subviews)
        }
        .ignoresSafeArea(.container, edges: .bottom)
        .presentationBackground(.clear)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: focused)
        .accessibilityAction(.escape) { close() }
        .onAppear { withAnimation(reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.38, bounce: 0.12)) { shown = true } }
        .onDisappear { if listening { dictation.stop() } }
        .task { if let asked = ScreenshotRoute.question { send(asked) } }
    }

    private func close(explain: Bool = false) {
        guard shown else { return }
        focused = false
        withAnimation(.easeIn(duration: reduceMotion ? 0.15 : 0.22)) { shown = false } completion: { onClose(explain) }
    }

    /// The walking mascot's seated picture, in the worn look; its empty upper half stays above the frame.
    private var hero: some View {
        Image(MascotWardrobe.shared.frame(MascotPoseKey.rest.rawValue) ?? MascotWardrobe.shared.heroImage(.rest))
            .resizable()
            .scaledToFit()
            .frame(height: 200)
            .frame(maxWidth: .infinity, minHeight: 100, maxHeight: 100, alignment: .bottomLeading)
            .contentShape(Rectangle())
            .onTapGesture { close() }
            .padding(.bottom, -18)
            .zIndex(1)
            .accessibilityHidden(true)
    }

    private var panel: some View {
        let shape = RoundedRectangle(cornerRadius: 40, style: .continuous)
        return VStack(spacing: 14) {
            if let question {
                exchange(question)
            } else if !focused {
                explain
                divider
                chips
            }
            field
            if let error = dictation.errorMessage, !listening {
                Text(error).font(DS.Fonts.text(13, .regular, relativeTo: .footnote)).foregroundColor(DS.Colors.destructive)
            }
            footer
        }
        .padding(.horizontal, 16)
        .padding(.top, 28)
        .padding(.bottom, 16)
        // The finish of `block()`, which would make the panel one more edge for the walking mascot.
        .background {
            shape.fill(DS.Colors.surface)
                .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.07), .clear], startPoint: .top, endPoint: .center)))
        }
        .overlay(shape.strokeBorder(Color.litEdge, lineWidth: 1).allowsHitTesting(false))
    }

    // MARK: «Объяснить этот экран?»

    private var explain: some View {
        VStack(spacing: 14) {
            Text("Объяснить этот экран?")
                .font(DS.Fonts.display(26, relativeTo: .title))
                .foregroundColor(DS.Colors.textPrimary)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
                Button { close(explain: true) } label: {
                    Text("Да")
                        .font(DS.Fonts.text(17, .bold))
                        .foregroundColor(DS.Colors.ink)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(tab.accent.satin, in: Capsule())
                        .contentShape(Capsule())
                }
                .accessibilityIdentifier("pet-help-yes")
                Button { close() } label: {
                    Text("Нет")
                        .font(DS.Fonts.text(17, .bold))
                        .foregroundColor(DS.Colors.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .pill()
                        .contentShape(Capsule())
                }
                .accessibilityIdentifier("pet-help-no")
            }
            .buttonStyle(PressScaleStyle())
        }
    }

    private var divider: some View {
        HStack(spacing: 12) {
            Rectangle().fill(DS.Colors.hairline).frame(height: 1)
            Text("Или спросите сами")
                .font(DS.Fonts.text(14, .medium, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textSecondary)
                .fixedSize()
            Rectangle().fill(DS.Colors.hairline).frame(height: 1)
        }
    }

    private var chips: some View {
        let ready = AppHelp.suggestions(tab)
        return VStack(spacing: 8) {
            HStack(spacing: 8) { ForEach(ready.prefix(2), id: \.self) { chip($0).frame(maxWidth: .infinity) } }
                .fixedSize(horizontal: false, vertical: true)
            ForEach(ready.dropFirst(2), id: \.self) { chip($0).fixedSize(horizontal: false, vertical: true).containerRelativeFrame(.horizontal) { width, _ in width * 0.6 } }
        }
    }

    private func chip(_ text: String) -> some View {
        Button { send(text) } label: {
            Text(text)
                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44, maxHeight: .infinity)
                .background(DS.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.litEdge, lineWidth: 1))
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
    }

    // MARK: The question and its answer

    private func exchange(_ question: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(question)
                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(tab.accent.satin, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(.leading, 70)
                .frame(maxWidth: .infinity, alignment: .trailing)
            if let answer {
                VStack(alignment: .leading, spacing: 6) {
                    Text(answer.text)
                        .font(DS.Fonts.text(17))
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
                }
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                HStack(spacing: 8) {
                    followUp("Объяснить экран") { close(explain: true) }.accessibilityIdentifier("pet-help-yes")
                    followUp("Закрыть") { close() }.accessibilityIdentifier("pet-help-no")
                }
            } else {
                HStack(spacing: 10) {
                    ProgressView().tint(tab.accent)
                    Text("Ищу в справке…").font(DS.Fonts.text(17)).foregroundColor(DS.Colors.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func followUp(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .pill()
                .contentShape(Capsule())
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
                    .background(tab.accent.satin, in: Circle())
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
        Label("Суммы и заметки остаются в телефоне. На вопросы о приложении отвечает Gemini (Google).", systemImage: "lock")
            .font(DS.Fonts.text(12, .regular, relativeTo: .caption))
            .foregroundColor(DS.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity)
    }
}
