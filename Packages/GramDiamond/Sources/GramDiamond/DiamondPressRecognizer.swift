#if os(iOS)
import UIKit

/// Touch tracking for `.pressToGrow` on iOS. A UIKit recognizer begins the moment the finger comes
/// down, unlike a SwiftUI gesture inside a scroll view, which only starts after the scroll view's
/// touch delay; and the enclosing scroll view waits for it, so it can't take the gesture over.
final class DiamondPressRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    /// Diameter of the touchable circle around the view's center; zero uses the whole view.
    var hitDiameter: CGFloat = 0
    private(set) var translation: CGSize = .zero
    /// Horizontal velocity of the finger in points per second, over its last ~0.1 s.
    private(set) var velocityX: CGFloat = 0
    private(set) var location: CGPoint = .zero

    private var startPoint: CGPoint = .zero
    /// The finger that started the press; other touches are ignored.
    private weak var trackedTouch: UITouch?
    private var samples: [(x: CGFloat, time: TimeInterval)] = []

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        delegate = self
        cancelsTouchesInView = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // Extra fingers during a press don't affect it.
        if state != .possible {
            for touch in touches where touch !== trackedTouch { ignore(touch, for: event) }
            return
        }
        guard let touch = touches.first, let view else {
            state = .failed
            return
        }
        for other in touches where other !== touch { ignore(other, for: event) }
        let point = touch.location(in: view)
        if hitDiameter > 0,
           hypot(point.x - view.bounds.midX, point.y - view.bounds.midY) > hitDiameter / 2 {
            state = .failed
            return
        }
        trackedTouch = touch
        startPoint = point
        location = point
        translation = .zero
        velocityX = 0
        samples = [(point.x, touch.timestamp)]
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch), let view else { return }
        track(touch, in: view)
        state = .changed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch), let view else { return }
        // A finger that stopped before lifting has no release velocity (checked before the lift sample).
        let stopped = samples.last.map { touch.timestamp - $0.time > 0.05 } ?? false
        track(touch, in: view)
        if stopped { velocityX = 0 }
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch = trackedTouch, touches.contains(touch) else { return }
        state = .cancelled
    }

    override func reset() {
        super.reset()
        samples.removeAll()
        trackedTouch = nil
    }

    private func track(_ touch: UITouch, in view: UIView) {
        let point = touch.location(in: view)
        location = point
        translation = CGSize(width: point.x - startPoint.x, height: point.y - startPoint.y)
        samples.append((point.x, touch.timestamp))
        samples.removeAll { touch.timestamp - $0.time > 0.1 }
        if let first = samples.first, touch.timestamp - first.time > 0.001 {
            velocityX = (point.x - first.x) / CGFloat(touch.timestamp - first.time)
        }
    }

    // Scroll views (and other pans) wait for this recognizer, so they never take over a press on the stone.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        otherGestureRecognizer is UIPanGestureRecognizer
    }
}
#endif
