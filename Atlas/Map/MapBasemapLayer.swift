#if os(iOS)
import UIKit
typealias MapPlate = PhoneChartPlate
typealias PhoneBasemapLayer = MapBasemapLayer
#else
import AppKit

// The Mac print renderer keeps the original projected paths. Reuse them for
// tiles and visit masks instead of retaining a second copy of every polygon.
extension MapPlate {
    var cities: [Feature] { prefectures }
    func shape(of feature: Feature, part: Int, coarse: Bool) -> CGPath {
        (coarse ? feature.coarse : feature.fine)[part].path
    }
}

extension MapPlate.Feature {
    var bounds: CGRect { primaryBounds }
    var parts: LazyMapSequence<[MapPlate.Shape], CGRect> { fine.lazy.map(\.bounds) }
    var coarseParts: LazyMapSequence<[MapPlate.Shape], CGRect> { coarse.lazy.map(\.bounds) }
}
#endif

/// The camera moves two retained geographic layers. Only newly visible detail tiles
/// require rasterization. Administrative ink sits above the independently moving visit fills.
@MainActor
final class MapBasemapLayer: NSObject {
    let terrain = CALayer()
    let cityBorders = CALayer()

    private let terrainMap = CALayer()
    private let bordersMap = CALayer()
    private let overviews = CALayer()
    private let details = CALayer()
    private var overviewCopies: [Int: CALayer] = [:]
    private var overview: CGImage?
    private var catalogID: ObjectIdentifier?
    private var paper: Bool?
    private var renderer: MapTileRenderer?
    private var palette: TilePalette?
    private var cityExtent = CGRect.null
    private var coverage: Coverage?
    private var target: TileLevel?
    private var displayed: TileLevel?
    private var retiring: TileLevel?
    private var reduced = false
    private var cache: [TileKey: TileImage] = [:]
    private var lastUse: [TileKey: Int] = [:]
    private var sequence = 0
    private var cacheCost = 0
    private let costLimit = 40 * 1024 * 1024
    private var remaining: [TileKey] = []
    private var loading: Task<Void, Never>?

