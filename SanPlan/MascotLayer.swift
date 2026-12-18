import SwiftUI
import UIKit

// The walking mascot: a tap asks «Объяснить этот экран?», and «Да» starts the tour of the section (MascotTour.swift).
// It reacts to events and rarely speaks on its own (plan 20.11 §1).

/// One reaction line queued by `MascotEventWatcher`.
struct MascotReaction: Equatable {
    let id = UUID()
    let text: String
    let event: MascotEvent?
    let at = Date()
}

/// Shared mascot state: where the tab bar starts and the latest reaction.
@MainActor
final class MascotCenter: ObservableObject {
    static let shared = MascotCenter()
    /// Top edge of the tab bar in global coordinates; the lane is right above it.
    @Published var barTop: CGFloat?
    @Published private(set) var reaction: MascotReaction?

    func react(_ text: String, event: MascotEvent? = nil) {
        reaction = MascotReaction(text: text, event: event)
    }
}

/// The screen edge the hero hides behind; kept in AppStorage so it survives a relaunch.
enum MascotEdge: String {
    case left, right, top, bottom

    /// The edge the drop or fling points past most; nil when the predicted centre stays inside `bounds`.
    static func pick(predicted: CGPoint, bounds: CGRect) -> MascotEdge? {
        let over: [(MascotEdge, CGFloat)] = [
            (.left, bounds.minX - predicted.x), (.right, predicted.x - bounds.maxX),
        ]
        guard let best = over.max(by: { $0.1 < $1.1 }), best.1 > 0 else { return nil }
        return best.0
    }

    var image: String {
        switch self {
        case .left: return "PetPeekLeft"
        case .right: return "PetPeekRight"
        case .top: return "PetPeekTop"
        case .bottom: return "PetPeekBottom"
        }
    }

    var vertical: Bool { self == .left || self == .right }

    /// The peek picture of the worn skin; the shared one while that skin has none drawn.
    func image(skin: String) -> String {
        let own = "mascot-\(skin)-peek-\(rawValue)"
        return MascotAssets.exists(own) ? own : image
    }
}

/// Night hours: the hero sleeps.
enum MascotClock {
    static func isNight(hour: Int) -> Bool { hour >= 23 || hour < 7 }
}

// MARK: - Walking mascot

private struct PetMove {
    var from: CGPoint
    var to: CGPoint
    var start: Date
    var duration: Double
    var walking: Bool
    /// Height of the hop on the way up to an element or down from it; 0 for a plain move.
    var arc: CGFloat = 0
}

private enum PetEffect {
    case jump, wave, hop

    var duration: Double {
        switch self {
        case .jump: return 1.2
        case .wave: return 0.9
        case .hop: return 0.5
        }
    }
}

/// The canvas hero: walks along the lane right above the tab bar, follows the finger exactly when dragged,
/// hides behind the edge it is thrown to, and on a tap offers to explain the screen.
/// User activity elsewhere never cuts a line or a walk; only a drag of the hero or hiding does.
struct PetLayer: View {
    let area: CGSize
    let tab: MainTab
    /// A sheet of the shell is over the tabs: the hero is not seen, so it neither walks nor speaks on its own.
    let covered: Bool
    /// A rare line of its own; nil when nothing is worth saying.
    let selfTalk: @MainActor () -> String?
    /// A line from the server agent for this tab; nil when it may not be asked or has nothing.
    let agentLine: @MainActor (MainTab) async -> String?

    @AppStorage("pet.visible") private var visible = true
    @AppStorage("pet.hiddenEdge") private var hiddenRaw = ""
    /// Where along the hidden edge it peeks, 0…1.
    @AppStorage("pet.hiddenAlong") private var hiddenAlong = 0.5
    @ObservedObject private var center: MascotCenter
    @ObservedObject private var wardrobe: MascotWardrobe
    @ObservedObject private var tour: TourCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    /// Hero size, set by a slider in the profile (1 = the old size).
    @AppStorage("pet.scale") private var scale = MascotSize.standard
    private var factor: CGFloat { MascotSize.clamp(scale) }
    private var size: CGSize { CGSize(width: 64 * factor, height: 84 * factor) }
    private var peek: CGFloat { 56 }
    private static let space = "mascot-layer"
    /// UI tests tap buttons near the bottom: the walking hero would be in the way there.
    private static let offForTests = ProcessInfo.processInfo.arguments.contains("--no-pet")

