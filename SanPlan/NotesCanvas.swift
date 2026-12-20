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
    /// The picture by the words of the title, else by what the note holds: a list, a photo, plain text.
    static func icon(_ note: Note) -> String {
        if let byTitle = TitleIcon.symbol(note.title) { return byTitle }
        if note.checklistProgress != nil { return "checklist" }
        return NotePhotos.first(in: note) != nil ? "photo" : "doc.text"
    }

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

/// The grid's fresh notes, and the older ones folded by month.
struct NoteShelf: Equatable {
    struct Month: Equatable, Identifiable {
        let id: String
        let title: String
        var notes: [Note]
    }
    var fresh: [Note] = []
    var months: [Month] = []

    /// Notes untouched for longer than this are folded.
    static let freshDays = 30

    init(_ notes: [Note], now: Date = Date(), calendar: Calendar = .current) {
        let edge = calendar.date(byAdding: .day, value: -Self.freshDays, to: calendar.startOfDay(for: now)) ?? now
        for note in notes {
            let date = Date(timeIntervalSince1970: TimeInterval(note.updatedAt) / 1000)
            guard date < edge else { fresh.append(note); continue }
            let parts = calendar.dateComponents([.year, .month], from: date)
            let id = "\(parts.year ?? 0)-\(parts.month ?? 0)"
            if let index = months.firstIndex(where: { $0.id == id }) {
                months[index].notes.append(note)
            } else {
                let sameYear = calendar.isDate(date, equalTo: now, toGranularity: .year)
                let name = FormatterCache.date(sameYear ? "LLLL" : "LLLL yyyy", locale: "ru_RU", timeZone: calendar.timeZone).string(from: date)
                months.append(Month(id: id, title: name.prefix(1).uppercased() + name.dropFirst(), notes: [note]))
            }
        }
    }
}

/// The low picture of a photo note. Decrypted once per photo and kept small in memory only.
struct NoteCover: View {
    let photoID: String
    let height: CGFloat
    let load: (String) -> Data?
    @State private var image: UIImage?

    static let cache = NSCache<NSString, UIImage>()

    var body: some View {
        // Without the picture (it lives on the phone that took it) the card simply has no cover.
        Group {
            if let image {
                Color.clear
                    .frame(height: height)
                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.litEdge, lineWidth: 1))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                Color.clear.frame(height: 0)
            }
        }
        .task(id: photoID) {
            if let known = Self.cache.object(forKey: photoID as NSString) { image = known; return }
            guard let data = load(photoID) else { image = nil; return }
            let small = await Task.detached(priority: .utility) {
                UIImage(data: data).flatMap { full -> UIImage? in
                    let scale = min(1, 600 / max(full.size.width, 1))
                    return full.preparingThumbnail(of: CGSize(width: full.size.width * scale, height: full.size.height * scale))
                }
            }.value
            guard !Task.isCancelled else { return }
            if let small { Self.cache.setObject(small, forKey: photoID as NSString) }
            image = small
        }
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

/// The pin a sticker hangs on. A tap takes it out; the hit area is larger than the drawing, and the drawing sits
/// on the edge of the paper, above the text.
private struct NoteUnpinButton: View {
    let note: Note
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "pin.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.white)
                .rotationEffect(.degrees(18))
                .frame(width: 26, height: 26)
                .plate(DS.Colors.hex(0xE5484D), in: Circle())
                .shadow(color: .black.opacity(0.4), radius: 2.5, y: 2)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Открепить: " + note.title)
        .accessibilityIdentifier("note-unpin-\(note.id)")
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
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: max(inRow, 1)), spacing: 20) {
            ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                NavigationLink(value: note.id) { sticker(note, inRow: inRow) }
                    .buttonStyle(PressScaleStyle())
                    .contextMenu { menu(note) }
                    .accessibilityLabel("Закреплено: " + note.title)
                    .accessibilityIdentifier("note-card-\(note.id)")
                    .overlay(alignment: .top) { NoteUnpinButton(note: note) { onUnpin(note) }.offset(y: -25) }
                    .rotationEffect(.degrees(inRow == 1 ? -0.6 : index % 2 == 0 ? -2 : 1.5))
            }
        }
        .padding(.top, 12)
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
                .fill(DS.Colors.hex(0xDB9F33))
                .frame(width: fold, height: fold)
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
        case .photos: return NotePhotos.first(in: note) != nil
        }
    }
}

/// A note in the grid: a picture by its words, the title, the text or the first boxes of a list, the date in a frame.
struct NoteGridCard: View {
    let note: Note
    let photo: (String) -> Data?
    let onPin: () -> Void

    var body: some View {
        let text = NoteCardText.body(note)
        let cover = NotePhotos.first(in: note)
        let icon = NoteCardText.icon(note)
        ZStack(alignment: .bottomTrailing) {
            NavigationLink(value: note.id) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 9) {
                        IconTile(icon: icon, color: TitleIcon.color(icon), size: 34, owner: .note(note.id))
                        Text(note.title)
                            .font(DS.Fonts.text(15, .semibold))
                            .foregroundColor(DS.Colors.textPrimary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let cover { NoteCover(photoID: cover, height: 74, load: photo) }
                    if let progress = note.checklistProgress {
                        boxes
                        NoteChecklistProgress(done: progress.done, total: progress.total)
                    } else if !text.isEmpty {
                        Text(text)
                            .font(DS.Fonts.text(14, .regular, relativeTo: .subheadline))
                            .foregroundColor(DS.Colors.textSecondary)
                            .lineSpacing(1)
                            .lineLimit(cover == nil ? 4 : 2)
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

/// A note seen from afar, three in a row: the picture, the name and two lines. Pinning is in the long-press menu.
struct NoteSmallCard: View {
    let note: Note
    let photo: (String) -> Data?

    var body: some View {
        let icon = NoteCardText.icon(note)
        let text = NoteCardText.body(note)
        NavigationLink(value: note.id) {
            VStack(alignment: .leading, spacing: 7) {
                IconTile(icon: icon, color: TitleIcon.color(icon), size: 28, owner: .note(note.id))
                Text(note.title)
                    .font(DS.Fonts.text(14, .semibold, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let cover = NotePhotos.first(in: note) { NoteCover(photoID: cover, height: 48, load: photo) }
                if let progress = note.checklistProgress {
                    NoteChecklistProgress(done: progress.done, total: progress.total)
                } else if !text.isEmpty {
                    Text(text)
                        .font(DS.Fonts.text(13, .regular, relativeTo: .footnote))
                        .foregroundColor(DS.Colors.textSecondary)
                        .lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .block(radius: 16)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier("note-card-\(note.id)")
    }
}

/// Two or three columns: notes go left to right in list order.
struct NotesMasonry<Card: View>: View {
    let notes: [Note]
    let columns: Int
    @ViewBuilder let card: (Note) -> Card

    var body: some View {
        let gap: CGFloat = columns > 2 ? 8 : 10
        HStack(alignment: .top, spacing: gap) {
            ForEach(0..<columns, id: \.self) { column in
                VStack(spacing: gap) {
                    ForEach(notes.enumerated().filter { $0.offset % columns == column }.map(\.element)) { card($0) }
                }
                .frame(maxWidth: .infinity, alignment: .top)
            }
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
        let ratio = total > 0 ? Double(done) / Double(total) : 0
        HStack(spacing: 12) {
            FillBar(fraction: ratio, height: 8, color: accent)
            Text("\(done) из \(total)")
                .font(DS.Fonts.text(13, .medium, relativeTo: .caption))
                .foregroundColor(DS.Colors.textPrimary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Отмечено \(done) из \(total)")
    }
}
