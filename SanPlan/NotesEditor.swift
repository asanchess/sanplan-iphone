import SwiftUI
import PhotosUI

/// One note, drawn in the canvas style of «Заметки». One live editor, like the iPhone: circles tick with a tap
/// (no keyboard), the keyboard bar adds lists and a heading, its «Готово» saves and puts the keyboard away.
/// Edits also save at every pause in typing (encrypted on the phone); «<» leaves the note.
struct NoteEditorView: View {
    @ObservedObject var store: NotesStore
    let noteID: String
    /// nil while «Планы» / «Деньги» is turned off: the action is not offered.
    let onMakePlan: ((String) -> Void)?
    let onMakeExpense: ((String) -> Void)?

    @State private var text = ""
    @State private var focused = false
    @State private var loaded = false
    @State private var barTools: KeyboardBarTools?
    @StateObject private var editor = NoteRichController()
    @State private var pickingPhoto = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var openPhoto: OpenPhoto?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.sectionAccent) private var accent
    @Environment(\.keyboardBarChannel) private var keyboardBar

    private var note: Note? { store.note(noteID) }

    var body: some View {
        ZStack(alignment: .top) {
            SectionBackdrop()
            VStack(alignment: .leading, spacing: DS.Metrics.spacing12) {
                header
                if let progress = note?.checklistProgress {
                    NoteChecklistProgress(done: progress.done, total: progress.total)
                }
                if loaded {
                    NoteRichEditor(text: $text, accent: accent, controller: editor, onFocusChange: { focused = $0 },
                                   photo: { id in store.photo(id).flatMap(UIImage.init(data:)) },
                                   onOpenPhoto: { id in
                                       if let image = store.photo(id).flatMap(UIImage.init(data:)) { openPhoto = OpenPhoto(id: id, image: image) }
                                   })
                        .block(radius: 22)
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(focused ? accent : Color.clear, lineWidth: 2)
                        )
                }
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.top, 8)
            .padding(.bottom, DS.Metrics.spacing12)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) { actionsMenu }
        }
        .tint(accent)
        .safeAreaInset(edge: .bottom) { suggestions }
        .photosPicker(isPresented: $pickingPhoto, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            Task {
                guard let data = try? await item.loadTransferable(type: Data.self) else { return }
                // A camera photo takes long enough to shrink to freeze the screen.
                let shrunk = Task.detached(priority: .userInitiated) { NotePhotos.jpeg(from: data) }
                guard let jpeg = await shrunk.value, let id = store.savePhoto(jpeg) else { return }
                editor.insertPhoto(id)
                if let text = editor.currentText { store.update(noteID, text: text) }
            }
        }
        .fullScreenCover(item: $openPhoto) { NotePhotoViewer(image: $0.image) }
        .onAppear {
            text = note?.text ?? ""
            loaded = true
            let tools = barTools ?? makeBarTools()
            barTools = tools
            keyboardBar?.tools = tools
            // A new, empty note opens ready to type; a written one opens for reading and ticking.
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    editor.focus()
                    // «Настройки → Заметки → Новая заметка — список».
                    if SectionPrefs.noteStartsAsList() { editor.apply(.check) }
                }
            }
        }
        .modifier(NoteAutosave(text: text, focused: focused, save: save))
        .onChange(of: note?.text) { old, value in
            // Sync from another device while the note is open. In a focused editor it lands only when nothing
            // typed here is unsaved; otherwise the local text wins.
            if let value, value != text, !focused || text == old { text = value }
        }
        .onChange(of: note == nil) { _, gone in if gone { dismiss() } }
        .onDisappear {
            if let barTools, keyboardBar?.tools === barTools { keyboardBar?.tools = nil }
            store.update(noteID, text: editor.currentText ?? text)
        }
    }

    private func save() {
        // Emptied text deletes the note only on «Готово» or when leaving, not mid-edit.
        guard loaded, note != nil, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        store.update(noteID, text: text)
    }

    /// Lists and heading on the keyboard bar; «Готово» saves.
    private func makeBarTools() -> KeyboardBarTools {
        let editor = editor, store = store, noteID = noteID, pickingPhoto = $pickingPhoto
        return KeyboardBarTools(items: [
            .init(id: "check", icon: "checklist", label: "Список с галочками") { editor.apply(.check) },
            .init(id: "number", icon: "list.number", label: "Нумерованный список") { editor.apply(.number) },
            .init(id: "bullet", icon: "list.bullet", label: "Список с точками") { editor.apply(.bullet) },
            .init(id: "heading", icon: "textformat.size", label: "Заголовок") { editor.apply(.heading) },
            .init(id: "photo", icon: "photo", label: "Фото") { pickingPhoto.wrappedValue = true }
        ], onDone: {
            if let text = editor.currentText { store.update(noteID, text: text) }
        })
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            if let note {
                let icon = NoteCardText.icon(note)
                IconPickButton(owner: .note(noteID), auto: (icon, TitleIcon.color(icon)))
            }
            VStack(alignment: .leading, spacing: 8) {
                SkewTag(note?.pinned == true ? "Закреплено" : "Заметка", color: accent)
                if let note {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.fill").font(.system(size: 11, weight: .bold))
                        Text("Зашифрована · изменено \(NoteDates.short(note.updatedAt))")
                    }
                    .font(DS.Fonts.text(13, .bold, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textMuted)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    // MARK: Actions

    private var actionsMenu: some View {
        Menu {
            if let note {
                Button { store.togglePin(noteID) } label: {
                    Label(note.pinned ? "Открепить" : "Закрепить", systemImage: note.pinned ? "pin.slash" : "pin")
                }
                if let onMakePlan {
                    Button { onMakePlan(note.text) } label: { Label("Сделать планом", systemImage: "calendar.badge.plus") }
                }
                if let onMakeExpense {
                    Button { onMakeExpense(note.text) } label: { Label("Записать трату", systemImage: "creditcard") }
                }
                ShareLink(item: note.text) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                Divider()
                Button(role: .destructive) {
                    NotesActions.delete(noteID, in: store)
                } label: { Label("Удалить", systemImage: "trash") }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel("Действия с заметкой")
    }

    @ViewBuilder
    private var suggestions: some View {
        if !focused, let note {
            let hints = NoteText.hints(note.text)
            let plan = hints.looksLikePlan ? onMakePlan : nil
            let expense = hints.looksLikeExpense ? onMakeExpense : nil
            if plan != nil || expense != nil {
                HStack(spacing: DS.Metrics.spacing8) {
                    if let plan {
                        NoteActionChip(title: "Сделать планом", icon: "calendar.badge.plus") { plan(note.text) }
                    }
                    if let expense {
                        NoteActionChip(title: "Записать трату", icon: "creditcard") { expense(note.text) }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, DS.Metrics.screenGutter)
                .padding(.top, DS.Metrics.spacing8)
                .padding(.bottom, DS.Metrics.spacing12)
            }
        }
    }
}

/// Saving encrypts the note, writes the file and redraws the list, so while typing it waits for a pause.
/// A tick (no keyboard), the end of typing and leaving the app save at once.
private struct NoteAutosave: ViewModifier {
    let text: String
    let focused: Bool
    let save: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: text) { _, _ in if !focused { save() } }
            .onChange(of: focused) { _, typing in if !typing { save() } }
            .task(id: text) {
                try? await Task.sleep(for: .milliseconds(500))
                if !Task.isCancelled { save() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in save() }
    }
}

private struct OpenPhoto: Identifiable {
    let id: String
    let image: UIImage
}