    @State private var spot = CGPoint(x: 14, y: 0)
    @State private var onLane = true
    @State private var move: PetMove?
    @State private var pose: MascotPoseKey = .think
    @State private var facingLeft = false
    @State private var bubble: String?
    @State private var bubbleSize: CGSize = .zero
    /// One waiting line, newest wins; said when the current one ends.
    @State private var pending: (text: String, event: MascotEvent?)?
    @State private var grab: CGSize?
    @State private var generation = 0
    @State private var speech = 0
    @State private var effect: PetEffect?
    @State private var effectStart = Date()
    @State private var keyboardUp = false
    @State private var layerFrame: CGRect = .zero
    @State private var safeTop: CGFloat = 0
    @State private var idleStep = 0
    @State private var lastTalk = Date().addingTimeInterval(60 - MascotSelfTalk.gap)
    @State private var liveArea: CGSize = .zero
    /// On the way to an element; reactions wait until it arrives.
    @State private var heading = false
    /// The element the hero stands next to now, and where that element was.
    @State private var visit: String?
    @State private var visitFrame: CGRect = .zero
    /// What the current line is about (global frame): the bubble stays off it.
    @State private var aboutFrame: CGRect = .zero
    /// Waiting for the server agent: no walking off meanwhile.
    @State private var asking = false
    /// The idle loop only counts; the work is done in `onChange`, which sees the current tab and settings
    /// (a `.task` keeps the values from the first appearance).
    @State private var tick = 0
    @State private var liveTab: MainTab = .today
    @State private var liveCovered = false
    /// A reaction that came while the hero could not be seen (the «+» sheet, the keyboard): said when it is back.
    @State private var owed: MascotReaction?
    @State private var lastHint = ""
    @AppStorage(MascotMorning.key) private var greetedDay = ""

    init(area: CGSize, tab: MainTab, covered: Bool = false,
         selfTalk: @escaping @MainActor () -> String? = { nil },
         agentLine: @escaping @MainActor (MainTab) async -> String? = { _ in nil }) {
        self.area = area
        self.tab = tab
        self.covered = covered
        self.selfTalk = selfTalk
        self.agentLine = agentLine
        _center = ObservedObject(wrappedValue: MascotCenter.shared)
        _wardrobe = ObservedObject(wrappedValue: MascotWardrobe.shared)
        _tour = ObservedObject(wrappedValue: TourCenter.shared)
    }

    // MARK: Geometry

    private var hiddenEdge: MascotEdge? { MascotEdge(rawValue: hiddenRaw).map { $0.vertical ? $0 : .left } }
    private var width: CGFloat { liveArea.width > 0 ? liveArea.width : area.width }
    private var height: CGFloat { liveArea.height > 0 ? liveArea.height : area.height }
    private var topY: CGFloat { max(safeTop, 0) }

    /// Bottom of the usable area: the tab bar's top edge in this layer's coordinates.
    private var floorY: CGFloat {
        guard let bar = center.barTop, layerFrame.height > 0 else { return height }
        let local = bar - layerFrame.minY
        return local > 200 ? min(local, height) : height
    }

    private var laneY: CGFloat { max(floorY - size.height - 8, topY) }

    private var laneMaxX: CGFloat { max(8, width - size.width - 8) }

    private func laneX(_ x: CGFloat) -> CGFloat { min(max(x, 8), laneMaxX) }

    /// Buttons and inputs on screen (layer coordinates): the hero never stands over them.
    private var blockers: [CGRect] {
        guard layerFrame.width > 0 else { return [] }
        return MascotTargets.keepClear.compactMap { TourFrames.shared.frame($0) }
            .map { $0.offsetBy(dx: -layerFrame.minX, dy: -layerFrame.minY) }
    }

    /// Where the hero stands on the lane near `x`: sideways to the nearest free place, else on top of what blocks it.
    private func laneSpot(_ x: CGFloat) -> CGPoint {
        let start = CGPoint(x: laneX(x), y: laneY)
        let all = blockers
        guard !all.isEmpty else { return start }
        func hits(_ p: CGPoint) -> [CGRect] {
            let body = CGRect(origin: p, size: size).insetBy(dx: 4, dy: 4)
            return all.filter { $0.intersects(body) }
        }
        if hits(start).isEmpty { return start }
        let free = stride(from: CGFloat(8), through: laneMaxX, by: 8)
            .sorted { abs($0 - start.x) < abs($1 - start.x) }
            .first { hits(CGPoint(x: $0, y: laneY)).isEmpty }
        if let free { return CGPoint(x: free, y: laneY) }
        let top = hits(start).map(\.minY).min() ?? laneY
        return CGPoint(x: start.x, y: max(top - size.height - 2, topY))
    }

    private var night: Bool { MascotClock.isNight(hour: Calendar.current.component(.hour, from: Date())) }

