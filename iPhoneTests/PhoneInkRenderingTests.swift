import UIKit
import XCTest
@testable import Atlas

@MainActor
final class PhoneInkRenderingTests: XCTestCase {
    private func image(of layer: CALayer, size: CGSize) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        return try XCTUnwrap(UIGraphicsImageRenderer(size: size, format: format).image {
            layer.render(in: $0.cgContext)
        }.cgImage)
    }

    private func pixels(in image: CGImage, at point: CGPoint, radius: CGFloat) throws -> Data {
        let box = CGRect(x: point.x.rounded() - radius, y: point.y.rounded() - radius, width: radius * 2, height: radius * 2)
        let patch = try XCTUnwrap(image.cropping(to: box))
        let w = patch.width, h = patch.height
        var result = Data(count: w * h * 4)
        try result.withUnsafeMutableBytes { raw in
            let ctx = try XCTUnwrap(CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                               bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(patch, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return result
    }

    func testRouteAcrossDateLineRevealsOnlyTheTravelledSegment() throws {
        let plate = PhoneChartPlate(catalog: try GeoCatalog.load())
        let route = PhoneChartRoute(AtlasRoute(id: "pacific", title: "Ocean", stops: [
            AtlasRouteStop(name: "West", latitude: 4, longitude: 166),
            AtlasRouteStop(name: "East", latitude: 12, longitude: -165)
        ]))
        let size = CGSize(width: 400, height: 320)
        let view = MapViewport(size: size, camera: MapCamera(center: CGPoint(x: 180, y: -8), zoom: 10), wrapsHorizontally: true)
        let layer = PhoneMapInkLayer()
        func plot(_ drawings: [PhoneChartRoute], _ progress: (leg: Int, fraction: Double)? = nil) throws -> CGImage {
            layer.update(view: view, plate: plate, ink: PhoneChartInk(paper: false), visited: [], drawings: drawings,
                         playing: progress == nil ? nil : "pacific", progress: progress, time: 1,
                         priority: [], obstacles: [], fontScale: 1, displayScale: 2)
            return try image(of: layer, size: size)
        }
        let clear = try plot([])
        let travelling = try plot([route], (0, 0.50))
        let complete = try plot([route])
        let leg = try XCTUnwrap(route.drawing.legs.first)
        let early = view.nearestScreen(leg.point(at: 0.25))
        let late = view.nearestScreen(leg.point(at: 0.8))
        XCTAssertNotEqual(try pixels(in: travelling, at: early, radius: 3), try pixels(in: clear, at: early, radius: 3))
        XCTAssertEqual(try pixels(in: travelling, at: late, radius: 3), try pixels(in: clear, at: late, radius: 3))
        XCTAssertNotEqual(try pixels(in: complete, at: late, radius: 3), try pixels(in: clear, at: late, radius: 3))
    }

    func testLocalVisitAndAccessibilityHatchingStayInsideShanghai() throws {
        let catalog = try GeoCatalog.load()
        let plate = PhoneChartPlate(catalog: catalog)
        let shanghai = try XCTUnwrap(plate.features["CN-310000"])
        let center = AtlasProjection.project(shanghai.region.center)
        let size = CGSize(width: 390, height: 500)
        let view = MapViewport(size: size, camera: MapCamera(center: center, zoom: 95), wrapsHorizontally: true)
        let surface = CALayer()
        surface.frame = CGRect(origin: .zero, size: size)
        let footprints = PhoneFootprintLayer()
        surface.addSublayer(footprints)
        func plot(_ features: [PhoneChartPlate.Feature], hatch: Bool, revision: Int) throws -> CGImage {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            footprints.update(view: view, plate: plate, features: features, revision: revision, ink: PhoneChartInk(paper: true),
                              selection: false, hatch: hatch, opacity: [:], displayScale: 2)
            CATransaction.commit()
            return try image(of: surface, size: size)
        }
        let empty = try plot([], hatch: false, revision: 0)
        let visited = try plot([shanghai], hatch: false, revision: 1)
        let hatched = try plot([shanghai], hatch: true, revision: 1)
        let city = view.nearestScreen(AtlasProjection.project(GeoPoint(longitude: 121.47, latitude: 31.23)))
        let coast = view.nearestScreen(AtlasProjection.project(GeoPoint(longitude: 122.65, latitude: 31.23)))
        XCTAssertTrue(view.chartBounds.contains(city))
        XCTAssertTrue(view.chartBounds.contains(coast))
        XCTAssertNotEqual(try pixels(in: visited, at: city, radius: 6), try pixels(in: empty, at: city, radius: 6))
        XCTAssertNotEqual(try pixels(in: hatched, at: city, radius: 6), try pixels(in: visited, at: city, radius: 6))
        XCTAssertEqual(try pixels(in: hatched, at: coast, radius: 6), try pixels(in: empty, at: coast, radius: 6))
    }
}
