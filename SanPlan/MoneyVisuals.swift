import SwiftUI

// «Деньги»: the pieces its four tabs share. The look follows the approved sketches
// docs/design/ui-2026-12 (01 «Сводка», 05 «Операции», 06 «Отложено», 08 «План»).

// MARK: - Numbers

enum MoneyVisuals {
    struct CategoryShare: Equatable, Identifiable {
        var id: String { name }
        let name: String
        /// Whole tenge, as `FinanceSummaries` counts them.
        let tenge: Int64
    }

    /// The biggest categories of this calendar month (from the 1st to today), the largest first.
    static func topCategories(_ state: FinanceState, today: String, count: Int = 3) -> [CategoryShare] {
        let month = String(today.prefix(7))
        let byCategory = FinanceSummaries.period(state, from: month + "-01", to: today).byCategory
        return byCategory.filter { $0.value > 0 }
            .map { CategoryShare(name: $0.key, tenge: $0.value) }
            .sorted { $0.tenge != $1.tenge ? $0.tenge > $1.tenge : $0.name < $1.name }
            .prefix(count)
            .map { $0 }
    }

    /// The share of its target an envelope should hold today to be full on its date, 0...1.
    /// Nil without a date, or when the date is not after the day it was made.
    static func paceFraction(goal: FinanceRecord, today: String) -> Double? {
        guard let due = goal.dueDate, let start = goal.date else { return nil }
        let total = MoneyDays.days(from: start, to: due)
        guard total > 0 else { return nil }
        let gone = MoneyDays.days(from: start, to: min(today, due))
        return min(max(Double(gone) / Double(total), 0), 1)
    }

    /// How far the envelope is ahead (positive) or behind (negative) of its pace, in minor units. Nil without a date.
    static func paceGap(goal: FinanceRecord, today: String) -> Int64? {
        guard let pace = paceFraction(goal: goal, today: today) else { return nil }
        let target = goal.amountMinor ?? 0
        let expected = Int64((Double(target) * pace).rounded())
        return (goal.savedMinor ?? 0) - expected
    }

    /// «48 тыс.», «950 ₸»: the tile is narrow, the full sum is one tap away.
    static func short(_ tenge: Int64) -> String {
        if tenge >= 1_000_000 {
            let tenths = tenge / 100_000
            return tenths % 10 == 0 ? "\(tenths / 10) млн" : "\(tenths / 10),\(tenths % 10) млн"
        }
        if tenge >= 10_000 { return "\(min(999, (tenge + 500) / 1000)) тыс." }
        return FinanceText.money(tenge * FinanceBudgeting.oneTenge)
    }
}

// MARK: - Icons

/// One picture and one colour per category, account, payment and envelope, the same on every tab.
enum MoneyIcon {
    typealias Look = (icon: String, color: Color)

    static let neutral = DS.Colors.hex(0xB9B3CC)
    private static let kaspi = DS.Colors.hex(0xF0646A)
    private static let halyk = DS.Colors.hex(0x45C08F)

    static func category(_ name: String?) -> Look {
        switch name {
        case "Продукты": return ("basket", DS.Colors.money)
        case "Кафе и рестораны": return ("cup.and.saucer", DS.Colors.workout)
        case "Доставка еды": return ("takeoutbag.and.cup.and.straw", DS.Colors.workout)
        case "Транспорт": return ("car", DS.Colors.plans)
        case "Покупки": return ("bag", DS.Colors.today)
        case "Здоровье": return ("cross.case", DS.Colors.workout)
        case "Связь и интернет": return ("wifi", DS.Colors.plans)
        case "Подписки": return ("play", DS.Colors.money)
        case "Коммунальные": return ("lightbulb", DS.Colors.notes)
        case "Развлечения": return ("gamecontroller", DS.Colors.today)
        case "Учёба": return ("graduationcap", DS.Colors.plans)
        case "Наличные": return ("banknote", DS.Colors.today)
        case "Переводы": return ("arrow.left.arrow.right", neutral)
        case "Люди": return ("person.2", DS.Colors.plans)
        case "Комиссии": return ("percent", DS.Colors.notes)
        case "Пополнения", "Зарплата": return ("arrow.down", DS.Colors.money)
        default: return ("tag", neutral)
        }
    }

