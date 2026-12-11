#if os(iOS)
import UIKit
private typealias InkColor = UIColor
private typealias InkFont = UIFont
typealias PhoneChartRoute = MapChartRoute
typealias PhoneMapInkLayer = MapInkLayer
#else
import AppKit
private typealias InkColor = NSColor
private typealias InkFont = NSFont
#endif

struct MapChartRoute {
    let drawing: AtlasRouteDrawing
    let lines: [CGPath]
    private let distances: [[CGFloat]]

    init(_ route: AtlasRoute) {
        self.init(AtlasRouteDrawing(route))
    }

    init(_ drawing: AtlasRouteDrawing) {
        self.drawing = drawing
        // CAShapeLayer trims by projected path length; the camera follows spherical samples.
        distances = drawing.legs.map { leg in
            var cumulative: [CGFloat] = [0]
            for (a, b) in zip(leg.points, leg.points.dropFirst()) {
                cumulative.append(cumulative[cumulative.count - 1] + hypot(b.x - a.x, b.y - a.y))
            }
            return cumulative
        }
        lines = drawing.legs.map { leg in
            let path = CGMutablePath()
            path.addLines(between: leg.points)
            return path
        }
    }

    func strokeEnd(leg: Int, fraction: Double) -> CGFloat {
        let lengths = distances[leg]
        guard let total = lengths.last, total > 0 else { return 1 }
        let index = min(1, max(0, fraction)) * Double(lengths.count - 1)
        let lower = Int(index)
        let end = lengths[min(lower + 1, lengths.count - 1)]
        return (lengths[lower] + (end - lengths[lower]) * (index - Double(lower))) / total
    }
}

enum MapInkLayout {
    static func gridLines(in view: MapViewport, vertical: (CGFloat) -> Void, horizontal: (CGFloat) -> Void) {
        let step = [0.05,0.1,0.25,0.5,1,2,5,10,15,30,45,60,90].first { $0 * view.scale >= 56 } ?? 90
        let extent = view.extent
        for x in stride(from: ceil(extent.minX / step) * step, through: extent.maxX, by: step) {
            vertical(view.screen(CGPoint(x: x, y: 0)).x)
        }
        let north = AtlasProjection.unproject(CGPoint(x: 0, y: max(-AtlasProjection.polarY, extent.minY)))?.latitude ?? 90
        let south = AtlasProjection.unproject(CGPoint(x: 0, y: min(AtlasProjection.polarY, extent.maxY)))?.latitude ?? -90
        for lat in stride(from: ceil(south / step) * step, through: north, by: step) {
            horizontal(view.screen(CGPoint(x: 0, y: -AtlasProjection.northing(lat))).y)
        }
    }

    static let worldLabels: [(String,Double,Double,Bool)] = [
        ("EUROPE",22,53,false), ("ASIA",85,49,false), ("AFRICA",20,6,false),
        ("N. AMERICA",-103,47,false), ("S. AMERICA",-61,-13,false), ("OCEANIA",135,-24,false),
        ("Pacific Ocean",-143,-7,true), ("Atlantic Ocean",-39,22,true), ("Indian Ocean",72,-22,true)]

    static func labelBox(at p: CGPoint, size: CGSize, badge: Bool, safe: CGRect, taken: [CGRect]) -> CGRect? {
        let candidates = badge ? [CGPoint(x: p.x, y: p.y - size.height/2 - 8),
                                  CGPoint(x: p.x, y: p.y + size.height/2 + 8),
                                  CGPoint(x: p.x + size.width/2 + 8, y: p.y),
                                  CGPoint(x: p.x - size.width/2 - 8, y: p.y)] : [p]
        for center in candidates {
            let box = CGRect(x: center.x-size.width/2, y: center.y-size.height/2, width: size.width, height: size.height)
            if safe.contains(box), !taken.contains(where: { $0.intersects(box.insetBy(dx: -4, dy: -3)) }) { return box }
        }
        return nil
    }
}

/// Screen-space type, graticules and journey ink. A camera move updates retained layer
/// positions. The standalone print renderer still draws into its native-resolution context.
@MainActor
final class MapInkLayer: CALayer {
    private let grid = CALayer()
    private let routes = CALayer()
    private let labels = CALayer()
    private var gridLines: [CALayer] = []
    private var journeys: [String: JourneyInk] = [:]
    private let lettering = MapGlyphLayout()

