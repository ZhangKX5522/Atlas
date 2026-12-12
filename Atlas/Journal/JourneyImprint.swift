// Question: Which route do these stops describe?
// Metaphor: a cropped cartographic plate printed inside a field journal.
// Temperature: quiet paper, with pencil lines and inked observations.
// Stage: the real journey is the scene; the viewport follows its unwrapped great-circle trace.
import ImageIO
import SwiftUI

struct JourneyTrace: Sendable {
    enum Style: Sendable { case cover, editor, detail }
    let points: [CGPoint]
    let stops: [CGPoint]
    let bounds: CGRect
    private let stopIndices: [Int]

    init(coordinates: [GeoPoint], style: Style = .detail) {
        guard let first = coordinates.first else {
            points = []; stops = []; bounds = .null; stopIndices = []
            return
        }
        let origin = AtlasProjection.project(first)
        var path = style == .cover ? [] : [origin]
        var nodes = [origin]
        var indices = [0]
        var extent = CGRect(origin: origin, size: .zero)
        for (a, b) in zip(coordinates, coordinates.dropFirst()) {
            if Task.isCancelled { break }
            let reference: Double? = nodes.last.map { Double($0.x) }
            if style == .cover {
                // Covers show the places, reserving the route for the open
                // journal. Skip sampling great circles while scrolling lists.
                var point = AtlasProjection.project(b)
                point.x = AtlasProjection.nearestLongitude(point.x, to: reference ?? point.x)
                nodes.append(point)
                extent = extent.union(CGRect(origin: point, size: .zero))
                continue
            }
            let leg = AtlasRouteLeg(from: a, to: b, previousLongitude: reference)
            // A miniature needs fewer samples than a full-screen route playback.
            let stride = max(1, leg.points.count / 48)
            for i in Swift.stride(from: stride, to: leg.points.count - 1, by: stride) {
                path.append(leg.points[i])
            }
            if let end = leg.points.last {
                path.append(end)
                nodes.append(end)
                indices.append(path.count - 1)
            }
            extent = extent.union(leg.bounds)
        }
        self.points = path
        self.stops = nodes
        self.bounds = extent
        stopIndices = indices
    }

    struct Frame {
        let station: Int
        let pointIndex: Int
        let tip: CGPoint?
        let pulse: Double
    }

    // Give each arrival a short pause. Long journals still finish their
    // introductory trace within nine seconds, independently of frame rate.
    private var legDuration: Double { min(1.4, 8.4 / Double(max(1, stops.count - 1))) }
    var duration: Double { points.isEmpty ? 0 : legDuration * Double(stops.count - 1) + 0.54 }

    func frame(at elapsed: TimeInterval) -> Frame? {
        guard !stops.isEmpty else { return nil }
        if points.isEmpty {
            return Frame(station: stops.count - 1, pointIndex: 0, tip: nil, pulse: 1)
        }
        guard elapsed < duration else {
            return Frame(station: stops.count - 1, pointIndex: points.count - 1, tip: nil, pulse: 1)
        }
        let time = max(0, elapsed)
        let station = min(stops.count - 1, Int(time / legDuration))
        let local = time - Double(station) * legDuration
        let first = stopIndices[station]
        guard station + 1 < stops.count else {
            return Frame(station: station, pointIndex: first, tip: nil, pulse: min(1, local / 0.54))
        }
        let pause = min(0.30, legDuration * 0.24)
        let t = max(0, (local - pause) / (legDuration - pause))
        let eased = t * t * (3 - 2 * t)
        let last = stopIndices[station + 1]
        let position = Double(first) + eased * Double(last - first)
        let index = min(last - 1, Int(position))
        let fraction = position - Double(index)
        let a = points[index], b = points[index + 1]
        let tip = CGPoint(x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
        return Frame(station: station, pointIndex: index, tip: t > 0 ? tip : nil,
                     pulse: min(1, local / min(0.54, legDuration)))
    }
}

struct JourneyImprint: View {
    let visits: [Visit]
    var catalog: GeoCatalog? = nil
    var labeled = false
    var showBothEnds = false
    var style: JourneyTrace.Style = .editor
    @State private var trace: JourneyTrace?
    @State private var revealStart: Date?
    @State private var hasRevealed = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var displayScale
    @Environment(\.atlasMotion) private var motion
    @Environment(\.isEnabled) private var enabled

