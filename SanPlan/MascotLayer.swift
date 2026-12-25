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

/// The side of the screen the hero hides behind; kept in AppStorage so it survives a relaunch.
enum MascotEdge: String {
    case left, right

    /// The side the drop or fling points past; nil when the predicted centre stays inside `bounds`.
    static func pick(predicted: CGPoint, bounds: CGRect) -> MascotEdge? {
        if predicted.x < bounds.minX { return .left }
        return predicted.x > bounds.maxX ? .right : nil
    }

    /// How far a hero of this width may be pushed past the side by the finger: the face stays in sight.
    static func held(_ x: CGFloat, size: CGFloat, width: CGFloat) -> CGFloat {
        min(max(x, -size * 0.45), width - size * 0.55)
    }

    /// Going past a side it leans back towards the screen, as somebody looking round a corner. Degrees, clockwise.
    static func lean(_ x: CGFloat, size: CGFloat, width: CGFloat) -> Double {
        let past = max(-x, x + size - width)
        guard past > 0 else { return 0 }
        return Double(min(past / (size * 0.45), 1)) * (x < 0 ? 15 : -15)
    }
}

/// The cloud film of hiding writes what happened and how often the hero was drawn, next to the film.
/// Off on the phone: only the debug build with `--screenshot-hide` writes it.
enum PetTrace {
    #if DEBUG
    static let on = ProcessInfo.processInfo.arguments.contains("--screenshot-hide")
    #else
    static let on = false
    #endif
    private static let start = Date()
    private static var bucket = -1
    private static var ticks = 0
    private static var said = ""

    /// Writes the state only when it changes.
    static func state(_ text: @autoclosure () -> String) {
        guard on else { return }
        let now = text()
        if now != said { note(now) }
        said = now
    }

    static func note(_ text: @autoclosure () -> String) {
        guard on else { return }
        fputs(String(format: "%.2f ", Date().timeIntervalSince(start)) + text() + "\n", stderr)
    }