    /// The category in one word, for tags and narrow tiles.
    static func short(_ category: String?) -> String {
        switch category {
        case "Кафе и рестораны": return "Кафе"
        case "Связь и интернет": return "Связь"
        case "Доставка еды": return "Доставка"
        default: return category ?? "Без категории"
        }
    }

    static func account(_ account: FinanceAccount) -> Look {
        let icon = account.kind == "cash" ? "banknote" : account.kind == "deposit" ? "building.columns" : "creditcard"
        switch account.bank {
        case "Kaspi": return (icon, kaspi)
        case "Halyk": return (icon, halyk)
        case "Cash": return (icon, DS.Colors.today)
        default: return (icon, DS.Colors.plans)
        }
    }

    /// The account's picture for a narrow pill: the chosen one, else the usual one.
    @MainActor
    static func chosen(_ account: FinanceAccount) -> String {
        IconStore.shared.choice(.account(account.id))?.symbol ?? self.account(account).icon
    }

    static func payment(_ title: String) -> Look {
        byWord(title, [
            (["интернет", "wi-fi", "wifi"], "wifi", DS.Colors.plans),
            (["связь", "телефон", "билайн", "beeline", "tele2", "kcell", "актив"], "phone", DS.Colors.today),
            (["подписк", "chatgpt", "claude", "netflix", "spotify", "icloud", "youtube", "яндекс"], "play", DS.Colors.money),
            (["аренд", "квартир", "ипотек", "жиль", "общежит"], "house", DS.Colors.workout),
            (["коммун", "свет", "вода", "отоплен"], "lightbulb", DS.Colors.notes),
            (["кредит", "рассроч", "займ", "долг"], "creditcard", DS.Colors.workout),
            (["спортзал", "фитнес", "тренир", "абонемент"], "dumbbell", DS.Colors.workout),
            (["учёб", "учеб", "курс", "универ"], "graduationcap", DS.Colors.plans),
        ]) ?? ("calendar", DS.Colors.today)
    }

    static func envelope(_ title: String) -> Look {
        byWord(title, [
            (["отпуск", "путеш", "поездк", "море"], "beach.umbrella", DS.Colors.money),
            (["подуш", "резерв", "запас"], "shield", DS.Colors.plans),
            (["техник", "ноут", "компьют", "телефон", "айфон", "iphone", "mac"], "laptopcomputer", DS.Colors.today),
            (["машин", "авто"], "car", DS.Colors.workout),
            (["подар"], "gift", DS.Colors.workout),
            (["учёб", "учеб", "курс"], "graduationcap", DS.Colors.plans),
            (["квартир", "ремонт", "жиль"], "house", DS.Colors.notes),
        ]) ?? ("envelope", DS.Colors.today)
    }

    private static func byWord(_ title: String, _ table: [(words: [String], icon: String, color: Color)]) -> Look? {
        let text = title.lowercased()
        return table.first { row in row.words.contains { text.contains($0) } }.map { ($0.icon, $0.color) }
    }
}

// MARK: - Small pieces

/// A small tag inside a row: a category, «не трата», the day of a payment.
struct MoneyTag: View {
    let text: String
    var color: Color = DS.Colors.textPrimary

    var body: some View {
        Text(text)
            .font(DS.Fonts.text(11, .semibold, relativeTo: .caption2))
            .foregroundColor(color)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.1), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.45), lineWidth: 0.75))
    }
}

/// The thin upright line between a picture and its words.
struct MoneyRule: View {
    let height: CGFloat
    var body: some View { Rectangle().fill(DS.Colors.hairline).frame(width: 1, height: height).accessibilityHidden(true) }
}

/// The round button in a block's corner: «+», the pencil, «загрузить выписку».
struct MoneyRoundButton: View {
    let icon: String
    let label: String
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                if isBusy {
                    ProgressView().tint(DS.Colors.textPrimary)
                } else {
                    Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundColor(DS.Colors.textPrimary)
                }
            }
            .frame(width: 34, height: 34)
            .pill()
            .frame(width: DS.Metrics.minHitTarget, height: DS.Metrics.minHitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .disabled(isBusy)
        .accessibilityLabel(label)
    }
}

