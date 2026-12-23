import SwiftUI

/// Where the person is in the arcs (docs/design/ARCS-R6.md). The arcs and the counted weeks are those of `MascotSkins.swift`,
/// so «Прогресс» and «Профиль» always show the same number.
struct ProgressArcPosition: Equatable {
    let arc: MascotArc
    /// Counted weeks inside this arc.
    let done: Int
    let next: MascotArc?
    let finishedAll: Bool
    let totalCounted: Int

    var fraction: Double { min(1, Double(done) / Double(MascotArcs.weeksPerArc)) }

    /// «Неделя 3 из 6. Дальше — Шиноби.»
    var line: String {
        if finishedAll { return "Все арки пройдены. Засчитано недель: \(totalCounted)." }
        let weeksPart = done == 0 ? "Пока 0 недель из \(MascotArcs.weeksPerArc)." : "Неделя \(done) из \(MascotArcs.weeksPerArc)."
        guard let next else { return weeksPart }
        return "\(weeksPart) Дальше — \(next.title)."
    }
}

enum ProgressArcs {
    static let rule = "Законченная неделя засчитана, если в ней 3 тренировки или 5 дней с закрытыми планами. Пропуск ничего не обнуляет."

    static func position(counted: Int) -> ProgressArcPosition {
        let index = MascotArcs.currentIndex(countedWeeks: counted)
        return ProgressArcPosition(arc: MascotArcs.all[index], done: MascotArcs.weeksInCurrent(countedWeeks: counted),
                                   next: index + 1 < MascotArcs.all.count ? MascotArcs.all[index + 1] : nil,
                                   finishedAll: counted >= MascotArcs.all.count * MascotArcs.weeksPerArc, totalCounted: counted)
    }
}

/// The picture of an arc: its scene once it is drawn, until then the hero of the arc.
struct ArcPicture: View {
    let arc: MascotArc
    var width: CGFloat = 64
    var height: CGFloat = 64

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Group {
            if let scene = arc.sceneAsset {
                Image(scene).resizable().scaledToFill()
            } else if let skin = arc.skins.first {
                Image("mascot-\(skin.id)-head").resizable().scaledToFit().padding(.top, 4)
            }
        }
        .frame(width: width, height: height, alignment: .bottom)
        .background(DS.Colors.canvas)
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.litEdge, lineWidth: 1))
        .accessibilityHidden(true)
    }
}
