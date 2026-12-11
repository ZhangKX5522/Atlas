import AppKit

@MainActor
enum MapMarginalia {
    static func text(_ value: String, at point: CGPoint, font: NSFont, color: NSColor,
                     tracking: Double = 0, centered: Bool = true) -> CGRect {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: tracking]
        if value.contains("\n") {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            attributes[.paragraphStyle] = paragraph
        }
        let label = NSAttributedString(string: value, attributes: attributes)
        let size = label.size()
        let rect = CGRect(x: centered ? point.x - size.width / 2 : point.x, y: point.y - size.height / 2,
                          width: size.width + 1, height: size.height + 1)
        label.draw(in: rect)
        return rect
    }

    static func line(_ start: CGPoint, _ end: CGPoint, color: NSColor, width: Double, in ctx: CGContext) {
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.move(to: start)
        ctx.addLine(to: end)
        ctx.strokePath()
    }

    static func grid(_ ctx: CGContext, _ view: MapViewport, _ inks: MapInks, lettering: inout MapLettering) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        lettering.clipGrid(in: ctx, chart: view.chartBounds)
        func coordinate(_ value: String, at point: CGPoint, font: NSFont, color: NSColor) {
            let size = value.size(withAttributes: [.font: font])
            if let box = lettering.reserve(size, centers: [point]) {
                _ = text(value, at: CGPoint(x: box.midX, y: box.midY), font: font, color: color)
            }
        }
        let candidate = 55 / view.scale
        let steps: [Double] = [0.05,0.1,0.25,0.5,1,2,5,10,15,30,45,60]
        let step = steps.first { $0 >= candidate } ?? 90
        let extent = view.extent
        let edgeFont = NSFont.monospacedSystemFont(ofSize: 8 * lettering.textScale, weight: .regular)
        let gridInk = inks.latitude.withAlphaComponent(inks.paper ? 0.18 : 0.17)
        let textInk = inks.text.withAlphaComponent(0.60)
        func angleText(_ value: Double, lon: Bool) -> String {
            let normalized = lon ? AtlasProjection.normalizedLongitude(value) : value
            let magnitude = abs(normalized)
            let digits: Int = step >= 1 ? 0 : (step < 0.1 || step == 0.25 ? 2 : 1)
            let suffix = magnitude < 0.00001 || abs(magnitude - 180) < 0.00001 ? "" :
                (lon ? (normalized < 0 ? "W" : "E") : (normalized < 0 ? "S" : "N"))
            return String(format: "%.*f°%@", digits, magnitude, suffix)
        }
        for longitude in stride(from: ceil(extent.minX / step) * step, through: extent.maxX, by: step) {
            let x = view.screen(CGPoint(x: longitude, y: 0)).x
            line(CGPoint(x: x, y: 0), CGPoint(x: x, y: view.size.height), color: gridInk, width: 0.55, in: ctx)
            if x > 38 && x < view.size.width - 65 {
                line(CGPoint(x: x, y: view.chartBounds.minY), CGPoint(x: x, y: view.chartBounds.minY + 5), color: textInk, width: 0.65, in: ctx)
                coordinate(angleText(longitude, lon: true), at: CGPoint(x: x, y: view.chartBounds.minY + 13), font: edgeFont, color: textInk)
            }
        }
        let topLatitude = AtlasProjection.unproject(CGPoint(x: 0, y: max(-AtlasProjection.polarY, min(AtlasProjection.polarY, extent.minY))))?.latitude ?? 90
        let bottomLatitude = AtlasProjection.unproject(CGPoint(x: 0, y: max(-AtlasProjection.polarY, min(AtlasProjection.polarY, extent.maxY))))?.latitude ?? -90
        for latitude in stride(from: ceil((bottomLatitude - 0.0000005) / step) * step, through: topLatitude, by: step) {
            let y = view.screen(CGPoint(x: 0, y: -AtlasProjection.northing(latitude))).y
            let isEquator = abs(latitude) < 0.000001
            line(CGPoint(x: 0, y: y), CGPoint(x: view.size.width, y: y),
                 color: isEquator ? inks.latitude.withAlphaComponent(0.34) : gridInk, width: 0.55, in: ctx)
            if y > 33 && y < view.size.height - 63 {
                line(CGPoint(x: view.chartBounds.minX, y: y), CGPoint(x: view.chartBounds.minX + 5, y: y), color: textInk, width: 0.65, in: ctx)
                coordinate(angleText(latitude, lon: false), at: CGPoint(x: view.chartBounds.minX + 22, y: y - 7),
                           font: edgeFont, color: textInk)
            }
        }
    }

    static func compass(_ ctx: CGContext, _ view: MapViewport, _ inks: MapInks) {
        let x = view.size.width - 40
        let y = view.size.height - 40
        let color = inks.text.withAlphaComponent(0.87)
        _ = text("N", at: CGPoint(x: x, y: y - 22), font: .systemFont(ofSize: 9, weight: .medium), color: color)
        line(CGPoint(x: x - 12, y: y), CGPoint(x: x + 12, y: y),
             color: color.withAlphaComponent(0.64), width: 0.65, in: ctx)
        let points = [CGPoint(x: x, y: y - 15), CGPoint(x: x + 3.4, y: y),
                      CGPoint(x: x, y: y + 14), CGPoint(x: x - 3.4, y: y)]
        ctx.setLineWidth(0.8)
        ctx.setStrokeColor(color.cgColor)
        ctx.addLines(between: points)
        ctx.closePath()
        ctx.strokePath()
        ctx.setFillColor(color.cgColor)
        ctx.addLines(between: [points[0], points[3], points[2]])
        ctx.closePath()
        ctx.fillPath()
    }

    static func scale(_ ctx: CGContext, _ view: MapViewport, _ inks: MapInks, visited: Bool, hatching: Bool) {
        let latitude = AtlasProjection.unproject(view.camera.center)?.latitude ?? 0
        let kmPerPoint = 111.3195 * max(0.00001, abs(cos(latitude * .pi / 180))) / view.scale
        let maxLength = kmPerPoint * 73
        let unit = pow(10, floor(log10(maxLength)))
        let factor = maxLength / unit
        let distance = (factor >= 5 ? 5.0 : factor >= 2 ? 2.0 : 1.0) * unit
        let width = distance / kmPerPoint
        let x = CGFloat(24), y = view.size.height - 24
        let ink = inks.text
        let font = NSFont.monospacedSystemFont(ofSize: 9, weight: .medium)
        let label = distance >= 1 ? String(format: "%.0f km", distance) : String(format: "%.0f m", distance * 1000)
        let right = x + width + 7 + label.size(withAttributes: [.font: font]).width
        let footerWidth = right - x + (visited ? 88 : 14)
        // Feather the legend into the chart, keeping its type legible on land
        // and at sea without placing a second control under the map note.
        let colors = [inks.ocean.withAlphaComponent(0.97).cgColor, inks.ocean.withAlphaComponent(0.91).cgColor,
                      inks.ocean.withAlphaComponent(0).cgColor]
        if let wash = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                 colors: colors as CFArray, locations: [0, 0.64, 1]) {
            ctx.saveGState()
            ctx.translateBy(x: x + footerWidth * 0.47, y: y - 2)
            ctx.scaleBy(x: footerWidth * 0.82 + 12, y: 35)
            ctx.drawRadialGradient(wash, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: 1, options: [])
            ctx.restoreGState()
        }
        _ = text(label, at: CGPoint(x: x + width + 7, y: y - 2), font: font, color: ink, centered: false)
        line(CGPoint(x: x, y: y), CGPoint(x: x + width, y: y), color: ink, width: 1, in: ctx)
        for at in [x,x + width] {
            line(CGPoint(x: at, y: y - 4), CGPoint(x: at, y: y), color: ink, width: 1, in: ctx)
        }
        if visited {
            line(CGPoint(x: right+9, y: y-7), CGPoint(x: right+9, y: y+3),
                 color: ink.withAlphaComponent(0.3), width: 1, in: ctx)
            let sample = CGRect(x: right+17, y: y-7, width: 13, height: 9)
            ctx.setFillColor(inks.visited.cgColor)
            ctx.setStrokeColor(inks.visitEdge.cgColor)
            ctx.setLineWidth(0.75)
            let shape = CGPath(roundedRect: sample, cornerWidth: 2, cornerHeight: 2, transform: nil)
            ctx.addPath(shape); ctx.drawPath(using: .fillStroke)
            if hatching {
                ctx.saveGState()
                ctx.addPath(shape); ctx.clip()
                for offset in [1, 7, 13] {
                    line(CGPoint(x: sample.minX + CGFloat(offset) - 3, y: sample.maxY),
                         CGPoint(x: sample.minX + CGFloat(offset) + 4, y: sample.minY),
                         color: inks.landText, width: 1, in: ctx)
                }
                ctx.restoreGState()
            }
            _ = text("已到访", at: CGPoint(x: sample.maxX + 6, y: y-2), font: .systemFont(ofSize: 10, weight: .medium),
                     color: ink, centered: false)
        }
    }

    static func hover(_ name: String, in box: CGRect, inks: MapInks, context ctx: CGContext) {
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        ctx.setFillColor(inks.ocean.withAlphaComponent(0.94).cgColor)
        ctx.setStrokeColor(inks.text.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(0.65)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.drawPath(using: .fillStroke)
        _ = text(name, at: CGPoint(x: box.midX,y: box.midY), font: font, color: inks.text)
    }

    static func destination(_ stop: AtlasRouteStop, in ctx: CGContext, view: MapViewport,
                            inks: MapInks, lettering: inout MapLettering) {
        let p = view.nearestScreen(AtlasProjection.project(stop.coordinate))
        guard view.chartBounds.contains(p) else { return }
        let font = NSFont.systemFont(ofSize: 11.5 * lettering.textScale, weight: .semibold)
        let name = stop.name as NSString
        let size = CGSize(width: min(name.size(withAttributes: [.font: font]).width, view.size.width * 0.42) + 14,
                          height: ceil(font.ascender - font.descender) + 7)
        let centers = [CGPoint(x: p.x, y: p.y - size.height / 2 - 9), CGPoint(x: p.x, y: p.y + size.height / 2 + 9),
                       CGPoint(x: p.x + size.width / 2 + 9, y: p.y), CGPoint(x: p.x - size.width / 2 - 9, y: p.y)]
        guard let box = lettering.reserveDestination(stop.name, at: p, size: size, centers: centers) else { return }
        let edge = CGPoint(x: min(box.maxX, max(box.minX, p.x)), y: min(box.maxY, max(box.minY, p.y)))
        line(p, edge, color: inks.text.withAlphaComponent(0.75), width: 1, in: ctx)
        ctx.setFillColor(inks.text.cgColor)
        ctx.fillEllipse(in: CGRect(x: p.x - 1.5, y: p.y - 1.5, width: 3, height: 3))
        ctx.setFillColor(inks.ocean.withAlphaComponent(0.95).cgColor)
        ctx.setStrokeColor(inks.text.withAlphaComponent(0.30).cgColor)
        ctx.setLineWidth(0.7)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 6, cornerHeight: 6, transform: nil))
        ctx.drawPath(using: .fillStroke)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        name.draw(in: box.insetBy(dx: 5, dy: 2), withAttributes: [.font: font, .foregroundColor: inks.text, .paragraphStyle: style])
    }

    struct GeographicLabel {
        let text: String, lon: Double, lat: Double
        let isOcean: Bool
        init(_ text: String, _ lon: Double, _ lat: Double, ocean: Bool = false) {
            self.text = text; self.lon = lon; self.lat = lat; self.isOcean = ocean
        }
    }

    static let worldLabels = [
        GeographicLabel("NORTH AMERICA",-101,49), GeographicLabel("SOUTH\nAMERICA",-60,-13),
        GeographicLabel("EUROPE",23,54), GeographicLabel("AFRICA",21,8), GeographicLabel("ASIA",86,48),
        GeographicLabel("OCEANIA",137,-24), GeographicLabel("ANTARCTICA",35,-81),
        GeographicLabel("Pacific Ocean",-144,-8,ocean:true), GeographicLabel("Atlantic Ocean",-38,22,ocean:true),
        GeographicLabel("Indian Ocean",72,-23,ocean:true), GeographicLabel("Pacific Ocean",162,9,ocean:true),
        GeographicLabel("Arctic Ocean",74,81,ocean:true), GeographicLabel("Southern Ocean",-24,-57,ocean:true)
    ]

    static func labels(_ plate: MapPlate, _ view: MapViewport, _ inks: MapInks,
                       selected: String?, visited: Set<String>, replaying: Bool, lettering: inout MapLettering) {
        let zoom = view.camera.zoom
        let chart = CGRect(origin: .zero, size: view.size)
        func place(_ value: String, _ p: CGPoint, _ font: NSFont, _ color: NSColor, _ tracking: Double) {
            let size = value.size(withAttributes: [.font: font, .kern: tracking])
            if let box = lettering.reserve(size, centers: [p], padding: 3) {
                _ = text(value, at: CGPoint(x: box.midX, y: box.midY),
                         font: font, color: color, tracking: tracking)
            }
        }
        if let id = selected, let feature = plate.features[id] {
            let p = view.nearestScreen(AtlasProjection.project(feature.region.center))
            let stop = AtlasRouteStop(name: feature.region.name, latitude: feature.region.center.latitude,
                                      longitude: feature.region.center.longitude)
            if chart.contains(p), let ctx = NSGraphicsContext.current?.cgContext {
                destination(stop, in: ctx, view: view, inks: inks, lettering: &lettering)
            }
        }
        if zoom < 3.1 {
            for entry in worldLabels where entry.isOcean || zoom < 1.85 {
                let world = AtlasProjection.project(GeoPoint(longitude: entry.lon, latitude: entry.lat))
                let p = view.nearestScreen(world)
                guard chart.contains(p) else { continue }
                let typeSize = (view.size.width > 750 ? 10 : 8.5) * lettering.textScale
                let font = entry.isOcean ? NSFont(name: "Georgia-Italic", size: typeSize + 1.4) ?? .systemFont(ofSize: typeSize)
                                         : NSFont.systemFont(ofSize: typeSize, weight: .semibold)
                place(entry.text, p, font, entry.isOcean ? inks.oceanText : inks.landText,
                      entry.isOcean ? 0.6 : (view.size.width > 750 ? 2.2 : 1.3))
            }
        }
        if zoom >= 1.85 {
            for feature in plate.labelFeatures(visited: visited) {
                let isPrefecture = feature.region.kind == .prefecture
                let isVisited = visited.contains(feature.region.id)
                guard !isPrefecture || zoom >= 8,
                      feature.primaryBounds.width * view.scale > (replaying && !isVisited ? 58 : 25) else { continue }
                if feature.region.id == selected || (feature.region.id == "CHN" && zoom >= 8) { continue }
                let name = isPrefecture ? feature.region.name : feature.region.englishName
                let point = view.nearestScreen(AtlasProjection.project(feature.region.center))
                guard chart.contains(point) else { continue }
                let font = NSFont.systemFont(ofSize: (isPrefecture ? 10 : 11.5) * lettering.textScale, weight: isVisited ? .semibold : .medium)
                place(name, point, font, isVisited ? inks.visitedText : inks.landText, isPrefecture ? 0.5 : 0.15)
            }
        }
    }
}

