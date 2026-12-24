import SwiftUI
import UIKit

// Where the walking mascot may stand (docs/design/UI-REBUILD-2026-12.md, М1): on the top edges of the blocks and of the
// tab bar, and only where nothing is written behind it. The rules are pure, so they can be tested; the movement itself
// is in MascotLayer.swift.

/// Walk frames follow the distance walked, not the clock: the feet do not slide while the walk speeds up and slows down.
enum MascotStride {
    /// Points of travel per frame; 12 frames make one two-step cycle of 60 points.
    static let pointsPerFrame: CGFloat = 5

    static func frame(distance: CGFloat) -> Int {
        Int(max(distance, 0) / pointsPerFrame) % MascotFrames.walkCount + 1
    }
}

enum MascotTargets {
    /// Buttons and inputs the mascot must never stand over (`tourTarget` ids).
    static let keepClear = ["header.title", "header.profile", "shell.capture",
                            "plans.composer", "money.composer", "notes.search",
                            // The card's own button and the rows of switches above the cards.
                            "today.heroButton", "workout.sections", "workout.rhythm", "workout.sessionTimer", "workout.sessionPrimary", "money.sections", "money.statements",
                            "plans.sections", "plans.days", "plans.modes"]
}

// MARK: - Edges

/// The blocks on screen: every `.block()` reports its frame here, so the mascot can stand on it and ride with it.
@MainActor
final class MascotLedges: ObservableObject {
    static let shared = MascotLedges()

    /// Bumped only when the block under the mascot moves: scrolling redraws nothing else.
    @Published private(set) var tick = 0
    /// Every section keeps its blocks while another one is open: a section change does not touch them.
    private var blocks: [MainTab: [UUID: CGRect]] = [:]
    private var moved: [MainTab: Date] = [:]
    /// The section on the screen, and since when.
    private(set) var tab = MainTab.today
    private var shownAt = Date.distantPast
    var frames: [UUID: CGRect] { blocks[tab] ?? [:] }
    var movedAt: Date { moved[tab] ?? .distantPast }
    /// The block under the mascot, and where it was last seen: a block that goes away does not drop the mascot at once.
    private(set) var watched: UUID?
    private(set) var lastFrame: CGRect = .zero

    /// Buttons came or went under the mascot (a set began, the rest ended): the place is chosen anew.
    func stir() { tick &+= 1 }

    /// Nothing has moved for a moment: the scroll is over, the section has slid in, no window is open over it.
    var quiet: Bool {
        Date().timeIntervalSince(movedAt) > 0.3 && Date().timeIntervalSince(shownAt) > 0.4
            && MascotGround.window?.rootViewController?.presentedViewController == nil
    }

    func show(_ new: MainTab) {
        guard new != tab else { return }
        tab = new
        shownAt = Date()
    }

    func set(_ id: UUID, in tab: MainTab, _ frame: CGRect?) {
        guard blocks[tab]?[id] != frame else { return }
        blocks[tab, default: [:]][id] = frame
        moved[tab] = Date()
        guard id == watched, tab == self.tab else { return }
        if let frame { lastFrame = frame }
        tick &+= 1
    }

    func watch(_ id: UUID?) {
        watched = id
        if let id, let frame = frames[id] { lastFrame = frame }
    }
}

/// Reports a block's frame to its section. The frame is kept outside the view state, so a scroll
/// does not redraw the blocks.
struct MascotLedge: ViewModifier {
    private final class Box {
        let id = UUID()
        var tab: MainTab?
        var frame: CGRect?
        /// A section on its way out still reports frames after `onDisappear`: the mascot stood in the air on them.
        var gone = false

        deinit {
            // Every redraw makes a spare box that never had a frame.
            guard let tab, frame != nil, !gone else { return }
            Task { @MainActor [id] in MascotLedges.shared.set(id, in: tab, nil) }
        }
    }
    @State private var box = Box()
    /// Not `tabIsActive`: it would redraw every block of both sections in the first frame of a section change.
    @Environment(\.sectionTab) private var tab

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { new in
                box.tab = tab
                box.frame = new
                if let tab, !box.gone { MascotLedges.shared.set(box.id, in: tab, new) }
            }
            .onAppear {
                box.gone = false
                if let tab, let frame = box.frame { MascotLedges.shared.set(box.id, in: tab, frame) }
            }
            .onDisappear {
                box.gone = true
                if let tab { MascotLedges.shared.set(box.id, in: tab, nil) }
            }
    }
}

// MARK: - What is behind

/// A small grey picture of the screen that tells an empty place from text, pictures and buttons.
/// It stays in memory until the screen moves: nothing is stored or sent.
struct MascotGround {
    static let scale: CGFloat = 0.5
    private let width: Int
    private let height: Int
    /// Sums of busy pixels from the top left corner, so any rectangle is counted in four reads.
    private let sums: [Int32]