    func update(view: MapViewport, plate: MapPlate, ink: MapInks, visited: Set<String>,
                drawings: [MapChartRoute], playing: String?, progress: (leg: Int, fraction: Double)?,
                time: Double, priority: [AtlasRouteStop], obstacles: [CGRect],
                fontScale: CGFloat, displayScale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if grid.superlayer == nil {
            masksToBounds = true
            for group in [grid, routes, labels] {
                group.anchorPoint = .zero
                addSublayer(group)
            }
        }
        let area = CGRect(origin: .zero, size: view.size)
        frame = area
        for group in [grid, routes, labels] { group.frame = area }
        let tint = ink.seaLabel.withAlphaComponent(0.17).cgColor
        let clip = view.chartBounds
        var count = 0
        func gridLine(_ frame: CGRect) {
            if count == gridLines.count {
                let line = CALayer()
                grid.addSublayer(line)
                gridLines.append(line)
            }
            let line = gridLines[count]
            line.backgroundColor = tint
            line.frame = frame
            line.isHidden = false
            count += 1
        }
        MapInkLayout.gridLines(in: view) { x in
            gridLine(CGRect(x: x - 0.275, y: clip.minY, width: 0.55, height: clip.height))
        } horizontal: { y in
            gridLine(CGRect(x: clip.minX, y: y - 0.275, width: clip.width, height: 0.55))
        }
        for line in gridLines.dropFirst(count) { line.isHidden = true }

        var remaining = Set(journeys.keys)
        for (index, chart) in drawings.enumerated() {
            let id = chart.drawing.route.id
            let journey: JourneyInk
            if let existing = journeys[id] {
                remaining.remove(id)
                journey = existing
            } else {
                journey = JourneyInk()
                journeys[id] = journey
                routes.addSublayer(journey.layer)
            }
            journey.layer.zPosition = CGFloat(index)
            journey.update(chart: chart, view: view, ink: ink, active: playing == id ? progress : nil,
                           dim: playing != nil && playing != id, time: time, displayScale: displayScale)
        }
        for id in remaining { journeys.removeValue(forKey: id)?.layer.removeFromSuperlayer() }
        lettering.update(on: labels, view: view, plate: plate, ink: ink, visited: visited,
                         priority: priority, obstacles: obstacles, fontScale: fontScale, displayScale: displayScale)
    }
}

@MainActor
private final class JourneyInk {
    struct Copy: Hashable { let leg, world: Int }

    let layer = CALayer()
    private let track = CALayer()
    private let nodes = CALayer()
    private let pulse = CALayer()
    private let bead = CALayer()
    private var strokes: [Copy: RouteStroke] = [:]
    private var dots: [CALayer] = []
    private var style: Bool?
    private var tone = InkColor.clear

    init() {
        layer.anchorPoint = .zero
        layer.allowsGroupOpacity = false
        for item in [track, nodes, pulse, bead] { layer.addSublayer(item) }
        track.anchorPoint = .zero
        nodes.anchorPoint = .zero
    }