@MainActor
enum MapRoutePainter {
    static func draw(_ drawing: AtlasRouteDrawing, in ctx: CGContext, view: MapViewport, inks: MapInks,
                     active: (leg: Int, fraction: Double)?, dimmed: Bool, phase: Double) {
        let tone = inks.routeColor(id: drawing.route.id)
        let opacity = dimmed ? 0.32 : 0.95
        ctx.saveGState()
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        var head: CGPoint?
        for (i, leg) in drawing.legs.enumerated() {
            if let active, i > active.leg { break }
            let fraction = active?.leg == i ? active!.fraction : 1.0
            let end = leg.point(at: fraction)
            if i == active?.leg { head = end }
            guard let offsets = view.copies(of: leg.bounds.insetBy(dx: -1, dy: -1)) else { continue }
            let index = Int(fraction * Double(leg.points.count - 1))
            for offset in offsets {
                let path = CGMutablePath()
                for (j, sample) in leg.points.prefix(index + 1).enumerated() {
                    let point = view.screen(CGPoint(x: sample.x + Double(offset) * 360, y: sample.y))
                    if j == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                path.addLine(to: view.screen(CGPoint(x: end.x + Double(offset) * 360, y: end.y)))
                ctx.setStrokeColor(inks.ocean.withAlphaComponent(opacity * 0.8).cgColor)
                ctx.setLineWidth(active == nil ? 2.9 : 4)
                ctx.addPath(path)
                ctx.strokePath()
                ctx.setStrokeColor(tone.withAlphaComponent(opacity).cgColor)
                ctx.setLineWidth(active == nil ? 1.35 : 1.85)
                ctx.addPath(path)
                ctx.strokePath()
            }
        }
        let chart = CGRect(origin: .zero, size: view.size).insetBy(dx: -10, dy: -10)
        for (i, stop) in drawing.route.stops.enumerated() {
            if let active, i > active.leg + (active.fraction >= 1 ? 1 : 0) { break }
            let point = view.nearestScreen(AtlasProjection.project(stop.coordinate))
            guard chart.contains(point) else { continue }
            let radius = active == nil ? 3.0 : 3.7
            let rect = CGRect(x: point.x - radius, y: point.y - radius, width: radius*2, height: radius*2)
            ctx.setFillColor(inks.ocean.withAlphaComponent(0.95).cgColor)
            ctx.setStrokeColor(tone.withAlphaComponent(opacity).cgColor)
            ctx.setLineWidth(1.3)
            ctx.fillEllipse(in: rect)
            ctx.strokeEllipse(in: rect)
            ctx.setFillColor(tone.withAlphaComponent(opacity).cgColor)
            ctx.fillEllipse(in: rect.insetBy(dx: radius*0.58, dy: radius*0.58))
        }
        if let head {
            let point = view.nearestScreen(head)
            let pulse = 8 + 4 * (0.5 + 0.5 * sin(phase * 5))
            ctx.setFillColor(tone.withAlphaComponent(0.13).cgColor)
            ctx.fillEllipse(in: CGRect(x: point.x - pulse, y: point.y - pulse, width: pulse*2, height: pulse*2))
            ctx.setFillColor(tone.cgColor)
            ctx.fillEllipse(in: CGRect(x: point.x - 3.1, y: point.y - 3.1, width: 6.2, height: 6.2))
        }
        ctx.restoreGState()
    }
}
