import UIKit
import QuartzCore

struct PhoneMapStory: Equatable {
    let title: String
    let from: String
    let to: String
    let leg: Int
    let total: Int
    let arrived: Bool
}

@MainActor
final class PhoneMapCanvas: UIView, UIGestureRecognizerDelegate {
    var onPlace: ((GeoPlace?) -> Void)?
    var onStory: ((PhoneMapStory?) -> Void)?
    var onConsumed: ((UUID) -> Void)?
    var onShare: ((AtlasExportScope, UIImage) -> Void)?
    private let mapSurface = CALayer()
    private let basemap = PhoneBasemapLayer()
    private let footprints = PhoneFootprintLayer()
    private let focus = PhoneFootprintLayer()
    private let lettering = PhoneMapInkLayer()
    private let wash = PhoneMapWashView()
    private var visitsRevision = 0
    private var focusRevision = 0
    private var ink = PhoneChartInk(paper: false)
    private var plate: PhoneChartPlate?
    private var visited: Set<String> = []
    private var visitFeatures: [PhoneChartPlate.Feature] = []
    private var selected: GeoPlace?
    private var drawings: [PhoneChartRoute] = []
    private var routes: [AtlasRoute] = []
    private var storedCamera = MapCamera()
    private var limits: PhoneCameraLimits { PhoneCameraLimits(size: bounds.size) }
    private(set) var camera: MapCamera {
        get { limits.constrained(storedCamera) }
        set { storedCamera = limits.constrained(newValue) }
    }
    private var panMotion = PhonePanMotion()
    private var pinchMotion = PhonePinchMotion()
    private var remainingFinger: CGPoint?
    private var pairChanged = false
    private var flight: MapCameraFlight?
    private var play: (route: PhoneChartRoute, start: Double)?
    private var story: PhoneMapStory?
    private var arrival: AtlasRouteStop?
    private var previousSize = CGSize.zero
    private var opening = true
    private var paper = false
    private var reduced = false
    private var differentiated = false
    private var active = true
    private var obstacles: [CGRect] = []
    private var annotation: CGRect?
    private var strongInk = false
    private var visibleRequest: UUID?
    private var pending: AtlasMapRequest?
    private var clock: CADisplayLink?
    private var lastFrame = 0.0
    private var added: [String: Double] = [:]
    private var selectedAt = -Double.infinity
    private var fontScale: CGFloat = 1

