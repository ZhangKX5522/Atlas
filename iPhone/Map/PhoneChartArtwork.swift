import UIKit

struct PhoneChartRoute {
    let drawing: AtlasRouteDrawing
    let lines: [CGPath]
    private let distances: [[CGFloat]]

    init(_ route: AtlasRoute) {
        let drawing = AtlasRouteDrawing(route)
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

@MainActor
enum PhoneChartArtwork {
    /// A feathered ink wash follows the actual lettering, with no edge at the tab bar or the note.
    /// The outer falloff retains the relief under the home indicator and the surrounding page.
    static func annotationWash(in ctx: CGContext, bounds: CGRect, note: CGRect, ink: PhoneChartInk, strong: Bool) {
        guard !note.isEmpty, note.intersects(bounds) else { return }
        let shade = ink.paper ? UIColor(red: 0.978, green: 0.963, blue: 0.915, alpha: 1) :
                                UIColor(red: 0.048, green: 0.106, blue: 0.146, alpha: 1)
        let colors = [shade.withAlphaComponent(strong ? 0.97 : 0.89).cgColor,
                      shade.withAlphaComponent(strong ? 0.95 : 0.83).cgColor,
                      shade.withAlphaComponent(strong ? 0.50 : 0.41).cgColor,
                      shade.withAlphaComponent(0).cgColor]
        let rx = note.width + 94, ry = note.height + 72
        // Keep the farthest glyph inside the readable part of the wash, including at accessibility sizes.
        let corner = hypot(0.55 * note.width / rx, (0.5 * note.height + 3) / ry)
        let shoulder = max(0.48, min(0.77, corner + 0.015))
        let stops: [CGFloat] = [0, shoulder, shoulder + (1 - shoulder) * 0.48, 1]
        guard let wash = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                    colors: colors as CFArray, locations: stops) else { return }
        ctx.saveGState()
        ctx.translateBy(x: note.midX - note.width * 0.05, y: note.midY + 3)
        ctx.scaleBy(x: rx, y: ry)
        ctx.drawRadialGradient(wash, startCenter: .zero, startRadius: 0,
                              endCenter: .zero, endRadius: 1, options: [])
        ctx.restoreGState()
    }

    static func grid(in ctx: CGContext, view: MapViewport, ink: PhoneChartInk) {
        let clip = view.chartBounds
        ctx.setStrokeColor(ink.seaLabel.withAlphaComponent(0.17).cgColor)
        ctx.setLineWidth(0.55)
        gridLines(in: view) { x in
            ctx.move(to: CGPoint(x: x, y: clip.minY))
            ctx.addLine(to: CGPoint(x: x, y: clip.maxY))
        } horizontal: { y in
            ctx.move(to: CGPoint(x: clip.minX, y: y))
            ctx.addLine(to: CGPoint(x: clip.maxX, y: y))
        }
        ctx.strokePath()
    }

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

    static func route(_ chart: PhoneChartRoute, in ctx: CGContext, view: MapViewport, ink: PhoneChartInk,
                      active: (leg: Int, fraction: Double)?, dim: Bool, time: Double) {
        let drawing = chart.drawing
        let tone = ink.route(drawing.route.id)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(dim ? 0.26 : 1)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        for (i, leg) in drawing.legs.enumerated() {
            if let active, i > active.leg { break }
            guard let copies = view.copies(of: leg.bounds.insetBy(dx: -1, dy: -1)) else { continue }
            let path: CGPath
            if let active, active.leg == i, active.fraction < 1 {
                let partial = CGMutablePath()
                let count = Int(Double(leg.points.count - 1) * active.fraction)
                partial.addLines(between: Array(leg.points.prefix(count + 1)))
                partial.addLine(to: leg.point(at: active.fraction))
                path = partial
            } else {
                path = chart.lines[i]
            }
            for copy in copies {
                ctx.saveGState()
                ctx.translateBy(x: view.size.width/2, y: view.size.height/2)
                ctx.scaleBy(x: view.scale, y: view.scale)
                ctx.translateBy(x: Double(copy)*360 - view.camera.center.x, y: -view.camera.center.y)
                ctx.addPath(path)
                ctx.setLineWidth((active == nil ? 3.4 : 4.8) / view.scale)
                ctx.setStrokeColor(ink.sea.withAlphaComponent(0.88).cgColor)
                ctx.strokePath()
                ctx.addPath(path)
                ctx.setLineWidth((active == nil ? 1.5 : 2.2) / view.scale)
                ctx.setStrokeColor(tone.cgColor)
                ctx.strokePath()
                ctx.restoreGState()
            }
        }
        for (i, stop) in drawing.route.stops.enumerated() {
            if let active, i > active.leg + 1 { break }
            let p = view.nearestScreen(AtlasProjection.project(stop.coordinate))
            guard view.chartBounds.contains(p) else { continue }
            let box = CGRect(x: p.x-3.25, y: p.y-3.25, width: 6.5, height: 6.5)
            ctx.setFillColor(ink.sea.cgColor)
            ctx.setStrokeColor(tone.cgColor)
            ctx.setLineWidth(1.35)
            ctx.fillEllipse(in: box)
            ctx.strokeEllipse(in: box)
        }
        if let active {
            let p = view.nearestScreen(drawing.legs[active.leg].point(at: active.fraction))
            let r = 8 + 2 * (1 + sin(time * 4))
            ctx.setFillColor(tone.withAlphaComponent(0.22).cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x-r, y: p.y-r, width: r*2, height: r*2))
            ctx.setFillColor(tone.cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x-3.5, y: p.y-3.5, width: 7, height: 7))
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

    static func labels(in ctx: CGContext, view: MapViewport, plate: PhoneChartPlate, ink: PhoneChartInk,
                       visited: Set<String>, priority: [AtlasRouteStop], obstacles: [CGRect], fontScale: CGFloat,
                       prefectureLabels: Bool = false) {
        var taken = obstacles.map { $0.insetBy(dx: -6, dy: -5) }
        let safe = view.chartBounds.insetBy(dx: 6, dy: 6)
        var named: Set<AtlasRouteStop> = []
        func label(_ name: String, at p: CGPoint, font: UIFont, color: UIColor, badge: Bool = false) {
            guard safe.contains(p) else { return }
            let style = NSMutableParagraphStyle()
            style.alignment = .center
            style.lineBreakMode = .byTruncatingTail
            let attr: [NSAttributedString.Key: Any] = [.font:font, .foregroundColor:color, .paragraphStyle:style]
            let measured = (name as NSString).size(withAttributes: attr)
            let size = CGSize(width: min(ceil(measured.width), view.size.width * 0.48) + (badge ? 15 : 2),
                              height: ceil(font.lineHeight) + (badge ? 5 : 1))
            if let box = labelBox(at: p, size: size, badge: badge, safe: safe, taken: taken) {
                if badge {
                    let edge = CGPoint(x: min(box.maxX, max(box.minX, p.x)), y: min(box.maxY, max(box.minY, p.y)))
                    ctx.setLineWidth(0.8)
                    ctx.setStrokeColor(ink.text.withAlphaComponent(0.68).cgColor)
                    ctx.move(to: p); ctx.addLine(to: edge); ctx.strokePath()
                    ctx.setFillColor(ink.sea.withAlphaComponent(0.96).cgColor)
                    ctx.addPath(CGPath(roundedRect: box, cornerWidth: 6, cornerHeight: 6, transform: nil))
                    ctx.drawPath(using: .fillStroke)
                    ctx.setFillColor(ink.text.cgColor)
                    ctx.fillEllipse(in: CGRect(x: p.x-1.8, y: p.y-1.8, width: 3.6, height: 3.6))
                }
                (name as NSString).draw(in: box.insetBy(dx: badge ? 5 : 0, dy: badge ? 2 : 0), withAttributes: attr)
                taken.append(box.insetBy(dx: -4, dy: -3))
            }
        }
        let ui = UIFont.systemFont(ofSize: 12 * fontScale, weight: .semibold)
        for stop in priority where named.insert(stop).inserted {
            label(stop.name, at: view.nearestScreen(AtlasProjection.project(stop.coordinate)), font: ui, color: ink.text, badge: true)
        }
        if view.scale < 9 {
            for (title,lon,lat,ocean) in worldLabels {
                let p = view.nearestScreen(AtlasProjection.project(GeoPoint(longitude: lon, latitude: lat)))
                let font = ocean ? UIFont(name: "Georgia-Italic", size: 12 * fontScale) ?? ui : UIFont.systemFont(ofSize: 10 * fontScale, weight: .semibold)
                label(title, at: p, font: font, color: ocean ? ink.seaLabel : ink.landLabel)
            }
        } else {
            let font = UIFont.systemFont(ofSize: 11 * fontScale, weight: .medium)
            let includeCities = prefectureLabels || view.scale > 35
            for feature in (includeCities ? plate.cities + plate.countries : plate.countries) {
                guard feature.bounds.width * view.scale >= 32 else { continue }
                if feature.region.id == "CHN" && includeCities { continue }
                let p = view.nearestScreen(AtlasProjection.project(feature.region.center))
                label(feature.region.name, at: p, font: font, color: visited.contains(feature.region.id) ? .black : ink.landLabel)
            }
        }
    }
}
