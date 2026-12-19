import SwiftUI
import UIKit

// The walking mascot. It sits on the edges of the blocks and of the tab bar (MascotBehavior.swift picks the places),
// walks along them, hops between them, rides with its block while the screen scrolls, and says nothing.
// A tap asks «Объяснить этот экран?», and «Да» starts the tour of the section (MascotTour.swift).

/// Something the person has just done; a new id each time, so the same event twice is two reactions.
struct MascotReaction: Equatable {
    let id = UUID()
    let event: MascotEvent
}

/// Shared mascot state: where the tab bar starts and the latest reaction.
@MainActor
final class MascotCenter: ObservableObject {
    static let shared = MascotCenter()
    /// Top edge of the tab bar in global coordinates: an edge to stand on like any other.
    @Published var barTop: CGFloat?
    @Published private(set) var reaction: MascotReaction?

    func react(_ event: MascotEvent) { reaction = MascotReaction(event: event) }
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

/// Where the hero is: on an edge (nil is the tab bar, `x` from the edge's left end), or a free point of the layer.
private enum PetPlace: Equatable {
    case ledge(UUID?, x: CGFloat)
    case point(CGPoint)
}

private struct PetMove {
    var from: PetPlace
    var to: PetPlace
    var start: Date
    var duration: Double
    var walking: Bool
    /// Height of a hop; 0 for a plain move.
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

/// The hero over the tabs: lives on the edges of what is on screen, follows the finger exactly when dragged,
/// hides behind the edge it is thrown to, and on a tap offers to explain the screen.
struct PetLayer: View {
    let area: CGSize
    let tab: MainTab
    /// A sheet of the shell is over the tabs: the hero is not seen, so it does not move.
    let covered: Bool

    @AppStorage("pet.visible") private var visible = true
    @AppStorage("pet.hiddenEdge") private var hiddenRaw = ""
    /// Where along the hidden edge it peeks, 0…1.
    @AppStorage("pet.hiddenAlong") private var hiddenAlong = 0.5
    @ObservedObject private var center: MascotCenter
    @ObservedObject private var wardrobe: MascotWardrobe
    @ObservedObject private var tour: TourCenter
    @ObservedObject private var ledges: MascotLedges
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase

    /// Hero size, set by a slider in the profile.
    @AppStorage(MascotSize.key) private var scale = MascotSize.standard
    private var factor: CGFloat { MascotSize.clamp(scale) }
    private var size: CGSize { CGSize(width: 64 * factor, height: 84 * factor) }
    private var peek: CGFloat { 56 }
    private static let space = "mascot-layer"
    /// UI tests tap buttons near the bottom: the walking hero would be in the way there.
    private static let offForTests = ProcessInfo.processInfo.arguments.contains("--no-pet")

    @State private var place = PetPlace.ledge(nil, x: 14)
    /// There is room to stand up here, not only to sit.
    @State private var tall = false
    @State private var move: PetMove?
    @State private var pose: MascotPoseKey = .rest
    @State private var facingLeft = false
    /// «Объяснить этот экран?» is open.
    @State private var asking = false
    @State private var askToken = 0
    @State private var bubbleSize: CGSize = .zero
    @State private var grab: CGSize?
    /// The screen as it was when the finger took the hero: under the finger it would hide its own landing place.
    @State private var grabGround: MascotGround?
    @State private var generation = 0
    @State private var effect: PetEffect?
    @State private var effectStart = Date()
    @State private var keyboardUp = false
    @State private var layerFrame: CGRect = .zero
    @State private var safeTop: CGFloat = 0
    @State private var step = 0
    /// The idle loop only counts; the work is done in `onChange`, which sees the current tab and settings
    /// (a `.task` keeps the values from the first appearance).
    @State private var tick = 0
    /// Bumped when the hero must find a new place; `.task(id:)` waits for the screen to stop and looks around.
    @State private var settling = 0
    /// Something the person did while the hero could not be seen (the «+» sheet, the keyboard): answered when it is back.
    @State private var owed: MascotEvent?

