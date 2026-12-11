import AppKit
import QuartzCore
import UniformTypeIdentifiers
import ImageIO

@MainActor
final class AtlasMapCanvas: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { isActive }

    private(set) var plate: MapPlate?
    private(set) var visitedIDs: Set<String> = []
    private(set) var drawings: [AtlasRouteDrawing] = []
    private var routes: [AtlasRoute] = []
    private var selected: String?
    private var previousSelection: String?
    private var locatedStop: AtlasRouteStop?
    private var hovered: String?
    private var hoverStart = -Double.infinity
    private var isActive = true
    private var playingLeg = 0
    private var paper = false
    private var labelObstacles: [CGRect] = []
    private var differentiated = false
    private var textScale: CGFloat = 1
    private var reduced = false
    private var camera = MapCamera()
    private var lastRequest: UUID?
    private var didOpen = false
    private var usesOpeningFrame = false
    private var introStart = -Double.infinity
    private var selectionStart = -Double.infinity
    private var arrivals: [String: Double] = [:]
    private var cameraFlight: MapCameraFlight?
    private var playback: (index: Int, start: Double)?
    private var frameTimer: Timer?
    private var lastFrame = 0.0
    private var interactUntil = -Double.infinity
    private var downPoint: CGPoint?
    private var downCamera = MapCamera()
    private var dragged = false
    private var tracking: NSTrackingArea?
    private var pointer: CGPoint?
    private var pendingAction: AtlasMapRequest.Action?
    var onSelection: ((String?) -> Void)?
    var onPlayback: ((String?) -> Void)?
    var onPlaybackLeg: ((Int) -> Void)?

    var viewport: MapViewport { MapViewport(size: bounds.size, camera: camera) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("交互式世界地图")
        setAccessibilityIdentifier("atlas.map.canvas")
        setAccessibilityHelp("在操作菜单中平移或缩放地图，也可逐一浏览到访地区。方向键平移，加减键缩放，零键查看全图。")
        updateAccessibilityActions()
    }
    required init?(coder: NSCoder) { nil }

    func update(catalog: GeoCatalog, visited: Set<String>, routes: [AtlasRoute], selection: String?,
                paper: Bool, reduced: Bool, request: AtlasMapRequest?, isActive: Bool = true,
                obstacles: [CGRect] = [], differentiated: Bool = false, textScale: CGFloat = 1) {
        let resumed = !self.isActive && isActive
        if self.isActive != isActive {
            self.isActive = isActive
            window?.invalidateCursorRects(for: self)
            if !isActive {
                shutdown()
                pendingAction = nil
                arrivals.removeAll()
                introStart = -.infinity
                selectionStart = -.infinity
                previousSelection = nil
                hoverStart = -.infinity
                interactUntil = -.infinity
                pointer = nil
                hovered = nil
                downPoint = nil
                dragged = false
                if window?.firstResponder === self { window?.makeFirstResponder(nil) }
            }
        }
        guard isActive else { return }
        if resumed { needsDisplay = true }
        if self.labelObstacles != obstacles || self.differentiated != differentiated || self.textScale != textScale {
            self.textScale = textScale
            self.labelObstacles = obstacles
            self.differentiated = differentiated
            needsDisplay = true
        }
        let newCatalog = plate?.catalog !== catalog
        if newCatalog { plate = MapPlate(catalog: catalog); didOpen = false; needsDisplay = true }
        if self.reduced != reduced {
            self.reduced = reduced
            if reduced {
                arrivals.removeAll()
                previousSelection = nil
                layer?.removeAnimation(forKey: "atlas.map.palette")
                if let destination = cameraFlight?.to { camera = destination; cameraFlight = nil }
                if let playback { finishImmediately(drawings[playback.index]); stopPlayback() }
            }
        }
        if self.paper != paper {
            if didOpen && !reduced && !resumed, window?.isVisible == true {
                let transition = CATransition()
                transition.type = .fade
                transition.duration = 0.3
                transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                layer?.add(transition, forKey: "atlas.map.palette")
            }
            self.paper = paper
            needsDisplay = true
        }
        if self.visitedIDs != visited {
            let added = visited.subtracting(visitedIDs)
            if didOpen && !reduced {
                let now = CACurrentMediaTime()
                for id in added { arrivals[id] = now }
                if !added.isEmpty { animate() }
            }
            visitedIDs = visited
            updateAccessibilityActions()
            needsDisplay = true
        }
        if self.routes != routes {
            if let playing = playback {
                let route = drawings[playing.index].route
                if let index = routes.firstIndex(where: { $0.id == route.id && $0.stops == route.stops }) {
                    playback = (index, playing.start)
                } else {
                    stopPlayback()
                    cameraFlight = nil
                }
            }
            let previous = Dictionary(drawings.map { ($0.route.id, $0) }, uniquingKeysWith: { first, _ in first })
            drawings = routes.map { route in
                if let drawing = previous[route.id], drawing.route == route { return drawing }
                return AtlasRouteDrawing(route)
            }
            self.routes = routes
            needsDisplay = true
        }
        if selected != selection {
            previousSelection = reduced ? nil : selected
            selected = selection
            locatedStop = nil
            selectionStart = CACurrentMediaTime()
            needsDisplay = true
            if !reduced { animate() }
        }
        openIfReady()
        if let request, lastRequest != request.id {
            lastRequest = request.id
            pendingAction = request.action
        }
        applyPendingAction()
        var description = "已到访 \(visited.count) 个地区"
        if let selected, let name = plate?.features[selected]?.region.name {
            description += "。当前选择" + name + (visited.contains(selected) ? "，已到访" : "，尚无到访记录")
        }
        if let stop = locatedStop { description += "。已定位" + stop.name }
        setAccessibilityValue(description)
    }

    private func updateAccessibilityActions() {
        var actions: [NSAccessibilityCustomAction] = []
        func append(_ title: String, operation: @escaping (AtlasMapCanvas) -> Bool) {
            actions.append(NSAccessibilityCustomAction(name: title) { [weak self] in
                guard let self, self.isActive else { return false }
                return operation(self)
            })
        }
        for (title, action) in [("放大地图", AtlasMapRequest.Action.zoomIn), ("缩小地图", .zoomOut), ("世界全图", .world)] {
            append(title) { $0.perform(action); return true }
        }
        for (title, direction) in [("向西平移", CGPoint(x: -1, y: 0)), ("向东平移", CGPoint(x: 1, y: 0)),
                                   ("向北平移", CGPoint(x: 0, y: -1)), ("向南平移", CGPoint(x: 0, y: 1))] {
            append(title) { map in
                map.stopPlayback()
                map.usesOpeningFrame = false
                var target = map.camera
                target.center.x += direction.x * map.viewport.extent.width * 0.25
                target.center.y = min(AtlasProjection.polarY, max(-AtlasProjection.polarY,
                                      target.center.y + direction.y * map.viewport.extent.height * 0.25))
                map.fly(to: target)
                return true
            }
        }
        if !visitedIDs.isEmpty {
            for (title, stride) in [("查看下一个到访地区", 1), ("查看上一个到访地区", -1)] {
                append(title) { map in
                    let ids = map.visitedIDs.sorted()
                    guard !ids.isEmpty else { return false }
                    let current = map.selected.flatMap { ids.firstIndex(of: $0) } ?? (stride > 0 ? -1 : 0)
                    let id = ids[(current + stride + ids.count) % ids.count]
                    map.previousSelection = map.reduced ? nil : map.selected
                    map.selectionStart = CACurrentMediaTime()
                    map.selected = id
                    map.locatedStop = nil
                    map.onSelection?(id)
                    map.perform(.focus(id))
                    if let name = map.plate?.features[id]?.region.name {
                        map.setAccessibilityValue("已到访 \(ids.count) 个地区，当前选择" + name)
                        NSAccessibility.post(element: map, notification: .valueChanged)
                    }
                    return true
                }
            }
        }
        setAccessibilityCustomActions(actions)
    }

    override func layout() {
        super.layout()
        guard isActive else { return }
        openIfReady()
        if usesOpeningFrame { frameOpeningMap() }
        applyPendingAction()
        needsDisplay = true
    }

    private func applyPendingAction() {
        guard didOpen, bounds.width > 30, bounds.height > 30, let action = pendingAction else { return }
        pendingAction = nil
        perform(action)
    }

    private func openIfReady() {
        guard isActive, !didOpen, plate != nil, bounds.width > 30, bounds.height > 30 else { return }
        didOpen = true
        if let target = plate?.fittedCamera(for: visitedIDs, size: bounds.size, current: camera.center) { camera = target }
        else { usesOpeningFrame = true; frameOpeningMap() }
        if !reduced { introStart = CACurrentMediaTime(); animate() }
    }

    private func frameOpeningMap() {
        // The opening plate reaches every edge; the world command still fits the entire projection.
        let scale = max(bounds.width / 360, bounds.height / (2 * AtlasProjection.polarY))
        camera.zoom = max(1, scale / viewport.baseScale)
        let halfHeight = bounds.height / (2 * max(0.01, scale))
        camera.center = CGPoint(x: (360 - min(360, bounds.width / scale)) * 0.19, y: -min(13, max(0, AtlasProjection.polarY - halfHeight)))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isActive { addCursorRect(bounds, cursor: .openHand) }
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { shutdown() }
        super.viewWillMove(toWindow: newWindow)
    }

    func shutdown() {
        frameTimer?.invalidate()
        frameTimer = nil
        cameraFlight = nil
        layer?.removeAnimation(forKey: "atlas.map.palette")
        stopPlayback()
    }

    private func animate() {
        guard isActive else { return }
        needsDisplay = true
        guard frameTimer == nil else { return }
        lastFrame = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1 / 60, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
        timer.tolerance = 0.002
        RunLoop.main.add(timer, forMode: .common)
        frameTimer = timer
    }

    @objc private func tick() {
        let now = CACurrentMediaTime()
        let delta = min(0.15, now - lastFrame)
        lastFrame = now
        if let flight = cameraFlight {
            let t = max(0, min(1, (now - flight.start) / flight.duration))
            camera = flight.position(at: t)
            if t == 1 { camera = flight.to; cameraFlight = nil }
        }
        if let playback, now >= playback.start {
            let drawing = drawings[playback.index]
            let time = now - playback.start
            if let progress = drawing.position(at: time) {
                if playingLeg != progress.leg {
                    playingLeg = progress.leg
                    onPlaybackLeg?(progress.leg)
                }
                let leg = drawing.legs[progress.leg]
                let head = leg.point(at: progress.fraction)
                let desiredZoom = guideZoom(for: leg)
                // Ease the camera into the final arrival and let short stops breathe.
                let blend = 1 - exp(-delta * 5)
                camera.center.x += (AtlasProjection.nearestLongitude(head.x, to: camera.center.x) - camera.center.x) * blend
                camera.center.y += (head.y - camera.center.y) * blend
                camera.zoom += (desiredZoom - camera.zoom) * blend
            }
            if time >= drawing.duration {
                locatedStop = drawing.route.stops.last
                if let end = drawing.legs.last?.points.last {
                    camera.center = CGPoint(x: AtlasProjection.nearestLongitude(end.x, to: camera.center.x), y: end.y)
                }
                stopPlayback()
            }
        }
        arrivals = arrivals.filter { now - $0.value < 0.85 }
        if now - selectionStart >= 0.32 { previousSelection = nil }
        needsDisplay = true
        if playback == nil && cameraFlight == nil && arrivals.isEmpty && now >= interactUntil &&
            (reduced || (now - introStart >= 0.7 && now - selectionStart >= 0.35 && now - hoverStart >= 0.14)) {
            frameTimer?.invalidate()
            frameTimer = nil
        }
    }

    func perform(_ action: AtlasMapRequest.Action) {
        guard isActive, let plate else { return }
        switch action {
        case .exportPNG, .stop: break
        default: usesOpeningFrame = false
        }
        switch action {
        case .world, .fitVisited, .focus, .playRoute, .locate:
            locatedStop = nil
            hovered = nil
        default: break
        }
        switch action {
        case .locate(let stop):
            stopPlayback()
            locatedStop = stop
            let p = AtlasProjection.project(stop.coordinate)
            fly(to: MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(p.x, to: camera.center.x), y: p.y),
                              zoom: max(22, min(80, camera.zoom))))
        case .world:
            stopPlayback()
            fly(to: MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(0, to: camera.center.x), y: 0), zoom: 1))
        case .fitVisited:
            if let target = plate.fittedCamera(for: visitedIDs, size: bounds.size, current: camera.center) {
                stopPlayback()
                fly(to: target)
            }
        case .focus(let id):
            if let target = plate.fittedCamera(for: [id], size: bounds.size, current: camera.center) {
                stopPlayback()
                fly(to: target)
            }
        case .playRoute(let id):
            guard let index = drawings.firstIndex(where: { $0.route.id == id && !$0.legs.isEmpty }) else { return }
            let drawing = drawings[index]
            hovered = nil
            if reduced { stopPlayback(); finishImmediately(drawing); return }
            guard let firstLeg = drawing.legs.first, let start = firstLeg.points.first else { return }
            playingLeg = 0
            playback = (index, CACurrentMediaTime() + 0.65)
            onPlayback?(id)
            fly(to: MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(start.x, to: camera.center.x), y: start.y),
                              zoom: guideZoom(for: firstLeg)), duration: 0.65)
        case .stop:
            stopPlayback()
            cameraFlight = nil
            needsDisplay = true
        case .zoomIn, .zoomOut:
            stopPlayback()
            var target = cameraFlight?.to ?? camera
            target.zoom = min(360, max(0.85, target.zoom * (action == .zoomIn ? 1.65 : 1 / 1.65)))
            fly(to: target, duration: 0.26)
        case .exportPNG(let scope):
            DispatchQueue.main.async { [weak self] in self?.exportMap(scope) }
        }
    }

    private func guideZoom(for leg: AtlasRouteLeg) -> Double {
        let degrees = max(leg.bounds.width, leg.bounds.height * bounds.width / max(1, bounds.height))
        return min(38, max(1.7, (bounds.width / viewport.baseScale) / max(12, degrees) * 0.82))
    }

    private func finishImmediately(_ drawing: AtlasRouteDrawing) {
        guard let last = drawing.legs.last, let point = last.points.last else { return }
        locatedStop = drawing.route.stops.last
        cameraFlight = nil
        camera = MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(point.x, to: camera.center.x), y: point.y),
                           zoom: guideZoom(for: last))
        needsDisplay = true
    }

    private func stopPlayback() {
        if playback != nil { playback = nil; onPlayback?(nil) }
    }

    private func fly(to target: MapCamera, duration: Double? = nil) {
        if reduced { camera = target; cameraFlight = nil; needsDisplay = true; return }
        let view = viewport
        let destination = view.nearestScreen(target.center)
        let screens = hypot((destination.x - bounds.midX) / max(1, bounds.width),
                            (destination.y - bounds.midY) / max(1, bounds.height))
        let travelTime = duration ?? (0.48 + min(0.44, log1p(screens) * 0.16))
        cameraFlight = MapCameraFlight(from: camera, to: target, viewport: view,
                                      start: CACurrentMediaTime(), duration: travelTime)
        animate()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isActive, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let inks = MapInks(paper: paper)
        guard let plate else { inks.ocean.setFill(); bounds.fill(); return }
        drawChart(in: ctx, plate: plate, view: viewport, inks: inks, export: nil)
    }

    /// A print uses only persistent content and its own projected viewport.
    private func drawChart(in ctx: CGContext, plate: MapPlate, view: MapViewport, inks: MapInks, export: AtlasExportScope?) {
        let isLive = export == nil
        let bounds = CGRect(origin: .zero, size: view.size)
        let playback = isLive ? self.playback : nil
        let selected = isLive ? self.selected : nil
        let obstacles = isLive ? labelObstacles : []
        let now = CACurrentMediaTime()
        var amounts: [String: Double] = [:]
        if isLive && !reduced {
            for (id, start) in arrivals {
                let t = min(1, max(0, (now - start) / 0.85))
                amounts[id] = 1 - pow(1 - t, 3)
            }
        }
        let selectionAmount = reduced || !isLive ? 1 : min(1, max(0, (now - selectionStart) / 0.32))
        let hoverAmount = reduced ? 1 : min(1, max(0, (now - hoverStart) / 0.14))
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.setFillColor(inks.ocean.cgColor)
        ctx.fill(bounds)
        ctx.saveGState()
        ctx.clip(to: view.chartBounds)
        plate.drawSurface(in: ctx, view: view, inks: inks, visited: visitedIDs, selection: selected,
                          previousSelection: isLive ? previousSelection : nil, hovered: isLive ? hovered : nil,
                          fillAmounts: amounts, selectionAmount: selectionAmount, hoverAmount: hoverAmount, striped: differentiated,
                          moving: isLive && (cameraFlight != nil || playback != nil || dragged || now < interactUntil),
                          export: export)
        let footer = CGRect(x: 12, y: bounds.height - 41, width: visitedIDs.isEmpty ? 135 : 207, height: 32)
        let north = CGRect(x: bounds.width - 58, y: bounds.height - 70, width: 36, height: 54)
        var lettering = MapLettering(size: bounds.size, surfaces: obstacles + [footer, north],
                                     textScale: textScale)
        MapMarginalia.grid(ctx, view, inks, lettering: &lettering)
        for (index, drawing) in drawings.enumerated() {
            let active = playback.flatMap { p in p.index == index ? drawing.position(at: max(0, now - p.start)) : nil }
            MapRoutePainter.draw(drawing, in: ctx, view: view, inks: inks,
                                 active: active, dimmed: playback.map { $0.index != index } ?? false, phase: now)
        }
        if isLive, let stop = locatedStop {
            let point = view.nearestScreen(AtlasProjection.project(stop.coordinate))
            if bounds.contains(point) {
                let dot = CGRect(x: point.x - 4, y: point.y - 4, width: 8, height: 8)
                ctx.setStrokeColor(inks.visitEdge.cgColor)
                ctx.setLineWidth(1.5)
                ctx.setFillColor(inks.ocean.cgColor)
                ctx.fillEllipse(in: dot)
                ctx.strokeEllipse(in: dot)
                MapMarginalia.destination(stop, in: ctx, view: view, inks: inks, lettering: &lettering)
            }
        }
        if let playback {
            let drawing = drawings[playback.index]
            let index = min(playingLeg, drawing.legs.count - 1)
            for stop in [drawing.route.stops[index + 1], drawing.route.stops[index]] {
                MapMarginalia.destination(stop, in: ctx, view: view, inks: inks, lettering: &lettering)
            }
        } else if drawings.count == 1, let route = drawings.first?.route, let first = route.stops.first,
                  let last = route.stops.last {
            for stop in first == last ? [first] : [first, last] {
                MapMarginalia.destination(stop, in: ctx, view: view, inks: inks, lettering: &lettering)
            }
        }
        MapMarginalia.labels(plate, view, inks, selected: selected, visited: visitedIDs,
                             replaying: playback != nil, lettering: &lettering)
        ctx.restoreGState()
        if !obstacles.contains(where: { $0.intersects(north) }) { MapMarginalia.compass(ctx, view, inks) }
        MapMarginalia.scale(ctx, view, inks, visited: !visitedIDs.isEmpty, hatching: differentiated)
        if isLive, playback == nil, let hovered, let pointer, let feature = plate.features[hovered] {
            ctx.saveGState()
            ctx.setAlpha(hoverAmount)
            drawHover(feature.region.name, at: pointer, inks: inks, in: ctx)
            ctx.restoreGState()
        }
        if !reduced && isLive {
            let remaining = max(0, 1 - (now - introStart) / 0.65)
            ctx.setFillColor(inks.ocean.withAlphaComponent(remaining * remaining * 0.80).cgColor)
            ctx.fill(bounds)
        }
        ctx.restoreGState()
    }

    private func drawHover(_ name: String, at point: CGPoint, inks: MapInks, in ctx: CGContext) {
        guard point.y < bounds.height - 34 else { return }
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let size = (name as NSString).size(withAttributes: [.font: font])
        let width = size.width + 18
        let sizeOfLabel = CGSize(width: min(width, 200), height: 23)
        var space = MapLettering(size: bounds.size, surfaces: labelObstacles)
        guard let box = space.reserve(sizeOfLabel, centers: [
            CGPoint(x: point.x + sizeOfLabel.width/2 + 12, y: point.y + 20),
            CGPoint(x: point.x - sizeOfLabel.width/2 - 12, y: point.y + 20),
            CGPoint(x: point.x, y: point.y - 22)]) else { return }
        ctx.setFillColor(inks.ocean.withAlphaComponent(0.94).cgColor)
        ctx.setStrokeColor(inks.text.withAlphaComponent(0.32).cgColor)
        ctx.setLineWidth(0.65)
        ctx.addPath(CGPath(roundedRect: box, cornerWidth: 9, cornerHeight: 9, transform: nil))
        ctx.drawPath(using: .fillStroke)
        _ = MapMarginalia.text(name, at: CGPoint(x: box.midX,y: box.midY), font: font, color: inks.text)
    }

    private func hit(at point: CGPoint) -> String? {
        guard viewport.chartBounds.contains(point), let coordinate = AtlasProjection.unproject(viewport.world(point)) else { return nil }
        return plate?.catalog.region(at: coordinate, includingPrefectures: camera.zoom >= 4.3)?.id
    }

    override func mouseMoved(with event: NSEvent) {
        guard isActive else { super.mouseMoved(with: event); return }
        let p = convert(event.locationInWindow, from: nil)
        pointer = p
        let id = hit(at: p)
        if id != hovered {
            hovered = id
            hoverStart = CACurrentMediaTime()
            if !reduced, id != nil { animate() }
            needsDisplay = true
        } else if id != nil { needsDisplay = true }
    }

    override func mouseExited(with event: NSEvent) {
        hovered = nil
        pointer = nil
        if isActive { needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        guard isActive else { super.mouseDown(with: event); return }
        window?.makeFirstResponder(self)
        stopPlayback()
        cameraFlight = nil
        downPoint = convert(event.locationInWindow, from: nil)
        downCamera = camera
        dragged = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard isActive else { super.mouseDragged(with: event); return }
        guard let downPoint else { return }
        let point = convert(event.locationInWindow, from: nil)
        let dx = point.x - downPoint.x, dy = point.y - downPoint.y
        if !dragged && hypot(dx,dy) < 3 { return }
        dragged = true
        usesOpeningFrame = false
        hovered = nil
        NSCursor.closedHand.set()
        camera.center.x = downCamera.center.x - dx / viewport.scale
        camera.center.y = downCamera.center.y - dy / viewport.scale
        clampCamera()
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard isActive else { super.mouseUp(with: event); return }
        defer { downPoint = nil; dragged = false; needsDisplay = true; NSCursor.openHand.set() }
        guard !dragged else { return }
        let point = convert(event.locationInWindow, from: nil)
        let id = hit(at: point)
        locatedStop = nil
        needsDisplay = true
        onSelection?(id)
        if event.clickCount == 2 {
            if let id { perform(.focus(id)) }
            else { zoom(at: point, by: 1.8) }
        }
    }

    override func magnify(with event: NSEvent) {
        guard isActive else { super.magnify(with: event); return }
        zoom(at: convert(event.locationInWindow, from: nil), by: exp(event.magnification))
    }

    override func scrollWheel(with event: NSEvent) {
        guard isActive else { super.scrollWheel(with: event); return }
        usesOpeningFrame = false
        interactUntil = CACurrentMediaTime() + 0.12
        animate()
        stopPlayback()
        cameraFlight = nil
        hovered = nil
        if !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command) {
            zoom(at: convert(event.locationInWindow, from: nil),
                 by: exp(max(-1, min(1, Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.014 : 0.12)))))
        } else {
            camera.center.x -= event.scrollingDeltaX / viewport.scale
            camera.center.y -= event.scrollingDeltaY / viewport.scale
            clampCamera()
            needsDisplay = true
        }
    }

    private func zoom(at point: CGPoint, by factor: Double) {
        usesOpeningFrame = false
        interactUntil = CACurrentMediaTime() + 0.12
        animate()
        stopPlayback()
        cameraFlight = nil
        hovered = nil
        let before = viewport.world(point)
        camera.zoom = min(360, max(0.85, camera.zoom * factor))
        let after = viewport.world(point)
        camera.center.x += before.x-after.x
        camera.center.y += before.y-after.y
        clampCamera()
        needsDisplay = true
    }

    private func clampCamera() {
        camera.center.x = AtlasProjection.normalizedLongitude(camera.center.x)
        camera.center.y = min(AtlasProjection.polarY, max(-AtlasProjection.polarY,camera.center.y))
    }

    override func keyDown(with event: NSEvent) {
        guard isActive else { super.keyDown(with: event); return }
        usesOpeningFrame = false
        let stride = 68 / viewport.scale
        switch event.keyCode {
        case 123: camera.center.x -= stride
        case 124: camera.center.x += stride
        case 125: camera.center.y += stride
        case 126: camera.center.y -= stride
        case 24, 69: perform(.zoomIn); return
        case 27, 78: perform(.zoomOut); return
        case 29, 82: perform(.world); return
        case 53: perform(.stop); onSelection?(nil); return
        default: super.keyDown(with: event); return
        }
        stopPlayback()
        cameraFlight = nil
        clampCamera()
        needsDisplay = true
    }

    func snapshotPNG(scope: AtlasExportScope) throws -> Data {
        guard let plate else { throw CocoaError(.fileReadUnknown) }
        let viewport = scope.viewport(in: plate.catalog)
        let mapSize = scope.imageSize
        let height = mapSize.height + scope.footerHeight
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: Int(mapSize.width), height: Int(height),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        // Two image pixels per chart point keep type, line weights and map symbols legible in print.
        let scale: CGFloat = 2
        context.translateBy(x: 0, y: height)
        context.scaleBy(x: scale, y: -scale)
        let size = CGSize(width: mapSize.width / scale, height: mapSize.height / scale)
        let view = MapViewport(size: size, camera: viewport.camera)
        let inks = MapInks(paper: paper)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        drawChart(in: context, plate: plate, view: view, inks: inks, export: scope)
        let footer = CGRect(x: 0, y: size.height, width: size.width, height: scope.footerHeight / scale)
        context.setFillColor(inks.ocean.cgColor)
        context.fill(footer)
        _ = MapMarginalia.text("Atlas · " + scope.title, at: CGPoint(x: 16, y: footer.midY),
                               font: .systemFont(ofSize: 11, weight: .semibold), color: inks.text, centered: false)
        let font = NSFont.systemFont(ofSize: 10)
        let credit = GeoCatalog.mapCredit
        let creditWidth = credit.size(withAttributes: [.font: font]).width
        _ = MapMarginalia.text(credit, at: CGPoint(x: size.width - 16 - creditWidth, y: footer.midY),
                               font: font, color: inks.text, centered: false)
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let info: [CFString: Any] = [kCGImagePropertyPNGDictionary: [
            kCGImagePropertyPNGTitle: "Atlas · " + scope.title,
            kCGImagePropertyPNGDescription: "Patterson cylindrical projection. Made with Natural Earth. " + GeoCatalog.mapCreditDetail
        ]]
        CGImageDestinationAddImage(destination, image, info as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return data as Data
    }

    private func exportMap(_ scope: AtlasExportScope) {
        guard let window else { return }
        let panel = NSSavePanel()
        panel.title = "导出" + scope.title
        panel.nameFieldStringValue = scope.filename
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self, let target = panel.url else { return }
            do { try self.snapshotPNG(scope: scope).write(to: target, options: .atomic) }
            catch { self.presentError(error) }
        }
    }
}
