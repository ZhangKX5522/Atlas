import UIKit
import XCTest
@testable import Atlas

@MainActor
final class PhoneBasemapLayerTests: XCTestCase {
    private let size = CGSize(width: 418, height: 356)

    func testDetailedCoastAndCityBoundariesReachTheCompositorInBothThemes() async throws {
        let catalog = try GeoCatalog.load()
        let plate = PhoneChartPlate(catalog: catalog)
        let map = PhoneBasemapLayer()
        let center = AtlasProjection.project(GeoPoint(longitude: 121.5, latitude: 31.3))
        let zoom = 48 / MapViewport(size: size, camera: MapCamera()).baseScale
        let shanghai = try XCTUnwrap(catalog.regionsByID["CN-310000"])
        let coast = try XCTUnwrap(shanghai.polygons.max {
            ($0.bounds.east - $0.bounds.west) * ($0.bounds.north - $0.bounds.south) <
            ($1.bounds.east - $1.bounds.west) * ($1.bounds.north - $1.bounds.south)
        }?.rings.first)
        for paper in [false, true] {
            // The paper version is on the next copy of the world, beyond the date line.
            let camera = MapCamera(center: CGPoint(x: center.x + (paper ? 360 : 0), y: center.y), zoom: zoom)
            let view = MapViewport(size: size, camera: camera, wrapsHorizontally: true)
            func screen(_ longitude: Double, _ latitude: Double) -> CGPoint {
                view.nearestScreen(AtlasProjection.project(GeoPoint(longitude: longitude, latitude: latitude)))
            }
            let land = screen(120.62, 31.30), sea = screen(124.25, 31.30)
            let vertices = stride(from: 0, to: coast.count, by: max(1, coast.count / 18))
                .map { screen(coast[$0].longitude, coast[$0].latitude) }
            let ink = PhoneChartInk(paper: paper)
            map.update(plate: plate, view: view, paper: paper, displayScale: 2)
            let initial = try snapshot(map.terrain)
            let deadline = CACurrentMediaTime() + 8
            var arrived = false
            repeat {
                try await Task.sleep(for: .milliseconds(45))
                let detail = try snapshot(map.terrain)
                let cities = try snapshot(map.cityBorders)
                let boundarySamples = try vertices.filter { try maxAlpha(in: cities, at: $0) > 15 }
                if boundarySamples.count >= vertices.count * 3 / 4,
                   try matches(detail, at: land, color: ink.land),
                   try matches(detail, at: sea, color: ink.sea),
                   try maxAlpha(in: cities, at: sea) == 0,
                   detail.dataProvider?.data != initial.dataProvider?.data {
                    arrived = true
                    break
                }
            } while CACurrentMediaTime() < deadline
            if !arrived {
                for (name, layer) in [("Terrain", map.terrain), ("Prefectures", map.cityBorders)] {
                    let image = UIImage(cgImage: try snapshot(layer))
                    let attachment = XCTAttachment(image: image)
                    attachment.name = name + (paper ? "-paper" : "-blue")
                    add(attachment)
                }
            }
            XCTAssertTrue(arrived, "Composited terrain and prefecture ink should match the Shanghai coastline (paper=\(paper))")
        }
        map.suspend()
    }

    private func snapshot(_ layer: CALayer) throws -> CGImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.preferredRange = .standard
        let image = UIGraphicsImageRenderer(size: size, format: format).image { layer.render(in: $0.cgContext) }
        return try XCTUnwrap(image.cgImage)
    }

    private func rgba(in image: CGImage, at point: CGPoint, radius: Int) throws -> [UInt8] {
        let length = 2 * radius + 1
        let patch = try XCTUnwrap(image.cropping(to: CGRect(x: Int(point.x.rounded()) - radius,
                                                            y: Int(point.y.rounded()) - radius,
                                                            width: length, height: length)))
        var bytes = [UInt8](repeating: 0, count: length * length * 4)
        try bytes.withUnsafeMutableBytes { buffer in
            let context = try XCTUnwrap(CGContext(data: buffer.baseAddress, width: length, height: length,
                                                  bitsPerComponent: 8, bytesPerRow: length * 4,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(patch, in: CGRect(x: 0, y: 0, width: length, height: length))
        }
        return bytes
    }

    private func maxAlpha(in image: CGImage, at point: CGPoint) throws -> UInt8 {
        let bytes = try rgba(in: image, at: point, radius: 2)
        return stride(from: 3, to: bytes.count, by: 4).map { bytes[$0] }.max() ?? 0
    }

    private func matches(_ image: CGImage, at point: CGPoint, color: UIColor) throws -> Bool {
        let pixel = try rgba(in: image, at: point, radius: 0)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return false }
        return zip(pixel, [r, g, b, a]).allSatisfy { abs(CGFloat($0) - $1 * 255) <= 3 }
    }
}