    init(area: CGSize, tab: MainTab, covered: Bool) {
        self.area = area
        self.tab = tab
        self.covered = covered
        _center = ObservedObject(wrappedValue: MascotCenter.shared)
        _wardrobe = ObservedObject(wrappedValue: MascotWardrobe.shared)
        _tour = ObservedObject(wrappedValue: TourCenter.shared)
        _ledges = ObservedObject(wrappedValue: MascotLedges.shared)
    }

    // MARK: Geometry

    private var hiddenEdge: MascotEdge? { MascotEdge(rawValue: hiddenRaw).map { $0.vertical ? $0 : .left } }
    private var width: CGFloat { area.width }
    private var topY: CGFloat { max(safeTop, 0) }

    /// Bottom of the usable area: the tab bar's top edge in this layer's coordinates.
    private var floorY: CGFloat {
        guard let bar = center.barTop, layerFrame.height > 0 else { return area.height }
        let local = bar - layerFrame.minY
        return local > 200 ? min(local, area.height) : area.height
    }

    /// The bar as an edge: without its round ends and the «+» beside it.
    private var bar: CGRect { CGRect(x: 34, y: floorY, width: max(width - 130, size.width + 8), height: 60) }

    private func local(_ frame: CGRect) -> CGRect { frame.offsetBy(dx: -layerFrame.minX, dy: -layerFrame.minY) }

    private func point(_ place: PetPlace) -> CGPoint {
        switch place {
        case .point(let p): return p
        case .ledge(let id, let x):
            let edge = id.map { local(ledges.frames[$0] ?? ledges.lastFrame) } ?? bar
            return MascotSpots.origin(on: edge, x: x, size: size)
        }
    }

    private func position(at date: Date) -> CGPoint {
        guard let move else { return point(place) }
        let from = point(move.from), to = point(move.to)
        let t = move.duration > 0 ? min(max(date.timeIntervalSince(move.start) / move.duration, 0), 1) : 1
        let e = move.walking ? t * t * (3 - 2 * t) : 1 - pow(1 - t, 2)
        return CGPoint(x: from.x + (to.x - from.x) * e,
                       y: from.y + (to.y - from.y) * e - CGFloat(sin(t * .pi)) * move.arc)
    }

    private var night: Bool { MascotClock.isNight(hour: Calendar.current.component(.hour, from: Date())) }