    /// `gray` is row by row from the top. Busy is what differs from the plain blocks of the theme.
    init(gray: [UInt8], width: Int, height: Int, dark: Bool) {
        let base = dark ? 45 : 255, tolerance = dark ? 50 : 60
        var sums = [Int32](repeating: 0, count: (width + 1) * (height + 1))
        for y in 0..<height {
            var row: Int32 = 0
            for x in 0..<width {
                if abs(Int(gray[y * width + x]) - base) > tolerance { row += 1 }
                sums[(y + 1) * (width + 1) + x + 1] = sums[y * (width + 1) + x + 1] + row
            }
        }
        self.width = width
        self.height = height
        self.sums = sums
    }

    /// The busy share of a rectangle in screen points; outside the screen everything is busy.
    func busy(_ rect: CGRect) -> Double {
        let x0 = Int(rect.minX * Self.scale), x1 = Int(rect.maxX * Self.scale)
        let y0 = Int(rect.minY * Self.scale), y1 = Int(rect.maxY * Self.scale)
        guard x0 >= 0, y0 >= 0, x1 <= width, y1 <= height, x1 > x0, y1 > y0 else { return 1 }
        let w = width + 1
        let count = sums[y1 * w + x1] - sums[y0 * w + x1] - sums[y1 * w + x0] + sums[y0 * w + x0]
        return Double(count) / Double((x1 - x0) * (y1 - y0))
    }

    @MainActor
    static var window: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow
    }

    @MainActor
    static func look(dark: Bool) -> MascotGround? {
        guard let window else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = true
        format.preferredRange = .standard
        let picture = UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: false)
        }
        guard let image = picture.cgImage, image.width > 0, image.height > 0 else { return nil }
        var gray = [UInt8](repeating: 0, count: image.width * image.height)
        let drawn = gray.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        return drawn ? MascotGround(gray: gray, width: image.width, height: image.height, dark: dark) : nil
    }
}

// MARK: - Places

/// One place on an edge. `x` is from the edge's left end, so the place moves with its block; a nil ledge is the tab bar.
struct MascotSpot: Equatable {
    let ledge: UUID?
    let x: CGFloat
    let busy: Double
    /// There is room to stand up, not only to sit.
    let tall: Bool
}

enum MascotSpots {
    /// The feet go this far over the edge, so it reads as standing on it.
    static let overlap: CGFloat = 5
    /// Busier than this, and something readable would be covered.
    static let free = 0.015
    /// A block this low is a button or a row to tap: the hero may stand on it, never in front of it.
    static let row: CGFloat = 64

    /// What must be empty: the drawn part (about half of the width) with air on both sides, so the hero is not squeezed
    /// between an icon and its text. Sitting is about two thirds of the height.
    static func body(at origin: CGPoint, size: CGSize, tall: Bool) -> CGRect {
        let width = size.width * 0.9
        let height = size.height * (tall ? 0.98 : 0.64)
        return CGRect(x: origin.x + (size.width - width) / 2, y: origin.y + size.height - height,
                      width: width, height: height - overlap - 2)
    }

    static func origin(on edge: CGRect, x: CGFloat, size: CGSize) -> CGPoint {
        CGPoint(x: edge.minX + x, y: edge.minY + overlap - size.height)
    }

    /// Every place on these edges, with how much it covers.
    static func find(ledges: [(id: UUID?, frame: CGRect)], size: CGSize, bounds: CGRect, avoid: [CGRect],
                     busy: (CGRect) -> Double) -> [MascotSpot] {
        let taken = avoid + ledges.map { $0.frame }.filter { $0.height <= row }
        let spots = ledges.flatMap { ledge -> [MascotSpot] in
            let left = max(ledge.frame.minX + 4, bounds.minX), right = min(ledge.frame.maxX - 4, bounds.maxX) - size.width
            guard left <= right else { return [] }
            func fits(_ body: CGRect) -> Bool { bounds.contains(body) && !taken.contains { $0.intersects(body) } }
            return stride(from: left, through: right, by: 8).compactMap { x in
                let corner = origin(on: ledge.frame, x: x - ledge.frame.minX, size: size)
                let sitting = body(at: corner, size: size, tall: false)
                guard fits(sitting) else { return nil }
                let standing = body(at: corner, size: size, tall: true)
                return MascotSpot(ledge: ledge.id, x: x - ledge.frame.minX, busy: busy(sitting),
                                  tall: fits(standing) && busy(standing) <= free)
            }
        }
        guard spots.isEmpty, !avoid.isEmpty else { return spots }
        // No room at all: any place, but the more of a button it covers, the worse it is, and none of them counts as free.
        return find(ledges: ledges, size: size, bounds: bounds, avoid: []) { body in
            let covered = avoid.map { $0.intersection(body) }.filter { !$0.isNull }
            return 1 + busy(body) + Double(covered.map { $0.width * $0.height }.reduce(0, +))
        }
    }
}