    private static let overviewPixels = 2400
    private static let dayPlate = loadPlate("AtlasPaperPlate")
    private static let nightPlate = loadPlate("AtlasBluePlate")

    private static func loadPlate(_ name: String) -> CGImage? {
        let bundle = AtlasResources.bundle
        let url = bundle.url(forResource: name, withExtension: "png")
            ?? bundle.url(forResource: name, withExtension: "png", subdirectory: "Resources")
        guard let url, let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: overviewPixels,
        ] as CFDictionary)
    }

    var body: some View {
        let coordinates = visits.map { GeoPoint(longitude: $0.longitude, latitude: $0.latitude) }
        GeometryReader { proxy in
            if let trace, !trace.bounds.isNull, trace.stops.count == visits.count,
               proxy.size.width > 0, proxy.size.height > 0 {
                imprint(trace, size: proxy.size)
            }
        }
        .clipped().allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("journey.imprint")
        .accessibilityLabel(style == .cover ? "到访地点" : "路线图")
        .accessibilityValue([visits.first.map { "起点 " + $0.placeName },
            visits.count > 1 ? visits.last.map { "终点 " + $0.placeName } : nil, "\(visits.count) 站"]
            .compactMap { $0 }.joined(separator: "，"))
        .task(id: coordinates) {
            revealStart = nil
            let style = self.style
            let work = Task.detached(priority: .userInitiated) { JourneyTrace(coordinates: coordinates, style: style) }
            let built = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            trace = built
            guard style == .detail, !hasRevealed else { return }
            hasRevealed = true
            guard !motion.reduced, enabled else { return }
            revealStart = Date()
            do { try await Task.sleep(for: .seconds(built.duration)) } catch { return }
            revealStart = nil
        }
        .onChange(of: motion.reduced || !enabled) { _, paused in
            if paused { revealStart = nil }
        }
        .onDisappear { revealStart = nil }
    }

    private func imprint(_ trace: JourneyTrace, size: CGSize) -> some View {
        let box = trace.bounds
        let insetX = min(size.width * 0.13, 42)
        let insetY = min(size.height * 0.22, 37)
        let minExtent = box.width < 0.0001 && box.height < 0.0001 ? 7.0 : 0.003
        let scale = min((size.width - 2 * insetX) / max(minExtent, box.width),
                        (size.height - 2 * insetY) / max(minExtent, box.height))
        let center = CGPoint(x: box.midX, y: box.midY)
        func screen(_ point: CGPoint) -> CGPoint {
            AtlasProjection.screenPoint(point, center: center, scale: scale, size: size)
        }
        // Keep the geography out of the display-link updates. Only the
        // route, advancing tip and arrival rings change during the reveal.
        return Canvas { context, _ in
            let extent = CGRect(x: center.x - size.width / (2 * scale),
                                y: center.y - size.height / (2 * scale),
                                width: size.width / scale, height: size.height / scale)
            let frame = CGRect(origin: .zero, size: size)
            // Projected degrees are measured in points. A Retina screen can exhaust the overview
            // print at a much wider geographic extent than its point dimensions suggest.
            let nativePixelsPerDegree = Double(Self.overviewPixels) / 360
            // Keep continent-scale jackets on the cached print. Their entire surface animates
            // with the directory, and replaying tens of thousands of coastline strokes per
            // frame overwhelms RenderBox. At regional scales retain the vector detail.
            let vectorThreshold = style == .cover ? 14 : nativePixelsPerDegree * 1.25 / max(1, displayScale)
            context.fill(Path(frame), with: .color(Ink.ocean))
            if extent.width <= 1080, scale < vectorThreshold || catalog == nil,
               let plate = scheme == .dark ? Self.nightPlate : Self.dayPlate {
                var geography = context
                geography.opacity = scheme == .dark ? 0.68 : 0.87
                let image = Image(decorative: plate, scale: 1)
                let left = Int(floor((extent.minX + 180) / 360))
                let right = Int(floor((extent.maxX + 180) / 360))
                for copy in left...right {
                    let origin = screen(CGPoint(x: Double(copy * 360 - 180), y: -AtlasProjection.polarY))
                    geography.draw(image, in: CGRect(origin: origin, size: CGSize(width: 360 * scale,
                        height: 2 * AtlasProjection.polarY * scale)))
                }
            }
            if scale >= vectorThreshold, let catalog {
                JournalLocalPlate.draw(catalog: catalog, in: context, extent: extent, scale: scale)
            }
            var graticule = Path()
            let step = [0.001, 0.005, 0.01, 0.05, 0.1, 0.5, 1, 5, 10, 15, 30, 60, 90, 180, 360]
                .first(where: { $0 * scale >= (labeled ? 52 : 27) }) ?? max(360, extent.width / 6)
            for lon in stride(from: ceil(extent.minX / step) * step, through: extent.maxX, by: step) {
                let x = screen(CGPoint(x: lon, y: center.y)).x
                graticule.move(to: CGPoint(x: x, y: 0)); graticule.addLine(to: CGPoint(x: x, y: size.height))
            }
            if let top = AtlasProjection.unproject(CGPoint(x: 0, y: max(-AtlasProjection.polarY, min(AtlasProjection.polarY, extent.minY)))),
               let bottom = AtlasProjection.unproject(CGPoint(x: 0, y: max(-AtlasProjection.polarY, min(AtlasProjection.polarY, extent.maxY)))) {
                for lat in stride(from: ceil(bottom.latitude / step) * step, through: top.latitude, by: step) {
                    let y = screen(CGPoint(x: center.x, y: -AtlasProjection.northing(lat))).y
                    graticule.move(to: CGPoint(x: 0, y: y)); graticule.addLine(to: CGPoint(x: size.width, y: y))
                }
            }
            context.stroke(graticule, with: .color(Ink.accent.opacity(0.22)), lineWidth: 0.5)
        }
        .overlay {
            if let start = revealStart, !motion.reduced, enabled {
                TimelineView(.animation) { timeline in
                    routeLayer(trace, at: timeline.date.timeIntervalSince(start), screen: screen)
                }
            } else {
                routeLayer(trace, at: trace.duration, screen: screen)
            }
        }
    }

    private func routeLayer(_ trace: JourneyTrace, at time: TimeInterval,
                            screen: @escaping (CGPoint) -> CGPoint) -> some View {
        Canvas { initial, size in
            var context = initial
            guard let frame = trace.frame(at: time) else { return }
            if let origin = trace.points.first, frame.pointIndex > 0 || frame.tip != nil {
                let path = Path { line in
                    line.move(to: screen(origin))
                    for point in trace.points[...frame.pointIndex].dropFirst() { line.addLine(to: screen(point)) }
                    if let tip = frame.tip { line.addLine(to: screen(tip)) }
                }
                context.stroke(path, with: .color(Ink.paper.opacity(0.84)), style: StrokeStyle(lineWidth: labeled ? 4.2 : 3.2, lineCap: .round, lineJoin: .round))
                context.stroke(path, with: .color(Ink.accent), style: StrokeStyle(lineWidth: labeled ? 2 : 1.4, lineCap: .round, lineJoin: .round))
            }
            if let tip = frame.tip {
                let point = screen(tip)
                let dot = Path(ellipseIn: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6))
                context.fill(dot, with: .color(Ink.accent))
                context.stroke(dot, with: .color(Ink.paper), lineWidth: 1)
            }
            for (i, point) in trace.stops[...frame.station].enumerated() {
                let end = i == frame.station
                let radius: Double = end ? (labeled ? 4.6 : 3.3) : (labeled ? 3.2 : 2.3)
                let p = screen(point)
                let bounds = CGRect(x: p.x - radius, y: p.y - radius, width: 2 * radius, height: 2 * radius)
                if end && frame.pulse < 1 {
                    let reach = 12 * (1 - pow(1 - frame.pulse, 2))
                    let ring = Path(ellipseIn: bounds.insetBy(dx: -reach, dy: -reach))
                    context.stroke(ring, with: .color(Ink.accent.opacity(0.7 * (1 - frame.pulse))), lineWidth: 1.5)
                }
                let node = Path(ellipseIn: bounds)
                context.fill(node, with: .color(end ? Ink.accent : Ink.paper))
                context.stroke(node, with: .color(end ? Ink.paper : Ink.accent), lineWidth: 1.4)
            }
            if labeled {
                var occupied: [CGRect] = []
                let showOrigin = showBothEnds && visits.count > 1
                if showOrigin, let origin = trace.stops.first, let name = visits.first?.placeName {
                    annotate("出发 · " + name, at: screen(origin), above: false, in: &context,
                             size: size, occupied: &occupied)
                }
                if !showOrigin || frame.station > 0 {
                    let prefix = showOrigin && frame.station == visits.count - 1 ? "抵达 · " : ""
                    annotate(prefix + visits[frame.station].placeName, at: screen(trace.stops[frame.station]),
                             above: true, in: &context, size: size, occupied: &occupied)
                }
            }
        }
    }

    private func annotate(_ name: String, at point: CGPoint, above: Bool, in context: inout GraphicsContext,
                          size: CGSize, occupied: inout [CGRect]) {
        let label = name.count > 18 ? String(name.prefix(17)) + "…" : name
        let text = context.resolve(Text(label).font(.caption.weight(.semibold)).foregroundStyle(Ink.text))
        let measured = text.measure(in: size)
        guard measured.width + 14 < size.width else { return }
        let x = min(size.width - measured.width - 9, max(9, point.x - measured.width / 2))
        for direction in [above, !above] {
            let y = direction ? point.y - measured.height - 10 : point.y + 10
            let rect = CGRect(origin: CGPoint(x: x, y: y), size: measured)
            let backing = rect.insetBy(dx: -5, dy: -3)
            guard backing.minY >= 1, backing.maxY <= size.height - 1,
                  !occupied.contains(where: { $0.intersects(backing) }) else { continue }
            context.fill(Path(roundedRect: backing, cornerRadius: 4), with: .color(Ink.paper.opacity(0.97)))
            context.draw(text, in: rect)
            occupied.append(backing)
            return
        }
    }

}