    func update(chart: MapChartRoute, view: MapViewport, ink: MapInks,
                active: (leg: Int, fraction: Double)?, dim: Bool, time: Double, displayScale: CGFloat) {
        let area = CGRect(origin: .zero, size: view.size)
        layer.frame = area
        track.frame = area
        nodes.frame = area
        layer.opacity = dim ? 0.26 : 1
        if style != ink.paper {
            style = ink.paper
            tone = ink.route(chart.drawing.route.id)
            pulse.backgroundColor = tone.withAlphaComponent(0.22).cgColor
            bead.backgroundColor = tone.cgColor
        }

        var remaining = Set(strokes.keys)
        for (i, leg) in chart.drawing.legs.enumerated() {
            if let active, i > active.leg { break }
            guard let copies = view.copies(of: leg.bounds.insetBy(dx: -1, dy: -1)) else { continue }
            let end = active?.leg == i ? chart.strokeEnd(leg: i, fraction: active?.fraction ?? 1) : 1
            for world in copies {
                let key = Copy(leg: i, world: world)
                let stroke: RouteStroke
                if let old = strokes[key] {
                    remaining.remove(key)
                    stroke = old
                } else {
                    stroke = RouteStroke()
                    strokes[key] = stroke
                    track.addSublayer(stroke.layer)
                }
                stroke.update(path: chart.lines[i], view: view, copy: world, end: end, active: active != nil,
                              ink: ink, tone: tone, displayScale: displayScale)
            }
        }
        for key in remaining { strokes.removeValue(forKey: key)?.layer.removeFromSuperlayer() }

        var count = 0
        let clip = view.chartBounds
        for (i, stop) in chart.drawing.route.stops.enumerated() {
            if let active, i > active.leg + 1 { break }
            let point = view.nearestScreen(AtlasProjection.project(stop.coordinate))
            guard clip.contains(point) else { continue }
            if count == dots.count {
                let dot = CALayer()
                dot.bounds.size = CGSize(width: 7.85, height: 7.85)
                dot.cornerRadius = 3.925
                dot.borderWidth = 1.35
                nodes.addSublayer(dot)
                dots.append(dot)
            }
            let dot = dots[count]
            dot.position = point
            dot.backgroundColor = ink.sea.cgColor
            dot.borderColor = tone.cgColor
            dot.isHidden = false
            count += 1
        }
        for dot in dots.dropFirst(count) { dot.isHidden = true }
        pulse.isHidden = active == nil
        bead.isHidden = active == nil
        if let active {
            let point = view.nearestScreen(chart.drawing.legs[active.leg].point(at: active.fraction))
            let radius = 8 + 2 * (1 + sin(time * 4))
            pulse.position = point
            pulse.bounds.size = CGSize(width: 2 * radius, height: 2 * radius)
            pulse.cornerRadius = radius
            bead.position = point
            bead.bounds.size = CGSize(width: 7, height: 7)
            bead.cornerRadius = 3.5
        }
    }
}

@MainActor
private final class RouteStroke {
    let layer = CALayer()
    private let outline = CAShapeLayer()
    private let line = CAShapeLayer()
    private var source: CGPath?
    private var referenceScale: CGFloat = 1
    private var coverage = CGRect.null

    init() {
        layer.anchorPoint = .zero
        layer.masksToBounds = true
        for stroke in [outline, line] {
            stroke.fillColor = nil
            stroke.lineCap = .round
            stroke.lineJoin = .round
            layer.addSublayer(stroke)
        }
    }

    func update(path: CGPath, view: MapViewport, copy: Int, end: CGFloat, active: Bool,
                ink: MapInks, tone: InkColor, displayScale: CGFloat) {
        let offset = CGFloat(copy) * 360
        let extent = view.extent.offsetBy(dx: -offset, dy: 0)
        let ratio = view.scale / referenceScale
        // Reuse the path while the camera moves within this margin. Keep layer bounds small
        // even when following a coast-to-coast flight at street scale.
        if source !== path || !coverage.contains(extent) || !(0.76...1.32).contains(ratio) {
            source = path
            referenceScale = view.scale
            coverage = extent.insetBy(dx: -extent.width * 0.3, dy: -extent.height * 0.3)
            var transform = CGAffineTransform(a: referenceScale, b: 0, c: 0, d: referenceScale,
                                              tx: -coverage.minX * referenceScale, ty: -coverage.minY * referenceScale)
            let geometry = path.copy(using: &transform)
            layer.bounds = CGRect(x: 0, y: 0, width: coverage.width * referenceScale, height: coverage.height * referenceScale)
            for stroke in [outline, line] {
                stroke.frame = layer.bounds
                stroke.path = geometry
            }
        }
        let magnification = view.scale / referenceScale
        layer.setAffineTransform(CGAffineTransform(scaleX: magnification, y: magnification))
        layer.position = view.screen(CGPoint(x: coverage.minX + offset, y: coverage.minY))
        outline.strokeColor = ink.sea.withAlphaComponent(0.88).cgColor
        line.strokeColor = tone.cgColor
        outline.lineWidth = (active ? 4.8 : 3.4) / magnification
        line.lineWidth = (active ? 2.2 : 1.5) / magnification
        for stroke in [outline, line] {
            stroke.contentsScale = displayScale
            stroke.strokeEnd = end
        }
    }
}

