import SwiftUI

/// The picture of one thing as a button: opens the choice of another one.
struct IconPickButton: View {
    let owner: IconOwner
    /// What the app shows while nothing is picked.
    let auto: MoneyIcon.Look
    var size: CGFloat = 46
    @State private var isPicking = false
    @Environment(\.sectionAccent) private var accent

    var body: some View {
        Button { isPicking = true } label: {
            IconTile(icon: auto.icon, color: auto.color, size: size, owner: owner)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "pencil")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(DS.Colors.textPrimary)
                        .frame(width: 18, height: 18)
                        .background(DS.Colors.surfaceRaised, in: Circle())
                        .overlay(Circle().strokeBorder(DS.Colors.edgeLit, lineWidth: 1))
                        .offset(x: 5, y: 5)
                }
                .frame(minWidth: DS.Metrics.minHitTarget, minHeight: DS.Metrics.minHitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Иконка")
        .accessibilityHint("Выбрать другую картинку и цвет")
        .accessibilityIdentifier("icon-pick")
        .sheet(isPresented: $isPicking) {
            IconPickerSheet(owner: owner, auto: auto).environment(\.sectionAccent, accent)
        }
    }
}

/// Six colours, a search and the pictures by theme. Nothing changes until «Готово».
struct IconPickerSheet: View {
    let owner: IconOwner
    let auto: MoneyIcon.Look

    @Environment(\.dismiss) private var dismiss
    @Environment(\.sectionAccent) private var accent
    @State private var choice: IconChoice?
    /// The colour the person has tapped: it stays while pictures change. Until then each picture comes in its own.
    @State private var tint: IconTint?
    @State private var query = ""

    init(owner: IconOwner, auto: MoneyIcon.Look) {
        self.owner = owner
        self.auto = auto
        let now = IconStore.shared.choice(owner)
        _choice = State(initialValue: now)
        _tint = State(initialValue: now?.tint)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                preview
                colours
                search
                pictures
            }
            .padding(.horizontal, DS.Metrics.screenGutter)
            .padding(.top, 8)
            .background(SectionBackdrop())
            .navigationTitle("Иконка")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        IconStore.shared.choose(choice, for: owner)
                        dismiss()
                    }
                    .accessibilityIdentifier("icon-done")
                }
            }
        }
        .tint(accent)
        .sensoryFeedback(.selection, trigger: choice)
    }

    private var preview: some View {
        HStack(spacing: 14) {
            IconTile(icon: choice?.symbol ?? auto.icon, color: choice?.tint.color ?? auto.color, size: 60)
                .animation(DS.Motion.quick, value: choice)
            VStack(alignment: .leading, spacing: 2) {
                Text(IconCatalog.entry(choice?.symbol ?? auto.icon)?.name ?? "Своя")
                    .font(DS.Fonts.text(18, .bold))
                    .foregroundColor(DS.Colors.textPrimary)
                Text(choice == nil ? "Подобрана по названию" : "Выбрана вами")
                    .font(DS.Fonts.text(13, .regular, relativeTo: .caption))
                    .foregroundColor(DS.Colors.textSecondary)
            }
            Spacer(minLength: 8)
            if choice != nil {
                Button {
                    choice = nil
                    tint = nil
                } label: {
                    Chip(text: "Сбросить").frame(minHeight: DS.Metrics.minHitTarget).contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityHint("Снова подбирать по названию")
            }
        }
        .padding(14)
        .block()
    }

    private var colours: some View {
        HStack(spacing: 0) {
            ForEach(IconTint.allCases) { colour in
                let isOn = (choice?.tint ?? tint) == colour
                Button {
                    tint = colour
                    choice = IconChoice(symbol: choice?.symbol ?? auto.icon, tint: colour)
                } label: {
                    Plate(color: colour.color, shape: Circle(), glow: isOn ? 6 : 0)
                        .frame(width: 32, height: 32)
                        .padding(4)
                        .overlay(Circle().strokeBorder(isOn ? DS.Colors.textPrimary : .clear, lineWidth: 2))
                        .frame(maxWidth: .infinity, minHeight: DS.Metrics.minHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(colour.title)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Цвет иконки")
    }

    private var isExercise: Bool {
        if case .exercise = owner { return true }
        return false
    }

    private var search: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(DS.Colors.textSecondary).accessibilityHidden(true)
            TextField(isExercise ? "Найти: жим, тяга, присед" : "Найти: вода, спорт, машина", text: $query)
                .font(DS.Fonts.text(16))
                .submitLabel(.done)
                .autocorrectionDisabled()
                .accessibilityIdentifier("icon-search")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 46)
        .pill()
    }

    /// An exercise sees the exercises first. The chips of accounts and envelopes draw system symbols only.
    private var themes: [IconCatalog.Theme] {
        switch owner {
        case .exercise: return IconCatalog.exercises + IconCatalog.themes
        case .account, .envelope, .category: return IconCatalog.themes
        default: return IconCatalog.themes + IconCatalog.exercises
        }
    }

    @ViewBuilder
    private var pictures: some View {
        let found = IconCatalog.find(query, in: themes.flatMap(\.entries))
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ForEach(themes) { theme in
                        BlockTitle(theme.title)
                        grid(theme.entries)
                    }
                } else if found.isEmpty {
                    EmptyState(title: "Ничего не нашлось", message: "Попробуйте другое слово, например \(isExercise ? "«жим» или «тяга»" : "«дом» или «спорт»").", icon: "magnifyingglass")
                } else {
                    grid(found)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
        .scrollIndicators(.hidden)
    }

    private func grid(_ entries: [IconCatalog.Entry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 50, maximum: 64), spacing: 8)], spacing: 8) {
            ForEach(entries) { entry in
                let isOn = entry.symbol == (choice?.symbol ?? auto.icon)
                Button {
                    choice = IconChoice(symbol: entry.symbol, tint: tint ?? entry.tint)
                } label: {
                    cell(entry, isOn: isOn)
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(entry.name)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
    }

    @ViewBuilder
    private func cell(_ entry: IconCatalog.Entry, isOn: Bool) -> some View {
        if isOn {
            IconTile(icon: entry.symbol, color: choice?.tint.color ?? auto.color, size: 50)
        } else {
            let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
            IconGlyph(symbol: entry.symbol, size: 22)
                .foregroundColor((tint ?? entry.tint).color)
                .frame(width: 50, height: 50)
                .background(DS.Colors.surfaceRaised, in: shape)
                .overlay(shape.strokeBorder(Color.litEdge, lineWidth: 1))
                .contentShape(shape)
        }
    }
}
