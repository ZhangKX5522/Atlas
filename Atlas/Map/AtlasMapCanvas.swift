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
    private var note: MapNote?
    private var differentiated = false
    private var textScale: CGFloat = 1
    private var reduced = false
    private var storedCamera = MapCamera()
    private var previousSize = CGSize.zero
    private var limits: MapCameraLimits { MapCameraLimits(size: bounds.size) }
    private var camera: MapCamera {
        get { limits.constrained(storedCamera) }
        set { storedCamera = limits.constrained(newValue) }
    }
    private var interaction = MacMapInteraction()
    private var arrivalID: String? {
        didSet { if oldValue != arrivalID { onArrival?(arrivalID) } }
    }
    private var lastRequest: UUID?
    private var didOpen = false
    private var usesOpeningFrame = false
    private var introStart = -Double.infinity
    private var selectionStart = -Double.infinity
    private var arrivals: [String: Double] = [:]
    private var cameraFlight: MapCameraFlight?
    private var playback: (index: Int, start: Double)?
    private var clock: CADisplayLink?
    private var lastFrame = 0.0
    private var downPoint: CGPoint?
    private var lastPoint = CGPoint.zero
    private var caughtGlide = false
    private var dragged = false
    private var tracking: NSTrackingArea?
    private var pointer: CGPoint?
    private var pendingAction: AtlasMapRequest.Action?
    var onSelection: ((String?) -> Void)?
    var onPlayback: ((String?) -> Void)?
    var onPlaybackLeg: ((Int) -> Void)?

    var onArrival: ((String?) -> Void)?

    var viewport: MapViewport { MapViewport(size: bounds.size, camera: camera, wrapsHorizontally: true) }
    var presentation: MapPresentation { interaction.presentation(in: viewport, limits: limits) }

    override init(frame: NSRect) {
        super.init(frame: frame)
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        wantsLayer = true
        liveLayers.attach(to: layer)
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
                obstacles: [CGRect] = [], differentiated: Bool = false, textScale: CGFloat = 1, note: MapNote? = nil) {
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
                pointer = nil
                hovered = nil
                downPoint = nil
                dragged = false
                if window?.firstResponder === self { window?.makeFirstResponder(nil) }
            }
        }
        guard isActive else { return }
        if resumed { needsDisplay = true }
        if self.note != note || self.labelObstacles != obstacles || self.differentiated != differentiated || self.textScale != textScale {
            self.note = note
            self.textScale = textScale
            self.labelObstacles = obstacles
            self.differentiated = differentiated
            needsDisplay = true
        }
        let newCatalog = plate?.catalog !== catalog
        if newCatalog {
            interaction = MacMapInteraction()
            plate = MapPlate(catalog: catalog)
            didOpen = false
            needsDisplay = true
        }
        if self.reduced != reduced {
            self.reduced = reduced
            if reduced {
                interaction = MacMapInteraction()
                needsDisplay = true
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
            if let id = arrivalID,
               self.routes.first(where: { $0.id == id }) != routes.first(where: { $0.id == id }) {
                clearArrival()
            }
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
            clearArrival()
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
                map.takeControl(at: CACurrentMediaTime())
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
        updateViewport()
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

    private func updateViewport() {
        let size = bounds.size
        guard size.width > 30, size.height > 30, size != previousSize else { return }
        let oldSize = previousSize
        previousSize = size
        interaction = MacMapInteraction()
        downPoint = nil
        dragged = false
        guard didOpen, !usesOpeningFrame, oldSize.width > 0 else { return }
        camera = limits.resized(storedCamera, from: oldSize)
        if let flight = cameraFlight {
            let now = CACurrentMediaTime()
            let remaining = flight.start + flight.duration - now
            let target = limits.resized(flight.to, from: oldSize)
            if remaining > 0 {
                cameraFlight = MapCameraFlight(from: camera, to: target, viewport: viewport,
                                               start: now, duration: remaining)
            } else {
                camera = target
                cameraFlight = nil
            }
        }
    }

    private func openIfReady() {
        guard isActive, !didOpen, plate != nil, bounds.width > 30, bounds.height > 30 else { return }
        updateViewport()
        didOpen = true
        usesOpeningFrame = false
        if let target = plate?.fittedCamera(for: visitedIDs, size: bounds.size, current: camera.center) { camera = target }
        else { usesOpeningFrame = true; frameOpeningMap() }
        if !reduced { introStart = CACurrentMediaTime(); animate() }
    }

    private func frameOpeningMap() {
        camera = viewport.openingCamera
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
        clock?.invalidate()
        clock = nil
        interaction = MacMapInteraction()
        liveLayers.suspend()
        clearArrival()
        cameraFlight = nil
        layer?.removeAnimation(forKey: "atlas.map.palette")
        stopPlayback()
    }

    private func animate() {
        guard isActive else { return }
        needsDisplay = true
        guard clock == nil else { return }
        lastFrame = CACurrentMediaTime()
        // Let AppKit follow the window across screens and their refresh rates.
        // An offscreen host can also request a timed camera move before showing.
        let link: CADisplayLink
        if window?.isVisible != true, let screen = window?.screen ?? NSScreen.main {
            link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        } else {
            link = displayLink(target: self, selector: #selector(tick(_:)))
        }
        link.add(to: .main, forMode: .common)
        clock = link
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let delta = min(0.1, max(0.001, now - lastFrame))
        lastFrame = now
        if interaction.needsFrame {
            camera = interaction.advance(to: link.timestamp, camera: camera, limits: limits)
        }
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
                let desiredZoom = viewport.guideZoom(for: leg)
                // Ease the camera into the final arrival and let short stops breathe.
                let blend = 1 - exp(-delta * 5)
                var follow = camera
                follow.center.x += (AtlasProjection.nearestLongitude(head.x, to: follow.center.x) - follow.center.x) * blend
                follow.center.y += (head.y - follow.center.y) * blend
                follow.zoom += (desiredZoom - follow.zoom) * blend
                camera = follow
            }
            if time >= drawing.duration {
                finishImmediately(drawing)
                stopPlayback()
            }
        }
        arrivals = arrivals.filter { now - $0.value < 0.85 }
        if now - selectionStart >= 0.32 { previousSelection = nil }
        needsDisplay = true
        if playback == nil && cameraFlight == nil && arrivals.isEmpty && !interaction.needsFrame &&
            (reduced || (now - introStart >= 0.7 && now - selectionStart >= 0.35 && now - hoverStart >= 0.14)) {
            clock?.invalidate()
            clock = nil
        }
    }

    func perform(_ action: AtlasMapRequest.Action) {
        guard isActive, let plate else { return }
        if case .exportPNG(let scope) = action {
            DispatchQueue.main.async { [weak self] in self?.exportMap(scope) }
            return
        }
        interaction = MacMapInteraction()
        downPoint = nil
        dragged = false
        clearArrival()
        hovered = nil
        if action != .stop { usesOpeningFrame = false }
        switch action {
        case .locate(let stop):
            stopPlayback()
            locatedStop = stop
            let p = AtlasProjection.project(stop.coordinate)
            fly(to: MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(p.x, to: camera.center.x), y: p.y),
                              zoom: max(32, min(95, camera.zoom))))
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
            playback = (index, CACurrentMediaTime() + 0.60)
            onPlayback?(id)
            fly(to: MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(start.x, to: camera.center.x), y: start.y),
                              zoom: viewport.guideZoom(for: firstLeg)), duration: 0.60)
        case .stop:
            stopPlayback()
            cameraFlight = nil
            needsDisplay = true
        case .zoomIn, .zoomOut:
            stopPlayback()
            var target = cameraFlight?.to ?? camera
            target.zoom *= action == .zoomIn ? 1.65 : 1 / 1.65
            fly(to: target, duration: 0.28)
        case .exportPNG: break
        }
    }

    private func clearArrival() {
        arrivalID = nil
        locatedStop = nil
    }

    private func finishImmediately(_ drawing: AtlasRouteDrawing) {
        guard let last = drawing.legs.last, let point = last.points.last else { return }
        locatedStop = drawing.route.stops.last
        arrivalID = drawing.route.id
        cameraFlight = nil
        camera = MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(point.x, to: camera.center.x), y: point.y),
                           zoom: viewport.guideZoom(for: last))
        needsDisplay = true
    }

    private func stopPlayback() {
        if playback != nil { playback = nil; onPlayback?(nil) }
    }

    private func fly(to proposal: MapCamera, duration: Double? = nil) {
        let target = limits.constrained(proposal)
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

    private let liveLayers = MacMapLayers()

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard isActive, let layer, let plate, bounds.width > 0, bounds.height > 0 else { return }
        let now = CACurrentMediaTime()
        let fades = reduced ? [:] : arrivals.mapValues { start in
            1 - pow(1 - min(1, max(0, (now - start) / 0.85)), 3)
        }
        let active = playback.map { drawings[$0.index] }
        let progress = playback.flatMap { p in active?.position(at: max(0, now - p.start)) }
        var priority: [AtlasRouteStop] = []
        if let locatedStop { priority.append(locatedStop) }
        if let selected, let region = plate.features[selected]?.region {
            priority.append(AtlasRouteStop(name: region.name, latitude: region.center.latitude,
                                          longitude: region.center.longitude))
        }
        if let active, let progress {
            priority += [active.route.stops[progress.leg + 1], active.route.stops[progress.leg]]
        } else if drawings.count == 1, let first = drawings.first?.route.stops.first,
                  let last = drawings.first?.route.stops.last {
            priority += [first, last]
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        liveLayers.attach(to: layer)
        liveLayers.update(plate: plate, geometry: presentation, viewport: viewport, inks: MapInks(paper: paper),
                          visited: visitedIDs, fills: fades, differentiated: differentiated,
                          selected: selected, previous: previousSelection,
                          selectionAmount: reduced ? 1 : min(1, max(0, (now - selectionStart) / 0.32)),
                          hovered: hovered, hoverAmount: reduced ? 1 : min(1, max(0, (now - hoverStart) / 0.14)),
                          hint: hoverHint, routes: routes, drawings: drawings, playing: active?.route.id,
                          progress: progress, priority: priority, obstacles: labelObstacles, note: note, textScale: textScale,
                          displayScale: window?.backingScaleFactor ?? layer.contentsScale, time: now,
                          opening: reduced ? 0 : 0.8 * pow(max(0, 1 - (now - introStart) / 0.65), 2),
                          reduced: reduced)
    }

    /// AppKit can request an immediate offscreen snapshot before the asynchronous
    /// detail tiles have arrived. Use the original geometry at the requested resolution.
    override func cacheDisplay(in rect: NSRect, to bitmap: NSBitmapImageRep) {
        guard isActive, rect == bounds, !rect.isEmpty, let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else {
            super.cacheDisplay(in: rect, to: bitmap)
            return
        }
        let ctx = graphics.cgContext
        NSGraphicsContext.saveGraphicsState()
        ctx.saveGState()
        defer {
            ctx.restoreGState()
            NSGraphicsContext.restoreGraphicsState()
        }
        ctx.concatenate(ctx.ctm.inverted())
        ctx.translateBy(x: 0, y: CGFloat(bitmap.pixelsHigh))
        ctx.scaleBy(x: CGFloat(bitmap.pixelsWide) / rect.width, y: -CGFloat(bitmap.pixelsHigh) / rect.height)
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
        draw(rect)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard isActive, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let inks = MapInks(paper: paper)
        guard let plate else { inks.ocean.setFill(); bounds.fill(); return }
        let geometry = presentation
        ctx.saveGState()
        ctx.translateBy(x: bounds.midX, y: bounds.midY)
        ctx.concatenate(geometry.transform)
        ctx.translateBy(x: -geometry.view.size.width / 2, y: -geometry.view.size.height / 2)
        drawChart(in: ctx, plate: plate, view: geometry.view, inks: inks, export: nil)
        ctx.restoreGState()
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
                          moving: false,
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
        if isLive, let (name, frame) = hoverHint {
            ctx.saveGState()
            ctx.setAlpha(hoverAmount)
            MapMarginalia.hover(name, in: frame, inks: inks, context: ctx)
            ctx.restoreGState()
        }
        if !reduced && isLive {
            let remaining = max(0, 1 - (now - introStart) / 0.65)
            ctx.setFillColor(inks.ocean.withAlphaComponent(remaining * remaining * 0.80).cgColor)
            ctx.fill(bounds)
        }
        ctx.restoreGState()
    }

    private var hoverHint: (String, CGRect)? {
        guard playback == nil, let hovered, let point = pointer, point.y < bounds.height - 34,
              let feature = plate?.features[hovered] else { return nil }
        let font = NSFont.systemFont(ofSize: 11.5, weight: .medium)
        let size = (feature.region.name as NSString).size(withAttributes: [.font: font])
        let width = size.width + 18
        let sizeOfLabel = CGSize(width: min(width, 200), height: 23)
        var space = MapLettering(size: bounds.size, surfaces: labelObstacles)
        guard let box = space.reserve(sizeOfLabel, centers: [
            CGPoint(x: point.x + sizeOfLabel.width/2 + 12, y: point.y + 20),
            CGPoint(x: point.x - sizeOfLabel.width/2 - 12, y: point.y + 20),
            CGPoint(x: point.x, y: point.y - 22)]) else { return nil }
        return (feature.region.name, box)
    }

    private func hit(at point: CGPoint) -> String? {
        let geometry = presentation
        let offset = CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY)
            .applying(geometry.transform.inverted())
        let view = geometry.view
        let local = CGPoint(x: offset.x + view.size.width / 2, y: offset.y + view.size.height / 2)
        guard view.chartBounds.contains(local), let coordinate = AtlasProjection.unproject(view.world(local)) else { return nil }
        return plate?.catalog.region(at: coordinate, includingPrefectures: view.showsPrefectureDetail)?.id
    }

    override func mouseMoved(with event: NSEvent) {
        guard isActive else { super.mouseMoved(with: event); return }
        guard !interaction.isGliding, interaction.source == nil, cameraFlight == nil, playback == nil else { return }
        let point = convert(event.locationInWindow, from: nil)
        pointer = point
        let id = hit(at: point)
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

    private func takeControl(at time: TimeInterval) {
        interaction.interrupt(at: time)
        usesOpeningFrame = false
        stopPlayback()
        clearArrival()
        cameraFlight = nil
        hovered = nil
        needsDisplay = true
        if interaction.needsFrame { animate() }
    }

    override func mouseDown(with event: NSEvent) {
        guard isActive else { super.mouseDown(with: event); return }
        window?.makeFirstResponder(self)
        caughtGlide = interaction.isGliding
        let time = event.timestamp
        takeControl(at: time)
        let point = convert(event.locationInWindow, from: nil)
        lastPoint = point
        downPoint = point
        dragged = false
        interaction.begin(.mouse, anchor: point, at: time)
    }

    private func dragMouse(to point: CGPoint, at time: TimeInterval) {
        guard let downPoint, interaction.source == .mouse else { return }
        if !dragged {
            guard hypot(point.x - downPoint.x, point.y - downPoint.y) >= 3 else { return }
            dragged = true
            NSCursor.closedHand.set()
        }
        let delta = CGPoint(x: point.x - lastPoint.x, y: point.y - lastPoint.y)
        lastPoint = point
        camera = interaction.translate(by: delta, at: time, camera: camera, limits: limits, reduced: reduced)
        needsDisplay = true
        if interaction.needsFrame { animate() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard isActive else { super.mouseDragged(with: event); return }
        dragMouse(to: convert(event.locationInWindow, from: nil), at: event.timestamp)
    }

    override func mouseUp(with event: NSEvent) {
        guard isActive else { super.mouseUp(with: event); return }
        defer {
            downPoint = nil
            dragged = false
            needsDisplay = true
            NSCursor.openHand.set()
        }
        guard interaction.source == .mouse else { return }
        let point = convert(event.locationInWindow, from: nil)
        dragMouse(to: point, at: event.timestamp)
        interaction.end(at: event.timestamp, camera: camera, limits: limits, reduced: reduced)
        if interaction.needsFrame { animate() }
        guard !dragged && !caughtGlide else { return }
        let id = hit(at: point)
        onSelection?(id)
        if event.clickCount == 2 {
            if let id { perform(.focus(id)) }
            else { zoom(at: point, by: 2) }
        }
    }

    override func magnify(with event: NSEvent) {
        guard isActive else { super.magnify(with: event); return }
        let delta = log1p(max(-0.98, event.magnification))
        receiveGesture(.pinch, phase: event.phase, delta: CGPoint(x: 0, y: delta),
                       anchor: convert(event.locationInWindow, from: nil), at: event.timestamp)
    }

    override func scrollWheel(with event: NSEvent) {
        guard isActive else { super.scrollWheel(with: event); return }
        // AppKit delivers an additional synthetic stream after a lift. Our
        // physical release already uses the final direct touch velocity.
        guard event.momentumPhase.isEmpty else { return }
        let anchor = convert(event.locationInWindow, from: nil)
        let precise = event.hasPreciseScrollingDeltas
        let zooming = !precise || event.modifierFlags.contains(.command)
        let source: MacMapInteraction.Source = !precise ? .wheel : (zooming ? .pinch : .trackpad)
        let delta: CGPoint
        if zooming {
            let step = event.scrollingDeltaY * (precise ? 0.014 : 0.12)
            delta = CGPoint(x: 0, y: max(-1, min(1, step)))
        } else {
            delta = CGPoint(x: event.scrollingDeltaX, y: event.scrollingDeltaY)
        }
        receiveGesture(source, phase: event.phase, delta: delta, anchor: anchor, at: event.timestamp)
    }

    /// Magnification and scrolling can end in either order. Only the stream
    /// that currently owns the camera may finish it or impart velocity.
    func receiveGesture(_ input: MacMapInteraction.Source, phase: NSEvent.Phase, delta: CGPoint,
                        anchor: CGPoint, at time: TimeInterval) {
        guard isActive, delta.x.isFinite, delta.y.isFinite, anchor.x.isFinite, anchor.y.isFinite else { return }
        if phase.contains(.cancelled) {
            guard interaction.source == input else { return }
            interaction.interrupt(at: time)
        } else {
            let ended = phase.contains(.ended)
            if ended && interaction.source != input { return }
            if phase.contains(.mayBegin) && delta == .zero {
                if interaction.isGliding { takeControl(at: time) }
                return
            }
            // Each wheel notch zooms under the current pointer. A change in
            // pointer position between notches is not a two-finger pan.
            if input == .wheel || phase.contains(.began) || interaction.source != input {
                guard phase.contains(.began) || delta != .zero else { return }
                takeControl(at: time)
                interaction.begin(input, anchor: anchor, at: time)
            }
            if input == .trackpad {
                camera = interaction.translate(by: delta, at: time, camera: camera, limits: limits, reduced: reduced)
            } else if !ended || delta.y != 0 {
                camera = interaction.magnify(by: delta.y, anchor: anchor, at: time,
                                             camera: camera, limits: limits, reduced: reduced)
            }
            if ended {
                interaction.end(at: time, camera: camera, limits: limits, reduced: reduced)
            } else if phase.isEmpty {
                interaction.endAfterQuietPeriod(at: time)
            }
        }
        needsDisplay = true
        if interaction.needsFrame { animate() }
    }

    private func zoom(at point: CGPoint, by factor: Double) {
        takeControl(at: CACurrentMediaTime())
        fly(to: limits.zoomed(camera, to: camera.zoom * factor, from: point, to: point), duration: 0.28)
    }

    override func keyDown(with event: NSEvent) {
        guard isActive else { super.keyDown(with: event); return }
        let delta: CGPoint
        switch event.keyCode {
        case 123: delta = CGPoint(x: 68, y: 0)
        case 124: delta = CGPoint(x: -68, y: 0)
        case 125: delta = CGPoint(x: 0, y: -68)
        case 126: delta = CGPoint(x: 0, y: 68)
        case 24, 69: perform(.zoomIn); return
        case 27, 78: perform(.zoomOut); return
        case 29, 82: perform(.world); return
        case 53: perform(.stop); onSelection?(nil); return
        default: super.keyDown(with: event); return
        }
        takeControl(at: event.timestamp)
        camera = limits.panned(camera, by: delta)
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