    /// The tour has its own mascot in the card, so the walking one steps aside while it runs.
    private var heroShown: Bool { visible && !Self.offForTests && !keyboardUp && !tour.isActive && area.height > 200 }

    private func position(at date: Date) -> CGPoint {
        if let move {
            let t = move.duration > 0 ? min(max(date.timeIntervalSince(move.start) / move.duration, 0), 1) : 1
            let e = move.walking ? t * t * (3 - 2 * t) : 1 - pow(1 - t, 3)
            return CGPoint(x: move.from.x + (move.to.x - move.from.x) * e,
                           y: move.from.y + (move.to.y - move.from.y) * e - CGFloat(sin(t * .pi)) * move.arc)
        }
        return onLane ? laneSpot(spot.x) : spot
    }

    // MARK: Body

    var body: some View {
        ZStack(alignment: .topLeading) {
            if heroShown {
                // Read once per body, not on every animation frame.
                let isNight = night
                if hiddenEdge == nil || move != nil {
                    // 12 ticks a second are enough for 80 ms frames; standing needs them for the blink.
                    TimelineView(.animation(minimumInterval: move == nil && effect == nil ? 1.0 / 12 : nil,
                                            paused: scenePhase != .active || covered || (reduceMotion && move == nil && effect == nil))) { context in
                        let p = position(at: context.date)
                        ZStack(alignment: .topLeading) {
                            hero(date: context.date)
                                .offset(x: p.x, y: p.y)
                            if let bubble {
                                bubbleView(bubble, hero: p)
                            } else if isNight && hiddenEdge == nil {
                                Text("z")
                                    .font(DS.Fonts.text(16, .bold, relativeTo: .subheadline))
                                    .foregroundColor(DS.Colors.textPrimary)
                                    .offset(x: p.x + size.width - 10,
                                            y: p.y - 6 - (reduceMotion ? 0 : CGFloat(sin(context.date.timeIntervalSinceReferenceDate * 2)) * 4))
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                }
                if let edge = hiddenEdge, move == nil { peekView(edge) }
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
        .coordinateSpace(NamedCoordinateSpace.named(Self.space))
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { layerFrame = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { safeTop = $0 }
        .onChange(of: area, initial: true) { _, new in liveArea = new }
        .onChange(of: tab, initial: true) { _, new in liveTab = new }
        .onChange(of: covered, initial: true) { _, new in
            liveCovered = new
            if !new { deliverOwedSoon() }
        }
        .onChange(of: tick) { _, new in
            if new == 1 { greetIfMorning() } else { wander() }
        }
        .onChange(of: tab) { _, _ in
            // The line was about the other screen.
            if asksHelp { answer(false) }
            if heading || visit != nil { leave() }
        }
        .onChange(of: keyboardUp) { _, up in
            if up { reset() } else { deliverOwedSoon() }
        }
        // The element scrolled away or is gone: the hero hops down instead of hanging in the air.
        .task(id: visit) {
            while !Task.isCancelled, let id = visit {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled, visit == id else { return }
                let now = TourFrames.shared.frame(id)
                if now.map({ abs($0.minX - visitFrame.minX) + abs($0.minY - visitFrame.minY) > 12 }) ?? true { leave() }
            }
        }
        .onChange(of: visible) { _, _ in reset() }
        .onChange(of: tour.isActive) { _, _ in reset() }
        .onChange(of: center.reaction) { _, new in
            guard let new else { return }
            react(new)
        }
        .onChange(of: scenePhase) { _, phase in
            // A call or the app switcher cancels a drag without ending it.
            if phase != .active, grab != nil {
                reset()
                returnToLane()
            }
            if phase == .active {
                play(.wave)
                greetIfMorning()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .task {
            play(.wave)
            try? await Task.sleep(for: .seconds(1.5))
            if ScreenshotRoute.mascotSkin != nil {
                // Cloud pictures: the question of a tap, then nothing else moves the hero.
                tapped()
                return
            }
            while !Task.isCancelled {
                tick += 1
                try? await Task.sleep(for: .seconds(6.5))
            }
        }
    }

    private func hero(date: Date) -> some View {
        let walking = move?.walking == true
        let drawn = frameImage(date: date)
        let fx = effectOffset(at: date)
        // Drawn frames carry the motion themselves; only the old still-image fallback bobs.
        let phase = drawn.isFrame || !walking || reduceMotion ? 0 : sin(date.timeIntervalSinceReferenceDate * 2 * .pi / 0.62)
        // Walk frames are drawn facing left, still poses facing right.
        let flip = drawn.walkFrame ? !facingLeft : facingLeft
        // Slow breathing while standing.
        let breathe = move == nil && effect == nil && !reduceMotion ? 1 + 0.012 * sin(date.timeIntervalSinceReferenceDate * 2 * .pi / 3.4) : 1
        return Image(drawn.name)
            .resizable()
            .scaledToFit()
            .frame(width: size.width, height: size.height, alignment: .bottom)
            .rotationEffect(.degrees(phase * 4 + (drawn.isFrame && effect != .wave ? 0 : fx.angle)), anchor: .bottom)
            .offset(y: -abs(phase) * 3 - fx.lift)
            .scaleEffect(x: flip ? -1 : 1, y: breathe, anchor: .bottom)
            .shadow(color: .black.opacity(0.45), radius: 4, y: 4)
            .padding(10)
            .drawingGroup()
            .padding(-10)
            .contentShape(Rectangle())
            .gesture(drag)
            .onTapGesture { tapped() }
            .accessibilityElement()
            .accessibilityLabel("Маскот")
            .accessibilityHint("Нажмите — объяснит этот экран. Перетащите к краю, чтобы спрятать")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { tapped() }
            .accessibilityIdentifier("pet")
    }

    /// Which drawn frame to show now: walk frames by the distance walked, jump frames over a hop or a jump,
    /// otherwise the still pose; standing and silent it is `idle` with a short blink every few seconds.
    /// Falls back to the old still image while the skin has no frames. Reduce Motion: stills only.
    private func frameImage(date: Date) -> (name: String, isFrame: Bool, walkFrame: Bool) {
        let still = (name: wardrobe.frame(pose.rawValue) ?? wardrobe.heroImage(pose), isFrame: wardrobe.frame(pose.rawValue) != nil, walkFrame: false)
        guard !reduceMotion else { return still }
        if let move, move.walking {
            let here = position(at: date)
            if let name = wardrobe.frame("walk-\(MascotStride.frame(distance: hypot(here.x - move.from.x, here.y - move.from.y)))") {
                return (name, true, true)
            }
        }
        var progress: Double?
        if let move, move.arc > 0 {
            progress = date.timeIntervalSince(move.start) / move.duration
        } else if effect == .jump {
            progress = date.timeIntervalSince(effectStart) / PetEffect.jump.duration
        }
        if let progress {
            let n = min(max(Int(progress * Double(MascotFrames.jumpCount)), 0), MascotFrames.jumpCount - 1) + 1
            if let name = wardrobe.frame("jump-\(n)") { return (name, true, false) }
        }
        if pose == .think && bubble == nil {
            let blink = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: MascotFrames.blinkEvery) < MascotFrames.blinkLasts
            if let name = wardrobe.frame(blink ? "blink" : "idle") { return (name, true, false) }
        }
        return still
    }

    /// Jump/dance on wins, a wave on open, a surprised hop on a big expense; nothing with Reduce Motion.
    private func effectOffset(at date: Date) -> (lift: CGFloat, angle: Double) {
        guard let effect, !reduceMotion else { return (0, 0) }
        let t = date.timeIntervalSince(effectStart)
        guard t >= 0, t < effect.duration else { return (0, 0) }
        switch effect {
        case .jump:
            // The frames draw the crouch and the push; the arc over the whole jump adds the air.
            return (CGFloat(sin(t / effect.duration * .pi)) * 16, sin(t * 2 * .pi / 0.6) * 8)
        case .wave: return (0, sin(t * 2 * .pi / 0.3) * 10)
        case .hop: return (CGFloat(sin(t * .pi / effect.duration)) * 18, 0)
        }
    }

    private func play(_ newEffect: PetEffect) {
        guard !reduceMotion else { return }
        effect = newEffect
        effectStart = Date()
        let started = effectStart
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(newEffect.duration))
            if effectStart == started { effect = nil }
        }
    }

    /// The canvas speech bubble, kept fully inside the visible area, above the hero when there is room.
    private func bubbleView(_ text: String, hero p: CGPoint) -> some View {
        let bubbleWidth = min(220, max(width - 16, 120))
        let origin = bubbleOrigin(hero: p, width: bubbleWidth)
        return VStack(alignment: .leading, spacing: 8) {
            Text(MascotText.unbroken(text))
                .font(DS.Fonts.text(14, .semibold, relativeTo: .subheadline))
                .lineSpacing(2)
                .foregroundColor(DS.Colors.hex(0x1B1430))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if asksHelp {
                HStack(spacing: 8) {
                    answerButton("Да", fill: DS.Colors.hex(0xFFD23F)) { answer(true) }
                    answerButton("Нет", fill: DS.Colors.hex(0xD9CFF5)) { answer(false) }
                }
            }
        }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(width: bubbleWidth, alignment: .leading)
            .background(DS.Colors.hex(0xF1ECFF), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(DS.Colors.edge, lineWidth: 1))
            .shadow(color: .black.opacity(0.4), radius: 10, y: 8)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { bubbleSize = $0 }
            .offset(x: origin.x, y: origin.y)
            .opacity(bubbleSize.height > 0 ? 1 : 0)
            .allowsHitTesting(asksHelp)
            .accessibilityHidden(!asksHelp)
            .transition(.opacity)
    }

    private func answerButton(_ title: String, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DS.Fonts.text(15, .heavy, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.hex(0x1B1430))
                .frame(maxWidth: .infinity, minHeight: DS.Metrics.minHitTarget)
                .background(fill, in: RoundedRectangle(cornerRadius: DS.Metrics.innerRadius, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier(title == "Да" ? "pet-help-yes" : "pet-help-no")
    }

    private func bubbleOrigin(hero p: CGPoint, width bubbleWidth: CGFloat) -> CGPoint {
        let h = max(bubbleSize.height, 44)
        let minY = topY + 8
        let maxY = max(floorY - 8 - h, minY)
        let x = min(max(p.x + size.width / 2 - bubbleWidth / 2, 8), max(width - bubbleWidth - 8, 8))
        var avoid = blockers
        if aboutFrame != .zero { avoid.append(aboutFrame.offsetBy(dx: -layerFrame.minX, dy: -layerFrame.minY)) }
        var candidates = [p.y - 8 - h, p.y + size.height + 8]
        if let about = avoid.last, aboutFrame != .zero { candidates += [about.minY - 8 - h, about.maxY + 8] }
        // The place that covers the least of the buttons and of the card the line is about.
        func covered(_ y: CGFloat) -> CGFloat {
            let box = CGRect(x: x, y: y, width: bubbleWidth, height: h)
            return avoid.reduce(0) { sum, r in
                let i = box.intersection(r)
                return sum + (i.isNull ? 0 : i.width * i.height)
            }
        }
        let fits = candidates.filter { $0 >= minY && $0 <= maxY }
        let y = fits.min { covered($0) < covered($1) } ?? min(max(candidates[0], minY), maxY)
        return CGPoint(x: x, y: y)
    }

    // MARK: Hidden

    /// Top-left of the visible peek square for an edge.
    private func peekOrigin(_ edge: MascotEdge) -> CGPoint {
        let along = CGFloat(min(max(hiddenAlong, 0), 1))
        let y = topY + 8 + along * max(floorY - peek - 8 - topY - 8, 0)
        let x = 8 + along * max(width - peek - 16, 0)
        switch edge {
        case .left: return CGPoint(x: 0, y: y)
        case .right: return CGPoint(x: width - peek, y: y)
        case .top: return CGPoint(x: x, y: topY)
        case .bottom: return CGPoint(x: x, y: floorY - peek)
        }
    }

    /// The peeking hero: the edge's image when the asset exists, otherwise the old tab shape.
    private func peekView(_ edge: MascotEdge) -> some View {
        let origin = peekOrigin(edge)
        return Button { recall() } label: {
            Group {
                if MascotAssets.exists(edge.image(skin: wardrobe.skinID)) {
                    Image(edge.image(skin: wardrobe.skinID)).resizable().scaledToFit()
                } else {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 10, height: 10)
                        .frame(width: edge.vertical ? 34 : peek, height: edge.vertical ? peek : 34)
                        .background(
                            UnevenRoundedRectangle(
                                topLeadingRadius: edge == .right || edge == .bottom ? 22 : 0,
                                bottomLeadingRadius: edge == .right || edge == .top ? 22 : 0,
                                bottomTrailingRadius: edge == .left || edge == .top ? 22 : 0,
                                topTrailingRadius: edge == .left || edge == .bottom ? 22 : 0
                            )
                            .fill(DS.Colors.accentDeep)
                        )
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 6)
                        .frame(width: peek, height: peek, alignment: alignment(edge))
                }
            }
            .frame(width: peek, height: peek, alignment: alignment(edge))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .offset(x: origin.x, y: origin.y)
        .accessibilityLabel("Позвать маскота")
        .accessibilityIdentifier("pet-call")
    }

    private func alignment(_ edge: MascotEdge) -> Alignment {
        switch edge {
        case .left: return .leading
        case .right: return .trailing
        case .top: return .top
        case .bottom: return .bottom
        }
    }

    /// Where the hero stands fully behind the edge.
    private func offscreen(_ edge: MascotEdge) -> CGPoint {
        let o = peekOrigin(edge)
        switch edge {
        case .left: return CGPoint(x: -size.width - 16, y: o.y)
        case .right: return CGPoint(x: width + 16, y: o.y)
        case .top: return CGPoint(x: o.x, y: -size.height - 16)
        case .bottom: return CGPoint(x: o.x, y: height + 16)
        }
    }

    // MARK: Drag

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: NamedCoordinateSpace.named(Self.space))
            .onChanged { value in
                let offset: CGSize
                if let current = grab {
                    offset = current
                } else {
                    // A direct grab is the one thing that cuts a walk and a line.
                    let now = position(at: Date())
                    generation += 1
                    speech += 1
                    move = nil
                    bubble = nil
                    pending = nil
                    heading = false
                    visit = nil
                    onLane = false
                    hiddenRaw = "" // grabbing mid-hide takes it back out
                    offset = CGSize(width: value.startLocation.x - now.x, height: value.startLocation.y - now.y)
                    grab = offset
                }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    spot = CGPoint(
                        x: min(max(value.location.x - offset.width, -size.width), width),
                        y: min(max(value.location.y - offset.height, -size.height / 2), floorY - size.height / 2)
                    )
                }
            }
            .onEnded { value in
                guard let offset = grab else { return }
                grab = nil
                let predicted = CGPoint(
                    x: value.predictedEndLocation.x - offset.width + size.width / 2,
                    y: value.predictedEndLocation.y - offset.height + size.height / 2
                )
                let bounds = CGRect(x: size.width * 0.15, y: topY, width: max(width - size.width * 0.3, 1),
                                    height: max(floorY - 8 - topY, 1))
                if let edge = MascotEdge.pick(predicted: predicted, bounds: bounds) {
                    hide(edge)
                } else {
                    returnToLane()
                }
            }
    }

    private func hide(_ edge: MascotEdge) {
        speech += 1
        bubble = nil
        pending = nil
        heading = false
        visit = nil
        let here = position(at: Date())
        hiddenAlong = edge.vertical
            ? Double((here.y - topY) / max(floorY - topY - size.height, 1))
            : Double(here.x / max(width - size.width, 1))
        hiddenAlong = min(max(hiddenAlong, 0), 1)
        hiddenRaw = edge.rawValue
        onLane = false
        go(to: offscreen(edge), duration: 0.32, walking: false, lane: false) { pose = .rest }
    }

    private func recall() {
        guard let edge = hiddenEdge else { return }
        generation += 1
        move = nil
        spot = offscreen(edge)
        onLane = false
        hiddenRaw = ""
        pose = .shrug
        let x: CGFloat
        switch edge {
        case .left: x = 12
        case .right: x = laneMaxX
        case .top, .bottom: x = peekOrigin(edge).x
        }
        go(to: laneSpot(x), duration: 0.45, walking: false, lane: true) { pose = .think }
    }

    // MARK: Tap → «Объяснить этот экран?»

    private func tapped() {
        if hiddenEdge != nil { recall(); return }
        guard grab == nil else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // The second tap closes the question.
        if asksHelp { answer(false); return }
        if move?.walking == true {
            // It stops to listen: «Да» must not walk away from the finger.
            spot = position(at: Date())
            generation += 1
            move = nil
            heading = false
            onLane = true
        }
        say(Self.helpQuestion, pose: .shrug)
    }

    private static let helpQuestion = "Объяснить этот экран?"
    private var asksHelp: Bool { bubble == Self.helpQuestion }

    /// «Да» starts the tour of the section on screen; «Нет» closes the question and lets a waiting line through.
    private func answer(_ yes: Bool) {
        let next = pending
        speech += 1
        pending = nil
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { bubble = nil }
        pose = night ? .rest : .think
        if yes {
            TourCenter.shared.start(.section(TourSection(tab: tab)))
        } else if let next {
            perform(next.text, event: next.event)
        } else if visit != nil {
            comeBack()
        }
    }

    // MARK: Visiting an element

    /// Says the line at once and, if the element it is about is on screen, walks under it and hops up next to it.
    /// Without such an element or a free place (or with Reduce Motion) it speaks where it stands.
    private func show(_ text: String, targets: [String], unprompted: Bool = false) {
        guard !reduceMotion, hiddenEdge == nil, grab == nil, move == nil, !heading, visit == nil, onLane,
              let place = perch(targets) else {
            say(text, pose: .point, unprompted: unprompted)
            return
        }
        // Never under the «+»: the walk stays on the part of the lane that is free.
        let under = laneSpot(place.spot.x)
        let from = position(at: Date())
        let walk = min(max(0.4, Double(abs(under.x - from.x)) * 0.008), 2.2)
        let hop = 0.6
        say(text, pose: .point, unprompted: unprompted, travel: walk + hop, about: place.frame)
        heading = true
        go(to: under, duration: walk, walking: true, lane: true) {
            go(to: place.spot, duration: hop, walking: false, arc: 30, lane: false) {
                heading = false
                visitFrame = place.frame
                visit = place.id
                // It may have scrolled while the hero was on the way, or the line may already be over.
                guard let now = TourFrames.shared.frame(place.id), bubble != nil,
                      abs(now.minX - place.frame.minX) + abs(now.minY - place.frame.minY) <= 12 else {
                    comeBack()
                    return
                }
                visitFrame = now
                facingLeft = false
            }
        }
    }

    private func perch(_ targets: [String]) -> (id: String, frame: CGRect, spot: CGPoint)? {
        guard layerFrame.width > 0 else { return nil }
        let origin = layerFrame.origin
        let local = { (r: CGRect) -> CGRect in r.offsetBy(dx: -origin.x, dy: -origin.y) }
        let bounds = CGRect(x: 0, y: topY, width: width, height: max(floorY - topY, 0))
        for id in targets {
            guard let frame = TourFrames.shared.frame(id) else { continue }
            let avoid = MascotTargets.keepClear.filter { $0 != id }.compactMap { TourFrames.shared.frame($0).map(local) }
            if let spot = MascotPerch.spot(target: local(frame), size: size, bounds: bounds, avoid: avoid) {
                return (id, frame, spot)
            }
        }
        return nil
    }

    /// Hops down from an element back to the lane.
    private func comeBack() {
        visit = nil
        guard hiddenEdge == nil else { return }
        let from = position(at: Date())
        go(to: laneSpot(from.x), duration: 0.55, walking: false, arc: 24, lane: true) {
            // A line said during the hop keeps its own pose.
            if bubble == nil { pose = night ? .rest : .think }
        }
    }

    /// Drops the line about an element and goes back. A reaction that was waiting is said now: ticking the very
    /// task the hero points at moves the element, and the cheer must not be lost with it.
    private func leave() {
        let next = pending
        speech += 1
        bubble = nil
        aboutFrame = .zero
        pending = nil
        heading = false
        comeBack()
        if let next { perform(next.text, event: next.event) }
    }

    // MARK: Morning

    private func greetIfMorning() {
        let hour = Calendar.current.component(.hour, from: Date())
        guard heroShown, !liveCovered, hiddenEdge == nil, grab == nil, move == nil, bubble == nil,
              MascotAgent.shared.canSpeak(hour: hour) else { return }
        let today = MascotAgent.today()
        guard MascotMorning.due(hour: hour, today: today, last: greetedDay) else { return }
        greetedDay = today
        lastTalk = Date()
        say(MascotVoice.greeting(voice: MascotVoice.current(skin: wardrobe.skinID)), pose: .yawn, unprompted: true)
    }

    /// While a line is up the newest reaction waits its turn; if the hero cannot be seen, it waits until he can.
    private func react(_ reaction: MascotReaction) {
        guard heroShown, !liveCovered, hiddenEdge == nil, grab == nil else {
            // The newest one waits, but never pushes out the once-a-week streak.
            if owed?.event != .streakWeek { owed = reaction }
            return
        }
        if bubble != nil || heading {
            pending = (reaction.text, reaction.event)
            return
        }
        perform(reaction.text, event: reaction.event)
    }

    /// Says the waiting reaction if it is still about something that just happened (the streak never goes stale).
    private func deliverOwed() {
        guard let reaction = owed, heroShown, !liveCovered, hiddenEdge == nil, grab == nil, bubble == nil, !heading else { return }
        owed = nil
        guard reaction.event == .streakWeek || Date().timeIntervalSince(reaction.at) < 60 else { return }
        perform(reaction.text, event: reaction.event)
    }

    /// The sheet or the keyboard has just gone: let it slide away first.
    private func deliverOwedSoon() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.6))
            deliverOwed()
        }
    }

    private func perform(_ text: String, event: MascotEvent?) {
        if event == .bigExpense {
            say(text, pose: .shrug)
            play(.hop)
        } else if event != nil {
            say(text, pose: .cheer)
            if event?.important == true { play(.jump) }
        } else {
            say(text, pose: .think)
        }
    }

    /// Shows the line over the hero wherever it is; a walk in progress goes on.
    private func say(_ text: String, pose newPose: MascotPoseKey, unprompted: Bool = false, travel: Double = 0, about: CGRect = .zero) {
        aboutFrame = about
        // What the hero says on its own counts against the owner's daily number.
        if unprompted { MascotAgent.shared.noteShown() }
        speech += 1
        let token = speech
        pose = newPose
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { bubble = text }
        UIAccessibility.post(notification: .announcement, argument: text)
        let hold = ScreenshotRoute.mascotSkin != nil || text == Self.helpQuestion ? 12 : min(max(3.5, Double(text.count) * 0.06), 6) + travel
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(hold))
            guard token == speech else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { bubble = nil }
            aboutFrame = .zero
            if let next = pending {
                pending = nil
                perform(next.text, event: next.event)
            } else if visit != nil {
                comeBack()
            } else if move == nil {
                pose = night ? .rest : .think
            }
        }
    }

    private func returnToLane() {
        guard hiddenEdge == nil else { return }
        let from = position(at: Date())
        go(to: laneSpot(from.x), duration: 0.55, walking: false, lane: true) {
            pose = night ? .rest : .think
        }
    }

    // MARK: Idle

    /// Strolls along the lane; at night sits and sleeps. Speaks on its own only with something useful, rarely.
    private func wander() {
        guard heroShown, !liveCovered, move == nil, grab == nil, hiddenEdge == nil, bubble == nil, !heading, !asking, visit == nil else { return }
        if !onLane { returnToLane(); return }
        if owed != nil {
            deliverOwed()
            return
        }
        if night {
            pose = .rest
            return
        }
        // Not in the first minute, then at most once in ten minutes.
        if MascotAgent.shared.canSpeak(hour: Calendar.current.component(.hour, from: Date())),
           Date().timeIntervalSince(lastTalk) >= MascotSelfTalk.gap {
            lastTalk = Date()
            if let line = selfTalk(), line != lastHint {
                lastHint = line
                show(MascotVoice.framed(line, voice: MascotVoice.current(skin: wardrobe.skinID)),
                     targets: MascotTargets.of(line: line, tab: liveTab), unprompted: true)
                return
            }
            let asked = liveTab
            let gen = generation
            asking = true
            Task { @MainActor in
                // The server agent, a few times a day; nothing is said when it has nothing.
                let spoken = await agentLine(asked)
                asking = false
                guard let spoken, gen == generation, asked == liveTab, !liveCovered, heroShown, bubble == nil, move == nil,
                      grab == nil else { return }
                show(spoken, targets: MascotTargets.of(line: spoken, tab: asked), unprompted: true)
            }
            return
        }
        idleStep += 1
        if idleStep % 2 == 1 {
            // Mostly the right half: the checkboxes of the lists are on the left.
            let x = CGFloat.random(in: max(8, laneMaxX * 0.45)...laneMaxX)
            let from = position(at: Date())
            pose = .think
            let to = laneSpot(x)
            go(to: to, duration: max(0.9, Double(abs(to.x - from.x)) * 0.016), walking: true, lane: true)
        } else {
            pose = [MascotPoseKey.think, .yawn, .shrug][idleStep % 3]
        }
    }

    /// Only for the hero going away (switched off, the tour): drops the line and the walk.
    private func reset() {
        let now = position(at: Date())
        generation += 1
        speech += 1
        move = nil
        grab = nil
        bubble = nil
        pending = nil
        heading = false
        visit = nil
        if hiddenEdge == nil {
            spot = laneSpot(now.x)
            onLane = true
            pose = .think
        }
    }

    // MARK: Motion

    /// Moves the hero; a later move, drag or reset cancels the pending `done`.
    private func go(to target: CGPoint, duration: Double, walking: Bool, arc: CGFloat = 0, lane: Bool, then done: @escaping () -> Void = {}) {
        generation += 1
        let gen = generation
        let from = position(at: Date())
        if abs(target.x - from.x) > 1 { facingLeft = target.x < from.x }
        let time = reduceMotion ? 0 : duration
        guard time > 0.01, hypot(target.x - from.x, target.y - from.y) > 1 else {
            move = nil
            spot = target
            onLane = lane
            done()
            return
        }
        move = PetMove(from: from, to: target, start: Date(), duration: time, walking: walking, arc: arc)
        later(time, gen) {
            move = nil
            spot = target
            onLane = lane
            done()
        }
    }

    private func later(_ seconds: Double, _ gen: Int, _ action: @escaping () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard gen == generation else { return }
            action()
        }
    }
}
