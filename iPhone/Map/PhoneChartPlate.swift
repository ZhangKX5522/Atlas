import UIKit

/// The bundled print is the overview. At city scale the original polygons take over.
@MainActor
final class PhoneChartPlate {
    struct Feature: Sendable {
        let region: GeoRegion
        let bounds: CGRect
        let parts: [CGRect]
        let coarseParts: [CGRect]

        init(_ region: GeoRegion) {
            self.region = region
            func projectedBox(_ p: GeoPolygon) -> CGRect {
                let b = p.bounds
                return CGRect(x: b.west, y: -AtlasProjection.northing(b.north),
                              width: b.east - b.west, height: AtlasProjection.northing(b.north) - AtlasProjection.northing(b.south))
            }
            let parts = region.polygons.map(projectedBox)
            self.parts = parts
            coarseParts = region.coarsePolygons.map(projectedBox)
            let center = AtlasProjection.project(region.center)
            let containingCenter = parts.filter { $0.insetBy(dx: -0.03, dy: -0.03).contains(center) }
            if region.kind == .prefecture {
                bounds = parts.reduce(.null) { $0.union($1) }
            } else {
                bounds = (containingCenter.isEmpty ? parts : containingCenter)
                    .max { $0.width * $0.height < $1.width * $1.height } ?? CGRect(origin: center, size: .zero)
            }
        }
    }

    let catalog: GeoCatalog
    let features: [String: Feature]
    let countries: [Feature]
    let cities: [Feature]
    let world = CGRect(x: -180, y: -AtlasProjection.polarY, width: 360, height: AtlasProjection.polarY * 2)
    private let paths = NSCache<NSString, CGPath>()
    private var printImage: (paper: Bool, image: UIImage?)?
    private lazy var exportRelief = Self.loadImage("AtlasRelief")

    init(catalog: GeoCatalog) {
        self.catalog = catalog
        countries = catalog.countries.map(Feature.init)
        cities = catalog.prefectures.map(Feature.init)
        features = Dictionary(uniqueKeysWithValues: (countries + cities).map { ($0.region.id, $0) })
        paths.totalCostLimit = 22 * 1024 * 1024
    }

    func image(paper: Bool) -> UIImage? {
        if let printImage, printImage.paper == paper { return printImage.image }
        let name = paper ? "AtlasPaperPlate" : "AtlasBluePlate"
        let result = Self.loadImage(name)
        printImage = (paper, result)
        return result
    }

    private static func loadImage(_ name: String) -> UIImage? {
        let bundle = AtlasResources.bundle
        let url = bundle.url(forResource: name, withExtension: "png")
            ?? bundle.url(forResource: name, withExtension: "png", subdirectory: "Resources")
        return url.flatMap { UIImage(contentsOfFile: $0.path) }
    }

    nonisolated static func projectedPath(_ polygon: GeoPolygon) -> CGPath {
        let geometry = CGMutablePath()
        for ring in polygon.rings where ring.count >= 3 {
            geometry.addLines(between: ring.map(AtlasProjection.project))
            geometry.closeSubpath()
        }
        return geometry
    }

    func shape(of feature: Feature, part: Int, coarse: Bool) -> CGPath {
        let simplified = coarse && !feature.coarseParts.isEmpty
        let key = (feature.region.id + (simplified ? "/c/" : "/f/") + String(part)) as NSString
        if let cached = paths.object(forKey: key) { return cached }
        let polygon = (simplified ? feature.region.coarsePolygons : feature.region.polygons)[part]
        let path = Self.projectedPath(polygon)
        paths.setObject(path, forKey: key, cost: polygon.rings.reduce(0) { $0 + $1.count * 28 })
        return path
    }

    private func paint(_ feature: Feature, in ctx: CGContext, clip: CGRect, fine: Bool,
                       fill: UIColor?, stroke: UIColor, width: Double, stripeScale: Double? = nil) {
        let coarse = !fine && !feature.coarseParts.isEmpty
        let boxes = coarse ? feature.coarseParts : feature.parts
        ctx.setLineWidth(width)
        ctx.setStrokeColor(stroke.cgColor)
        if let fill { ctx.setFillColor(fill.cgColor) }
        for (i, box) in boxes.enumerated() where box.intersects(clip) {
            let shape = shape(of: feature, part: i, coarse: coarse)
            ctx.addPath(shape)
            ctx.drawPath(using: fill == nil ? .stroke : .eoFillStroke)
            if let stripeScale {
                let visible = clip.intersection(box)
                ctx.saveGState()
                ctx.addPath(shape)
                ctx.clip(using: .evenOdd)
                ctx.setLineWidth(0.8 / stripeScale)
                ctx.setStrokeColor(UIColor.black.withAlphaComponent(0.46).cgColor)
                let spacing = 7 / stripeScale
                for x in stride(from: floor((visible.minX - visible.height) / spacing) * spacing, through: visible.maxX, by: spacing) {
                    ctx.move(to: CGPoint(x: x, y: visible.maxY))
                    ctx.addLine(to: CGPoint(x: x + visible.height, y: visible.minY))
                }
                ctx.strokePath()
                ctx.restoreGState()
            }
        }
    }

