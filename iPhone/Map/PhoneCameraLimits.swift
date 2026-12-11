import CoreGraphics

/// The phone's interactive sheet wraps in longitude and ends exactly at the projected poles.
struct PhoneCameraLimits {
    let size: CGSize
    private let baseScale: Double
    let minimumZoom: Double
    let maximumZoom: Double = 450

    init(size: CGSize) {
        self.size = size
        baseScale = MapViewport(size: size, camera: MapCamera()).baseScale
        minimumZoom = max(1, (size.height / (2 * AtlasProjection.polarY)) / baseScale)
    }

    private func boundedZoom(_ zoom: Double) -> Double {
        max(minimumZoom, min(maximumZoom, zoom))
    }

    func constrained(_ proposal: MapCamera) -> MapCamera {
        let zoom = boundedZoom(proposal.zoom)
        let halfHeight = size.height / (2 * baseScale * zoom)
        let travel = zoom == minimumZoom ? 0 : max(0, AtlasProjection.polarY - halfHeight)
        return MapCamera(center: CGPoint(x: proposal.center.x, y: min(travel, max(-travel, proposal.center.y))),
                         zoom: zoom)
    }

    /// Distance to the approaching pole in points of screen travel.
    func remainingTravel(_ camera: MapCamera, toward direction: CGFloat) -> CGFloat {
        guard camera.zoom > minimumZoom else { return 0 }
        let scale = baseScale * camera.zoom
        let distance = AtlasProjection.polarY + (direction > 0 ? camera.center.y : -camera.center.y)
        return max(0, distance * scale - size.height / 2)
    }

    func panned(_ camera: MapCamera, by translation: CGPoint) -> MapCamera {
        var target = camera
        let scale = baseScale * camera.zoom
        target.center.x -= translation.x / scale
        target.center.y -= translation.y / scale
        return constrained(target)
    }

    /// Keep the old finger position's coordinate under the new centroid, including a two-finger pan.
    func zoomed(_ camera: MapCamera, to zoom: Double, from anchor: CGPoint, to location: CGPoint) -> MapCamera {
        let coordinate = MapViewport(size: size, camera: camera).world(anchor)
        var target = camera
        target.zoom = boundedZoom(zoom)
        let underFinger = MapViewport(size: size, camera: target).world(location)
        target.center.x += coordinate.x - underFinger.x
        target.center.y += coordinate.y - underFinger.y
        return constrained(target)
    }

    func resized(_ camera: MapCamera, from oldSize: CGSize) -> MapCamera {
        let oldLimit = PhoneCameraLimits(size: oldSize).minimumZoom
        var target = camera
        target.zoom = (camera.zoom / oldLimit) * minimumZoom
        return constrained(target)
    }
}
