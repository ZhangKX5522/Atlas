import Foundation
import CoreGraphics

/// Touch and coast distances are in screen points. Only the final displacement is
/// converted to projected degrees, so a flick feels the same at every map scale.
struct PhonePanMotion {
    private struct Coast {
        let direction: CGPoint
        let speed: CGFloat
        let damping: CGFloat
        let start: TimeInterval
        let duration: TimeInterval
        var travelled: CGFloat = 0

        // A small constant friction term brings the exponential tail to rest at a
        // finite time, with zero terminal velocity, even on variable-refresh displays.
        private static let friction: CGFloat = 12

        init?(velocity: CGPoint, at time: TimeInterval) {
            let magnitude = hypot(velocity.x, velocity.y)
            guard magnitude.isFinite, magnitude > 14 else { return nil }
            direction = CGPoint(x: velocity.x / magnitude, y: velocity.y / magnitude)
            let excess = max(0, magnitude - 1800)
            speed = min(magnitude, 1800) + 2600 * tanh(excess / 2600)
            let ratio = speed / 235
            damping = 4.3 + 7.5 / (1 + ratio * ratio)
            start = time
            duration = log1p(speed / Self.friction) / damping
        }

        mutating func step(at time: TimeInterval) -> CGPoint {
            let t = min(duration, max(0, time - start))
            let distance = (speed + Self.friction) * -expm1(-damping * t) / damping - Self.friction * t
            let step = max(0, distance - travelled)
            travelled = distance
            return CGPoint(x: direction.x * step, y: direction.y * step)
        }
    }

    private(set) var isTracking = false
    private var coast: Coast?
    private var previousTranslation = CGPoint.zero
    private var lastMovement: TimeInterval = 0
    private var lastUpdate: TimeInterval = 0
    private var fingerVelocity = CGPoint.zero
    private var lag = CGPoint.zero
    private(set) var edgePull: CGFloat = 0
    private var edgeVelocity: CGFloat = 0

    var isCoasting: Bool { coast != nil }
    var needsFrame: Bool { coast != nil || lag != .zero || (!isTracking && edgePull != 0) }

    mutating func begin(at time: TimeInterval) {
        interrupt()
        isTracking = true
        previousTranslation = .zero
        lastMovement = time
        lastUpdate = time
        edgeVelocity = 0
    }

    mutating func interrupt() {
        isTracking = false
        coast = nil
        lag = .zero
        fingerVelocity = .zero
    }

    /// Keep a small, bounded compliance behind the finger. Integrating a moving
    /// target rather than interpolating per event keeps the response independent
    /// of touch sample frequency. Reversals take control immediately.
    mutating func track(translation: CGPoint, velocity: CGPoint, at time: TimeInterval,
                        camera: MapCamera, limits: PhoneCameraLimits, reduced: Bool) -> MapCamera {
        guard isTracking else { return camera }
        let allowsLatitude = camera.zoom > limits.minimumZoom
        let dx = translation.x - previousTranslation.x
        let dy = allowsLatitude ? translation.y - previousTranslation.y : 0
        previousTranslation = translation
        guard dx != 0 || dy != 0 else { return camera }
        let interval = max(0.001, time - lastMovement)
        lastMovement = time
        lastUpdate = time
        if reduced {
            return limits.panned(camera, by: CGPoint(x: dx, y: dy))
        }
        fingerVelocity = CGPoint(x: velocity.x, y: allowsLatitude ? velocity.y : 0)
        let tau = 0.009
        let decay = exp(-interval / tau)
        let weight = (1 - decay) * tau / interval
        func remaining(_ previous: CGFloat, delta: CGFloat) -> CGFloat {
            if previous * delta >= 0 { return decay * previous + weight * delta }
            // On reversal, let the finger catch up before changing direction.
            // Discarding the prior error here would accumulate drift on each turn.
            let error = previous + delta
            return error * delta <= 0 ? error : weight * error
        }
        let target = CGPoint(x: dx + lag.x, y: dy + lag.y)
        lag = CGPoint(x: remaining(lag.x, delta: dx), y: remaining(lag.y, delta: dy))
        let length = hypot(lag.x, lag.y)
        if length > 4 {
            lag.x *= 4 / length
            lag.y *= 4 / length
        }
        return move(camera, by: CGPoint(x: target.x - lag.x, y: target.y - lag.y), limits: limits)
    }

