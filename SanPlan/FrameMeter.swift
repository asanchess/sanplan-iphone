import QuartzCore
import SwiftUI

/// Counts the frames of a section change on the phone itself: the cloud simulator cannot tell how smooth it is there.
/// It sees the waits of the main thread, not of the graphics chip. Kept in memory only; the owner reads it in «Профиль».
@MainActor
final class FrameMeter: NSObject, ObservableObject {
    static let shared = FrameMeter()

    struct Run: Equatable {
        /// From the touch to the first frame after it, and the longest wait for a frame beyond its time. Milliseconds.
        let first: Int
        let longest: Int
        let shown: Int
        let lost: Int
        /// Frames a second.
        let rate: Int
        /// How long the main thread really worked meanwhile. Little work and few lost frames, and still not smooth: the graphics chip is late.
        let busy: Int
    }

    /// When a frame came and when the next one was due.
    typealias Frame = (at: CFTimeInterval, next: CFTimeInterval)

    private static let watched: CFTimeInterval = 0.6

    @Published private(set) var runs: [Run] = []
    private var link: CADisplayLink?
    private var begun: CFTimeInterval = 0
    private var worked: UInt64 = 0
    private var frames: [Frame] = []

    /// Call it before anything changes. `touched` is when the finger landed: the system may hand the touch over later.
    func start(touched: Date) {
        link?.invalidate()
        frames = []
        begun = CACurrentMediaTime() - max(Date().timeIntervalSince(touched), 0)
        worked = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        frames.append((at: link.timestamp, next: link.targetTimestamp))
        guard link.timestamp - begun > Self.watched else { return }
        link.invalidate()
        self.link = nil
        let busy = Int((clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - worked) / 1_000_000)
        if let run = Self.sum(begun: begun, frames: frames, busy: busy) { runs = runs.suffix(19) + [run] }
    }

    nonisolated static func sum(begun: CFTimeInterval, frames: [Frame], busy: Int = 0) -> Run? {
        guard let first = frames.first, let last = frames.last, last.at > first.at else { return nil }
        var lost = 0, longest: CFTimeInterval = 0
        for (frame, following) in zip(frames, frames.dropFirst()) {
            let late = following.at - frame.next, step = frame.next - frame.at
            guard step > 0, late > step / 2 else { continue }
            lost += Int((late / step).rounded())
            longest = max(longest, late)
        }
        return Run(first: Int((max(first.at - begun, 0) * 1000).rounded()), longest: Int((longest * 1000).rounded()),
                   shown: frames.count, lost: lost, rate: Int((Double(frames.count - 1) / (last.at - first.at)).rounded()), busy: busy)
    }
}

/// Owner only: the last section changes in numbers.
struct FrameMeterGroup: View {
    @ObservedObject private var meter = FrameMeter.shared

    private var worst: FrameMeter.Run? { meter.runs.max { ($0.lost, $0.longest) < ($1.lost, $1.longest) } }

    var body: some View {
        ProfileGroup("Плавность переходов") {
            if let last = meter.runs.last, let worst {
                ProfileRow("Последний переход", note: Self.words(last))
                ProfileRow("Худший из \(meter.runs.count)", note: Self.words(worst))
            } else {
                ProfileRow("Пока пусто", note: "Перейдите между разделами и вернитесь сюда")
            }
        }
        .accessibilityIdentifier("frame-meter")
    }

    private static func words(_ run: FrameMeter.Run) -> String {
        "\(run.rate) кадров/с, пропущено \(run.lost) из \(run.shown + run.lost), первый кадр через \(run.first) мс, самая долгая задержка \(run.longest) мс, работа \(run.busy) мс"
    }
}

extension View {
    /// Cloud measurement: the closure under the window's name opens it with `true` and closes it with `false`. Nothing in the real app.
    func measuredWindows(_ changes: [String: (Bool) -> Void]) -> some View {
        #if DEBUG
        return onReceive(NotificationCenter.default.publisher(for: .measuredWindow)) { note in
            if let name = note.object as? String { changes[name]?(note.userInfo?["open"] as? Bool == true) }
        }
        #else
        return self
        #endif
    }
}