/// A dashed yellow row that asks for one thing: «Ждёт конверта · 20 000 ₸ · Разложить».
struct MoneyAskRow: View {
    let icon: String
    let text: String
    var note: String? = nil
    var amount: String? = nil
    let button: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(DS.Colors.warning)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(text)
                    .font(DS.Fonts.text(15, .bold, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                if let note {
                    Text(note)
                        .font(DS.Fonts.text(12, .medium, relativeTo: .caption))
                        .foregroundColor(DS.Colors.textSecondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 2)
            if let amount {
                Text(amount)
                    .font(DS.Fonts.text(16, .bold))
                    .foregroundColor(DS.Colors.warning)
                    .lineLimit(1)
                    .fixedSize()
            }
            Button(action: action) {
                Text(button)
                    .font(DS.Fonts.text(13, .semibold, relativeTo: .footnote))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(minHeight: 30)
                    .pill()
                    .frame(minHeight: DS.Metrics.minHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 48)
        .dashedEdge(radius: 16, color: DS.Colors.warning)
    }
}

/// Tiles two per row, both of a row equally high; `last` («+ Счёт») takes the next place, or a thin row of its own.
struct MoneyTileGrid<Item: Identifiable, Tile: View, Last: View>: View {
    let items: [Item]
    @ViewBuilder let tile: (Item) -> Tile
    @ViewBuilder let last: () -> Last

    var body: some View {
        VStack(spacing: DS.Metrics.blockGap) {
            ForEach(Array(stride(from: 0, through: items.count, by: 2)), id: \.self) { index in
                HStack(spacing: DS.Metrics.blockGap) {
                    cell(index)
                    cell(index + 1)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    @ViewBuilder
    private func cell(_ index: Int) -> some View {
        if index < items.count {
            tile(items[index]).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if index == items.count {
            last()
        }
    }
}

// MARK: - Tabs

enum FinanceTab: String, CaseIterable, Identifiable {
    case overview, saved, plan, operations

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Сводка"
        case .saved: return "Отложено"
        case .plan: return "План"
        case .operations: return "Операции"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "chart.bar"
        case .saved: return "lock"
        case .plan: return "calendar"
        case .operations: return "arrow.left.arrow.right"
        }
    }
}

/// The four tabs as tiles of their own, a picture above the word; the open one is lit.
struct MoneyTabTiles: View {
    @Binding var selection: FinanceTab
    @Environment(\.sectionAccent) private var accent
    @Namespace private var pill

    var body: some View {
        HStack(spacing: 8) {
            ForEach(FinanceTab.allCases) { tab in
                let isOn = tab == selection
                Button {
                    withAnimation(DS.Motion.page) { selection = tab }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 17, weight: .medium))
                            .frame(height: 20)
                            .accessibilityHidden(true)
                        Text(tab.title)
                            .font(DS.Fonts.text(12, .semibold, relativeTo: .caption))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    .foregroundColor(isOn ? DS.Colors.ink : DS.Colors.textPrimary)
                    .padding(.horizontal, 4)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background {
                        ZStack {
                            Color.clear.block(radius: 16)
                            if isOn {
                                Plate(color: accent, shape: RoundedRectangle(cornerRadius: 16, style: .continuous), glow: 7)
                                    .matchedGeometryEffect(id: "pill", in: pill)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Раздел денег")
    }
}

/// «Свободно 186 400 ₸ · 12 886 ₸ в день» above every tab but «Сводка», which it opens.
struct MoneyFreeStrip: View {
    let snapshot: BudgetSnapshot?
    var showsPerDay = true
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Text("Свободно")
                    .font(DS.Fonts.text(14, .medium, relativeTo: .subheadline))
                    .foregroundColor(DS.Colors.textSecondary)
                Text(FinanceText.money(snapshot?.freeMinor ?? 0))
                    .font(DS.Fonts.text(17, .bold))
                    .foregroundColor((snapshot?.freeMinor ?? 0) < 0 ? DS.Colors.destructive : DS.Colors.textPrimary)
                Spacer(minLength: 4)
                if showsPerDay, let perDay = snapshot?.perDayMinor {
                    Chip(text: FinanceText.money(perDay) + " в день")
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 44)
            .block(radius: 16)
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityHint("Открыть сводку")
    }
}
