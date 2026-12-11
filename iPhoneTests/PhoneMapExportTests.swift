import CryptoKit
import ImageIO
import UIKit
import XCTest

@testable import Atlas

@MainActor
final class PhoneMapExportTests: XCTestCase {
    private let route = AtlasRoute(id: "coastal-journal", title: "海岸手记", stops: [
        AtlasRouteStop(name: "上海", latitude: 31.23, longitude: 121.47),
        AtlasRouteStop(name: "巴黎", latitude: 48.86, longitude: 2.35)
    ])

    private func prepare(_ canvas: PhoneMapCanvas, catalog: GeoCatalog, visits: Set<String>,
                         selected: GeoPlace? = nil, reduced: Bool = true, fontScale: CGFloat = 1) {
        canvas.update(catalog: catalog, visited: visits, routes: [route], selected: selected, paper: false,
                      reduced: reduced, differentiated: false, active: true, fontScale: fontScale,
                      obstacles: [canvas.bounds], annotation: canvas.bounds, strongInk: true, request: nil)
    }

    private func export(_ scope: AtlasExportScope, from canvas: PhoneMapCanvas) throws -> CGImage {
        var bitmap: CGImage?
        canvas.onShare = { resultScope, image in
            XCTAssertEqual(resultScope, scope)
            bitmap = image.cgImage
        }
        defer { canvas.onShare = nil }
        canvas.apply(.exportPNG(scope))
        return try XCTUnwrap(bitmap)
    }

    private func digest(_ bitmap: CGImage) throws -> SHA256.Digest {
        let bytes = try XCTUnwrap(bitmap.dataProvider?.data)
        return SHA256.hash(data: bytes as Data)
    }

    func testWorldAndChinaPNGsAreIndependentOfCameraPlaybackAndScreenSize() throws {
        let catalog = try GeoCatalog.load()
        let visited: Set<String> = ["CN-310000", "FRA"]
        let portrait = PhoneMapCanvas(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        prepare(portrait, catalog: catalog, visits: visited)

        let landscape = PhoneMapCanvas(frame: CGRect(x: 0, y: 0, width: 852, height: 393))
        let place = try XCTUnwrap(catalog.search("Japan").first)
        prepare(landscape, catalog: catalog, visits: visited)
        landscape.apply(.locate(AtlasRouteStop(name: place.name, latitude: place.coordinate.latitude, longitude: place.coordinate.longitude)))
        prepare(landscape, catalog: catalog, visits: visited, selected: place, reduced: false, fontScale: 2.5)
        landscape.apply(.playRoute(route.id))

        for scope in AtlasExportScope.allCases {
            try autoreleasepool {
                let bitmap = try export(scope, from: portrait)
                XCTAssertEqual(bitmap.width, Int(scope.imageSize.width))
                XCTAssertEqual(bitmap.height, Int(scope.imageSize.height + scope.footerHeight))
                XCTAssertEqual(try digest(bitmap), try digest(export(scope, from: landscape)))
                let file = try PhoneMapShare(scope: scope, bitmap: bitmap)
                XCTAssertEqual(file.url.lastPathComponent, scope.filename)
                let source = try XCTUnwrap(CGImageSourceCreateWithURL(file.url as CFURL, nil))
                let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
                let png = try XCTUnwrap(properties[kCGImagePropertyPNGDictionary] as? [CFString: Any])
                XCTAssertEqual(png[kCGImagePropertyPNGTitle] as? String, "Atlas · " + scope.title)
                XCTAssertEqual(png[kCGImagePropertyPNGDescription] as? String, GeoCatalog.mapCreditDetail)
                let attachment = XCTAttachment(contentsOfFile: file.url)
                attachment.name = scope.filename
                attachment.lifetime = .keepAlways
                add(attachment)
            }
        }
    }

    func testPrintedVisitFillsOccurInsideTheRequestedGeographicComposition() throws {
        let catalog = try GeoCatalog.load()
        let canvas = PhoneMapCanvas(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let point = GeoPoint(longitude: 121.47, latitude: 31.23)
        for scope in AtlasExportScope.allCases {
            let location = scope.viewport(in: catalog).nearestScreen(AtlasProjection.project(point))
            let patch = CGRect(x: location.x - 11, y: location.y - 11, width: 22, height: 22).integral
            prepare(canvas, catalog: catalog, visits: [])
            let before = try sample(patch, from: export(scope, from: canvas))
            prepare(canvas, catalog: catalog, visits: ["CN-310000"])
            let after = try sample(patch, from: export(scope, from: canvas))
            XCTAssertNotEqual(before, after, scope.title)
        }
    }

    private func sample(_ patch: CGRect, from bitmap: CGImage) throws -> Data {
        let image = try XCTUnwrap(bitmap.cropping(to: patch))
        let width = image.width, height = image.height
        var bytes = Data(count: width * height * 4)
        try bytes.withUnsafeMutableBytes { pixels in
            let ctx = try XCTUnwrap(CGContext(data: pixels.baseAddress, width: width, height: height,
                                               bitsPerComponent: 8, bytesPerRow: width * 4,
                                               space: CGColorSpaceCreateDeviceRGB(),
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return bytes
    }
}