    /// The tour has its own mascot in the card, so the walking one steps aside while it runs.
    private var heroShown: Bool { visible && !Self.offForTests && !keyboardUp && !tour.isActive && area.height > 200 }
    private var free: Bool { heroShown && !covered && hiddenEdge == nil && grab == nil }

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
                            if asking {
                                question(hero: p)
                            } else if isNight && hiddenEdge == nil {
                                Text("z")
                                    .font(DS.Fonts.text(16, .bold, relativeTo: .subheadline))
                                    .foregroundColor(DS.Colors.textPrimary)
                                    .offset(x: p.x + size.width * 0.8,
                                            y: p.y + size.height * 0.2 - (reduceMotion ? 0 : CGFloat(sin(context.date.timeIntervalSinceReferenceDate * 2)) * 4))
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
        .onChange(of: tick) { _, _ in wander() }
        .onChange(of: ledges.tick) { _, _ in ledgeMoved() }
        .onChange(of: tab) { _, _ in
            // The question was about the other screen.
            asking = false
            settling += 1
        }
        .onChange(of: covered) { _, now in if !now { settling += 1 } }
        .onChange(of: keyboardUp) { _, up in
            if up { reset() } else { settling += 1 }
        }
        .onChange(of: visible) { _, _ in
            reset()
            settling += 1
        }
        .onChange(of: tour.isActive) { _, active in
            reset()
            if !active { settling += 1 }
        }
        .onChange(of: center.reaction) { _, new in
            if let new { react(new.event) }
        }
        .onChange(of: scenePhase) { _, phase in
            // A call or the app switcher cancels a drag without ending it.
            if phase != .active, grab != nil {
                reset()
                settling += 1
            }
            if phase == .active { play(.wave) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardUp = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardUp = false }
        .task(id: settling) {
            // The new screen rises in, the list slows down: look around when all of it has stopped.
            repeat { try? await Task.sleep(for: .milliseconds(450)) } while !ledges.quiet && !Task.isCancelled
            guard !Task.isCancelled, free, move == nil else { return }
            if !onBlock { settle() }
            if let event = owed {
                owed = nil
                react(event)
            }
        }
        .task {
            play(.wave)
            if ScreenshotRoute.mascotSkin != nil {
                // Cloud pictures: the question of a tap, then nothing else moves the hero.
                try? await Task.sleep(for: .seconds(2.5))
                tapped()
                return
            }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(6.5))
                tick += 1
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
            .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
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
    /// otherwise the still pose; standing it is `idle` with a short blink every few seconds.
    /// Falls back to the old still image while the skin has no frames. Reduce Motion: stills only.
    private func frameImage(date: Date) -> (name: String, isFrame: Bool, walkFrame: Bool) {
        let still = (name: wardrobe.frame(pose.rawValue) ?? wardrobe.heroImage(pose), isFrame: wardrobe.frame(pose.rawValue) != nil, walkFrame: false)
        guard !reduceMotion else { return still }
        if let move, move.walking {
            // The steps were drawn for a hero one and a half times the base size.
            let walked = abs(position(at: date).x - point(move.from).x) * 1.5 / factor
            if let name = wardrobe.frame("walk-\(MascotStride.frame(distance: walked))") { return (name, true, true) }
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
        if pose == .think {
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

    // MARK: Tap → «Объяснить этот экран?»

    /// The question with its two buttons, kept inside the visible area, above the hero when there is room.
    private func question(hero p: CGPoint) -> some View {
        let wide = min(220, max(width - 16, 120))
        let h = max(bubbleSize.height, 44)
        let x = min(max(p.x + size.width / 2 - wide / 2, 8), max(width - wide - 8, 8))
        let top = p.y + size.height * (pose == .rest ? 0.36 : 0) - 8 - h
        let y = top >= topY + 8 ? top : min(p.y + size.height + 8, floorY - 8 - h)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Объяснить этот экран?")
                .font(DS.Fonts.text(15, .semibold, relativeTo: .subheadline))
                .foregroundColor(DS.Colors.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                answerButton("Да", text: DS.Colors.ink, fill: tab.accent.vivid) { answer(true) }
                answerButton("Нет", text: DS.Colors.textPrimary, fill: DS.Colors.surfaceRaised) { answer(false) }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: wide, alignment: .leading)
        // The finish of `block()`, which would make the bubble one more edge to stand on.
        .background(DS.Colors.surface, in: RoundedRectangle(cornerRadius: DS.Metrics.cardRadius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.Metrics.cardRadius, style: .continuous).strokeBorder(Color.litEdge, lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 10, y: 8)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { bubbleSize = $0 }
        .offset(x: x, y: y)
        .opacity(bubbleSize.height > 0 ? 1 : 0)
        .transition(.opacity)
    }

    private func answerButton(_ title: String, text: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(DS.Fonts.text(15, .heavy, relativeTo: .subheadline))
                .foregroundColor(text)
                .frame(maxWidth: .infinity, minHeight: DS.Metrics.minHitTarget)
                .pill(fill: fill)
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityIdentifier(title == "Да" ? "pet-help-yes" : "pet-help-no")
    }

    private func tapped() {
        if hiddenEdge != nil { recall(); return }
        guard grab == nil else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // The second tap closes the question.
        if asking { answer(false); return }
        // It stops to listen: «Да» must not walk away from the finger.
        if let move, move.walking { stop(at: move) }
        askToken += 1
        let token = askToken
        if tall { pose = .shrug }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { asking = true }
        UIAccessibility.post(notification: .announcement, argument: "Объяснить этот экран?")
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(12))
            if token == askToken, asking { answer(false) }
        }
    }

    /// «Да» starts the tour of the section on screen; «Нет» closes the question.
    private func answer(_ yes: Bool) {
        askToken += 1
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { asking = false }
        pose = .rest
        if yes { TourCenter.shared.start(.section(TourSection(tab: tab))) }
    }

    /// Ends a walk where the hero is now, still on its edge.
    private func stop(at walk: PetMove) {
        let here = position(at: Date())
        generation += 1
        move = nil
        guard case .ledge(let id, let x) = walk.to else { return }
        place = .ledge(id, x: x + here.x - point(walk.to).x)
    }

    // MARK: Hidden

    /// Top-left of the visible peek square for an edge.
    private func peekOrigin(_ edge: MascotEdge) -> CGPoint {
        let along = CGFloat(min(max(hiddenAlong, 0), 1))
        let y = topY + 8 + along * max(floorY - peek - 8 - topY - 8, 0)
        return CGPoint(x: edge == .right ? width - peek : 0, y: y)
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
        CGPoint(x: edge == .right ? width + 16 : -size.width - 16, y: peekOrigin(edge).y)
    }

    // MARK: Drag

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: NamedCoordinateSpace.named(Self.space))
            .onChanged { value in
                let offset: CGSize
                if let current = grab {
                    offset = current
                } else {
                    let now = position(at: Date())
                    generation += 1
                    move = nil
                    asking = false
                    hiddenRaw = "" // grabbing mid-hide takes it back out
                    grabGround = MascotGround.look(dark: colorScheme == .dark)
                    if tall { pose = .think }
                    offset = CGSize(width: value.startLocation.x - now.x, height: value.startLocation.y - now.y)
                    grab = offset
                }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) {
                    place = .point(CGPoint(
                        x: min(max(value.location.x - offset.width, -size.width), width),
                        y: min(max(value.location.y - offset.height, -size.height / 2), floorY - size.height / 2)
                    ))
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
                    settle(on: grabGround)
                }
                grabGround = nil
            }
    }

    private func hide(_ edge: MascotEdge) {
        let here = position(at: Date())
        hiddenAlong = min(max(Double((here.y - topY) / max(floorY - topY - size.height, 1)), 0), 1)
        hiddenRaw = edge.rawValue
        go(to: .point(offscreen(edge)), duration: 0.32, walking: false)
    }

    private func recall() {
        guard let edge = hiddenEdge else { return }
        generation += 1
        move = nil
        place = .point(offscreen(edge))
        hiddenRaw = ""
        settle()
    }

    // MARK: Places

    /// Every place on the edges now on screen, with how much it would cover there.
    private func look(_ ground: MascotGround? = nil) -> [MascotSpot] {
        guard layerFrame.width > 0, let ground = ground ?? MascotGround.look(dark: colorScheme == .dark) else { return [] }
        let bounds = CGRect(x: 0, y: topY, width: width, height: max(floorY - topY, 0))
        var edges: [(id: UUID?, frame: CGRect)] = [(id: nil, frame: bar)]
        for (id, frame) in ledges.frames {
            let edge = local(frame)
            if edge.minY > topY, edge.minY < floorY - 8 { edges.append((id: id, frame: edge)) }
        }
        let avoid = MascotTargets.keepClear.compactMap { TourFrames.shared.frame($0) }.map { local($0) }
        return MascotSpots.find(ledges: edges, size: size, bounds: bounds, avoid: avoid) {
            ground.busy($0.offsetBy(dx: layerFrame.minX, dy: layerFrame.minY))
        }
    }

    /// It stands on a block that is still there: no need to look for another place.
    private var onBlock: Bool {
        if case .ledge(let id?, _) = place { return ledges.frames[id] != nil }
        return false
    }

    /// The nearest empty place; with none on this screen, the one that covers the least.
    private func settle(on ground: MascotGround? = nil) {
        let spots = look(ground)
        let here = position(at: Date())
        func far(_ spot: MascotSpot) -> CGFloat {
            let p = point(.ledge(spot.ledge, x: spot.x))
            return hypot(p.x - here.x, p.y - here.y)
        }
        let empty = spots.filter { $0.busy <= MascotSpots.free }
        if let spot = empty.min(by: { far($0) < far($1) }) ?? spots.min(by: { $0.busy < $1.busy }) {
            hop(to: spot)
        } else {
            hop(to: MascotSpot(ledge: nil, x: 0, busy: 0, tall: false))
        }
    }

    private func hop(to spot: MascotSpot) {
        let target = PetPlace.ledge(spot.ledge, x: spot.x)
        let from = position(at: Date()), to = point(target)
        tall = spot.tall
        pose = .think
        go(to: target, duration: 0.45 + Double(hypot(to.x - from.x, to.y - from.y)) / 900, walking: false, arc: 26) { rest() }
    }

    /// After a move: at night and where there is no room to stand it sits down.
    private func rest() { pose = tall && !night && !reduceMotion ? .think : .rest }

    /// The block under the hero has moved. Out of sight, the hero jumps to the bar and then looks for a new place.
    private func ledgeMoved() {
        guard grab == nil, hiddenEdge == nil, case .ledge(let id?, let x) = move?.to ?? place else { return }
        guard ledges.frames[id] != nil else {
            settling += 1
            return
        }
        let p = point(.ledge(id, x: x))
        guard p.y + size.height * 0.36 < topY || p.y + size.height > floorY + 8 else { return }
        asking = false
        tall = false
        let onBar = min(max(p.x - bar.minX, 0), bar.width - size.width)
        go(to: .ledge(nil, x: onBar), duration: 0.4, walking: false, arc: 14) { rest() }
        settling += 1
    }

    // MARK: Reactions

    private func react(_ event: MascotEvent) {
        guard free else {
            owed = event
            return
        }
        guard move == nil, !asking else { return }
        pose = event == .bigExpense ? .shrug : .cheer
        play(event == .bigExpense ? .hop : event.important ? .jump : .wave)
        let gen = generation
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            if gen == generation, !asking { rest() }
        }
    }

