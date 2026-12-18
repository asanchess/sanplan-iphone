import SwiftUI

/// The input field of «Планы»: a 56 pt pill «Что запланировать?» and the «Разобрать» button; the «+» of the bar opens it.
/// The mic sits inside the field; live speech streams into the same text, which stays editable.
/// What «Разобрать» does depends on the tab: a plan (AI parse), a habit or a goal. Nothing is saved before «Понял так».
struct PlansComposerBar: View {
    let placeholder: String
    /// Opened by the «+»: an empty field brings the keyboard up at once.
    let isOpen: Bool
    @Binding var text: String
    let isListening: Bool
    let level: Float
    let isBusy: Bool
    let onMic: () -> Void
    let onParse: () -> Void
    let onClear: () -> Void

    @Environment(\.sectionAccent) private var accent
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    private var hasText: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(alignment: .bottom, spacing: 10) {
            HStack(alignment: .bottom, spacing: 2) {
                TextField(text: $text, prompt: Text(placeholder).foregroundColor(DS.Colors.textMuted), axis: .vertical) {
                    Text(placeholder)
                }
                .lineLimit(1...5)
                .font(DS.Fonts.text(17, .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .tint(accent)
                .focused($focused)
                .padding(.vertical, 16)
                .accessibilityLabel(placeholder)

                if hasText && !isListening {
                    Button(action: onClear) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundColor(DS.Colors.textMuted)
                            .frame(width: 36, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 6)
                    .accessibilityLabel("Очистить")
                }

                micButton
                    .padding(.bottom, 6)
            }
            .padding(.leading, 18)
            .padding(.trailing, 6)
            .frame(minHeight: 56)
            .background(DS.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(focused || isListening ? accent : DS.Colors.edge, lineWidth: focused || isListening ? 2 : 1)
            )
            .tourTarget("plans.composer")

            Button(action: onParse) {
                ZStack {
                    Text("Разобрать").opacity(isBusy ? 0 : 1)
                    if isBusy {
                        ProgressView().tint(DS.Colors.canvas)
                    }
                }
                .font(DS.Fonts.text(15, .heavy, relativeTo: .subheadline))
                // Empty field: a quiet grey pill with readable text, not the section colour at half strength.
                .foregroundColor(hasText || isBusy ? DS.Colors.ink : DS.Colors.textSecondary)
                .padding(.horizontal, 18)
                .frame(height: 56)
                .background(hasText || isBusy ? accent.vivid : DS.Colors.surfaceRaised, in: Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(!hasText || isBusy)
            .accessibilityLabel(isBusy ? "Разбираю" : "Разобрать")
        }
        .padding(.horizontal, DS.Metrics.screenGutter)
        .padding(.vertical, 8)
        .background(DS.Colors.canvas.opacity(0.97))
        .task(id: isOpen) { if isOpen && !hasText { focused = true } }
    }

    private var micButton: some View {
        Button(action: onMic) {
            ZStack {
                Circle().fill(isListening ? accent : accent.opacity(0.16))
                if isListening && !reduceMotion {
                    Circle()
                        .stroke(accent.opacity(0.45), lineWidth: 2)
                        .scaleEffect(1 + CGFloat(level) * 0.5)
                        .animation(.linear(duration: 0.1), value: level)
                }
                Image(systemName: isListening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(isListening ? DS.Colors.canvas : accent)
            }
            .frame(width: 36, height: 36)
            .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isListening ? "Остановить диктовку" : "Диктовать")
        .sensoryFeedback(.impact(weight: .light), trigger: isListening)
    }
}
