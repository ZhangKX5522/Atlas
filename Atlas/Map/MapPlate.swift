import AppKit
import ImageIO

@MainActor
final class MapPlate {
    // Core Graphics does not annotate CGPath as Sendable. Keep an immutable
    // copy only, shared read-only between the tile actor and AppKit printing.
    struct Shape: @unchecked Sendable {
        let path: CGPath
        let bounds: CGRect

        init?(_ drawing: CGMutablePath) {
            guard !drawing.isEmpty, let snapshot = drawing.copy() else { return nil }
            path = snapshot
            bounds = snapshot.boundingBoxOfPath
        }
    }

    struct Feature: Sendable {
        let region: GeoRegion
        let coarse: [Shape]
        let fine: [Shape]
        let primaryBounds: CGRect

        init(_ region: GeoRegion) {
            self.region = region
            func makeShapes(_ polygons: [GeoPolygon]) -> [Shape] {
                polygons.compactMap { polygon in
                    let path = CGMutablePath()
                    for ring in polygon.rings where ring.count > 2 {
                        let vertices = ring.map(AtlasProjection.project)
                        path.addLines(between: vertices)
                        path.closeSubpath()
                    }
                    return Shape(path)
                }
            }
            self.fine = makeShapes(region.polygons)
            self.coarse = region.coarsePolygons.isEmpty ? fine : makeShapes(region.coarsePolygons)
            let anchor = AtlasProjection.project(region.center)
            let eligible = self.fine.filter { $0.bounds.insetBy(dx: -0.03, dy: -0.03).contains(anchor) }
            if region.kind == .prefecture {
                self.primaryBounds = fine.reduce(CGRect.null) { $0.union($1.bounds) }
                return
            }
            self.primaryBounds = (eligible.isEmpty ? fine : eligible).max {
                $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height
            }?.bounds ?? CGRect(origin: anchor, size: .zero)
        }
    }

    let catalog: GeoCatalog
    let countries, prefectures: [Feature]
    let features: [String: Feature]
    let relief: CGImage?
    private let bundle: Bundle
    private var cachedWorld: (paper: Bool, image: CGImage)?
    private var cachedVisits: (ids: Set<String>, paper: Bool, hatch: Bool, image: CGImage)?
    private var sortedVisited: (ids: Set<String>, features: [Feature])?

