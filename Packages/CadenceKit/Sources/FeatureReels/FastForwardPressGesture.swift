#if canImport(UIKit)
import SwiftUI
import UIKit

/// UIKit-backed press-and-hold gesture for the Reels "hold anywhere to preview at 2x" gesture —
/// the standard TikTok/Reels interaction, and specifically built to *not* repeat the two previous
/// attempts at this file's history:
///
/// - Attempt 1 kept `.onLongPressGesture` and tried to keep the two gestures apart with tuned
///   thresholds (`maximumDistance`, `minimumDuration`) plus a `.scrollDisabled`/`.onChange`
///   backstop that snapped `visiblePageID` back if it drifted. That's SwiftUI's only lever over
///   two *separately racing* gesture recognizers: both recognizers watch the same touch stream
///   independently and each decides for itself, from timers and movement heuristics, whether it
///   thinks it's the winner — there's no actual coordination between them, just two guesses that
///   are tuned to usually agree. "Usually" is exactly the failure mode this file used to have:
///   the long-press could still be "pressing" for a few points/milliseconds while the scroll view
///   had already independently decided to start paging, which is what produced both the
///   `AVAudioEngine` crash (fast-forward's `setPlaybackRate` racing the page change's
///   `engine.load()`/`play()`) and, when the long-press's own thresholds were tightened
///   defensively, dead scrolling in the other direction.
/// - Attempt 2 replaced `.onLongPressGesture` outright with a zero-minimum-distance
///   `DragGesture` under `.simultaneousGesture` — a real regression, since a zero-distance drag
///   attached to content *inside* a `ScrollView` wins the touch before `UIScrollView`'s own pan
///   recognizer is even given a chance to look at it, "simultaneous" or not.
///
/// The actual fix isn't a better heuristic — it's not racing at all. `UIGestureRecognizerRepresentable`
/// (iOS 18+) exposes the real `UIGestureRecognizerDelegate` hook `shouldBeRequiredToFailBy`, which
/// is the same `panGestureRecognizer.require(toFail:)` relationship every native paging feed
/// (Reels, TikTok, YouTube Shorts, ...) uses: the `ScrollView`'s pan gesture is not *allowed* to
/// begin until this long-press has definitively failed. That one relationship resolves both
/// halves of the spec at once:
/// - A genuine swipe exceeds `allowableMovement` within its first few points of travel, which
///   fails the long-press immediately (it doesn't wait out `minimumPressDuration`) and frees the
///   pan gesture to begin normally, with the touch's accumulated movement already counted — no
///   perceptible lag. Because a `UIGestureRecognizer`, once it fails, cannot un-fail mid-touch,
///   the page can never retroactively enter fast-forward for a touch that's already scrolling,
///   no matter how long the finger lingers on the page before it's released.
/// - A genuine hold recognizes the long-press instead — and because a *recognized* gesture is not
///   a *failed* one, the pan gesture stays blocked for the rest of that touch. Scrolling is not
///   just "unlikely to fire", it structurally cannot: for as long as the finger stays down, every
///   contradicting drag the user makes is a no-op, and it stays that way until they let go.
struct FastForwardPressGesture: UIGestureRecognizerRepresentable {
    var minimumPressDuration: TimeInterval
    var allowableMovement: CGFloat
    var onPressingChanged: (Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = minimumPressDuration
        recognizer.allowableMovement = allowableMovement
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.minimumPressDuration = minimumPressDuration
        recognizer.allowableMovement = allowableMovement
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            onPressingChanged(true)
        default:
            // .ended, .cancelled, .failed, .possible — none of these mean "still fast-forwarding".
            onPressingChanged(false)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    /// The delegate object that actually carries the fix: it's queried by UIKit for every other
    /// in-flight gesture recognizer (button taps, the scrub `Slider`, the enclosing `ScrollView`'s
    /// pan), and singles out the pan recognizer to require our failure before it can begin.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer
        }
    }
}
#endif