    /// Counts the drawings of the hero per half second; on the way, writes each drawing and where.
    static func tick(_ moving: CGPoint?) {
        guard on else { return }
        if let moving { note("at \(Int(moving.x)),\(Int(moving.y))") }
        let now = Int(Date().timeIntervalSince(start) * 2)
        if now != bucket {
            if bucket >= 0 { fputs(String(format: "%.1f drawn %d\n", Double(bucket) / 2, ticks), stderr) }
            bucket = now
            ticks = 0
        }
        ticks += 1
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

/// The finger on the hero: a tap or a drag. It is the same view all the time, while the picture starts a new timeline
/// for every move: a touch that lived in the picture was lost with it, and the hero stayed deaf, still held by a finger
/// that was long gone. Everything beside the hero belongs to the section under it.
private struct PetTouch: UIViewRepresentable {
    /// Where the hero is at this very moment.
    let hero: @MainActor () -> CGRect
    let tapped: @MainActor () -> Void
    let dragged: @MainActor (UIPanGestureRecognizer) -> Void

    func makeUIView(context: Context) -> Pad {
        let pad = Pad()
        pad.addGestureRecognizer(UITapGestureRecognizer(target: pad, action: #selector(Pad.tap)))
        let pan = UIPanGestureRecognizer(target: pad, action: #selector(Pad.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pad.addGestureRecognizer(pan)
        return pad
    }

    func updateUIView(_ pad: Pad, context: Context) { pad.owner = self }

    final class Pad: UIView {
        var owner: PetTouch?
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { owner?.hero().contains(point) ?? false }
        @objc func tap() { owner?.tapped() }
        @objc func pan(_ pan: UIPanGestureRecognizer) { owner?.dragged(pan) }
    }
}

/// The hero over the tabs: lives on the edges of what is on screen, follows the finger exactly when dragged,
/// hides behind the edge it is thrown to, and on a tap offers to explain the screen.
struct PetLayer: View {
    let area: CGSize
    let tab: MainTab
    /// A sheet of the shell is over the tabs: the hero is not seen, so it does not move.
    let covered: Bool
    let inputs: InputDrafts
    let dictation: SpeechDictation
    let stores: MascotStores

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
    /// The hidden picture: drawn at the same scale as the standing hero.
    private var peek: CGSize { CGSize(width: size.height * 224 / 688, height: size.height * 336 / 688) }
    /// UI tests tap buttons near the bottom: the walking hero would be in the way there.
    private static let offForTests = ProcessInfo.processInfo.arguments.contains("--no-pet")

    @State private var place = PetPlace.ledge(nil, x: 14)
    /// There is room to stand up here, not only to sit.
    @State private var tall = false
    @State private var move: PetMove?
    @State private var pose: MascotPoseKey = .rest
    @State private var facingLeft = false
    /// The sheet of a tap is open.
    @State private var asking = false
    /// «Да»: the tour starts when the sheet is gone, not under it.
    @State private var wantsTour = false
    @State private var grab: CGSize?
    /// The hidden hero looks out; false while it is wholly behind the side.
    @State private var peeks = true
    /// The screen as it was when the finger took the hero: under the finger it would hide its own landing place.
    @State private var grabGround: MascotGround?
    /// The last look at each section: drawing the whole screen takes the main thread for a few frames, so it is not
    /// repeated while nothing has moved.
    @State private var seen: [MainTab: (ground: MascotGround, at: Date, dark: Bool)] = [:]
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

    init(area: CGSize, tab: MainTab, covered: Bool, inputs: InputDrafts, dictation: SpeechDictation, stores: MascotStores) {
        self.area = area
        self.tab = tab
        self.covered = covered
        self.inputs = inputs
        self.dictation = dictation
        self.stores = stores
        _center = ObservedObject(wrappedValue: MascotCenter.shared)
        _wardrobe = ObservedObject(wrappedValue: MascotWardrobe.shared)
        _tour = ObservedObject(wrappedValue: TourCenter.shared)
        _ledges = ObservedObject(wrappedValue: MascotLedges.shared)
    }

    // MARK: Geometry

    private var hiddenEdge: MascotEdge? { MascotEdge(rawValue: hiddenRaw) }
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

    /// The tour and the sheet of a tap have their own mascot, so the walking one steps aside meanwhile.
    private var heroShown: Bool { visible && !Self.offForTests && !keyboardUp && !tour.isActive && !asking && area.height > 200 }
    private var free: Bool { heroShown && !covered && hiddenEdge == nil && grab == nil }

    // MARK: Body

    // In three parts: as one expression it was too much for the compiler on a slower Mac.
    var body: some View {
        watching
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
            .task(id: settling) { await lookAround() }
            .task { await live() }
    }

    private var watching: some View {
        stage
            .onChange(of: tick) { _, _ in wander() }
            .onChange(of: ledges.tick) { _, _ in ledgeMoved() }
            .onChange(of: tab, initial: true) { _, new in
                ledges.show(new)
                // The question was about the other screen.
                asking = false
                settling += 1
            }
            .onChange(of: covered) { _, now in if !now { settling += 1 } }
            .onChange(of: keyboardUp) { _, up in
                if up { reset() } else { settling += 1 }
            }
    }

    private var stage: some View {
        ZStack(alignment: .topLeading) {
            let _ = PetTrace.state("shown \(heroShown) covered \(covered) tour \(tour.isActive) asking \(asking) keyboard \(keyboardUp) edge \(hiddenRaw) scene \(scenePhase)")
            if heroShown {
                if hiddenEdge == nil || move != nil {
                    walker(isNight: night)
                    PetTouch(hero: drawnPart, tapped: tapped, dragged: dragged)
                }
                if let edge = hiddenEdge { peekView(edge) }
            }
        }
        .frame(width: area.width, height: area.height, alignment: .topLeading)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { layerFrame = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { safeTop = $0 }
        .fullScreenCover(isPresented: $asking, onDismiss: {
            settling += 1
            guard wantsTour else { return }
            wantsTour = false
            TourCenter.shared.start(.section(TourSection(tab: tab)))
        }) {
            MascotAskSheet(tab: tab, inputs: inputs, dictation: dictation, stores: stores) { explain in
                wantsTour = explain
                show(false)
            }
        }
    }

    private func lookAround() async {
        // The new screen rises in, the list slows down: look around when all of it has stopped.
        repeat { try? await Task.sleep(for: .milliseconds(450)) } while !ledges.quiet && !Task.isCancelled
        guard !Task.isCancelled, free, move == nil else { return }
        if !onBlock {
            // A new section, not seen yet: the look would hold up the fingers right after its change.
            // Down to the bar first, and a look around when nobody is in a hurry.
            if remembered == nil {
                land()
                repeat { try? await Task.sleep(for: .seconds(1.6)) } while !ledges.quiet && !Task.isCancelled
                guard !Task.isCancelled, free, move == nil else { return }
            }
            settle()
        }
        if let event = owed {
            owed = nil
            react(event)
        }
    }

    private func live() async {
        play(.wave)
        if ScreenshotRoute.mascotSkin != nil {
            // Cloud pictures: the sheet of a tap, or the way behind the side and back; then nothing else moves the hero.
            // The film hides once the start of the app is over, as a finger would.
            try? await Task.sleep(for: .seconds(ScreenshotRoute.hides ? 6 : 2.5))
            if ScreenshotRoute.hides {
                hide(.right)
                try? await Task.sleep(for: .seconds(2.5))
                recall()
            } else if hiddenEdge == nil {
                tapped()
            }
            return
        }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(6.5))
            tick += 1
        }
    }

    /// The hero on its timeline. 12 ticks a second are enough for 80 ms frames; standing needs them for the blink.
    /// A timeline whose rate changes while it runs stands still for about a third of a second (the cloud film of
    /// 21.12.2026: the hero froze, then jumped to the side), so a move or an effect starts a new timeline at once.
    private func walker(isNight: Bool) -> some View {
        let fast = move != nil || effect != nil
        return TimelineView(.animation(minimumInterval: fast ? 1.0 / 60 : 1.0 / 12,
                                       paused: scenePhase != .active || covered || (reduceMotion && !fast))) { context in
            let p = position(at: context.date)
            let _ = PetTrace.tick(fast ? p : nil)
            ZStack(alignment: .topLeading) {
                hero(date: context.date)
                    .rotationEffect(.degrees(reduceMotion ? 0 : MascotEdge.lean(p.x, size: size.width, width: width)), anchor: .bottom)
                    .offset(x: p.x, y: p.y)
                if isNight && hiddenEdge == nil {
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
        .id(fast)
        .allowsHitTesting(false)
    }

    /// The drawn part of the picture. The empty sides of a large hero must not take the taps meant for the buttons beside it.
    private func drawnPart() -> CGRect {
        let corner = position(at: Date())
        let top = size.height * (pose == .rest && move == nil ? 0.42 : 0.18)
        return CGRect(x: corner.x + size.width * 0.2, y: corner.y + top, width: size.width * 0.6, height: size.height - top)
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
            // Drawn once for each picture; the ticks below only move it.
            .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
            .padding(10)
            .drawingGroup()
            .padding(-10)
            .rotationEffect(.degrees(phase * 4 + (drawn.isFrame && effect != .wave ? 0 : fx.angle)), anchor: .bottom)
            .offset(y: -abs(phase) * 3 - fx.lift)
            .scaleEffect(x: flip ? -1 : 1, y: breathe, anchor: .bottom)
            .accessibilityElement()
            .accessibilityLabel("Маскот")
            .accessibilityHint("Нажмите — объяснит экран или ответит на вопрос. Перетащите к краю, чтобы спрятать")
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

    // MARK: Tap → the sheet

    /// Opens «Объяснить этот экран?» with the field for a question (MascotAskSheet); the hero moves onto its edge.
    private func tapped() {
        if hiddenEdge != nil { recall(); return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // It waits where it was tapped.
        if let move, move.walking { stop(at: move) }
        show(true)
    }

    /// The panel slides by itself; the cover under it comes and goes at once.
    private func show(_ on: Bool) {
        var plain = Transaction()
        plain.disablesAnimations = true
        withTransaction(plain) { asking = on }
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

    /// Where the hero stands fully behind the side.
    private func offscreen(_ edge: MascotEdge) -> CGPoint {
        let along = CGFloat(min(max(hiddenAlong, 0), 1))
        return CGPoint(x: edge == .right ? width + 16 : -size.width - 16, y: topY + along * max(floorY - size.height - topY, 0))
    }

    /// The head looks out where the head of the standing hero was. A little of the picture stays behind the side,
    /// so the swing of the spring does not show where it is cut.
    private func peekOrigin(_ edge: MascotEdge) -> CGPoint {
        let out = peeks ? peek.width * 0.94 : -8
        return CGPoint(x: edge == .left ? out - peek.width : width - out, y: offscreen(edge).y + size.height * 0.18)
    }

    /// One picture for both sides: on the right it is mirrored, like the walk.
    private func peekView(_ edge: MascotEdge) -> some View {
        let origin = peekOrigin(edge)
        PetTrace.note("peek at \(Int(origin.x)),\(Int(origin.y)) peeks \(peeks) width \(Int(width))")
        return Button { recall() } label: {
            Image(MascotAssets.peek(skin: wardrobe.skinID))
                .resizable()
                .scaledToFit()
                .frame(width: peek.width, height: peek.height, alignment: .leading)
                .scaleEffect(x: edge == .left ? 1 : -1)
                .shadow(color: .black.opacity(0.4), radius: 3, y: 2)
                // Drawn once, like the hero: the spring only moves the picture.
                .padding(10)
                .drawingGroup()
                .padding(-10)
                // A small hero is narrower than a finger.
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(PressScaleStyle())
        .offset(x: origin.x, y: origin.y)
        .accessibilityLabel("Позвать маскота")
        .accessibilityIdentifier("pet-call")
    }

    // MARK: Drag

    private func dragged(_ pan: UIPanGestureRecognizer) {
        let finger = pan.location(in: pan.view)
        if pan.state == .began {
            let now = position(at: Date())
            generation += 1
            move = nil
            hiddenRaw = "" // grabbing mid-hide takes it back out
            grabGround = ground()
            if tall { pose = .think }
            grab = CGSize(width: finger.x - now.x, height: finger.y - now.y)
        }
        // Taken away meanwhile (the keyboard, the tour): the finger holds nothing.
        guard let offset = grab else { return }
        guard pan.state != .began, pan.state != .changed else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                place = .point(CGPoint(
                    x: MascotEdge.held(finger.x - offset.width, size: size.width, width: width),
                    y: min(max(finger.y - offset.height, -size.height / 2), floorY - size.height / 2)
                ))
            }
            return
        }
        // Let go, or the system took the touch away.
        grab = nil
        let speed = pan.state == .ended ? pan.velocity(in: pan.view) : .zero
        let predicted = CGPoint(
            x: finger.x + speed.x / 4 - offset.width + size.width / 2,
            y: finger.y + speed.y / 4 - offset.height + size.height / 2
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

    /// One movement: it goes on behind the side from under the finger, and at once looks out from there.
    private func hide(_ edge: MascotEdge) {
        let here = position(at: Date())
        hiddenAlong = min(max(Double((here.y - topY) / max(floorY - topY - size.height, 1)), 0), 1)
        peeks = reduceMotion
        hiddenRaw = edge.rawValue
        let away = offscreen(edge)
        PetTrace.note("hide \(edge) from \(Int(here.x)),\(Int(here.y)) to \(Int(away.x)),\(Int(away.y)) in \(0.16 + Double(abs(away.x - here.x)) / 1200)")
        go(to: .point(away), duration: 0.16 + Double(abs(away.x - here.x)) / 1200, walking: false) {
            PetTrace.note("behind the side, looks out")
            withAnimation(.spring(duration: 0.5, bounce: 0.3)) { peeks = true }
        }
    }

    /// The same way back: it draws its head in, then jumps out from behind the side.
    private func recall() {
        PetTrace.note("recall edge \(hiddenRaw) peeks \(peeks)")
        guard let edge = hiddenEdge, peeks else { return }
        withAnimation(.easeIn(duration: reduceMotion ? 0 : 0.14)) { peeks = false } completion: {
            guard hiddenEdge == edge else { return }
            generation += 1
            move = nil
            place = .point(offscreen(edge))
            hiddenRaw = ""
            settle()
        }
    }

    // MARK: Places

    /// The last look at this section, while it is still true. A minute at most: a text can change in its place.
    private var remembered: MascotGround? {
        guard let last = seen[ledges.tab], last.dark == (colorScheme == .dark), last.at > ledges.movedAt,
              Date().timeIntervalSince(last.at) < 60 else { return nil }
        return last.ground
    }

    private func ground() -> MascotGround? {
        if let remembered { return remembered }
        let dark = colorScheme == .dark
        guard let new = MascotGround.look(dark: dark) else { return nil }
        seen[ledges.tab] = (new, Date(), dark)
        return new
    }

    /// Every place on the edges now on screen, with how much it would cover there.
    private func look(_ ground: MascotGround? = nil) -> [MascotSpot] {
        guard layerFrame.width > 0, let ground = ground ?? self.ground() else { return [] }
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

    /// Straight down to the bar.
    private func land() {
        let x = min(max(position(at: Date()).x - bar.minX, 0), bar.width - size.width)
        hop(to: MascotSpot(ledge: nil, x: x, busy: 0, tall: false))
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
        guard grab == nil, hiddenEdge == nil, case .ledge(let ledge, let x) = move?.to ?? place else { return }
        guard let id = ledge, ledges.frames[id] != nil else {
            settling += 1
            return
        }
        let p = point(.ledge(id, x: x))
        guard p.y + size.height * 0.36 < topY || p.y + size.height > floorY + 8 else { return }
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
        guard move == nil else { return }
        pose = event == .bigExpense ? .shrug : .cheer
        play(event == .bigExpense ? .hop : event.important ? .jump : .wave)
        let gen = generation
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            if gen == generation { rest() }
        }
    }

    // MARK: Idle

    /// Sits, stretches, walks along its edge, hops to another one. At night and with Reduce Motion it only sits.
    private func wander() {
        guard free, scenePhase == .active, move == nil, !night, !reduceMotion, ledges.quiet,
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

    /// The hero goes away (switched off, the keyboard, the tour): no walk.
    private func reset() {
        PetTrace.note("reset")
        generation += 1
        if let to = move?.to { place = to }
        move = nil
        grab = nil
        grabGround = nil
        // Switched off half-way behind the side: it must not stay there unseen.
        peeks = true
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
            PetTrace.note("move ended, \(gen == generation ? "done" : "replaced")")
            guard gen == generation else { return }
            move = nil
            place = target
            done()
        }
    }
}
