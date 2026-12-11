import UIKit
import XCTest

/// XCTest may start the first hosted case before the app becomes active.
@MainActor
func activeMapTestScene() async throws -> UIWindowScene {
    func current() -> UIWindowScene? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
    }
    for _ in 0..<80 {
        if let scene = current() { return scene }
        try await Task.sleep(for: .milliseconds(25))
    }
    return try XCTUnwrap(current(), "The map host did not enter the foreground.")
}

final class ScriptedMapPinch: UIPinchGestureRecognizer {
    var phase: UIGestureRecognizer.State = .possible
    var midpoint = CGPoint.zero
    var speed: CGFloat = 0

    override var state: UIGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }
    override var velocity: CGFloat { speed }
    override var numberOfTouches: Int { phase == .began || phase == .changed ? 2 : 0 }
    override func location(in view: UIView?) -> CGPoint {
        // A terminal recognizer no longer reports a reliable two-finger midpoint.
        numberOfTouches == 2 ? midpoint : CGPoint(x: 8, y: 13)
    }
}