    override init() {
        super.init()
        #if os(iOS)
        NotificationCenter.default.addObserver(self, selector: #selector(trimForMemoryPressure),
                                               name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
        #endif
        for layer in [terrainMap, bordersMap, overviews, details] { layer.anchorPoint = .zero }
        terrain.masksToBounds = true
        cityBorders.masksToBounds = true
        terrain.addSublayer(terrainMap)
        cityBorders.addSublayer(bordersMap)
        terrainMap.addSublayer(overviews)
        terrainMap.addSublayer(details)
    }

    func update(plate: MapPlate, view: MapViewport, paper: Bool, displayScale: CGFloat, reduced: Bool = false) {
        guard view.size.width > 0, view.size.height > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let id = ObjectIdentifier(plate.catalog)
        if catalogID != id || self.paper != paper {
            suspend()
            if catalogID != id {
                renderer = MapTileRenderer(countries: plate.countries, cities: plate.cities)
                cityExtent = plate.cities.reduce(CGRect.null) { $0.union($1.bounds) }
                catalogID = id
            }
            self.paper = paper
            let ink = MapInks(paper: paper)
            #if os(iOS)
            overview = plate.image(paper: paper)?.cgImage
            #else
            overview = plate.worldImage(ink)
            #endif
            palette = TilePalette(sea: ink.sea.cgColor, land: ink.land.cgColor, border: ink.border.cgColor)
            terrain.backgroundColor = ink.sea.cgColor
            for copy in overviewCopies.values { copy.contents = overview }
        }

        let frame = CGRect(origin: .zero, size: view.size)
        if terrain.frame != frame {
            terrain.frame = frame
            cityBorders.frame = frame
        }
        let origin = view.screen(.zero)
        let camera = CGAffineTransform(a: view.scale, b: 0, c: 0, d: view.scale, tx: origin.x, ty: origin.y)
        terrainMap.setAffineTransform(camera)
        bordersMap.setAffineTransform(camera)
        if let copies = view.copies(of: plate.world) {
            for (i, layer) in overviewCopies where !copies.contains(i) {
                layer.removeFromSuperlayer()
                overviewCopies.removeValue(forKey: i)
            }
            for i in copies where overviewCopies[i] == nil {
                let layer = CALayer()
                layer.frame = plate.world.offsetBy(dx: CGFloat(i) * 360, dy: 0)
                layer.contents = overview
                // Every longitude copy shares the same decoded plate.
                layer.minificationFilter = .trilinear
                overviews.addSublayer(layer)
                overviewCopies[i] = layer
            }
        }

        if reduced && !self.reduced {
            retiring?.remove()
            retiring = nil
            displayed?.finishTransitions()
        }
        self.reduced = reduced
        // Opacity tracks the camera in either direction, without a delayed
        // animation catching up to the fingers when they reverse direction.
        cityBorders.opacity = Self.blend(view.scale, over: 10...14)
        details.opacity = overview == nil ? 1 : Self.blend(view.scale, over: 14...22)
        let next = Coverage(view: view, displayScale: displayScale, hasOverview: overview != nil)
        guard coverage != next else { return }
        coverage = next
        guard let next else {
            discardLevels()
            return
        }
        if target?.resolution != next.resolution {
            target = displayed?.resolution == next.resolution ? displayed : TileLevel(next.resolution)
        }
        if let target { updateTiles(next, in: target) }
    }

    private static func blend(_ scale: CGFloat, over range: ClosedRange<CGFloat>) -> Float {
        let t = min(1, max(0, (scale - range.lowerBound) / (range.upperBound - range.lowerBound)))
        return Float(t * t * (3 - 2 * t))
    }

    #if os(iOS)
    @objc private func trimForMemoryPressure() {
        // Tiles that are on screen stay attached, so a memory warning never blanks the map.
        let visible = Set(target?.tiles.keys.map(\.key) ?? [])
        for (key, image) in cache where !visible.contains(key) {
            cache.removeValue(forKey: key)
            lastUse.removeValue(forKey: key)
            cacheCost -= image.cost
        }
        if let renderer { Task { await renderer.discardPaths() } }
    }

    #endif

    /// Release detail textures when the map is offscreen.
    func suspend() {
        discardLevels()
        cache.removeAll()
        lastUse.removeAll()
        cacheCost = 0
    }

    private func discardLevels() {
        loading?.cancel()
        loading = nil
        remaining.removeAll()
        coverage = nil
        displayed?.remove()
        retiring?.remove()
        displayed = nil
        retiring = nil
        target = nil
    }

    private func updateTiles(_ area: Coverage, in level: TileLevel) {
        var visible: Set<Placement> = []
        for row in area.rows {
            for column in area.columns {
                let placement = Placement(level: area.level, column: column, row: row,
                                          pixels: area.pixels, terrain: area.terrain)
                if area.terrain || placement.key.rect.intersects(cityExtent) {
                    visible.insert(placement)
                }
            }
        }
        for (placement, layers) in level.tiles where !visible.contains(placement) {
            layers.remove()
            level.tiles.removeValue(forKey: placement)
        }

        var needed: Set<TileKey> = []
        for placement in visible {
            let key = placement.key
            let layers: TileLayers
            if let current = level.tiles[placement] {
                layers = current
            } else {
                layers = TileLayers(placement: placement, terrainMap: level.land, bordersMap: level.cities)
                level.tiles[placement] = layers
            }
            if let tile = image(for: key) {
                assign(tile, source: key, to: placement, layers: layers)
            } else {
                // A coarser cached tile keeps its detail on screen while descending into a region.
                var ancestor = key.parent
                while let parent = ancestor {
                    if let tile = image(for: parent) {
                        assign(tile, source: parent, to: placement, layers: layers)
                        break
                    }
                    ancestor = parent.parent
                }
                needed.insert(key)
            }
        }
        let midX = CGFloat(area.columns.lowerBound + area.columns.upperBound) * 0.5
        let midY = CGFloat(area.rows.lowerBound + area.rows.upperBound) * 0.5
        func distance(_ key: TileKey) -> CGFloat {
            let n = CGFloat(1 << key.level)
            let dx = abs((CGFloat(key.column) - midX).truncatingRemainder(dividingBy: n))
            return min(dx, n - dx) + abs(CGFloat(key.row) - midY)
        }
        remaining = needed.sorted { distance($0) < distance($1) }
        if remaining.isEmpty { present(level) }
        startLoading()
    }

    // A level change is a single dissolve. Both grids stay in projected
    // coordinates, so even the outgoing one follows a moving camera.
    private func present(_ level: TileLevel) {
        guard displayed !== level else { return }
        retiring?.remove()
        retiring = nil
        let previous = displayed
        displayed = level
        details.addSublayer(level.land)
        bordersMap.addSublayer(level.cities)
        guard !reduced else { previous?.remove(); return }

        CATransaction.begin()
        if let previous {
            retiring = previous
            CATransaction.setCompletionBlock { [weak self, weak previous] in
                Task { @MainActor in
                    guard let self, let previous, self.retiring === previous else { return }
                    previous.remove()
                    self.retiring = nil
                }
            }
            // Land tiles are opaque, so keep the old land beneath the new
            // one. Transparent strokes need a complementary fade instead.
            previous.cities.opacity = 0
            previous.cities.add(Self.fade(from: 1, to: 0), forKey: "atlas.level")
        }
        for layer in [level.land, level.cities] {
            layer.add(Self.fade(from: 0, to: 1), forKey: "atlas.level")
        }
        CATransaction.commit()
    }

    private static func fade(from start: Float, to end: Float) -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = start
        fade.toValue = end
        fade.duration = 0.18
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return fade
    }

