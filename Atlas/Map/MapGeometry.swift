import Foundation
import CoreGraphics
import CoreLocation

struct AtlasRouteStop: Hashable, Sendable {
    let name: String
    let latitude: Double
    let longitude: Double

    var coordinate: GeoPoint { GeoPoint(longitude: longitude, latitude: latitude) }
}

struct AtlasRoute: Hashable, Identifiable, Sendable {
    let id: String
    let title: String
    let stops: [AtlasRouteStop]
}

struct AtlasMapRequest: Equatable {
    enum Action: Equatable {
        case world, fitVisited, focus(String), playRoute(String), stop
        case exportPNG(AtlasExportScope)
        case zoomIn, zoomOut, locate(AtlasRouteStop)
    }

    let id = UUID()
    let action: Action

    init(action: Action) { self.action = action }
}

/// World-space units are equatorial degrees. North is up in a flipped AppKit view.
enum AtlasProjection {
    static let polarY = northing(90)
    private static let radians = Double.pi / 180

    static func northing(_ latitude: Double) -> Double {
        let p = min(90, max(-90, latitude)) * radians
        let s = p * p
        return (p / radians) * (1.0148 + s * s * (0.23185 + s * (-0.14499 + 0.02406 * s)))
    }

    static func project(_ coordinate: GeoPoint) -> CGPoint {
        CGPoint(x: coordinate.longitude, y: -northing(coordinate.latitude))
    }

    static func unproject(_ point: CGPoint) -> GeoPoint? {
        guard abs(point.y) <= polarY + 1e-8 else { return nil }
        var south = -90.0
        var north = 90.0
        for _ in 0..<28 {
            let middle = (south + north) / 2
            if northing(middle) < -point.y { south = middle } else { north = middle }
        }
        return GeoPoint(longitude: normalizedLongitude(point.x), latitude: (south + north) / 2)
    }

    static func normalizedLongitude(_ longitude: Double) -> Double {
        var x = (longitude + 180).truncatingRemainder(dividingBy: 360)
        if x < 0 { x += 360 }
        return x - 180
    }

    static func nearestLongitude(_ longitude: Double, to reference: Double) -> Double {
        reference + normalizedLongitude(longitude - reference)
    }

    /// Drops the largest gap to fit points on opposite sides of the Pacific together.
    static func envelope(_ points: [CGPoint]) -> CGRect? {
        guard !points.isEmpty else { return nil }
        let longitudes = points.map { normalizedLongitude($0.x) }.sorted()
        var largestGap = -1.0
        var start = longitudes[0]
        for i in longitudes.indices {
            let next = i + 1 < longitudes.count ? longitudes[i + 1] : longitudes[0] + 360
            if next - longitudes[i] > largestGap {
                largestGap = next - longitudes[i]
                start = normalizedLongitude(next)
            }
        }
        let minY = points.lazy.map(\.y).min()!
        let maxY = points.lazy.map(\.y).max()!
        return CGRect(x: start, y: minY, width: max(0, 360 - largestGap), height: maxY - minY)
    }

    static func screenPoint(_ point: CGPoint, center: CGPoint, scale: Double, size: CGSize) -> CGPoint {
        CGPoint(x: (point.x - center.x) * scale + size.width / 2,
                y: (point.y - center.y) * scale + size.height / 2)
    }
}

private struct SphereVector {
    var x: Double
    var y: Double
    var z: Double

    init(_ x: Double, _ y: Double, _ z: Double) { self.x = x; self.y = y; self.z = z }
    init(_ point: GeoPoint) {
        let lat = point.latitude * .pi / 180
        let lon = point.longitude * .pi / 180
        self.init(cos(lat) * cos(lon), cos(lat) * sin(lon), sin(lat))
    }
    var length: Double { sqrt(dot(self)) }
    func dot(_ other: Self) -> Double { x * other.x + y * other.y + z * other.z }
    func cross(_ other: Self) -> Self {
        Self(y * other.z - z * other.y, z * other.x - x * other.z, x * other.y - y * other.x)
    }
    func scaled(_ k: Double) -> Self { Self(x * k, y * k, z * k) }
    func adding(_ other: Self) -> Self { Self(x + other.x, y + other.y, z + other.z) }
    var point: GeoPoint {
        GeoPoint(longitude: atan2(y, x) * 180 / .pi,
                 latitude: atan2(z, hypot(x, y)) * 180 / .pi)
    }
}

/// Each leg follows a shortest spherical arc. Longitudes stay continuous at the date line.
struct AtlasRouteLeg {
    let points: [CGPoint]
    let bounds: CGRect
    let lengthKilometers: Double
    let duration: TimeInterval

