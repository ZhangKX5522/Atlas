import AppKit
import QuartzCore

struct MapNote: Equatable {
    let frame: CGRect
    let strong: Bool
}

/// Map geometry is in flipped points on both platforms. Only the chart moves
/// when the user presses against a limit. Instruments attach to the window.
@MainActor
final class MacMapLayers {
    private let root = CALayer()
    private let surface = CALayer()
    private let base = MapBasemapLayer()
    private let visits = MapFootprintLayer()
    private let focus = MapFootprintLayer()
    private let hover = MapFootprintLayer()
    private let ink = MapInkLayer()
    private let wash = CALayer()
    private var displayedNote: MapNote?
    private let compass = CALayer()
    private let scale = CALayer()
    private let tooltip = CALayer()
    private let veil = CALayer()
    private weak var source: MapPlate?
    private var visitedIDs = Set<String>()
    private var visitFeatures: [MapPlate.Feature] = []
    private var focusIDs: [String] = []
    private var hoverID: String?
    private var visitRevision = 0
    private var focusRevision = 0
    private var hoverRevision = 0
    private var routes: [AtlasRoute] = []
    private var journeys: [MapChartRoute] = []
    private var tooltipText: String?
    private var paper: Bool?
    private var backingScale: CGFloat = 0
    private var lastScale: CGFloat = 0
    private var lastNorthing: CGFloat = 0
    private var hasVisits = false
    private var striped = false

    init() {
        root.masksToBounds = true
        for layer in [base.terrain, visits, base.cityBorders, hover, focus, ink] {
            surface.addSublayer(layer)
        }
        for layer in [surface, wash, compass, scale, tooltip, veil] {
            root.addSublayer(layer)
        }
    }

    func attach(to layer: CALayer?) {
        guard let layer, root.superlayer !== layer else { return }
        root.isGeometryFlipped = !layer.contentsAreFlipped()
        layer.addSublayer(root)
    }

    func suspend() {
        base.suspend()
    }

