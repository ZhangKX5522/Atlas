import Foundation
import CoreGraphics

/// A pinch is multiplicative. Integrating its logarithm makes the response
/// symmetric in both directions, independent of the current camera zoom.
struct PhonePinchMotion {
    private struct Glide {
        let start: TimeInterval
        let origin: MapCamera
        let velocity: CGFloat
        let drag: CGFloat
    }

    private struct Return {
        let start: TimeInterval
        let offset: CGFloat
        let speed: CGFloat
    }

    private var glide: Glide?
    private var spring: Return?
    private var lastScale: CGFloat = 1
    private var lastChange: TimeInterval?
    private var lastSpeed: CGFloat = 0
    private(set) var isTracking = false
    private(set) var pivot = CGPoint.zero
    private(set) var stretch: CGFloat = 0
    var needsFrame: Bool { glide != nil || spring != nil }

    // At the floor the poles must stay on screen, so compliance is confined
    // to the wrapped longitude axis. At the ceiling it is uniform.
    static let lowerAllowance: CGFloat = 0.036
    private static let upperAllowance: CGFloat = 0.060
    private static let springFrequency: CGFloat = 23

    mutating func begin(at midpoint: CGPoint, scale: CGFloat = 1) {
        glide = nil
        spring = nil
        isTracking = true
        // Picking up a returning edge at a new center must not move the artwork.
        // Recover the pixel under the new fingers before changing the transform.
        if stretch != 0 {
            let factor = exp(stretch)
            pivot = CGPoint(x: pivot.x + (midpoint.x - pivot.x) / factor,
                            y: pivot.y + (midpoint.y - pivot.y) / max(1, factor))
        } else {
            pivot = midpoint
        }
        lastScale = scale.isFinite && scale > 0 ? scale : 1
        lastSpeed = 0
        lastChange = nil
    }

    mutating func track(scale: CGFloat, velocity: CGFloat, midpoint: CGPoint, at time: TimeInterval,
                        camera: MapCamera, limits: PhoneCameraLimits, reduced: Bool) -> MapCamera {
        guard isTracking, scale.isFinite, scale > 0, midpoint.x.isFinite, midpoint.y.isFinite else { return camera }
        let delta = log(scale) - log(lastScale)
        lastScale = scale
        if delta == 0 {
            defer { pivot = midpoint }
            if pivot == midpoint { return camera }
            return limits.zoomed(camera, to: camera.zoom, from: pivot, to: midpoint)
        }
        if abs(delta) > 0.0001 {
            lastChange = time
            lastSpeed = velocity.isFinite ? velocity / scale : 0
        }
        // Reverse the visible deflection first. A long squeeze creates no
        // invisible travel that would have to be undone when the fingers spread.
        let previous = stretch
        let proposed = log(camera.zoom) + previous + delta
        let floor = log(limits.minimumZoom), ceiling = log(limits.maximumZoom)
        let bounded = min(ceiling, max(floor, proposed))
        let overflow = proposed - bounded
        if reduced || overflow == 0 {
            stretch = 0
        } else if previous * overflow > 0, abs(overflow) <= abs(previous) {
            stretch = overflow
        } else {
            let allowance = overflow < 0 ? Self.lowerAllowance : Self.upperAllowance
            let used = previous * overflow > 0 ? abs(previous) : 0
            let amount = allowance - (allowance - used) * exp(-(abs(overflow) - used) / allowance)
            stretch = overflow < 0 ? -amount : amount
        }
        let nextZoom: CGFloat
        if bounded == floor { nextZoom = limits.minimumZoom }
        else if bounded == ceiling { nextZoom = limits.maximumZoom }
        else { nextZoom = exp(bounded) }
        let next = limits.zoomed(camera, to: nextZoom, from: pivot, to: midpoint)
        pivot = midpoint
        return next
    }

