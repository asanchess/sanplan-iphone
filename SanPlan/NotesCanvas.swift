import SwiftUI
import UIKit

// The pieces of «Заметки» (docs/design/ui-2026-12/04-notes.webp): search, stickers, grid card.

/// Search: the section colour rings it while typing.
struct NotesSearchField: View {
    @Binding var query: String
    @FocusState private var focused: Bool
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(DS.Colors.textSecondary)
                .accessibilityHidden(true)
            TextField("Поиск по заметкам", text: $query, prompt: Text("Поиск").foregroundColor(DS.Colors.textSecondary))
                .font(DS.Fonts.text(17, .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
                .accessibilityIdentifier("notes-search")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundColor(DS.Colors.textSecondary)
                        .frame(width: 36, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Очистить поиск")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, query.isEmpty ? 16 : 6)
        .frame(minHeight: 46)
        .block(radius: 16)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(accent, lineWidth: focused ? 2 : 0).allowsHitTesting(false))
        .animation(.easeOut(duration: 0.18), value: focused)
    }
}

/// What a card shows under the title, and its small bottom line.
enum NoteCardText {
    /// The lines after the title; checklist items run on one line, separated by commas. A photo is not text.
    static func body(_ note: Note) -> String {
        let lines = note.text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && NotePhotos.id(in: $0) == nil }
        var out = ""
        var previousWasItem = false
        for line in lines.dropFirst() {
            let isItem = NoteText.checkbox(line) != nil
            if !out.isEmpty { out += isItem && previousWasItem ? ", " : "\n" }
            out += NoteText.displayLine(line)
            previousWasItem = isItem
        }
        return out
    }
}

/// The 44 pt pin control on a card.
struct NotePinButton: View {
    let note: Note
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "pin")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(DS.Colors.textMuted)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Закрепить: " + note.title)
    }
}

/// Pinned notes as yellow stickers: up to four in a row, narrower the more there are. The pin says «закреплено».
/// One or two still show the text; from three on only the name is left.
struct NoteStickers<Menu: View>: View {
    let notes: [Note]
    let onUnpin: (Note) -> Void
    @ViewBuilder let menu: (Note) -> Menu
    @Environment(\.sectionAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let inRow = min(notes.count, typeSize.isAccessibilitySize ? 2 : 4)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: max(inRow, 1)), spacing: 12) {
            ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                NavigationLink(value: note.id) { sticker(note, inRow: inRow) }
                    .buttonStyle(PressScaleStyle())
                    .rotationEffect(.degrees(inRow == 1 ? -0.6 : index % 2 == 0 ? -2 : 1.5))
                    .contextMenu { menu(note) }
                    .accessibilityLabel("Закреплено: " + note.title)
                    .accessibilityAction(named: "Открепить") { onUnpin(note) }
                    .accessibilityIdentifier("note-card-\(note.id)")
            }
        }
        .padding(.top, 6)
    }

    private func sticker(_ note: Note, inRow: Int) -> some View {
        let preview = inRow > 2 ? "" : NoteCardText.body(note)
        let fold: CGFloat = 15
        return VStack(alignment: inRow > 2 ? .center : .leading, spacing: 3) {
            Text(note.title)
                .font(DS.Fonts.text(inRow > 2 ? 14 : 16, .bold, relativeTo: .subheadline))
                .lineLimit(inRow > 2 ? 3 : 2)
                .minimumScaleFactor(0.75)
            if !preview.isEmpty {
                Text(preview)
                    .font(DS.Fonts.text(13, .regular, relativeTo: .footnote))
                    .lineLimit(2)
            }
        }
        .multilineTextAlignment(inRow > 2 ? .center : .leading)
        .foregroundColor(DS.Colors.ink)
        .padding(.horizontal, inRow > 2 ? 7 : 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 80, alignment: inRow > 2 ? .center : .leading)
        .background {
            StickerShape(fold: fold).fill(accent.satin)
                .shadow(color: .black.opacity(0.3), radius: 4, y: 3)
        }
        // The lifted corner.
        .overlay(alignment: .bottomTrailing) {
            Path { $0.addLines([CGPoint(x: 0, y: fold), .zero, CGPoint(x: fold, y: 0)]); $0.closeSubpath() }
                .fill(accent.vivid.mix(with: .black, by: 0.22))
                .frame(width: fold, height: fold)
        }
        .overlay(alignment: .top) {
            Image(systemName: "pin.fill")
                .font(.system(size: 15))
                .foregroundStyle(DS.Colors.destructive.vivid.gradient)
                .rotationEffect(.degrees(18))
                .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1.5)
                .offset(y: -8)
        }
        .contentShape(Rectangle())
    }
}