    init(catalog: GeoCatalog, bundle: Bundle = AtlasResources.bundle) {
        self.catalog = catalog
        self.bundle = bundle
        countries = catalog.countries.map(Feature.init)
        prefectures = catalog.prefectures.map(Feature.init)
        features = Dictionary(uniqueKeysWithValues: (countries + prefectures).map { ($0.region.id, $0) })
        let url = bundle.url(forResource: "AtlasRelief", withExtension: "png")
            ?? bundle.url(forResource: "AtlasRelief", withExtension: "png", subdirectory: "Resources")
        relief = url.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }
            .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    }

    func fittedCamera(for ids: Set<String>, size: CGSize, current: CGPoint) -> MapCamera? {
        let eligible = ids.compactMap { features[$0] }
        guard !eligible.isEmpty else { return nil }
        var points: [CGPoint] = []
        for feature in eligible {
            let box = feature.primaryBounds
            for x in [box.minX, box.midX, box.maxX] {
                points.append(CGPoint(x: x, y: box.minY))
                points.append(CGPoint(x: x, y: box.maxY))
            }
        }
        guard let box = AtlasProjection.envelope(points) else { return nil }
        let base = MapViewport(size: size, camera: MapCamera()).baseScale
        let fitScale = min(size.width * 0.72 / max(0.12, box.width), size.height * 0.66 / max(0.12, box.height))
        return MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(box.midX, to: current.x),
                                          y: box.midY), zoom: min(220, max(1, fitScale / base)))
    }

    private func fill(_ feature: Feature, in context: CGContext, visible: CGRect, fine: Bool,
                      fill: NSColor?, stroke: NSColor?, width: CGFloat) {
        if let fill { context.setFillColor(fill.cgColor) }
        if let stroke { context.setStrokeColor(stroke.cgColor); context.setLineWidth(width) }
        for shape in fine ? feature.fine : feature.coarse where shape.bounds.intersects(visible) {
            context.addPath(shape.path)
            if fill != nil && stroke != nil { context.drawPath(using: .eoFillStroke) }
            else if fill != nil { context.fillPath(using: .evenOdd) }
            else { context.strokePath() }
        }
    }

    private func hatch(_ feature: Feature, in context: CGContext, visible: CGRect, fine: Bool, scale: Double) {
        let spacing = 7 / scale
        for shape in fine ? feature.fine : feature.coarse where shape.bounds.intersects(visible) {
            let box = shape.bounds.intersection(visible)
            context.saveGState()
            context.addPath(shape.path)
            context.clip(using: .evenOdd)
            context.setStrokeColor(NSColor.black.withAlphaComponent(0.46).cgColor)
            context.setLineWidth(0.9 / scale)
            let first = floor((box.minX - box.height) / spacing) * spacing
            for x in stride(from: first, through: box.maxX, by: spacing) {
                context.move(to: CGPoint(x: x, y: box.maxY))
                context.addLine(to: CGPoint(x: x + box.height, y: box.minY))
            }
            context.strokePath()
            context.restoreGState()
        }
    }

    var world: CGRect {
        CGRect(x: -180, y: -AtlasProjection.polarY, width: 360, height: AtlasProjection.polarY * 2)
    }

    private func paintImage(_ image: CGImage, area: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        ctx.translateBy(x: area.minX, y: area.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: area.size))
        ctx.restoreGState()
    }

    /// The full plate is cached once per ink set. Zoomed-in viewports use culled vector paths.
    func worldImage(_ inks: MapInks) -> CGImage? {
        if let cachedWorld, cachedWorld.paper == inks.paper { return cachedWorld.image }
        let name = inks.paper ? "AtlasPaperPlate" : "AtlasBluePlate"
        let url = bundle.url(forResource: name, withExtension: "png")
            ?? bundle.url(forResource: name, withExtension: "png", subdirectory: "Resources")
        if let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) {
            cachedWorld = (inks.paper, image)
            return image
        }
        guard let image = makeOverview(inks) else { return nil }
        cachedWorld = (inks.paper, image)
        return image
    }

    /// Used by the geographic asset build and as a recovery path for a missing overview print.
    func makeOverview(_ inks: MapInks) -> CGImage? {
        let width = 2400
        let height = Int((Double(width) * world.height / 360).rounded())
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        let scale = Double(width) / 360
        context.scaleBy(x: scale, y: -Double(height) / world.height)
        context.setLineJoin(.round)
        for feature in countries {
            fill(feature, in: context, visible: world, fine: true,
                 fill: inks.land, stroke: inks.border, width: 0.65 / scale)
        }
        if let relief {
            context.setAlpha(0.95)
            paintImage(relief, area: world, in: context)
        }
        return context.makeImage()
    }

    private lazy var byArea = (countries + prefectures).sorted {
        $0.primaryBounds.width * $0.primaryBounds.height > $1.primaryBounds.width * $1.primaryBounds.height
    }
    private var labelOrder: (ids: Set<String>, features: [Feature])?
    func labelFeatures(visited: Set<String>) -> [Feature] {
        if let labelOrder, labelOrder.ids == visited { return labelOrder.features }
        let features = byArea.filter { visited.contains($0.region.id) } + byArea.filter { !visited.contains($0.region.id) }
        labelOrder = (visited, features)
        return features
    }

    func visitFeatures(for ids: Set<String>) -> [Feature] {
        if let sortedVisited, sortedVisited.ids == ids { return sortedVisited.features }
        let ordered = countries.filter { ids.contains($0.region.id) } + prefectures.filter { ids.contains($0.region.id) }
        sortedVisited = (ids, ordered)
        return ordered
    }

    private func visitsImage(ids: Set<String>, inks: MapInks, striped: Bool) -> CGImage? {
        if let cachedVisits, cachedVisits.ids == ids && cachedVisits.paper == inks.paper, cachedVisits.hatch == striped { return cachedVisits.image }
        let width = 1800, height = Int((Double(width) * world.height / 360).rounded())
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let scale = Double(width) / 360
        context.translateBy(x: Double(width)/2, y: Double(height)/2)
        context.scaleBy(x: scale, y: -Double(height)/world.height)
        context.setLineJoin(.round)
        for feature in visitFeatures(for: ids) {
            fill(feature, in: context, visible: world, fine: false,
                 fill: inks.visited, stroke: inks.visitEdge, width: 0.65/scale)
            if striped { hatch(feature, in: context, visible: world, fine: false, scale: scale) }
        }
        guard let image = context.makeImage() else { return nil }
        cachedVisits = (ids, inks.paper, striped, image)
        return image
    }

    func drawSurface(in ctx: CGContext, view: MapViewport, inks: MapInks, visited: Set<String>,
                     selection: String?, previousSelection: String?, hovered: String?, fillAmounts: [String: Double],
                     selectionAmount: Double, hoverAmount: Double, striped: Bool, moving: Bool,
                     export: AtlasExportScope? = nil) {
        ctx.setFillColor(inks.ocean.cgColor)
        ctx.fill(CGRect(origin: .zero, size: view.size))
        guard let copies = view.copies(of: world) else { return }
        let zoom = view.camera.zoom
        let overview = export == nil && (zoom < 2.2 || (moving && zoom < 12))
        let printImage = overview ? worldImage(inks) : nil
        // A detailed personal atlas can contain hundreds of regions. Cache stable ink for overview
        // panning. A newly added region is still painted vector-by-vector during its brief arrival.
        let broadChange = fillAmounts.count > 12
        let fixedIDs = broadChange || fillAmounts.isEmpty ? visited : visited.subtracting(fillAmounts.keys)
        let visitPrint = overview && fixedIDs.count > 12 ? visitsImage(ids: fixedIDs, inks: inks, striped: striped) : nil
        let liveFeatures: [Feature]
        if visitPrint == nil { liveFeatures = visitFeatures(for: visited) }
        else if broadChange || fillAmounts.isEmpty { liveFeatures = [] }
        else { liveFeatures = visitFeatures(for: visited).filter { fillAmounts[$0.region.id] != nil } }
        for offset in copies {
            let shift = Double(offset) * 360
            let localVisible = view.extent.offsetBy(dx: -shift, dy: 0)
            ctx.saveGState()
            ctx.translateBy(x: view.size.width / 2, y: view.size.height / 2)
            ctx.scaleBy(x: view.scale, y: view.scale)
            ctx.translateBy(x: shift - view.camera.center.x, y: -view.camera.center.y)
            ctx.setLineJoin(.round)
            if let printImage {
                ctx.interpolationQuality = moving ? .low : .high
                paintImage(printImage, area: world, in: ctx)
            } else {
                for feature in countries {
                    fill(feature, in: ctx, visible: localVisible, fine: export != nil || zoom > 3,
                         fill: inks.land, stroke: inks.border, width: 0.55 / view.scale)
                }
                if let relief, zoom < 10 {
                    ctx.saveGState()
                    ctx.setAlpha(min(0.9, max(0, (10 - zoom) / 4)))
                    paintImage(relief, area: world, in: ctx)
                    ctx.restoreGState()
                }
            }
            if let visitPrint {
                ctx.saveGState()
                ctx.setAlpha(broadChange ? fillAmounts.values.min() ?? 1 : 1)
                paintImage(visitPrint, area: world, in: ctx)
                ctx.restoreGState()
            }
            for feature in liveFeatures {
                let id = feature.region.id
                ctx.saveGState()
                ctx.setAlpha(fillAmounts[id] ?? 1)
                fill(feature, in: ctx, visible: localVisible, fine: export != nil || zoom > (moving ? 9 : 3),
                     fill: inks.visited, stroke: inks.visitEdge, width: 0.65 / view.scale)
                if striped { hatch(feature, in: ctx, visible: localVisible, fine: export != nil || zoom > (moving ? 9 : 3), scale: view.scale) }
                ctx.restoreGState()
            }
            if export == .china || zoom >= 4.3 {
                for feature in prefectures {
                    fill(feature, in: ctx, visible: localVisible, fine: export == .china || zoom > 8,
                         fill: nil, stroke: inks.border.withAlphaComponent(0.78), width: 0.55 / view.scale)
                }
            }
            let outlines = [(hovered, 0.62 * hoverAmount, 1.1), (previousSelection, 1 - selectionAmount, 1.9),
                            (selection, selectionAmount, 1.9)]
            for (id, alpha, width) in outlines {
                if alpha > 0, let id, let feature = features[id] {
                    fill(feature, in: ctx, visible: localVisible, fine: export != nil || zoom > 3,
                         fill: inks.selected.withAlphaComponent(0.23 * alpha),
                         stroke: inks.selected.withAlphaComponent(alpha), width: width / view.scale)
                }
            }
            ctx.restoreGState()
        }
    }
}