    init(from start: GeoPoint, to end: GeoPoint, previousLongitude: Double? = nil) {
        let a = SphereVector(start)
        let b = SphereVector(end)
        let dot = min(1, max(-1, a.dot(b)))
        let angle = atan2(a.cross(b).length, dot)
        var tangent = b.adding(a.scaled(-dot))
        if tangent.length < 1e-12 {
            tangent = abs(a.z) < 0.9 ? SphereVector(0, 0, 1).cross(a) : SphereVector(1, 0, 0).cross(a)
        }
        tangent = tangent.scaled(1 / tangent.length)
        let intervals = max(6, Int(ceil(angle * 180 / .pi * 3)))
        var result: [CGPoint] = []
        var box = CGRect.null
        var reference = previousLongitude ?? start.longitude
        for i in 0...intervals {
            let position: GeoPoint
            if i == 0 { position = start }
            else if i == intervals { position = end }
            else {
                let t = angle * Double(i) / Double(intervals)
                position = a.scaled(cos(t)).adding(tangent.scaled(sin(t))).point
            }
            var p = AtlasProjection.project(position)
            p.x = AtlasProjection.nearestLongitude(p.x, to: reference)
            reference = p.x
            result.append(p)
            box = box.union(CGRect(origin: p, size: .zero))
        }
        points = result
        bounds = box
        lengthKilometers = CLLocation(latitude: start.latitude, longitude: start.longitude)
            .distance(from: CLLocation(latitude: end.latitude, longitude: end.longitude)) / 1000
        duration = min(4.8, max(1.5, 1.4 + sqrt(lengthKilometers) / 28))
    }

    func point(at fraction: Double) -> CGPoint {
        let f = min(1, max(0, fraction)) * Double(points.count - 1)
        let i = Int(f)
        let next = min(i + 1, points.count - 1)
        return CGPoint(x: points[i].x + (points[next].x - points[i].x) * (f - Double(i)),
                       y: points[i].y + (points[next].y - points[i].y) * (f - Double(i)))
    }
}

struct AtlasRouteDrawing {
    let route: AtlasRoute
    let legs: [AtlasRouteLeg]
    let duration: Double

    init(_ route: AtlasRoute) {
        self.route = route
        var legs: [AtlasRouteLeg] = []
        for (from, to) in zip(route.stops, route.stops.dropFirst()) {
            let prior = legs.last?.points.last.map { Double($0.x) }
            let leg = AtlasRouteLeg(from: from.coordinate, to: to.coordinate, previousLongitude: prior)
            legs.append(leg)
        }
        self.legs = legs
        self.duration = legs.reduce(0) { $0 + $1.duration + 0.45 }
    }

    func position(at elapsed: Double) -> (leg: Int, fraction: Double)? {
        var remaining = max(0, elapsed)
        for (index, leg) in legs.enumerated() {
            if remaining <= leg.duration + 0.45 || index == legs.count - 1 {
                let linear = min(1, remaining / leg.duration)
                return (index, linear * linear * (3 - 2 * linear))
            }
            remaining -= leg.duration + 0.45
        }
        return nil
    }
}

struct MapCamera: Equatable {
    var center = CGPoint(x: 0, y: -4)
    var zoom: Double = 1
}

/// Keeps both ends of a long camera move in geographic context, including trips across ±180°.
struct MapCameraFlight {
    let from: MapCamera
    let to: MapCamera
    let start: Double
    let duration: Double
    private let overviewLogZoom: Double

    init(from: MapCamera, to: MapCamera, viewport: MapViewport, start: Double, duration: Double) {
        self.from = from
        let end = CGPoint(x: AtlasProjection.nearestLongitude(to.center.x, to: from.center.x), y: to.center.y)
        self.to = MapCamera(center: end, zoom: to.zoom)
        self.start = start
        self.duration = duration
        let distanceX = max(0.001, abs(from.center.x - end.x))
        let distanceY = max(0.001, abs(from.center.y - end.y))
        let fit = min(viewport.size.width / distanceX, viewport.size.height / distanceY) * 0.78 / viewport.baseScale
        overviewLogZoom = log(max(0.85, min(from.zoom, to.zoom, fit)))
    }

    func position(at t: Double) -> MapCamera {
        let u = t * t * (3 - 2 * t)
        let x = from.center.x + (to.center.x - from.center.x) * u
        let y = from.center.y + (to.center.y - from.center.y) * u
        let a = log(from.zoom), b = log(to.zoom)
        // A local move preserves scale. Distant moves pull back before descending to the target.
        let pullback = min(a, b) - overviewLogZoom
        return MapCamera(center: CGPoint(x: x, y: y),
                         zoom: exp(a + (b - a) * u - 4 * u * (1 - u) * pullback))
    }
}