@MainActor
private final class MapGlyphLayout {
    private enum Style: Hashable { case stop, country, visited, continent, ocean }
    private struct Key: Hashable { let title: String; let style: Style }
    private struct RegionLabel {
        let feature: MapPlate.Feature
        let center: CGPoint
        init(_ feature: MapPlate.Feature) {
            self.feature = feature
            center = AtlasProjection.project(feature.region.center)
        }
    }
    private weak var source: MapPlate?
    private var countries: [RegionLabel] = []
    private var regional: [RegionLabel] = []
    private var nearby: [RegionLabel] = []
    private var coverage = CGRect.null
    private var showsCities = false

    private var paper: Bool?
    private var fontScale: CGFloat = 0
    private var displayScale: CGFloat = 0
    private var maxWidth: CGFloat = 0
    private var glyphs: [Key: Glyph] = [:]
    private var slots: [LabelSlot] = []

    func update(on layer: CALayer, view: MapViewport, plate: MapPlate, ink: MapInks, visited: Set<String>,
                priority: [AtlasRouteStop], obstacles: [CGRect], fontScale: CGFloat, displayScale: CGFloat) {
        if source !== plate {
            source = plate
            countries = plate.countries.map(RegionLabel.init)
            regional = plate.cities.map(RegionLabel.init) + countries.filter { $0.feature.region.id != "CHN" }
            coverage = .null
        }
        if paper != ink.paper || self.fontScale != fontScale || self.displayScale != displayScale ||
            maxWidth != view.size.width * 0.48 || glyphs.count > 320 {
            paper = ink.paper
            self.fontScale = fontScale
            self.displayScale = displayScale
            maxWidth = view.size.width * 0.48
            glyphs.removeAll(keepingCapacity: true)
        }
        let safe = view.chartBounds.insetBy(dx: 6, dy: 6)
        var taken = obstacles.map { $0.insetBy(dx: -6, dy: -5) }
        var count = 0
        func label(_ name: String, _ point: CGPoint, _ style: Style) {
            guard safe.contains(point) else { return }
            let key = Key(title: name, style: style)
            let glyph: Glyph
            if let cached = glyphs[key] {
                glyph = cached
            } else {
                let font: InkFont
                let color: InkColor
                switch style {
                case .stop: font = .systemFont(ofSize: 12 * fontScale, weight: .semibold); color = ink.text
                case .country, .visited:
                    font = .systemFont(ofSize: 11 * fontScale, weight: .medium)
                    color = style == .visited ? .black : ink.landLabel
                case .continent: font = .systemFont(ofSize: 10 * fontScale, weight: .semibold); color = ink.landLabel
                case .ocean:
                    font = InkFont(name: "Georgia-Italic", size: 12 * fontScale) ?? .systemFont(ofSize: 12 * fontScale, weight: .semibold)
                    color = ink.seaLabel
                }
                glyph = Glyph(name: name, badge: style == .stop, font: font, color: color, ink: ink,
                              widthLimit: maxWidth, scale: displayScale)
                glyphs[key] = glyph
            }
            guard let box = MapInkLayout.labelBox(at: point, size: glyph.size, badge: glyph.badge, safe: safe, taken: taken)
            else { return }
            if slots.count == count {
                let slot = LabelSlot()
                layer.addSublayer(slot.layer)
                slots.append(slot)
            }
            slots[count].show(glyph, box: box, at: point, ink: ink)
            taken.append(box.insetBy(dx: -4, dy: -3))
            count += 1
        }
        var named: Set<AtlasRouteStop> = []
        for stop in priority where named.insert(stop).inserted {
            label(stop.name, view.nearestScreen(AtlasProjection.project(stop.coordinate)), .stop)
        }
        if view.scale < 9 {
            for (name, longitude, latitude, ocean) in MapInkLayout.worldLabels {
                let point = AtlasProjection.project(GeoPoint(longitude: longitude, latitude: latitude))
                label(name, view.nearestScreen(point), ocean ? .ocean : .continent)
            }
        } else {
            let includeCities = view.scale > 35
            let extent = view.extent
            if includeCities != showsCities || !coverage.contains(extent) {
                showsCities = includeCities
                coverage = extent.insetBy(dx: -extent.width * 0.35, dy: -extent.height * 0.35)
                nearby = (includeCities ? regional : countries).filter { candidate in
                    let x = AtlasProjection.nearestLongitude(candidate.center.x, to: coverage.midX)
                    return coverage.contains(CGPoint(x: x, y: candidate.center.y))
                }
            }
            for candidate in nearby where candidate.feature.bounds.width * view.scale >= 32 {
                let region = candidate.feature.region
                label(region.name, view.nearestScreen(candidate.center), visited.contains(region.id) ? .visited : .country)
            }
        }
        for slot in slots.dropFirst(count) { slot.layer.isHidden = true }
    }
}