    // MARK: Idle

    /// Sits, stretches, walks along its edge, hops to another one. At night and with Reduce Motion it only sits.
    private func wander() {
        guard free, scenePhase == .active, move == nil, !asking, !night, !reduceMotion, ledges.quiet,
              case .ledge(let ledge, let x) = place else { return }
        step += 1
        guard step % 2 == 0 else {
            pose = tall ? [MascotPoseKey.rest, .yawn, .shrug][step / 2 % 3] : .rest
            return
        }
        let empty = look().filter { $0.busy <= MascotSpots.free }
        if step % 4 == 2, let spot = empty.filter({ $0.ledge == ledge && abs($0.x - x) > size.width * 0.6 }).randomElement() {
            tall = spot.tall
            pose = .think
            go(to: .ledge(ledge, x: spot.x), duration: max(0.8, Double(abs(spot.x - x)) * 0.02), walking: true) { rest() }
            return
        }
        // Another edge close by: far jumps across the whole screen are rare.
        let here = point(place)
        func far(_ spots: [MascotSpot]) -> CGFloat { abs(point(.ledge(spots[0].ledge, x: 0)).y - here.y) }
        let others = Dictionary(grouping: empty.filter { $0.ledge != ledge }, by: { $0.ledge }).values
            .sorted { far($0) < far($1) }
        if let spot = others.prefix(3).randomElement()?.randomElement() { hop(to: spot) }
    }

