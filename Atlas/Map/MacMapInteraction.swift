import AppKit

/// Convert AppKit's incremental events into the cumulative input and release
/// velocities used by the same camera on iPhone. All timing is in seconds.
struct MacMapInteraction {
    enum Source { case mouse, trackpad, pinch, wheel }

    private(set) var source: Source?
    private var pan = MapPanMotion()
    private var pinch = MapPinchMotion()
    private var translation = CGPoint.zero
    private var logScale: CGFloat = 0
    private var velocity = CGPoint.zero
    private var lastMotion: TimeInterval = 0
    private var endAt: TimeInterval?

    var needsFrame: Bool { pan.needsFrame || pinch.needsFrame || endAt != nil }
    var isGliding: Bool { pan.isCoasting || pinch.needsFrame }

    func presentation(in viewport: MapViewport, limits: MapCameraLimits) -> MapPresentation {
        let pull = viewport.camera.zoom > limits.minimumZoom ? pan.edgePull : 0
        return MapPresentation(viewport: viewport, pinch: pinch, pull: pull)
    }

    mutating func interrupt(at time: TimeInterval) {
        source = nil
        pan.interrupt()
        pinch.interrupt(at: time)
        endAt = nil
    }

    mutating func begin(_ input: Source, anchor: CGPoint, at time: TimeInterval) {
        interrupt(at: time)
        source = input
        velocity = .zero
        translation = .zero
        logScale = 0
        lastMotion = time
        switch input {
        case .mouse, .trackpad: pan.begin(at: time)
        case .pinch, .wheel: pinch.begin(at: anchor)
        }
    }

    // A short, time-weighted velocity estimate filters coalesced trackpad
    // events. Reversing direction discards the previous stroke immediately.
    private mutating func sample(_ delta: CGPoint, at time: TimeInterval) {
        guard delta != .zero else { return }
        let elapsed = time - lastMotion
        let dt = elapsed > 0 ? max(1.0 / 240, elapsed) : 1.0 / 60
        let reversing = delta.x * velocity.x + delta.y * velocity.y < 0
        let weight = velocity == .zero || reversing ? 1 : -expm1(-dt / 0.026)
        velocity.x += (delta.x / dt - velocity.x) * weight
        velocity.y += (delta.y / dt - velocity.y) * weight
        lastMotion = time
    }

    mutating func translate(by delta: CGPoint, at time: TimeInterval, camera: MapCamera,
                            limits: MapCameraLimits, reduced: Bool) -> MapCamera {
        sample(delta, at: time)
        translation.x += delta.x
        translation.y += delta.y
        return pan.track(translation: translation, velocity: velocity, at: time,
                         camera: camera, limits: limits, reduced: reduced)
    }

    mutating func magnify(by logDelta: CGFloat, anchor: CGPoint, at time: TimeInterval,
                          camera: MapCamera, limits: MapCameraLimits, reduced: Bool) -> MapCamera {
        guard logDelta.isFinite else { return camera }
        sample(CGPoint(x: logDelta, y: 0), at: time)
        logScale += logDelta
        let scale = exp(logScale)
        return pinch.track(scale: scale, velocity: velocity.x * scale, midpoint: anchor, at: time,
                           camera: camera, limits: limits, reduced: reduced)
    }

    /// A notched wheel or an unphased pointing device provides no lift event.
    mutating func endAfterQuietPeriod(at time: TimeInterval) {
        endAt = time + 0.080
    }

    mutating func end(at time: TimeInterval, camera: MapCamera, limits: MapCameraLimits, reduced: Bool) {
        switch source {
        case .mouse, .trackpad:
            pan.release(velocity: velocity, at: time, camera: camera, limits: limits, reduced: reduced)
        case .pinch:
            pinch.release(velocity: velocity.x * exp(logScale), at: time, camera: camera, reduced: reduced)
        case .wheel:
            // A wheel notch is a precise step. Only its edge deflection should unwind.
            pinch.interrupt(at: time)
        case nil: break
        }
        source = nil
        endAt = nil
    }

    mutating func advance(to time: TimeInterval, camera: MapCamera, limits: MapCameraLimits) -> MapCamera {
        if let endAt, time >= endAt { interrupt(at: endAt) }
        var next = camera
        if pan.needsFrame { next = pan.advance(to: time, camera: next, limits: limits) }
        if pinch.needsFrame { next = pinch.advance(to: time, camera: next, limits: limits) }
        return next
    }
}