struct MapViewport {
    let size: CGSize
    let camera: MapCamera
    var wrapsHorizontally = false
    var baseScale: Double {
        max(0.01, min(size.width / 360, size.height / (2 * AtlasProjection.polarY)))
    }
    var scale: Double { baseScale * camera.zoom }
    var showsPrefectureDetail: Bool { scale >= 12 }

    /// Frame Eurasia on a narrow sheet and fill the full width on a wide display.
    var openingCamera: MapCamera {
        let fitted = max(size.width / 360, size.height / (2 * AtlasProjection.polarY))
        let x = max(0, 1 - size.width / (360 * fitted)) * 116
        return MapCamera(center: CGPoint(x: x, y: -6), zoom: fitted / baseScale)
    }

    func guideZoom(for leg: AtlasRouteLeg) -> Double {
        let fitted = min(size.width * 0.78 / max(8, leg.bounds.width),
                         size.height * 0.52 / max(8, leg.bounds.height))
        return min(50, max(1.7, fitted / baseScale))
    }

    var extent: CGRect {
        CGRect(x: camera.center.x - size.width / (2 * scale), y: camera.center.y - size.height / (2 * scale),
               width: size.width / scale, height: size.height / scale)
    }
    var chartBounds: CGRect {
        let width = wrapsHorizontally ? size.width : min(size.width, 360 * scale)
        let north = screen(CGPoint(x: camera.center.x, y: -AtlasProjection.polarY)).y
        let south = screen(CGPoint(x: camera.center.x, y: AtlasProjection.polarY)).y
        return CGRect(x: (size.width - width) / 2, y: max(0, north), width: width,
                      height: max(0, min(size.height, south) - max(0, north)))
    }
    func screen(_ p: CGPoint) -> CGPoint {
        AtlasProjection.screenPoint(p, center: camera.center, scale: scale, size: size)
    }
    func world(_ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - size.width / 2) / scale + camera.center.x,
                y: (p.y - size.height / 2) / scale + camera.center.y)
    }
    func nearestScreen(_ p: CGPoint) -> CGPoint {
        screen(CGPoint(x: AtlasProjection.nearestLongitude(p.x, to: camera.center.x), y: p.y))
    }
    func copies(of box: CGRect) -> ClosedRange<Int>? {
        guard !box.isNull, box.maxY >= extent.minY, box.minY <= extent.maxY else { return nil }
        let first = Int(ceil((extent.minX - box.maxX) / 360))
        let last = Int(floor((extent.maxX - box.minX) / 360))
        return last >= first ? first...last : nil
    }
}

/// A print has its own geographic framing and pixel dimensions on both platforms.
enum AtlasExportScope: String, CaseIterable, Sendable {
    case world, china

    var title: String { self == .world ? "世界全图" : "中国全图" }
    var filename: String { "Atlas-" + title + ".png" }
    var footerHeight: CGFloat { 48 }
    var imageSize: CGSize {
        switch self {
        case .world:
            let width: CGFloat = 2880
            return CGSize(width: width, height: (2 * AtlasProjection.polarY * width / 360).rounded())
        case .china:
            return CGSize(width: 2400, height: 1920)
        }
    }

    func viewport(in catalog: GeoCatalog) -> MapViewport {
        let size = imageSize
        let world = MapViewport(size: size, camera: MapCamera(center: .zero, zoom: 1))
        guard self == .china else { return world }

        // Keep the southern island waters in the composition, then expand to include
        // every detailed component of these source layers, including small offshore islands.
        var west = 73.0, east = 135.0, south = 3.5, north = 54.0
        let regions = ["CHN", "HKG", "MAC", "TWN"].compactMap { catalog.regionsByID[$0] } + catalog.prefectures
        for region in regions {
            for polygon in region.polygons {
                let box = polygon.bounds
                west = min(west, box.west)
                east = max(east, box.east)
                south = min(south, box.south)
                north = max(north, box.north)
            }
        }
        let top = -AtlasProjection.northing(north), bottom = -AtlasProjection.northing(south)
        let center = CGPoint(x: (west + east) / 2, y: (top + bottom) / 2)
        // Reserve four percent on each side of the limiting axis for breathing room.
        let scale = 0.92 * min(size.width / (east - west), size.height / (bottom - top))
        return MapViewport(size: size, camera: MapCamera(center: center, zoom: scale / world.baseScale))
    }
}