#if DEBUG
extension Notification.Name {
    static let measuredWindow = Notification.Name("measuredWindow")
}

/// Cloud measurement (`--screenshot-sections-run`): which layers were drawn anew. Unlike the times, the count does not
/// depend on how busy the cloud Mac is.
enum RedrawCount {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var drawn: [String: Int] = [:]

    static func start() {
        for (old, new) in [(#selector(CALayer.display), #selector(CALayer.countedDisplay)),
                           (#selector(CALayer.setNeedsDisplay as (CALayer) -> () -> Void), #selector(CALayer.countedRequest))] {
            guard let system = class_getInstanceMethod(CALayer.self, old), let counted = class_getInstanceMethod(CALayer.self, new) else { return }
            method_exchangeImplementations(system, counted)
        }
        lock.withLock { counting = true }
    }

    fileprivate static func add(_ name: String) { lock.withLock { drawn[name, default: 0] += 1 } }
    fileprivate static func ask() { lock.withLock { asked += 1 } }
    nonisolated(unsafe) private static var asked = 0
    nonisolated(unsafe) private static var traced = false
    nonisolated(unsafe) private static var values: [String: Set<Substring>] = [:]

    /// Who asked for the first block of a section to be drawn anew in this change.
    fileprivate static func trace(_ layer: CALayer) {
        guard lock.withLock({ defer { traced = true }; return !traced }) else { return }
        let names = Thread.callStackSymbols.dropFirst(2).prefix(60).compactMap { $0.split(separator: " ").dropFirst(3).first }
        fputs("  values asked by: \(names.joined(separator: " < "))\n", stderr)
        // Where that block stands: a place that moved between two changes explains the drawing.
        var chain: [String] = [], above = layer.superlayer
        while let next = above {
            chain.append("\(type(of: next)) \(next.frame.origin.x),\(next.frame.origin.y) \(next.bounds.width)x\(next.bounds.height) o\(next.opacity)")
            above = next.superlayer
        }
        fputs("  values place: \(chain.joined(separator: " < "))\n", stderr)
    }

    /// Whether the finish of a block was worked out anew, and which of its values was new (to standard output).
    static func body(_ name: String, _ changes: () -> Void) {
        guard lock.withLock({ counting }) else { return }
        add("body \(name)")
        changes()
    }
    nonisolated(unsafe) private static var counting = false

    /// What changed in the values a section gets from above: any change there draws all its edges anew.
    static func environment(_ section: String, _ text: String) {
        let new = Set(text.replacingOccurrences(of: ", EnvironmentPropertyKey", with: "\nEnvironmentPropertyKey").split(separator: "\n"))
        lock.withLock {
            let last = values[section] ?? []
            let change = last.subtracting(new).map { "-\($0.prefix(200))" } + new.subtracting(last).map { "+\($0.prefix(200))" }
            fputs("  values of \(section), \(change.count) new: \(last.isEmpty ? "" : change.prefix(12).joined(separator: " | "))\n", stderr)
            values[section] = new
        }
    }

    static func take() -> String {
        lock.withLock {
            defer { drawn = [:]; asked = 0; traced = false }
            let kinds = drawn.sorted { $0.value > $1.value }.prefix(30).map { "\($0.key) x\($0.value)" }
            return "\(drawn.values.reduce(0, +)) asked \(asked): " + kinds.joined(separator: ", ")
        }
    }
}

private extension CALayer {
    @objc func countedDisplay() {
        RedrawCount.add("\(type(of: self)) \(Int(bounds.width))x\(Int(bounds.height))")
        countedDisplay() // the original: the two are swapped
    }

    @objc func countedRequest() {
        RedrawCount.ask()
        if bounds.width > 100, "\(type(of: self))" == "PaintShapeLayer" { RedrawCount.trace(self) }
        countedRequest()
    }
}

struct EnvironmentProbe: View {
    @Environment(\.self) private var values

    var body: some View {
        let _ = RedrawCount.environment(values.sectionTab.map { "\($0)" } ?? "no section", values.description)
        Color.clear.frame(width: 0, height: 0)
    }
}
#endif