    func fit(ids: Set<String>, in size: CGSize, near center: CGPoint) -> MapCamera? {
        let points = ids.compactMap { features[$0]?.bounds }.flatMap { box in
            [CGPoint(x: box.minX, y: box.minY), CGPoint(x: box.midX, y: box.midY), CGPoint(x: box.maxX, y: box.maxY)]
        }
        guard let box = AtlasProjection.envelope(points), size.width > 1, size.height > 1 else { return nil }
        let base = MapViewport(size: size, camera: MapCamera()).baseScale
        let scale = min(size.width * 0.74 / max(0.18, box.width), size.height * 0.50 / max(0.18, box.height))
        return MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(box.midX, to: center.x), y: box.midY),
                         zoom: max(1, min(420, scale / base)))
    }

    func draw(in ctx: CGContext, view: MapViewport, ink: PhoneChartInk, visits: [Feature], selected: String?,
              arrivals: [String: Double], selectionAmount: Double, differentiate: Bool, printing: Bool) {
        let print = !printing && view.scale < 18 ? image(paper: ink.paper) : nil
        guard let copies = view.copies(of: world) else { return }
        let fine = printing || view.scale > 10
        for offset in copies {
            let shift = Double(offset) * 360
            let clip = view.extent.offsetBy(dx: -shift, dy: 0)
            ctx.saveGState()
            ctx.translateBy(x: view.size.width / 2, y: view.size.height / 2)
            ctx.scaleBy(x: view.scale, y: view.scale)
            ctx.translateBy(x: shift - view.camera.center.x, y: -view.camera.center.y)
            ctx.setLineJoin(.round)
            if let print { print.draw(in: world) }
            else {
                for feature in countries {
                    paint(feature, in: ctx, clip: clip, fine: fine, fill: ink.land, stroke: ink.border, width: 0.7 / view.scale)
                }
                if printing, let relief = exportRelief {
                    ctx.saveGState()
                    ctx.interpolationQuality = .high
                    relief.draw(in: world, blendMode: .normal, alpha: min(0.9, max(0, (10 - view.camera.zoom) / 4)))
                    ctx.restoreGState()
                }
            }
            for feature in visits {
                ctx.saveGState()
                ctx.setAlpha(arrivals[feature.region.id] ?? 1)
                paint(feature, in: ctx, clip: clip, fine: fine, fill: ink.visit, stroke: ink.visitEdge,
                      width: 0.9 / view.scale, stripeScale: differentiate ? view.scale : nil)
                ctx.restoreGState()
            }
            if view.scale >= 12 {
                for feature in cities where feature.bounds.intersects(clip) {
                    paint(feature, in: ctx, clip: clip, fine: fine, fill: nil, stroke: ink.border, width: 0.62 / view.scale)
                }
            }
            if let selected, let f = features[selected] {
                ctx.saveGState()
                ctx.setAlpha(selectionAmount)
                paint(f, in: ctx, clip: clip, fine: fine, fill: ink.focus.withAlphaComponent(0.17),
                      stroke: ink.focus, width: 1.9 / view.scale)
                ctx.restoreGState()
            }
            ctx.restoreGState()
        }
    }
}

@MainActor
struct PhoneChartInk {
    let paper: Bool
    let sea, land, border, visit, visitEdge, focus, text, seaLabel, landLabel: UIColor

    init(paper: Bool) {
        self.paper = paper
        func color(_ blue: UInt32, _ light: UInt32) -> UIColor {
            let x = paper ? light : blue
            return UIColor(red: CGFloat((x >> 16) & 255) / 255, green: CGFloat((x >> 8) & 255) / 255,
                           blue: CGFloat(x & 255) / 255, alpha: 1)
        }
        sea = color(0x1b3442, 0xd7e1df)
        land = color(0x6e8790, 0xf0ead7)
        border = color(0x344e59, 0xabaa98)
        visit = color(0xd7ab68, 0xb0763d)
        visitEdge = color(0xf5d59c, 0x674422)
        focus = color(0xffecc5, 0x53421b)
        text = color(0xf2f0e7, 0x253a3b)
        landLabel = color(0x071c22, 0x444c40)
        seaLabel = color(0xbbd2d6, 0x3c5d66)
    }

    func route(_ id: String) -> UIColor {
        let i = id.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 } % 4
        let colors: [UInt32] = paper ? [0x823b2c, 0x245f59, 0x695075, 0x765325] : [0xffce87, 0xb3e6df, 0xe5c3db, 0xf6b6a3]
        let x = colors[Int(i)]
        return UIColor(red: CGFloat((x >> 16) & 255) / 255, green: CGFloat((x >> 8) & 255) / 255,
                       blue: CGFloat(x & 255) / 255, alpha: 1)
    }
}