    func update(plate: MapPlate, geometry: MapPresentation, viewport: MapViewport, inks: MapInks,
                visited: Set<String>, fills: [String: Double], differentiated: Bool,
                selected: String?, previous: String?, selectionAmount: Double,
                hovered: String?, hoverAmount: Double, hint: (String, CGRect)?,
                routes: [AtlasRoute], drawings: [AtlasRouteDrawing], playing: String?,
                progress: (leg: Int, fraction: Double)?, priority: [AtlasRouteStop],
                obstacles: [CGRect], note: MapNote?, textScale: CGFloat, displayScale: CGFloat, time: Double,
                opening: Double, reduced: Bool) {
        let bounds = CGRect(origin: .zero, size: viewport.size)
        let view = geometry.view
        root.frame = bounds
        root.backgroundColor = inks.ocean.cgColor
        surface.bounds = CGRect(origin: .zero, size: view.size)
        surface.position = CGPoint(x: bounds.midX, y: bounds.midY)
        surface.setAffineTransform(geometry.transform)
        base.update(plate: plate, view: view, paper: inks.paper, displayScale: displayScale, reduced: reduced)

        let newPlate = source !== plate
        if newPlate || visited != visitedIDs {
            visitedIDs = visited
            visitFeatures = plate.visitFeatures(for: visited)
            visitRevision += 1
        }
        source = plate
        visits.update(view: view, plate: plate, features: visitFeatures, revision: visitRevision,
                      ink: inks, selection: false, hatch: differentiated, opacity: fills, displayScale: displayScale)
        let ids = [previous, selected].compactMap { $0 }
        if newPlate || ids != focusIDs {
            focusIDs = ids
            focusRevision += 1
        }
        var opacity: [String: Double] = [:]
        if let previous { opacity[previous] = 1 - selectionAmount }
        if let selected { opacity[selected] = selectionAmount }
        focus.update(view: view, plate: plate, features: ids.compactMap { plate.features[$0] }, revision: focusRevision,
                     ink: inks, selection: true, hatch: false, opacity: opacity, displayScale: displayScale)
        if newPlate || hoverID != hovered {
            hoverID = hovered
            hoverRevision += 1
        }
        let hoverFeatures = hovered.flatMap { plate.features[$0] }.map { [$0] } ?? []
        hover.update(view: view, plate: plate, features: hoverFeatures, revision: hoverRevision,
                     ink: inks, selection: true, hatch: false, opacity: [:], displayScale: displayScale)
        hover.opacity = Float(0.62 * hoverAmount)

        if self.routes != routes {
            let cached = Dictionary(journeys.map { ($0.drawing.route.id, $0) }, uniquingKeysWith: { first, _ in first })
            journeys = drawings.map { drawing in
                if let previous = cached[drawing.route.id], previous.drawing.route == drawing.route { return previous }
                return MapChartRoute(drawing)
            }
            self.routes = routes
        }
        let north = CGRect(x: bounds.width - 61, y: bounds.height - 72, width: 42, height: 57)
        let legend = CGRect(x: 12, y: bounds.height - 41, width: visited.isEmpty ? 135 : 207, height: 32)
        let reserved = obstacles + [north, legend] + (hint.map { [$0.1] } ?? [])
        let exclusions = geometry.transform.isIdentity ? reserved : reserved.map { surface.convert($0, from: root) }
        ink.update(view: view, plate: plate, ink: inks, visited: visited, drawings: journeys,
                   playing: playing, progress: progress, time: time, priority: priority,
                   obstacles: exclusions, fontScale: textScale, displayScale: displayScale)

        let refresh = paper != inks.paper || backingScale != displayScale
        paper = inks.paper
        backingScale = displayScale
        if refresh || displayedNote != note {
            displayedNote = note
            wash.isHidden = note == nil
            if let note, !note.frame.isEmpty {
                let rect = note.frame
                let coverage = rect.insetBy(dx: -rect.width * 0.6 - 96, dy: -rect.height * 0.5 - 78).integral
                let local = rect.offsetBy(dx: -coverage.minX, dy: -coverage.minY)
                wash.contents = Self.bitmap(size: coverage.size, scale: displayScale) { ctx in
                    inks.annotationWash(in: ctx, bounds: CGRect(origin: .zero, size: coverage.size),
                                        note: local, strong: note.strong)
                }
                wash.frame = coverage
                wash.contentsScale = displayScale
            } else {
                wash.contents = nil
            }
        }
        if refresh {
            let size = CGSize(width: 70, height: 76)
            compass.contents = Self.bitmap(size: size, scale: displayScale) { ctx in
                ctx.translateBy(x: size.width - bounds.width, y: size.height - bounds.height)
                MapMarginalia.compass(ctx, viewport, inks)
            }
            compass.contentsScale = displayScale
            compass.bounds = CGRect(origin: .zero, size: size)
        }
        compass.position = CGPoint(x: bounds.width - compass.bounds.midX, y: bounds.height - compass.bounds.midY)
        compass.isHidden = obstacles.contains { $0.intersects(north) }

        if refresh || lastScale != viewport.scale || lastNorthing != viewport.camera.center.y ||
            hasVisits != !visited.isEmpty || striped != differentiated {
            let size = CGSize(width: 336, height: 65)
            scale.contents = Self.bitmap(size: size, scale: displayScale) { ctx in
                ctx.translateBy(x: 0, y: size.height - bounds.height)
                MapMarginalia.scale(ctx, viewport, inks, visited: !visited.isEmpty, hatching: differentiated)
            }
            scale.contentsScale = displayScale
            scale.bounds = CGRect(origin: .zero, size: size)
            lastScale = viewport.scale
            lastNorthing = viewport.camera.center.y
            hasVisits = !visited.isEmpty
            striped = differentiated
        }
        scale.position = CGPoint(x: scale.bounds.midX, y: bounds.height - scale.bounds.midY)
        scale.isHidden = obstacles.contains { $0.intersects(legend) }
        tooltip.isHidden = hint == nil
        if let (name, frame) = hint {
            if refresh || tooltipText != name {
                tooltip.contents = Self.bitmap(size: frame.size, scale: displayScale) { ctx in
                    MapMarginalia.hover(name, in: CGRect(origin: .zero, size: frame.size), inks: inks, context: ctx)
                }
                tooltip.contentsScale = displayScale
                tooltipText = name
            }
            tooltip.frame = frame
            tooltip.opacity = Float(hoverAmount)
        } else {
            tooltipText = nil
        }
        veil.frame = bounds
        veil.opacity = Float(opening)
        veil.backgroundColor = inks.ocean.cgColor
    }

    /// Small immutable glyphs and instruments use the actual window's backing
    /// scale. Drawing with a flipped NSGraphicsContext keeps AppKit type upright.
    static func bitmap(size: CGSize, scale: CGFloat, draw: @MainActor (CGContext) -> Void) -> CGImage? {
        let width = Int(ceil(size.width * scale)), height = Int(ceil(size.height * scale))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(ctx)
        return ctx.makeImage()
    }
}