@MainActor
private final class Glyph {
    let name: NSString
    let size: CGSize
    let badge: Bool
    let ink: MapInks
    let scale: CGFloat
    private let attributes: [NSAttributedString.Key: Any]

    init(name: String, badge: Bool, font: InkFont, color: InkColor, ink: MapInks, widthLimit: CGFloat, scale: CGFloat) {
        self.name = name as NSString
        self.badge = badge
        self.ink = ink
        self.scale = scale
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        attributes = [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
        #if os(iOS)
        let lineHeight = font.lineHeight
        #else
        let lineHeight = max(font.ascender - font.descender + font.leading, self.name.size(withAttributes: attributes).height)
        #endif
        size = CGSize(width: min(ceil(self.name.size(withAttributes: attributes).width), widthLimit) + (badge ? 15 : 2),
                      height: ceil(lineHeight) + (badge ? 5 : 1))
    }

    lazy var bitmap: CGImage? = {
        #if os(iOS)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = scale
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            draw(in: renderer.cgContext)
        }.cgImage
        #else
        return MacMapLayers.bitmap(size: size, scale: scale, draw: draw)
        #endif
    }()

    private func draw(in ctx: CGContext) {
        let box = CGRect(origin: .zero, size: size)
        if badge {
            ctx.setLineWidth(0.8)
            ctx.setFillColor(ink.sea.withAlphaComponent(0.96).cgColor)
            ctx.setStrokeColor(ink.text.withAlphaComponent(0.68).cgColor)
            ctx.addPath(CGPath(roundedRect: box.insetBy(dx: 0.4, dy: 0.4), cornerWidth: 6, cornerHeight: 6, transform: nil))
            ctx.drawPath(using: .fillStroke)
        }
        name.draw(in: box.insetBy(dx: badge ? 5 : 0, dy: badge ? 2 : 0), withAttributes: attributes)
    }
}

@MainActor
private final class LabelSlot {
    let layer = CALayer()
    private let leader = CAShapeLayer()
    private let pin = CALayer()
    private var glyph: Glyph?
    private var lastAnchor: CGPoint?

    init() {
        layer.addSublayer(leader)
        layer.addSublayer(pin)
        leader.lineWidth = 0.8
        leader.fillColor = nil
        pin.bounds.size = CGSize(width: 3.6, height: 3.6)
        pin.cornerRadius = 1.8
    }

    func show(_ glyph: Glyph, box: CGRect, at point: CGPoint, ink: MapInks) {
        layer.isHidden = false
        layer.frame = box
        if self.glyph !== glyph {
            self.glyph = glyph
            lastAnchor = nil
            layer.contentsScale = glyph.scale
            layer.contents = glyph.bitmap
            leader.isHidden = !glyph.badge
            pin.isHidden = !glyph.badge
            leader.strokeColor = ink.text.withAlphaComponent(0.68).cgColor
            leader.contentsScale = glyph.scale
            pin.backgroundColor = ink.text.cgColor
        }
        guard glyph.badge else { return }
        let anchor = CGPoint(x: point.x - box.minX, y: point.y - box.minY)
        if let lastAnchor, hypot(lastAnchor.x - anchor.x, lastAnchor.y - anchor.y) < 0.01 { return }
        lastAnchor = anchor
        let edge = CGPoint(x: min(box.width, max(0, anchor.x)), y: min(box.height, max(0, anchor.y)))
        let path = CGMutablePath()
        path.move(to: anchor)
        path.addLine(to: edge)
        leader.frame = CGRect(origin: .zero, size: box.size)
        leader.path = path
        pin.position = anchor
    }
}