    mutating func release(velocity: CGFloat, at time: TimeInterval, camera: MapCamera, reduced: Bool) {
        guard isTracking else { return }
        isTracking = false
        if reduced { self = Self(); return }
        let idle = max(0, time - (lastChange ?? -.infinity))
        let freshness = min(1, max(0, (0.095 - idle) / 0.06))
        var speed = velocity.isFinite ? velocity / lastScale : 0
        if speed == 0 && idle < 0.035 { speed = lastSpeed }
        if lastSpeed * speed < 0 { speed = lastSpeed }
        speed = 4.6 * tanh(speed / 4.6) * freshness
        if stretch != 0 {
            returnToLimit(at: time, velocity: speed)
        } else if abs(speed) > 0.065 {
            let drag = 8.4 + 6 / (1 + speed * speed)
            glide = Glide(start: time, origin: camera, velocity: speed, drag: drag)
        }
    }

    mutating func interrupt(at time: TimeInterval) {
        isTracking = false
        glide = nil
        if stretch != 0 && spring == nil { returnToLimit(at: time, velocity: 0) }
    }

    private mutating func returnToLimit(at time: TimeInterval, velocity: CGFloat) {
        let allowance = stretch < 0 || (stretch == 0 && velocity < 0) ? Self.lowerAllowance : Self.upperAllowance
        let remaining = max(0, allowance - abs(stretch))
        let outward = stretch * velocity >= 0
        // Preserve a reversing gesture's speed, capped so it settles without
        // crossing zero. Outward motion uses only the remaining compliance.
        let initial = outward ? velocity * remaining / allowance : velocity
        let cap = Self.springFrequency * (outward ? remaining * 1.8 : abs(stretch))
        spring = Return(start: time, offset: stretch, speed: max(-cap, min(cap, initial)))
    }

    mutating func advance(to time: TimeInterval, camera: MapCamera, limits: PhoneCameraLimits) -> MapCamera {
        var next = camera
        if let flight = glide {
            let dt = max(0, time - flight.start)
            let rate = flight.velocity
            let distance = rate * -expm1(-flight.drag * dt) / flight.drag
            let bound = rate > 0 ? limits.maximumZoom : limits.minimumZoom
            let toLimit = log(bound / flight.origin.zoom)
            let hit = abs(distance) >= abs(toLimit)
            let zoom = hit ? bound : flight.origin.zoom * exp(distance)
            next = limits.zoomed(flight.origin, to: zoom, from: pivot, to: pivot)
            if hit {
                // Resolve the exact instant of contact, carrying the remaining
                // speed into the spring rather than waiting for the next frame.
                glide = nil
                let impact = -log1p(-flight.drag * toLimit / rate) / flight.drag
                returnToLimit(at: flight.start + impact, velocity: rate - flight.drag * toLimit)
            } else if abs(rate) * exp(-flight.drag * dt) < 0.001 {
                glide = nil
            }
        }
        if let spring {
            let dt = max(0, time - spring.start)
            let omega = Self.springFrequency
            let slope = spring.speed + omega * spring.offset
            let decay = exp(-omega * dt)
            stretch = (spring.offset + slope * dt) * decay
            let speed = (spring.speed - omega * slope * dt) * decay
            if abs(stretch) < 0.00003 && abs(speed) < 0.001 {
                stretch = 0
                self.spring = nil
            }
        }
        return next
    }
}

/// Extra longitude is real, wrapped map content behind the two screen edges.
/// Only the map's layer tree responds to pressure. The glass controls stay still.
struct PhoneMapPresentation {
    let view: MapViewport
    let transform: CGAffineTransform

    init(viewport: MapViewport, pinch: PhonePinchMotion, pull: CGFloat) {
        let size = viewport.size
        let scale = exp(pinch.stretch)
        let scaleY = max(1, scale)
        if pinch.stretch < 0 {
            let padding = ceil(size.width * expm1(PhonePinchMotion.lowerAllowance)) + 1
            let expanded = CGSize(width: size.width + 2 * padding, height: size.height)
            let base = MapViewport(size: expanded, camera: MapCamera()).baseScale
            var adjusted = viewport.camera
            adjusted.zoom = viewport.scale / base
            view = MapViewport(size: expanded, camera: adjusted, wrapsHorizontally: true)
        } else {
            view = viewport
        }
        transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scaleY + abs(pull) / size.height,
                                      tx: (1 - scale) * (pinch.pivot.x - size.width / 2),
                                      ty: (1 - scaleY) * (pinch.pivot.y - size.height / 2) + pull / 2)
    }
}
