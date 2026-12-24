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
        #if DEBUG
        let _ = RedrawCount.body("NotesScreen") { Self._printChanges() }
        #endif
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
        .measuredWindows(["note": { path = $0 ? store.notes.prefix(1).map(\.id) : [] }])
        .onAppear { RecentlyDeleted.shared.register(store) }
        // Round 6 deep link: «Заметки» opens on the list itself, not on a note left open earlier.
        .onReceive(DeepLinks.shared.$pending) { link in
            guard link == .notes else { return }
            path.removeAll()
            DeepLinks.shared.consume()
        }
    }

    /// Debug screenshots: `notes-list` is the default, `notes-far` has three columns, `notes-editor` opens one demo note.
    private func applyScreenshotRoute() {
        #if DEBUG
        guard !routed else { return }
        routed = true
        if ScreenshotRoute.demoData {
            NotesDemo.apply(to: store)
            UserDefaults.standard.set(ScreenshotRoute.is("notes-far") ? 3 : 2, forKey: "notes.columns")
        }
        if ScreenshotRoute.is("notes-editor") {
            let id = store.note(NotesDemo.editorNoteID) != nil ? NotesDemo.editorNoteID : store.notes.first?.id
            if let id { path = [id] }
        }
        #endif
    }
}

/// The list: header, search with the view button, pinned stickers, the filter, the grid (a pinch changes its columns),
/// and the older notes folded by month.
struct NotesListView: View {
    @ObservedObject var store: NotesStore
    @Binding var query: String
    @State private var filter = NoteFilter.all
    @State private var openMonths: Set<String> = []
    @AppStorage("notes.columns") private var chosenColumns = 2
    /// Two fingers are on the cards: lifting them must not open a note.
    @State private var pinching = false
    @Environment(\.sectionAccent) private var accent
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Three columns have no room for the largest text.
    private var columns: Int { chosenColumns == 3 && !typeSize.isAccessibilitySize ? 3 : 2 }

    var body: some View {
        let all = store.notes
        let visible = all.filter { $0.matches(query) }
        let pinned = visible.filter(\.pinned)
        let unpinned = visible.filter { !$0.pinned }
        let filters = NoteFilter.allCases.filter { $0 == .all || unpinned.contains(where: $0.shows) }
        // The last list of its kind may be gone: then everything is shown again.
        let shown = filters.contains(filter) ? filter : .all
        let rest = unpinned.filter(shown.shows)
        let searching = !query.trimmingCharacters(in: .whitespaces).isEmpty
        let shelf = NoteShelf(rest)
        ZStack(alignment: .top) {
            SectionBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ScreenHeader("Заметки", kicker: ReviewFormat.plural(all.count, "заметка", "заметки", "заметок")) {
                    }
                    HStack(spacing: 10) {
                        NotesSearchField(query: $query)
                            .tourTarget("notes.search")
                        if !typeSize.isAccessibilitySize { viewButton }
                    }
                    syncLine
                    if visible.isEmpty {
                        emptyState(searching: !all.isEmpty)
                    }
                    if !pinned.isEmpty {
                        NoteStickers(notes: pinned, onUnpin: { togglePin($0) }, menu: { menu(for: $0) })
                            .tourTarget("notes.pinned")
                    }
                    if filters.count > 1 {
                        FilterChips(title: "Какие заметки показать", selection: $filter, options: filters.map { ($0, $0.rawValue) })
                    }
                    if !rest.isEmpty {
                        VStack(spacing: 12) {
                            // A search looks everywhere, so nothing it finds is folded away.
                            if searching || !shelf.fresh.isEmpty { grid(searching ? rest : shelf.fresh) }
                            if !searching {
                                ForEach(shelf.months) { month in
                                    let isOpen = openMonths.contains(month.id)
                                    PlansDoneFold(title: month.title, count: month.notes.count, isOpen: isOpen) {
                                        withAnimation(DS.Motion.quick) {
                                            if isOpen { openMonths.remove(month.id) } else { openMonths.insert(month.id) }
                                        }
                                    }
                                    if isOpen { grid(month.notes) }
                                }
                            }
                        }
                        .disabled(pinching)
                        .tourTarget("notes.grid")
                    }
                }
                // Added, deleted, synced; the search is left alone, it changes with every letter.
                .animation(DS.Motion.quick, value: all.map(\.id))
                .padding(.horizontal, DS.Metrics.screenGutter)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .tourScrollHost()
            .scrollDismissesKeyboard(.interactively)
            // Two fingers would also drag the list.
            .scrollDisabled(pinching)
            .gesture(NotesPinch(onScale: { scale in
                if scale < 0.8 { setColumns(3) } else if scale > 1.25 { setColumns(2) }
            }, onActive: { pinching = $0 }))
            .refreshable { await store.sync() }
        }
        .shellRoot()
    }

    private func setColumns(_ count: Int) {
        guard count != chosenColumns else { return }
        withAnimation(DS.Motion.quick) { chosenColumns = count }
    }

    /// A pin is easy to hit by accident, so taking one out can be undone.
    private func togglePin(_ note: Note) {
        withAnimation(DS.Motion.page) { store.togglePin(note.id) }
        guard note.pinned else { return }
        UndoCenter.shared.show("Откреплено: \(note.title)") { [weak store] in
            if store?.note(note.id)?.pinned == false { store?.togglePin(note.id) }
        }
    }

    /// The same as the pinch, for one finger.
    private var viewButton: some View {
        Button { setColumns(columns == 3 ? 2 : 3) } label: {
            Image(systemName: columns == 3 ? "square.grid.3x3" : "square.grid.2x2")
                .font(.system(size: 19, weight: .medium))
                .foregroundColor(DS.Colors.textPrimary)
                .frame(width: 46, height: 46)
                .block(radius: 16)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Размер карточек")
        .accessibilityValue(columns == 3 ? "Мелкие, три в ряд" : "Крупные, две в ряд")
        .accessibilityIdentifier("notes-view")
    }

    private func grid(_ notes: [Note]) -> some View {
        NotesMasonry(notes: notes, columns: columns) { note in
            Group {
                if columns == 3 {
                    NoteSmallCard(note: note, photo: store.photo)
                } else {
                    NoteGridCard(note: note, photo: store.photo) { togglePin(note) }
                }
            }
            .contextMenu { menu(for: note) }
        }
    }

    @ViewBuilder
    private func menu(for note: Note) -> some View {
        Button { togglePin(note) } label: {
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

    /// The date on a card: «Сегодня», «Вчера», «12 ноября».
    static func card(_ ms: Int64, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(ms) / 1000)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Сегодня" }
        if calendar.isDateInYesterday(date) { return "Вчера" }
        let format: String
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            format = "d MMMM"
        } else {
            format = "d MMMM yyyy"
        }
        return FormatterCache.date(format, locale: "ru_RU", timeZone: .current).string(from: date)
    }
}