enum JournalDates {
    static func range(_ visits: [Visit]) -> String {
        guard let first = visits.first?.arrival else { return "" }
        let last = visits.lazy.map { $0.departure ?? $0.arrival }.max() ?? first
        if AtlasDates.calendar.isDate(first, inSameDayAs: last) { return AtlasDates.string(first) }
        let end = AtlasDates.year(first) == AtlasDates.year(last) ? monthDay(last) : AtlasDates.string(last)
        return AtlasDates.string(first) + " – " + end
    }

    private static func monthDay(_ value: Date) -> String {
        let c = AtlasDates.calendar
        return "\(c.component(.month, from: value))月\(c.component(.day, from: value))日"
    }

    static func coordinate(_ visit: Visit) -> String {
        let lat = visit.latitude, lon = visit.longitude
        return String(format: "%.2f°%@   %.2f°%@", abs(lat), lat < 0 ? "S" : "N", abs(lon), lon < 0 ? "W" : "E")
    }
}

struct JourneyCover: View {
    let journey: Journey
    let visits: [Visit]
    let prominent: Bool
    var catalog: GeoCatalog? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let tall = typeSize >= .xxLarge && prominent
        let layout = tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .center, spacing: prominent ? 26 : 18))
        layout {
            VStack(alignment: .leading, spacing: prominent ? 10 : 5) {
                Text(visits.isEmpty ? "尚未记录到访" : JournalDates.range(visits))
                    .monospacedDigit().font(.callout).foregroundStyle(Ink.muted)
                Text(journey.name).font(.custom("Songti SC", size: prominent ? 38 : 24,
                                                relativeTo: prominent ? .largeTitle : .title2))
                    .foregroundStyle(Ink.text).fixedSize(horizontal: false, vertical: true)
                if !visits.isEmpty {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(visits.count) 站").font(.callout.weight(.semibold)).monospacedDigit()
                        Text(visits.prefix(5).map(\.placeName).joined(separator: " → "))
                            .font(.callout).lineLimit(typeSize >= .xxLarge ? nil : 2)
                    }.foregroundStyle(Ink.accent)
                }
                if !journey.notes.isEmpty {
                    Text(journey.notes).font(.body).foregroundStyle(Ink.muted)
                        .lineLimit(2).lineSpacing(3)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !visits.isEmpty {
                JourneyImprint(visits: visits, catalog: catalog, labeled: prominent, style: .cover)
                    .frame(maxWidth: tall ? .infinity : (prominent ? 390 : 156))
                    .frame(height: prominent ? 151 : 72)
                    .clipShape(RoundedRectangle(cornerRadius: prominent ? 7 : 4))
                    .overlay {
                        RoundedRectangle(cornerRadius: prominent ? 7 : 4).strokeBorder(Ink.rule.opacity(0.8), lineWidth: 0.6)
                    }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, prominent ? 19 : 12)
    }
}