    private var viewPort: MapViewport { MapViewport(size: bounds.size, camera: camera, wrapsHorizontally: true) }
    private var ready: Bool { active && bounds.width > 20 && bounds.height > 20 && plate != nil }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        clipsToBounds = true
        layer.backgroundColor = ink.sea.cgColor
        layer.addSublayer(mapSurface)
        for surface in [basemap.terrain, footprints, basemap.cityBorders, focus, lettering] {
            mapSurface.addSublayer(surface)
        }
        addSubview(wash)
        isAccessibilityElement = true
        accessibilityTraits = [.image, .adjustable]
        accessibilityLabel = "交互式旅行地图"
        accessibilityIdentifier = "phone.map.canvas"
        accessibilityHint = "上下轻扫缩放，更多操作可平移地图或逐个浏览到访地区。"
        let pan = PhoneMapPanRecognizer(target: self, action: #selector(drag(_:)))
        pan.maximumNumberOfTouches = 2
        pan.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinch(_:)))
        pinch.delegate = self
        let tap = UITapGestureRecognizer(target: self, action: #selector(tap(_:)))
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        double.numberOfTapsRequired = 2
        tap.delegate = self
        tap.require(toFail: double)
        for gesture in [pan,pinch,tap,double] { addGestureRecognizer(gesture) }
        setupActions()
    }
    required init?(coder: NSCoder) { nil }

    func update(catalog: GeoCatalog, visited: Set<String>, routes: [AtlasRoute], selected: GeoPlace?,
                paper: Bool, reduced: Bool, differentiated: Bool, active: Bool, fontScale: CGFloat,
                obstacles: [CGRect], annotation: CGRect?, strongInk: Bool, request: AtlasMapRequest?) {
        let wasActive = self.active
        self.active = active
        if !active {
            if wasActive { suspend() }
            return
        }
        var dirty = !wasActive
        let initial = plate?.catalog !== catalog
        if initial {
            resetTouchMotion()
            plate = PhoneChartPlate(catalog: catalog)
            opening = true
            dirty = true
        }
        if self.reduced != reduced {
            self.reduced = reduced
            if reduced {
                resetTouchMotion()
                if let end = flight?.to { camera = end; flight = nil }
                if let play { complete(play.route) }
                added.removeAll()
                layer.removeAnimation(forKey: "map.ink")
            }
            dirty = true
        }
        if self.visited != visited || initial {
            if !initial && !reduced {
                let now = CACurrentMediaTime()
                for id in visited.subtracting(self.visited) { added[id] = now }
                if !added.isEmpty { startClock() }
            }
            visitsRevision += 1
            self.visited = visited
            visitFeatures = visited.compactMap { plate?.features[$0] }.sorted { $0.region.kind == .country && $1.region.kind == .prefecture }
            setupActions()
            dirty = true
        }
        if self.routes != routes {
            if let play, !routes.contains(play.route.drawing.route) { cancel() }
            let old = Dictionary(drawings.map { ($0.drawing.route.id,$0) }, uniquingKeysWith: { a,_ in a })
            drawings = routes.map { route in
                if let item = old[route.id], item.drawing.route == route { return item }
                return PhoneChartRoute(route)
            }
            self.routes = routes
            dirty = true
        }
        if initial || self.selected != selected {
            focusRevision += 1
            self.selected = selected
            arrival = nil
            selectedAt = selected == nil ? -.infinity : CACurrentMediaTime()
            if selected != nil && !reduced { startClock() }
            dirty = true
        }
        if self.paper != paper {
            if window != nil && !initial && !reduced {
                let fade = CATransition()
                fade.type = .fade; fade.duration = 0.24
                layer.add(fade, forKey: "map.ink")
            }
            self.paper = paper
            ink = PhoneChartInk(paper: paper)
            dirty = true
        }
        if self.obstacles != obstacles || self.differentiated != differentiated || self.fontScale != fontScale ||
            self.annotation != annotation || self.strongInk != strongInk {
            self.annotation = annotation; self.strongInk = strongInk
            self.obstacles = obstacles; self.differentiated = differentiated; self.fontScale = fontScale
            dirty = true
        }
        if let request, request.id != visibleRequest { pending = request }
        updateViewport()
        consume()
        accessibilityValue = "已到访 \(visited.count) 个地区" + (selected.map { "，当前选择" + $0.name } ?? "")
        if dirty { setNeedsLayout() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateViewport()
        consume()
        if ready { updateLayers() }
    }

    private func updateViewport() {
        guard ready else { return }
        if previousSize != bounds.size {
            resetTouchMotion()
            let oldSize = previousSize
            previousSize = bounds.size
            if !opening, oldSize.width > 0, oldSize.height > 0 {
                // Rotation keeps the fraction of the pole-to-pole span on screen.
                camera = limits.resized(storedCamera, from: oldSize)
                if let prior = flight {
                    let now = CACurrentMediaTime()
                    let target = limits.resized(prior.to, from: oldSize)
                    let remaining = prior.start + prior.duration - now
                    if remaining > 0 {
                        flight = MapCameraFlight(from: camera, to: target, viewport: viewPort, start: now, duration: remaining)
                    } else {
                        camera = target
                        flight = nil
                    }
                }
            }
            setNeedsLayout()
        }
        frameInitialMap()
    }

    private func frameInitialMap() {
        guard opening, ready else { return }
        if let target = plate?.fit(ids: visited, in: bounds.size, near: camera.center) { camera = target }
        else {
            // A portrait sheet opens on Eurasia. The world control returns to the pole-to-pole scale.
            let scale = max(bounds.width / 360, bounds.height / (2 * AtlasProjection.polarY))
            camera = MapCamera(center: CGPoint(x: max(0, 1 - bounds.width / (360 * scale)) * 116, y: -6),
                               zoom: scale / viewPort.baseScale)
        }
    }

    private func consume() {
        guard ready, let request = pending else { return }
        pending = nil; visibleRequest = request.id
        apply(request.action)
        onConsumed?(request.id)
    }

    func apply(_ action: AtlasMapRequest.Action) {
        guard ready, let plate else { return }
        switch action {
        case .stop: cancel()
        case .zoomIn: zoomAt(CGPoint(x: bounds.midX, y: bounds.midY), by: 1.65, animated: true)
        case .zoomOut: zoomAt(CGPoint(x: bounds.midX, y: bounds.midY), by: 1/1.65, animated: true)
        case .world:
            cancel()
            fly(MapCamera(center: .zero, zoom: 1))
        case .fitVisited, .focus:
            cancel()
            let ids: Set<String>
            if case .focus(let id) = action { ids = [id] } else { ids = visited }
            if let target = plate.fit(ids: ids, in: bounds.size, near: camera.center) { fly(target) }
        case .locate(let stop):
            cancel()
            arrival = stop
            fly(MapCamera(center: AtlasProjection.project(stop.coordinate), zoom: max(32, min(camera.zoom, 95))))
        case .playRoute(let id):
            guard let route = drawings.first(where: { $0.drawing.route.id == id }),
                  let first = route.drawing.legs.first, let p = first.points.first else { return }
            cancel()
            if reduced {
                complete(route)
            } else {
                setStory(storyFor(route, leg: 0, arrived: false))
                play = (route, CACurrentMediaTime() + 0.60)
                fly(MapCamera(center: p, zoom: guideZoom(first)), duration: 0.60)
                startClock()
            }
        case .exportPNG(let scope):
            shareMap(scope, plate: plate)
            return
        }
        opening = false
    }

    private func shareMap(_ scope: AtlasExportScope, plate: PhoneChartPlate) {
        let viewport = scope.viewport(in: plate.catalog)
        let mapSize = viewport.size
        let size = CGSize(width: mapSize.width, height: mapSize.height + scope.footerHeight)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 1
        format.preferredRange = .standard
        let ink = PhoneChartInk(paper: paper)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            drawPrint(in: renderer.cgContext, view: viewport, plate: plate, ink: ink, scope: scope)
            let footer = CGRect(x: 0, y: mapSize.height, width: mapSize.width, height: scope.footerHeight)
            renderer.cgContext.setFillColor(ink.sea.cgColor)
            renderer.cgContext.fill(footer)
            let title = "Atlas  ·  " + scope.title
            let credit = GeoCatalog.mapCredit as NSString
            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 18, weight: .semibold), .foregroundColor: ink.text
            ]
            let creditAttributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 15), .foregroundColor: ink.text
            ]
            let titleSize = (title as NSString).size(withAttributes: titleAttributes)
            let creditSize = credit.size(withAttributes: creditAttributes)
            (title as NSString).draw(at: CGPoint(x: 24, y: footer.midY - titleSize.height / 2), withAttributes: titleAttributes)
            credit.draw(at: CGPoint(x: footer.maxX - creditSize.width - 24, y: footer.midY - creditSize.height / 2),
                        withAttributes: creditAttributes)
        }
        onShare?(scope, image)
    }

    private func storyFor(_ chart: PhoneChartRoute, leg: Int, arrived: Bool) -> PhoneMapStory {
        let route = chart.drawing.route
        return PhoneMapStory(title: route.title, from: route.stops[leg].name, to: route.stops[leg+1].name,
                             leg: leg, total: chart.drawing.legs.count, arrived: arrived)
    }
    private func setStory(_ value: PhoneMapStory?) {
        if value != story { story = value; onStory?(value) }
    }
    private func complete(_ route: PhoneChartRoute) {
        guard let leg = route.drawing.legs.last, let end = leg.points.last else { return }
        camera = MapCamera(center: CGPoint(x: AtlasProjection.nearestLongitude(end.x, to: camera.center.x), y: end.y),
                           zoom: guideZoom(leg))
        flight = nil; play = nil
        arrival = route.drawing.route.stops.last
        setStory(storyFor(route, leg: route.drawing.legs.count-1, arrived: true))
        setNeedsLayout()
    }
    private func guideZoom(_ leg: AtlasRouteLeg) -> Double {
        let scale = min(bounds.width * 0.78 / max(8, leg.bounds.width), bounds.height * 0.52 / max(8, leg.bounds.height))
        return min(50, max(1.7, scale / viewPort.baseScale))
    }
    private func fly(_ destination: MapCamera, duration: Double = 0.51) {
        var proposal = destination
        proposal.center.x = AtlasProjection.nearestLongitude(destination.center.x, to: camera.center.x)
        let target = limits.constrained(proposal)
        if reduced { camera = target; flight = nil; setNeedsLayout(); return }
        flight = MapCameraFlight(from: camera, to: target, viewport: viewPort, start: CACurrentMediaTime(), duration: duration)
        startClock()
    }
    private func resetTouchMotion() {
        panMotion = PhonePanMotion()
        pinchMotion = PhonePinchMotion()
        remainingFinger = nil
        pairChanged = false
    }

    private var touchMotionActive: Bool { panMotion.needsFrame || pinchMotion.needsFrame }

    private func startClock() {
        guard active, let window else { return }
        let displayMaximum = Float(window.windowScene?.screen.maximumFramesPerSecond ?? 60)
        let preferred: Float = touchMotionActive ? displayMaximum : min(60, displayMaximum)
        if let clock {
            if clock.preferredFrameRateRange.preferred != preferred {
                clock.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: preferred, preferred: preferred)
            }
            return
        }
        lastFrame = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: preferred, preferred: preferred)
        link.add(to: .main, forMode: .common)
        clock = link
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            suspend()
        } else {
            setNeedsLayout()
            if play != nil || flight != nil || !added.isEmpty { startClock() }
        }
    }
    func suspend() {
        clock?.invalidate(); clock = nil
        basemap.suspend()
        resetTouchMotion()
        cancel()
        pending = nil
        added.removeAll()
    }
    private func cancel() {
        panMotion.interrupt()
        pinchMotion.interrupt(at: CACurrentMediaTime())
        remainingFinger = nil
        pairChanged = false
        if touchMotionActive { startClock() }
        flight = nil; play = nil; arrival = nil
        setStory(nil)
        setNeedsLayout()
    }
    @objc private func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let delta = min(0.1, max(0.001, now-lastFrame))
        lastFrame = now
        if panMotion.needsFrame {
            camera = panMotion.advance(to: link.timestamp, camera: camera, limits: limits)
        }
        if pinchMotion.needsFrame {
            camera = pinchMotion.advance(to: link.timestamp, camera: camera, limits: limits)
        }
        if let f = flight {
            let t = min(1, max(0, (now-f.start)/f.duration))
            camera = f.position(at: t)
            if t == 1 { camera = f.to; flight = nil }
        }
        if let play, now >= play.start {
            let drawing = play.route.drawing
            let elapsed = now-play.start
            if elapsed >= drawing.duration { complete(play.route) }
            else if let p = drawing.position(at: elapsed) {
                let leg = drawing.legs[p.leg]
                let head = leg.point(at: p.fraction), k = 1 - exp(-delta * 5)
                var follow = camera
                follow.center.x += (AtlasProjection.nearestLongitude(head.x, to: follow.center.x) - follow.center.x) * k
                follow.center.y += (head.y - follow.center.y) * k
                follow.zoom += (guideZoom(leg) - follow.zoom) * k
                camera = follow
                setStory(storyFor(play.route, leg: p.leg, arrived: false))
            }
        }
        added = added.filter { now - $0.value < 0.65 }
        setNeedsLayout()
        if !touchMotionActive && flight == nil && play == nil && added.isEmpty && now - selectedAt > 0.32 {
            clock?.invalidate(); clock = nil
        }
    }

    private var presentation: PhoneMapPresentation {
        let pull = camera.zoom > limits.minimumZoom ? panMotion.edgePull : 0
        return PhoneMapPresentation(viewport: viewPort, pinch: pinchMotion, pull: pull)
    }

    /// A pan and a display-link tick can arrive in the same run-loop turn. Layout
    /// commits their final camera once, with all map layers at the same position.
    private func updateLayers() {
        guard let plate else { return }
        let geometry = presentation
        let view = geometry.view
        let now = clock == nil ? CACurrentMediaTime() : max(lastFrame, CACurrentMediaTime())
        let displayScale = traitCollection.displayScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.backgroundColor = ink.sea.cgColor
        // The approached pole remains fixed at the glass. Stretch the map very
        // slightly into the opposite edge, leaving all controls and notes still.
        mapSurface.bounds = CGRect(origin: .zero, size: view.size)
        mapSurface.position = CGPoint(x: bounds.midX, y: bounds.midY)
        mapSurface.setAffineTransform(geometry.transform)
        basemap.update(plate: plate, view: view, paper: paper, displayScale: displayScale)
        footprints.update(view: view, plate: plate, features: visitFeatures, revision: visitsRevision,
                          ink: ink, selection: false, hatch: differentiated,
                          opacity: added.mapValues { min(1, max(0, (now - $0) / 0.65)) }, displayScale: displayScale)
        let selectedFeature = selected.flatMap { plate.features[$0.regionID] }
        let selectionAmount = reduced ? 1 : min(1, max(0, (now - selectedAt) / 0.30))
        focus.update(view: view, plate: plate, features: selectedFeature.map { [$0] } ?? [], revision: focusRevision,
                     ink: ink, selection: true, hatch: false,
                     opacity: selectedFeature.flatMap { selectionAmount < 1 ? [$0.region.id: selectionAmount] : nil } ?? [:],
                     displayScale: displayScale)
        var priority: [AtlasRouteStop] = []
        if let arrival { priority.append(arrival) }
        if let selected {
            priority.append(AtlasRouteStop(name: selected.name, latitude: selected.coordinate.latitude,
                                           longitude: selected.coordinate.longitude))
        }
        let progress = play.flatMap { $0.route.drawing.position(at: max(0, now - $0.start)) }
        if let play, let progress {
            let stops = play.route.drawing.route.stops
            priority.append(stops[progress.leg + 1])
            priority.append(stops[progress.leg])
        } else if drawings.count == 1, let stops = drawings.first?.drawing.route.stops,
                  let first = stops.first, let last = stops.last {
            priority += [first, last]
        }
        let exclusions = geometry.transform.isIdentity ? obstacles : obstacles.map { mapSurface.convert($0, from: layer) }
        lettering.update(view: view, plate: plate, ink: ink, visited: visited, drawings: drawings,
                         playing: play?.route.drawing.route.id, progress: progress, time: now,
                         priority: priority, obstacles: exclusions, fontScale: fontScale, displayScale: displayScale)
        wash.update(note: annotation, within: bounds, ink: ink, strong: strongInk)
    }

    private func drawPrint(in ctx: CGContext, view: MapViewport, plate: PhoneChartPlate,
                           ink: PhoneChartInk, scope: AtlasExportScope) {
        ctx.setFillColor(ink.sea.cgColor)
        ctx.fill(CGRect(origin: .zero, size: view.size))
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: view.chartBounds)
        plate.draw(in: ctx, view: view, ink: ink, visits: visitFeatures, selected: nil,
                   arrivals: [:], selectionAmount: 1, differentiate: differentiated, printing: true)
        PhoneChartArtwork.grid(in: ctx, view: view, ink: ink)
        for route in drawings {
            PhoneChartArtwork.route(route, in: ctx, view: view, ink: ink, active: nil, dim: false, time: 0)
        }
        var priority: [AtlasRouteStop] = []
        if drawings.count == 1, let stops = drawings.first?.drawing.route.stops, let first = stops.first, let last = stops.last {
            priority = [first, last]
        }
        PhoneChartArtwork.labels(in: ctx, view: view, plate: plate, ink: ink, visited: visited, priority: priority,
                                obstacles: [], fontScale: 1.55, prefectureLabels: scope == .china)
    }

    func place(at point: CGPoint) -> GeoPlace? {
        guard let plate, ready else { return nil }
        let geometry = presentation
        let view = geometry.view
        let point = geometry.transform.isIdentity ? point : mapSurface.convert(point, from: layer)
        guard view.chartBounds.contains(point), let coordinate = AtlasProjection.unproject(view.world(point)),
              let region = plate.catalog.region(at: coordinate, includingPrefectures: view.scale >= 12) else { return nil }
        return plate.catalog.place(for: region)
    }

    @objc private func tap(_ g: UITapGestureRecognizer) {
        guard ready else { return }
        cancel(); opening = false
        let place = place(at: g.location(in: self))
        if selected?.id != place?.id { UISelectionFeedbackGenerator().selectionChanged() }
        onPlace?(place)
    }
    @objc private func doubleTap(_ g: UITapGestureRecognizer) { zoomAt(g.location(in: self), by: 2, animated: true) }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // A finger can be replaced without moving the survivor far enough to pan.
        // Rebase the next pair even if UIKit keeps the original pinch alive.
        if gestureRecognizer is UIPinchGestureRecognizer && pinchMotion.isTracking {
            pairChanged = true
        }
        // Brake on contact, before UIKit waits for the pan threshold or a second tap.
        // A touch that caught a moving sheet must not also select a place.
        if gestureRecognizer is UITapGestureRecognizer && (panMotion.isCoasting || pinchMotion.needsFrame) {
            panMotion.interrupt()
            pinchMotion.interrupt(at: CACurrentMediaTime())
            return false
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer.view === self, other.view === self else { return false }
        return (gestureRecognizer is UIPanGestureRecognizer && other is UIPinchGestureRecognizer) ||
               (gestureRecognizer is UIPinchGestureRecognizer && other is UIPanGestureRecognizer)
    }

    @objc private func drag(_ gesture: UIPanGestureRecognizer) {
        guard ready else { return }
        let time = CACurrentMediaTime()
        let survivor = (gesture as? PhoneMapPanRecognizer)?.survivor
        if pinchMotion.isTracking || (survivor != nil && !panMotion.isTracking) {
            // UIKit can keep the pinch alive until *both* fingers lift. Transfer
            // only after the remaining finger actually moves, not on staggered lift.
            guard gesture.numberOfTouches == 1, gesture.state == .changed || gesture.state == .began else { return }
            let point = gesture.location(in: self)
            let origin = survivor ?? remainingFinger ?? point
            remainingFinger = origin
            let delta = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
            guard hypot(delta.x, delta.y) >= 2 else { return }
            // Discard two-finger velocity once, at the ownership change.
            gesture.setTranslation(delta, in: self)
            cancel()
            panMotion.begin(at: time)
        } else if gesture.state == .began {
            cancel()
            opening = false
            panMotion.begin(at: time)
        }
        guard panMotion.isTracking else { return }
        switch gesture.state {
        case .began, .changed, .ended:
            // Use cumulative translation. Resetting the recognizer after each
            // sample would also reset UIKit's release velocity.
            let velocity = gesture.velocity(in: self)
            let next = panMotion.track(translation: gesture.translation(in: self), velocity: velocity, at: time,
                                       camera: camera, limits: limits, reduced: reduced)
            if camera != next {
                camera = next
                setNeedsLayout()
            }
            if gesture.state == .ended {
                panMotion.release(velocity: velocity, at: time, camera: camera, limits: limits, reduced: reduced)
            }
        case .cancelled, .failed:
            panMotion.interrupt()
        default:
            return
        }
        if panMotion.needsFrame { startClock() }
    }

    @objc private func pinch(_ gesture: UIPinchGestureRecognizer) {
        guard ready else { return }
        let time = CACurrentMediaTime()
        switch gesture.state {
        case .began, .changed:
            guard gesture.numberOfTouches == 2, gesture.scale.isFinite, gesture.scale > 0 else { return }
            let midpoint = gesture.location(in: self)
            guard midpoint.x.isFinite, midpoint.y.isFinite else { return }
            if gesture.state == .began || pairChanged || (!pinchMotion.isTracking && panMotion.isTracking) {
                cancel()
                opening = false
                // The same recognizer may resume after a one-finger interlude.
                let initial = gesture.state == .began ? 1 : gesture.scale
                pinchMotion.begin(at: midpoint, scale: initial)
            }
            guard pinchMotion.isTracking else { return }
            remainingFinger = nil
            camera = pinchMotion.track(scale: gesture.scale, velocity: gesture.velocity, midpoint: midpoint,
                                       at: time, camera: camera, limits: limits, reduced: reduced)
            setNeedsLayout()
        case .ended:
            // The recognizer's terminal location can be the last finger, or zero.
            // The motion keeps the last actual midpoint throughout the glide.
            pinchMotion.release(velocity: gesture.velocity, at: time, camera: camera, reduced: reduced)
        case .cancelled, .failed:
            pinchMotion.interrupt(at: time)
        default:
            return
        }
        if touchMotionActive { startClock() }
    }

    private func zoomAt(_ p: CGPoint, by factor: Double, animated: Bool) {
        guard ready else { return }
        let next = (flight?.to.zoom ?? camera.zoom) * factor
        cancel(); opening = false
        let target = limits.zoomed(camera, to: next, from: p, to: p)
        if animated { fly(target, duration: 0.28) }
        else { camera = target; setNeedsLayout() }
    }

    override func accessibilityIncrement() { apply(.zoomIn) }
    override func accessibilityDecrement() { apply(.zoomOut) }
    private func setupActions() {
        var actions: [UIAccessibilityCustomAction] = []
        func action(_ name: String, _ block: @escaping (PhoneMapCanvas) -> Void) {
            actions.append(UIAccessibilityCustomAction(name: name) { [weak self] _ in
                guard let self, self.ready else { return false }
                block(self); return true
            })
        }
        action("回到世界视图") { $0.apply(.world) }
        for (name, delta) in [("向东平移",CGPoint(x:1,y:0)),("向西平移",CGPoint(x:-1,y:0)),
                              ("向北平移",CGPoint(x:0,y:-1)),("向南平移",CGPoint(x:0,y:1))] {
            action(name) { map in
                map.cancel(); map.opening = false
                var target = map.camera
                target.center.x += delta.x * map.viewPort.extent.width * 0.25
                target.center.y += delta.y * map.viewPort.extent.height * 0.25
                map.fly(target)
            }
        }
        if !visited.isEmpty {
            action("定位所有足迹") { $0.apply(.fitVisited) }
            action("下一个到访地区") { map in
                let ids = map.visited.sorted()
                guard let plate = map.plate, !ids.isEmpty else { return }
                let i = map.selected.flatMap { ids.firstIndex(of: $0.regionID) } ?? -1
                let id = ids[(i+1)%ids.count]
                if let region = plate.catalog.regionsByID[id] {
                    let place = plate.catalog.place(for: region)
                    map.onPlace?(place)
                    map.apply(.focus(id))
                    UIAccessibility.post(notification: .announcement, argument: place.name)
                }
            }
        }
        accessibilityCustomActions = actions
    }
}

/// Keep the exact position of the surviving finger even if a symmetric pinch
/// has not crossed the native pan recognizer's translation threshold yet.
@MainActor
private final class PhoneMapPanRecognizer: UIPanGestureRecognizer {
    private(set) var survivor: CGPoint?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        survivor = nil
        super.touchesBegan(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        let remaining = event.touches(for: self)?.filter {
            !touches.contains($0) && $0.phase != .ended && $0.phase != .cancelled
        }
        if let remaining, remaining.count == 1 {
            survivor = remaining.first?.location(in: view)
        }
        super.touchesEnded(touches, with: event)
    }
}
