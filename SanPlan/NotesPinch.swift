import SwiftUI
import UIKit

/// Two fingers on a ScrollView. The scroll view takes the fingers away from SwiftUI's `MagnifyGesture`,
/// so the pinch is UIKit's and is recognized together with scrolling (see also `HorizontalSwipe`).
struct NotesPinch: UIGestureRecognizerRepresentable {
    /// 1 is the distance the fingers started with.
    var onScale: (CGFloat) -> Void
    var onActive: (Bool) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPinchGestureRecognizer {
        let pinch = UIPinchGestureRecognizer()
        pinch.delegate = context.coordinator
        return pinch
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPinchGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began: onActive(true)
        case .changed: onScale(recognizer.scale)
        case .ended, .cancelled, .failed: onActive(false)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }
}