/// A sheet with rounded corners and the bottom right one cut off for the fold.
private struct StickerShape: Shape {
    let fold: CGFloat

    func path(in rect: CGRect) -> Path {
        let r: CGFloat = 7
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: r)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
        path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: r)
        path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY), radius: r)
        path.closeSubpath()
        return path
    }
}

/// Which notes the grid shows; offered only once there is something to tell apart.
enum NoteFilter: String, CaseIterable {
    case all = "Все"
    case lists = "Списки"
    case photos = "С фото"

    func shows(_ note: Note) -> Bool {
        switch self {
        case .all: return true
        case .lists: return note.checklistProgress != nil
        case .photos: return note.text.split(separator: "\n").contains { NotePhotos.id(in: String($0)) != nil }
        }
    }
}

/// A note in the grid: a picture by its words, the title, the text or the first boxes of a list, the date in a frame.
struct NoteGridCard: View {
    let note: Note
    let onPin: () -> Void

    var body: some View {
        let text = NoteCardText.body(note)
        let icon = TitleIcon.symbol(note.title) ?? (note.checklistProgress == nil ? "doc.text" : "checklist")
        ZStack(alignment: .bottomTrailing) {
            NavigationLink(value: note.id) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 9) {
                        IconTile(icon: icon, color: TitleIcon.color(icon), size: 34)
                        Text(note.title)
                            .font(DS.Fonts.text(15, .semibold))
                            .foregroundColor(DS.Colors.textPrimary)
                            .lineLimit(2)
                            .minimumScaleFactor(0.85)
                    }
                    if let progress = note.checklistProgress {
                        boxes
                        NoteChecklistProgress(done: progress.done, total: progress.total)
                    } else if !text.isEmpty {
                        Text(text)
                            .font(DS.Fonts.text(14, .regular, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.textSecondary)
                            .lineSpacing(1)
                            .lineLimit(4)
                    }
                    HStack(spacing: 6) {
                        Chip(text: NoteDates.card(note.updatedAt), icon: "calendar")
                        if NoteFilter.photos.shows(note) {
                            Image(systemName: "photo")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(DS.Colors.textSecondary)
                                .accessibilityLabel("С фото")
                        }
                    }
                    .padding(.trailing, 30)
                }
                .multilineTextAlignment(.leading)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .block(radius: 18)
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityIdentifier("note-card-\(note.id)")

            NotePinButton(note: note, action: onPin)
                .padding(.trailing, 1)
                .padding(.bottom, 3)
        }
    }

    /// The first three boxes of the list; the bar under them counts the rest.
    private var boxes: some View {
        let items = note.text.split(separator: "\n").map(String.init).filter { NoteText.checkbox($0) != nil }.prefix(3)
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, line in
                let done = NoteText.checkbox(line) == true
                HStack(spacing: 8) {
                    PlansCheckBox(done: done).scaleEffect(0.72).frame(width: 18, height: 18)
                    Text(NoteText.displayLine(line))
                        .font(DS.Fonts.text(14, .regular, relativeTo: .subheadline))
                        .foregroundColor(done ? DS.Colors.textSecondary : DS.Colors.textPrimary)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityValue(done ? "Отмечено" : "Не отмечено")
            }
        }
    }
}

/// Two columns: notes alternate left and right in list order.
struct NotesMasonry<Card: View>: View {
    let notes: [Note]
    @ViewBuilder let card: (Note) -> Card

    var body: some View {
        let left = notes.enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
        let right = notes.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 10) { ForEach(left) { card($0) } }
                .frame(maxWidth: .infinity, alignment: .top)
            VStack(spacing: 10) { ForEach(right) { card($0) } }
                .frame(maxWidth: .infinity, alignment: .top)
        }
    }
}

/// A canvas-style chip for «Сделать планом» / «Записать трату».
struct NoteActionChip: View {
    let title: String
    let icon: String
    let action: () -> Void
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(accent)
                Text(title)
                    .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            .pill()
        }
        .buttonStyle(PressScaleStyle())
    }
}

/// «3 из 5» with a bar in the section colour.
struct NoteChecklistProgress: View {
    let done: Int
    let total: Int
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let ratio = total > 0 ? CGFloat(done) / CGFloat(total) : 0
        HStack(spacing: 12) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.Colors.hairline)
                    Capsule().fill(accent.satin).frame(width: max(proxy.size.width * ratio, ratio > 0 ? 10 : 0))
                }
            }
            .frame(height: 7)
            Text("\(done) из \(total)")
                .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                .monospacedDigit()
                .foregroundColor(DS.Colors.textPrimary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Отмечено \(done) из \(total)")
    }
}