    private func image(for key: TileKey) -> TileImage? {
        guard let image = cache[key] else { return nil }
        sequence += 1
        lastUse[key] = sequence
        return image
    }

    private func startLoading() {
        guard loading == nil, !remaining.isEmpty, let renderer, let palette else { return }
        loading = Task { [weak self] in
            while !Task.isCancelled, let key = self?.remaining.first {
                self?.remaining.removeFirst()
                if self?.cache[key] != nil { continue }
                guard let tile = await renderer.render(key, palette: palette), !Task.isCancelled else { continue }
                self?.receive(tile, for: key)
            }
            // The last request may already have been cached during a pan.
            // Commit the new grid even when that request required no render.
            if !Task.isCancelled {
                self?.loading = nil
                if let target = self?.target {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    self?.present(target)
                    CATransaction.commit()
                }
            }
        }
    }

    private func receive(_ tile: TileImage, for key: TileKey) {
        cache[key] = tile
        cacheCost += tile.cost
        sequence += 1
        lastUse[key] = sequence
        // Layers retain currently visible images. Evict their cache entry last.
        guard let target else { return }
        let onScreen = Set(target.tiles.keys.map(\.key))
        while cacheCost > costLimit || cache.count > 350 {
            guard let victim = lastUse.filter({ !onScreen.contains($0.key) }).min(by: { $0.value < $1.value })?.key,
                  let evicted = cache.removeValue(forKey: victim) else { break }
            lastUse.removeValue(forKey: victim)
            cacheCost -= evicted.cost
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (placement, layers) in target.tiles where placement.key == key {
            if displayed === target && !reduced {
                layers.dissolve()
            }
            assign(tile, source: key, to: placement, layers: layers)
        }
        CATransaction.commit()
    }

    private func assign(_ tile: TileImage, source: TileKey, to placement: Placement, layers: TileLayers) {
        guard layers.source != source else { return }
        let dest = placement.key.rect, src = source.rect
        // Each texture has a pixel of bleed, so bilinear filtering can sample both sides of a tile edge.
        let fraction = CGRect(x: (dest.minX - src.minX) / src.width, y: (dest.minY - src.minY) / src.height,
                              width: dest.width / src.width, height: dest.height / src.height)
        let total = CGFloat(source.pixels + 2)
        let uv = CGRect(x: (1 + fraction.minX * CGFloat(source.pixels)) / total,
                        y: (1 + fraction.minY * CGFloat(source.pixels)) / total,
                        width: fraction.width * CGFloat(source.pixels) / total,
                        height: fraction.height * CGFloat(source.pixels) / total)
        layers.land?.contents = tile.land
        layers.land?.contentsRect = uv
        layers.land?.backgroundColor = tile.land == nil ? palette?.sea : nil
        layers.cities.contents = tile.cities
        layers.cities.contentsRect = uv
        layers.source = source
    }

    private struct Coverage: Equatable {
        let level, pixels: Int
        let columns, rows: ClosedRange<Int>
        let terrain: Bool
        var resolution: Resolution { Resolution(level: level, pixels: pixels, terrain: terrain) }

        init?(view: MapViewport, displayScale: CGFloat, hasOverview: Bool) {
            // Warm each set just before its visible blend range.
            guard view.scale >= 9.5 || !hasOverview else { return nil }
            terrain = view.scale >= 13.5 || !hasOverview
            level = max(0, min(15, Int(log2(360 * view.scale / 256).rounded())))
            pixels = 256 * max(1, min(3, Int(displayScale.rounded())))
            let side = 360 / CGFloat(1 << level)
            let rect = view.extent
            let lastRow = Int(ceil((2 * AtlasProjection.polarY) / side)) - 1
            let first = max(0, min(lastRow, Int(floor((rect.minY + AtlasProjection.polarY) / side))))
            let last = max(first, min(lastRow, Int(floor((rect.maxY + AtlasProjection.polarY) / side))))
            rows = first...last
            columns = Int(floor((rect.minX + 180) / side))...Int(floor((rect.maxX + 180) / side))
        }
    }

    private struct Resolution: Equatable {
        let level, pixels: Int
        let terrain: Bool
    }

    @MainActor
    private final class TileLevel {
        let resolution: Resolution
        let land = CALayer()
        let cities = CALayer()
        var tiles: [Placement: TileLayers] = [:]

        init(_ resolution: Resolution) {
            self.resolution = resolution
        }

        func finishTransitions() {
            land.removeAnimation(forKey: "atlas.level")
            cities.removeAnimation(forKey: "atlas.level")
            for tile in tiles.values {
                tile.land?.removeAnimation(forKey: "atlas.tile")
                tile.cities.removeAnimation(forKey: "atlas.tile")
            }
        }

        func remove() {
            land.removeFromSuperlayer()
            cities.removeFromSuperlayer()
        }
    }

    private final class TileLayers {
        let land: CALayer?
        let cities = CALayer()
        var source: TileKey?

        init(placement: Placement, terrainMap: CALayer, bordersMap: CALayer) {
            let frame = placement.rect
            if placement.terrain {
                let tile = CALayer()
                tile.frame = frame
                terrainMap.addSublayer(tile)
                land = tile
            } else {
                land = nil
            }
            cities.frame = frame
            bordersMap.addSublayer(cities)
        }

        func remove() {
            land?.removeFromSuperlayer()
            cities.removeFromSuperlayer()
        }

        func dissolve() {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.14
            transition.timingFunction = CAMediaTimingFunction(name: .easeOut)
            land?.add(transition, forKey: "atlas.tile")
            cities.add(transition, forKey: "atlas.tile")
        }
    }
}

private struct Placement: Hashable {
    let level, column, row, pixels: Int
    let terrain: Bool
    var key: TileKey {
        let n = 1 << level
        return TileKey(level: level, column: ((column % n) + n) % n, row: row, pixels: pixels, terrain: terrain)
    }
    var rect: CGRect {
        let side = 360 / CGFloat(1 << level)
        return CGRect(x: -180 + CGFloat(column) * side, y: -AtlasProjection.polarY + CGFloat(row) * side,
                      width: side, height: side)
    }
}

private struct TileKey: Sendable, Hashable {
    let level, column, row, pixels: Int
    let terrain: Bool
    var rect: CGRect { Placement(level: level, column: column, row: row, pixels: pixels, terrain: terrain).rect }
    var parent: Self? {
        level > 0 ? Self(level: level - 1, column: column / 2, row: row / 2, pixels: pixels, terrain: terrain) : nil
    }
}

private struct TilePalette: Sendable {
    let sea, land, border: CGColor
}

private struct TileImage: Sendable {
    let land, cities: CGImage?
    var cost: Int {
        [land, cities].compactMap { $0 }.reduce(0) { $0 + $1.bytesPerRow * $1.height }
    }
}

/// All path construction and antialiased rasterization for static detail happen on a serial actor.
/// Neither the gesture handler nor the display link waits for a tile.
private actor MapTileRenderer {
    private enum RenderError: Error { case bitmapAllocation }
    let countries, cities: [MapPlate.Feature]
    #if os(iOS)
    private let paths = NSCache<NSString, CGPath>()
    #endif
    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    init(countries: [MapPlate.Feature], cities: [MapPlate.Feature]) {
        self.countries = countries
        self.cities = cities
        #if os(iOS)
        paths.totalCostLimit = 20 * 1024 * 1024
        #endif
    }

    #if os(iOS)
    func discardPaths() { paths.removeAllObjects() }
    #endif

    func render(_ key: TileKey, palette: TilePalette) -> TileImage? {
        let rect = key.rect, scale = CGFloat(key.pixels) / rect.width
        let visible = rect.insetBy(dx: -3 / scale, dy: -3 / scale)
        do {
            let cities = try draw(cities, clip: visible, rect: rect, key: key, fill: nil, palette: palette)
            try Task.checkCancellation()
            let land = key.terrain ? try draw(countries, clip: visible, rect: rect, key: key, fill: palette.land, palette: palette) : nil
            try Task.checkCancellation()
            return TileImage(land: land?.makeImage(), cities: cities?.makeImage())
        } catch {
            // A failed allocation leaves the overview or cached parent visible.
            return nil
        }
    }

    private func draw(_ features: [MapPlate.Feature], clip: CGRect, rect: CGRect, key: TileKey,
                      fill: CGColor?, palette: TilePalette) throws -> CGContext? {
        let scale = CGFloat(key.pixels) / rect.width
        let side = key.pixels + 2
        var context: CGContext?
        for feature in features {
            try Task.checkCancellation()
            if feature.region.kind == .prefecture && !feature.bounds.intersects(clip) { continue }
            for (index, bounds) in feature.parts.enumerated() where bounds.intersects(clip) {
                if context == nil {
                    guard let cg = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                             bytesPerRow: 0, space: space,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw RenderError.bitmapAllocation }
                    if fill != nil {
                        cg.setFillColor(palette.sea)
                        cg.fill(CGRect(x: 0, y: 0, width: side, height: side))
                    } else {
                        cg.clear(CGRect(x: 0, y: 0, width: side, height: side))
                    }
                    cg.translateBy(x: 1, y: CGFloat(side - 1))
                    cg.scaleBy(x: scale, y: -scale)
                    cg.translateBy(x: -rect.minX, y: -rect.minY)
                    cg.setLineJoin(.round)
                    cg.setStrokeColor(palette.border)
                    cg.setLineWidth((fill == nil ? 0.62 : 0.70) * rect.width / 256)
                    if let fill { cg.setFillColor(fill) }
                    context = cg
                }
                #if os(iOS)
                let identifier = (feature.region.id + "/" + String(index)) as NSString
                let path: CGPath
                if let cached = paths.object(forKey: identifier) {
                    path = cached
                } else {
                    let geometry = feature.region.polygons[index]
                    path = MapPlate.projectedPath(geometry)
                    paths.setObject(path, forKey: identifier, cost: geometry.rings.reduce(0) { $0 + $1.count * 28 })
                }
                #else
                let path = feature.fine[index].path
                #endif
                context?.addPath(path)
                context?.drawPath(using: fill == nil ? .stroke : .eoFillStroke)
            }
        }
        return context
    }
}