    /// The hero goes away (switched off, the keyboard, the tour): no question, no walk.
    private func reset() {
        generation += 1
        if let to = move?.to { place = to }
        move = nil
        grab = nil
        grabGround = nil
        asking = false
        if hiddenEdge == nil, case .point = place { place = .ledge(nil, x: 0) }
        pose = .rest
    }

    // MARK: Motion

    /// Moves the hero; a later move, drag or reset cancels the pending `done`.
    private func go(to target: PetPlace, duration: Double, walking: Bool, arc: CGFloat = 0, then done: @escaping () -> Void = {}) {
        let here = position(at: Date())
        // Its block may scroll on under the first half of the jump; a block that is gone leaves only the point.
        var from = PetPlace.point(here)
        if move == nil, case .ledge(let id, _) = place, id == nil || ledges.frames[id!] != nil { from = place }
        generation += 1
        let gen = generation
        if case .ledge(let id, _) = target { ledges.watch(id) } else { ledges.watch(nil) }
        let end = point(target)
        if abs(end.x - here.x) > 1 { facingLeft = end.x < here.x }
        guard !reduceMotion, duration > 0.01, hypot(end.x - here.x, end.y - here.y) > 1 else {
            move = nil
            place = target
            done()
            return
        }
        move = PetMove(from: from, to: target, start: Date(), duration: duration, walking: walking, arc: arc)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(duration))
            guard gen == generation else { return }
            move = nil
            place = target
            done()
        }
    }
}