    mutating func release(velocity: CGPoint, at time: TimeInterval, camera: MapCamera,
                          limits: PhoneCameraLimits, reduced: Bool) {
        guard isTracking else { return }
        isTracking = false
        if reduced {
            self = PhonePanMotion()
            return
        }
        lastUpdate = time
        // UIKit may report zero on lift in the last sample of a fast stroke.
        // A finger held still wins over that history, even after a very fast swipe.
        let idle = max(0, time - lastMovement)
        let freshness = min(1, max(0, (0.09 - idle) / 0.055))
        var release = velocity
        if release == .zero && idle <= 0.035 { release = fingerVelocity }
        release.x *= freshness
        release.y *= freshness
        if camera.zoom <= limits.minimumZoom || limits.remainingTravel(camera, toward: release.y) < 0.01 {
            release.y = 0
        }
        coast = Coast(velocity: release, at: time)
        // When in motion the lift velocity already carries the map through the
        // last few points. Settle a stationary finger's remaining error separately.
        if coast != nil { lag = .zero }
    }

    mutating func advance(to time: TimeInterval, camera: MapCamera, limits: PhoneCameraLimits) -> MapCamera {
        guard time > lastUpdate else { return camera }
        let dt = time - lastUpdate
        lastUpdate = time
        if !isTracking { settleEdge(over: dt) }
        if var glide = coast {
            let delta = glide.step(at: time)
            let result = move(camera, by: delta, limits: limits)
            let atPole = limits.remainingTravel(result, toward: glide.direction.y) < 0.01
            coast = time >= glide.start + glide.duration || (atPole && abs(glide.direction.x) < 0.001) ? nil : glide
            return result
        }
        guard lag != .zero else { return camera }
        // Let a held finger find its exact position, without fighting incoming touch events.
        let elapsed = isTracking ? min(dt, time - lastMovement - 0.025) : dt
        guard elapsed > 0 else { return camera }
        let retained = exp(-elapsed / 0.012)
        let old = lag
        lag = CGPoint(x: lag.x * retained, y: lag.y * retained)
        if hypot(lag.x, lag.y) < 0.02 { lag = .zero }
        return move(camera, by: CGPoint(x: old.x - lag.x, y: old.y - lag.y), limits: limits)
    }

    private mutating func move(_ camera: MapCamera, by shift: CGPoint, limits: PhoneCameraLimits) -> MapCamera {
        guard shift.y != 0, camera.zoom > limits.minimumZoom else {
            return limits.panned(camera, by: CGPoint(x: shift.x, y: 0))
        }
        let sign: CGFloat = shift.y > 0 ? 1 : -1
        let distance = limits.remainingTravel(camera, toward: sign)
        let halfTravel = limits.size.height * (camera.zoom / limits.minimumZoom - 1) / 2
        let band = min(40, halfTravel)
        let input = abs(shift.y)
        if edgePull * sign < 0 {
            edgePull = -sign * max(0, abs(edgePull) - input)
            edgeVelocity = 0
        }
        guard band > 0, distance - input < band else { return limits.panned(camera, by: shift) }
        // The final band consumes twice its width in finger travel. Its slope
        // starts at one and ends at zero, leaving horizontal momentum independent.
        let inside = input - max(0, distance - band)
        let root = max(0, sqrt(min(distance, band) / band) - inside / (2 * band))
        let accepted = max(0, distance - band * root * root)
        if isTracking || distance > 0.01 {
            let limit = min(17, limits.size.height * 0.019, halfTravel * 0.5)
            let absorbed = max(0, input - accepted)
            edgePull = sign * (limit - (limit - abs(edgePull)) * exp(-absorbed / 52))
        }
        return limits.panned(camera, by: CGPoint(x: shift.x, y: sign * accepted))
    }

    private mutating func settleEdge(over dt: TimeInterval) {
        guard edgePull != 0 else { return }
        // Exact critically damped spring. Only the ink stretches, so the real
        // camera never crosses a pole and the sheet cannot expose a gap.
        let frequency = 24.0
        let c = edgeVelocity + frequency * edgePull
        let decay = exp(-frequency * dt)
        edgePull = (edgePull + c * dt) * decay
        edgeVelocity = (edgeVelocity - frequency * c * dt) * decay
        if abs(edgePull) < 0.015 {
            edgePull = 0
            edgeVelocity = 0
        }
    }
}