/// At city scale the overview raster has run out of detail. Print visible native boundary paths instead.
@MainActor
private enum JournalLocalPlate {
    private static let paths: NSCache<NSString, CGPath> = {
        let cache = NSCache<NSString, CGPath>()
        cache.totalCostLimit = 8 * 1024 * 1024
        return cache
    }()

    static func draw(catalog: GeoCatalog, in context: GraphicsContext, extent: CGRect, scale: Double) {
        let left = Int(floor((extent.minX + 180) / 360))
        let right = Int(floor((extent.maxX + 180) / 360))
        for copy in left...right {
            let shift = Double(copy) * 360
            let local = extent.offsetBy(dx: -shift, dy: 0)
            var layer = context
            layer.scaleBy(x: scale, y: scale)
            layer.translateBy(x: -local.minX, y: -local.minY)
            func draw(_ regions: [GeoRegion], area: Bool) {
                for region in regions {
                    let coarse = scale < 6 && !region.coarsePolygons.isEmpty
                    let polygons = coarse ? region.coarsePolygons : region.polygons
                    for (part, polygon) in polygons.enumerated() {
                        let b = polygon.bounds
                        let y = -AtlasProjection.northing(b.north)
                        let box = CGRect(x: b.west, y: y, width: b.east - b.west,
                                         height: -AtlasProjection.northing(b.south) - y)
                        guard box.intersects(local) else { continue }
                        let key = "\(ObjectIdentifier(catalog))-\(region.id)-\(coarse)-\(part)" as NSString
                        let outline: CGPath
                        if let cached = paths.object(forKey: key) {
                            outline = cached
                        } else {
                            let path = CGMutablePath()
                            var vertices = 0
                            for ring in polygon.rings where ring.count >= 3 {
                                path.addLines(between: ring.map(AtlasProjection.project))
                                path.closeSubpath()
                                vertices += ring.count
                            }
                            outline = path
                            paths.setObject(outline, forKey: key, cost: vertices * 24)
                        }
                        let path = Path(outline)
                        if area { layer.fill(path, with: .color(Ink.journalLand), style: FillStyle(eoFill: true)) }
                        layer.stroke(path, with: .color(Ink.muted.opacity(area ? 0.46 : 0.33)),
                                     lineWidth: (area ? 0.72 : 0.55) / scale)
                    }
                }
            }
            draw(catalog.countries, area: true)
            if scale >= 42 { draw(catalog.prefectures, area: false) }
        }
    }
}
