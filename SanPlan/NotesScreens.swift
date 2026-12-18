import SwiftUI

/// «Заметки» (docs/design/ui-2026-12/04-notes.webp): the list, and the editor pushed over it.
/// Encrypted: until the account's key is on this device, the vault gate (recovery-key transfer) is shown instead.
struct NotesScreen: View {
    @ObservedObject var store: NotesStore
    @ObservedObject var vault: VaultKeySession
    @Binding var showSettings: Bool
    /// nil while «Планы» / «Деньги» is turned off: the action is not offered.
    let onMakePlan: ((String) -> Void)?
    let onMakeExpense: ((String) -> Void)?

    @State private var path: [String] = []
    @State private var query = ""
    @State private var routed = false
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if vault.phase == .ready {
                    NotesListView(store: store, query: $query)
                } else {
                    NotesVaultGateView(vault: vault)
                }
            }
            .navigationTitle("Заметки")
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                NoteEditorView(store: store, noteID: id, onMakePlan: onMakePlan, onMakeExpense: onMakeExpense)
                    .id(id)
                    .shellRoot()
            }
        }
        .tint(accent)
        .task(id: vault.phase) {
            if vault.phase == .idle { await vault.check() }
        }
        .task { applyScreenshotRoute() }
        .onAppear { RecentlyDeleted.shared.register(store) }
        // Round 6 deep link: «Заметки» opens on the list itself, not on a note left open earlier.
        .onReceive(DeepLinks.shared.$pending) { link in
            guard link == .notes else { return }
            path.removeAll()
            DeepLinks.shared.consume()
        }
    }

    /// Debug screenshots: `notes-list` is the default; `notes-editor` opens one demo note.
    private func applyScreenshotRoute() {
        #if DEBUG
        guard !routed else { return }
        routed = true
        if ScreenshotRoute.demoData { NotesDemo.apply(to: store) }
        if ScreenshotRoute.is("notes-editor") {
            let id = store.note(NotesDemo.editorNoteID) != nil ? NotesDemo.editorNoteID : store.notes.first?.id
            if let id { path = [id] }
        }
        #endif
    }
}

/// The list: header, search, pinned stickers, the filter, then a two-column grid.
struct NotesListView: View {
    @ObservedObject var store: NotesStore
    @Binding var query: String
    @State private var filter = NoteFilter.all
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        let all = store.notes
        let visible = all.filter { $0.matches(query) }
        let pinned = visible.filter(\.pinned)
        let unpinned = visible.filter { !$0.pinned }
        let filters = NoteFilter.allCases.filter { $0 == .all || unpinned.contains(where: $0.shows) }
        // The last list of its kind may be gone: then everything is shown again.
        let shown = filters.contains(filter) ? filter : .all
        let rest = unpinned.filter(shown.shows)
        ZStack(alignment: .top) {
            SectionBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ScreenHeader("Заметки", kicker: ReviewFormat.plural(all.count, "заметка", "заметки", "заметок")) {
                    }
                    NotesSearchField(query: $query)
                        .tourTarget("notes.search")
                    syncLine
                    if visible.isEmpty {
                        emptyState(searching: !all.isEmpty)
                    }
                    if !pinned.isEmpty {
                        NoteStickers(notes: pinned, onUnpin: { store.togglePin($0.id) }, menu: { menu(for: $0) })
                            .tourTarget("notes.pinned")
                    }
                    if filters.count > 1 {
                        FilterChips(title: "Какие заметки показать", selection: $filter, options: filters.map { ($0, $0.rawValue) })
                    }
                    if !rest.isEmpty {
                        NotesMasonry(notes: rest) { note in
                            NoteGridCard(note: note) { store.togglePin(note.id) }
                                .contextMenu { menu(for: note) }
                        }
                        .tourTarget("notes.grid")
                    }
                }
                .padding(.horizontal, DS.Metrics.screenGutter)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .tourScrollHost()
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.sync() }
        }
        .shellRoot()
    }

    @ViewBuilder
    private func menu(for note: Note) -> some View {
        Button { store.togglePin(note.id) } label: {
            Label(note.pinned ? "Открепить" : "Закрепить", systemImage: note.pinned ? "pin.slash" : "pin")
        }
        ShareLink(item: note.text) { Label("Поделиться", systemImage: "square.and.arrow.up") }
        Button(role: .destructive) { NotesActions.delete(note.id, in: store) } label: {
            Label("Удалить", systemImage: "trash")
        }
    }

    private func emptyState(searching: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: searching ? "magnifyingglass" : "doc.text")
                .font(.system(size: 28, weight: .semibold))
                .foregroundColor(accent)
                .accessibilityHidden(true)
            Text(searching ? "Ничего не найдено" : "Заметок пока нет")
                .font(DS.Fonts.text(17, .bold))
                .foregroundColor(DS.Colors.textPrimary)
            if !searching {
                Text("Нажмите «+», чтобы записать мысль, идею или список.")
                    .font(DS.Fonts.text(15, .medium, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .block(radius: 22)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var syncLine: some View {
        switch store.syncState {
        case .offline(let message):
            statusLine(message, icon: "icloud.slash", color: DS.Colors.textSecondary)
        default:
            if store.unreadableCount > 0 {
                statusLine("\(store.unreadableCount) записей не открылось этим ключом.", icon: "exclamationmark.triangle", color: DS.Colors.warning)
            }
        }
    }

    private func statusLine(_ text: String, icon: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).font(.system(size: 13, weight: .bold))
            Text(text)
        }
        .font(DS.Fonts.text(13, .bold, relativeTo: .footnote))
        .foregroundColor(color)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

enum NoteDates {
    static func short(_ ms: Int64, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let calendar = Calendar.current
        let format: String
        if calendar.isDateInToday(date) {
            format = "HH:mm"
        } else if calendar.isDateInYesterday(date) {
            format = "'вчера', HH:mm"
        } else if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            format = "d MMMM"
        } else {
            format = "d MMMM yyyy"
        }
        return FormatterCache.date(format, locale: "ru_RU", timeZone: .current).string(from: date)
    }

    /// The card line from the canvas: «Сегодня, 09:12», «Вчера», «12 ноября».
    static func card(_ ms: Int64, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let calendar = Calendar.current
        if calendar.isDateInYesterday(date) { return "Вчера" }
        let format: String
        if calendar.isDateInToday(date) {
            format = "'Сегодня', HH:mm"
        } else if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            format = "d MMMM"
        } else {
            format = "d MMMM yyyy"
        }
        return FormatterCache.date(format, locale: "ru_RU", timeZone: .current).string(from: date)
    }
}
