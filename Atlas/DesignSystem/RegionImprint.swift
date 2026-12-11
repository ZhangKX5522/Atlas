// Which place is this? Its real coastline or administrative outline is the answer.
// A regional atlas supplies the engraving; ink on warm paper keeps it quiet.
// The map is the stage. This small imprint accompanies a name, never replaces it.
import SwiftUI

struct RegionImprint: View {
    let region: GeoRegion
    private static let cache: NSCache<NSString, CGPath> = {
        let cache = NSCache<NSString, CGPath>()
        cache.countLimit = 640
        return cache
    }()

    // The atlas's fine map layer can still over-simplify very small features.
    // Keep their original publisher rings separate from geographic hit testing.
    private static let originalRings: [String: [GeoPoint]] = {
        guard let url = try? AtlasResources.geographyURL("AtlasImprintRings", "json"),
              let data = try? Data(contentsOf: url),
              let rings = try? JSONDecoder().decode([String: [GeoPoint]].self, from: data) else {
            return [:]
        }
        return rings
    }()

    var body: some View {
        Group {
            if let path = imprint {
                Canvas { context, size in
                    let side = min(size.width, size.height) * 0.92
                    context.translateBy(x: (size.width - side) / 2, y: (size.height - side) / 2)
                    context.scaleBy(x: side, y: side)
                    context.fill(Path(path), with: .foreground, style: FillStyle(eoFill: true))
                }
            } else {
                Image(systemName: "globe").resizable().scaledToFit().padding(6)
            }
        }.accessibilityHidden(true).allowsHitTesting(false)
    }

    private var imprint: CGPath? {
        let key = region.id as NSString
        if let cached = Self.cache.object(forKey: key) { return cached }
        guard let outline = Self.normalizedOutline(for: region) else { return nil }
        Self.cache.setObject(outline, forKey: key)
        return outline
    }

    /// Register all rings in the same longitude copy before fitting the main island group.
    /// A distant overseas territory should not shrink the mainland to a dot in a 48-point imprint.
    static func normalizedOutline(for region: GeoRegion) -> CGPath? {
        let anchor = AtlasProjection.project(region.center)
        var polygons = region.polygons.isEmpty ? region.coarsePolygons : region.polygons
        if polygons.count == 1, let exterior = polygons.first?.rings.first, exterior.count <= 4 {
            guard let ring = originalRings[region.id], ring.first == ring.last,
                  Set(ring).count > 3, ring.allSatisfy(\.isGeographic) else { return nil }
            polygons = [GeoPolygon(rings: [ring])]
        }
        let pieces: [CGPath] = polygons.compactMap { polygon in
            guard let exterior = polygon.rings.first, let first = exterior.first else { return nil }
            let start = AtlasProjection.nearestLongitude(first.longitude, to: anchor.x)
            let outline = CGMutablePath()
            for ring in polygon.rings where ring.count > 2 {
                var previous = start
                let points = ring.map { point in
                    previous = AtlasProjection.nearestLongitude(point.longitude, to: previous)
                    return CGPoint(x: previous, y: -AtlasProjection.northing(point.latitude))
                }
                outline.addLines(between: points)
                outline.closeSubpath()
            }
            guard !outline.isEmpty else { return nil }
            let mid = outline.boundingBoxOfPath.midX
            var offset = CGAffineTransform(translationX: AtlasProjection.nearestLongitude(mid, to: anchor.x) - mid, y: 0)
            return outline.copy(using: &offset)
        }
        guard !pieces.isEmpty else { return nil }
        let nearby = pieces.filter { $0.boundingBoxOfPath.insetBy(dx: -0.03, dy: -0.03).contains(anchor) }
        let candidates = nearby.isEmpty ? pieces : nearby
        guard let main = candidates.max(by: { a, b in
            let lhs = a.boundingBoxOfPath, rhs = b.boundingBoxOfPath
            return lhs.width * lhs.height < rhs.width * rhs.height
        }) else { return nil }
        let bounds = main.boundingBoxOfPath
        let margin = max(0.05, max(bounds.width, bounds.height) * 0.60)
        let vicinity = bounds.insetBy(dx: -margin, dy: -margin)
        let outline = CGMutablePath()
        for piece in pieces where piece.boundingBoxOfPath.intersects(vicinity) {
            outline.addPath(piece)
        }
        let extent = outline.boundingBoxOfPath
        let side = max(extent.width, extent.height)
        guard side > 0 else { return nil }
        var fit = CGAffineTransform(a: 1 / side, b: 0, c: 0, d: 1 / side,
                                    tx: 0.5 - extent.midX / side, ty: 0.5 - extent.midY / side)
        return outline.copy(using: &fit)
    }
}
