// 问题：我到过世界的哪些地方？足迹边界和当前航段是地图的主角。
// 隐喻：一张能展开的旅行地图。海岸、经纬线、图例与比例尺都用于辨认真实地点。
// 温度：安静、清晰，操作时用短促响应，远行时让镜头留出地理距离。
// 舞台：地图铺满工作区。操作沿右侧收拢，地名为浮层和真实目的地让出空间。
import ImageIO
import SwiftUI

enum AtlasMapSpace {
    static let name = "Atlas.World.Chart"
}

struct MapObstacleFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, latest in latest }
    }
}

extension View {
    /// Record the actual printed area of a floating surface in the chart's flipped point coordinates.
    func atlasMapObstacle(_ id: String) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: MapObstacleFrames.self,
                                       value: [id: proxy.frame(in: .named(AtlasMapSpace.name))])
            }.allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

extension MapInks {
    var glassTint: Color { Color(nsColor: ocean).opacity(paper ? 0.14 : 0.24) }
}

struct MapRouteStory: Equatable {
    let routeID: String
    let title: String
    let from: String
    let to: String
    let arrived: Bool
}

struct AtlasMapView: View {
    let catalog: GeoCatalog
    let visitedIDs: Set<String>
    let routes: [AtlasRoute]
    @Binding var selection: String?
    var request: AtlasMapRequest? = nil
    var reduceMotion = false
    var isActive = true
    var labelObstacles: [CGRect] = []
    var noteFrame: CGRect?
    var onStory: ((MapRouteStory?) -> Void)?
    @State private var controlFrames: [String: CGRect] = [:]

    @ScaledMetric(relativeTo: .callout) private var labelPointSize: CGFloat = 11.5
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.atlasMotion) private var motion
    @AppStorage("atlas.map.paper") private var paper = false
    @State private var localRequest: (parent: UUID?, command: AtlasMapRequest)?
    @State private var playing: String?
    @State private var arrival: String?
    @State private var leg = 0
    @State private var showsAppearance = false
    @State private var showsRoutes = false

    private var glassTint: Color { MapInks(paper: paper).glassTint }
    private var playable: [AtlasRoute] { routes.filter { $0.stops.count > 1 } }
    private var activeRoute: AtlasRoute? { playing.flatMap { id in routes.first { $0.id == id } } }
    private var reduced: Bool { reduceMotion || systemReduceMotion || motion.reduced }
    private var effectiveRequest: AtlasMapRequest? {
        // A fresh external replay must reach the canvas with its route, in the same update.
        guard let localRequest, localRequest.parent == request?.id else { return request }
        return localRequest.command
    }

    private var story: MapRouteStory? {
        guard let id = arrival ?? playing, let route = routes.first(where: { $0.id == id }),
              route.stops.count >= 2 else { return nil }
        let index = arrival == nil ? min(leg, route.stops.count - 2) : route.stops.count - 2
        return MapRouteStory(routeID: id, title: route.title, from: route.stops[index].name,
                             to: route.stops[index + 1].name, arrived: arrival != nil)
    }

    var body: some View {
        CanvasBridge(catalog: catalog, visitedIDs: visitedIDs, routes: routes, selection: $selection,
                     paper: paper, reduced: reduced, isActive: isActive,
                     request: effectiveRequest,
                     obstacles: Array(controlFrames.values) + labelObstacles,
                     note: noteFrame.map { MapNote(frame: $0, strong: reduceTransparency || contrast == .increased) },
                     differentiated: differentiate || contrast == .increased, textScale: max(1, labelPointSize / 11.5),
                     onPlayback: { playing = $0; leg = 0 }, onLeg: { leg = $0 },
                     onArrival: { arrival = $0 })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .trailing) {
                VStack(alignment: .trailing, spacing: 9) {
                    VStack(spacing: 0) {
                        control("plus", "放大地图", id: "map.zoomIn") { send(.zoomIn) }
                        separator
                        control("minus", "缩小地图", id: "map.zoomOut") { send(.zoomOut) }
                    }
                    .padding(3).atlasGlass(radius: 20, tint: glassTint)
                    .atlasMapObstacle("map.zoom")
                    VStack(spacing: 0) {
                        control("globe.asia.australia", "查看世界全图", id: "map.world") { send(.world) }
                        if !visitedIDs.isEmpty {
                            control("scope", "定位所有足迹", id: "map.fit") { send(.fitVisited) }
                                .transition(motion.transition)
                        }
                        control("square.3.layers.3d", "地图外观", id: "map.appearance", selected: showsAppearance) {
                            showsAppearance.toggle()
                        }
                        .popover(isPresented: $showsAppearance, arrowEdge: .leading) {
                            MapAppearancePicker(paper: $paper, dismiss: { showsAppearance = false })
                        }
                    }
                    .padding(3).atlasGlass(radius: 20, tint: glassTint)
                    .atlasMapObstacle("map.geography")
                    if !playable.isEmpty {
                        replayControls
                            .atlasMapObstacle("map.player").transition(motion.transition)
                    }
                }
                .atlasGlassGroup(spacing: 5)
                .foregroundStyle(.primary)
                .environment(\.colorScheme, paper ? .light : .dark)
                .animation(reduced ? nil : motion.reveal, value: playing)
                .animation(reduced ? nil : motion.reveal, value: playable.isEmpty)
                .padding(.trailing, 20)
            }
            .coordinateSpace(name: AtlasMapSpace.name)
            .onPreferenceChange(MapObstacleFrames.self) { controlFrames = $0 }
            .clipped()
            .onChange(of: story) { _, new in onStory?(new) }
            .onChange(of: request) { _, _ in localRequest = nil }
            .onChange(of: isActive) { _, active in
                if !active {
                    showsAppearance = false
                    showsRoutes = false
                    arrival = nil
                    playing = nil
                }
            }
    }

    @ViewBuilder private var replayControls: some View {
        if let route = activeRoute, route.stops.count > 1 {
            let index = min(leg, route.stops.count - 2)
            HStack(spacing: 4) {
                VStack(alignment: .leading, spacing: 3) {
                    let total = route.stops.count - 1
                    HStack(spacing: 5) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").accessibilityHidden(true)
                        Text("航段 \(index + 1) / \(total)").monospacedDigit()
                            .contentTransition(reduced ? .identity : .numericText())
                    }.font(.caption.weight(.semibold))
                    if onStory == nil {
                        Text(route.stops[index].name + " → " + route.stops[index + 1].name)
                            .font(.callout.weight(.semibold)).lineLimit(2)
                            .id(index).transition(.opacity)
                    } else {
                        // The map margin carries the place names. The rail follows the current leg.
                        legStrip(index: index, count: total)
                    }
                }
                .padding(.vertical, 4).padding(.leading, 10)
                .frame(width: onStory == nil ? 156 : 107, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(route.title + "，第\(index + 1)段，共\(route.stops.count - 1)段，从"
                                    + route.stops[index].name + "到" + route.stops[index + 1].name)
                control("stop.fill", "停止回放" + route.title, id: "map.replay.stop") { send(.stop) }
            }
            .animation(reduced ? nil : motion.reveal, value: leg)
            .padding(3)
            .atlasGlass(radius: 20, tint: glassTint)
        } else {
            Button {
                if playable.count == 1, let route = playable.first { send(.playRoute(route.id)) }
                else { showsRoutes.toggle() }
            } label: {
                Image(systemName: "play.fill").font(.callout.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .atlasMapObstacle("map.replay")
            }
            .buttonStyle(MapControlStyle(selected: showsRoutes))
            .accessibilityIdentifier("map.replay")
            .accessibilityLabel("回放旅行路线")
            .help("回放旅行路线")
            .padding(3)
            .atlasGlass(radius: 20, tint: glassTint, interactive: true)
            .popover(isPresented: $showsRoutes, arrowEdge: .leading) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("回放路线").font(.headline).padding(.horizontal, 9)
                    ScrollView {
                        VStack(spacing: 1) {
                            ForEach(playable) { route in
                                Button {
                                    showsRoutes = false
                                    send(.playRoute(route.id))
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "play.fill").font(.caption)
                                        Text(route.title).lineLimit(1)
                                        Spacer(minLength: 14)
                                        Text("\(route.stops.count) 站").font(.caption).foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 9).frame(height: 32)
                                }
                                .buttonStyle(MapControlStyle())
                            }
                        }
                    }
                    .frame(height: min(228, CGFloat(playable.count * 33)))
                }
                .padding(12).frame(width: 240)
            }
        }
    }

    private func legStrip(index: Int, count: Int) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let length = width / CGFloat(count)
            let gap = min(3, length / 4)
            Capsule().fill(.primary.opacity(0.22))
            Capsule().fill(.primary)
                .frame(width: max(3, length - gap))
                .offset(x: min(length * CGFloat(index), width - 3))
        }.frame(height: 3).accessibilityHidden(true)
    }

    private var separator: some View {
        Rectangle().fill(.primary.opacity(0.18)).frame(width: 17, height: 1).accessibilityHidden(true)
    }

    private func control(_ icon: String, _ label: String, id: String, selected: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .frame(width: 34, height: 34)
                .atlasMapObstacle(id)
        }
        .buttonStyle(MapControlStyle(selected: selected))
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
        .help(label)
    }

    private func send(_ action: AtlasMapRequest.Action) {
        localRequest = (request?.id, AtlasMapRequest(action: action))
    }
}

private struct MapControlStyle: ButtonStyle {
    var selected = false
    @State private var hovering = false
    @Environment(\.atlasMotion) private var motion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.22 : (selected || hovering ? 0.12 : 0)),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !motion.reduced ? 0.96 : 1)
            .animation(motion.response, value: configuration.isPressed)
            .animation(motion.response, value: hovering)
            .onHover { hovering = $0 }
    }
}

@MainActor
enum AtlasPlateThumbnails {
    static let images: [Bool: NSImage] = {
        var result: [Bool: NSImage] = [:]
        for isPaper in [false, true] {
            let name = isPaper ? "AtlasPaperPlate" : "AtlasBluePlate"
            guard let url = AtlasResources.bundle.url(forResource: name, withExtension: "png"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 410
                  ] as CFDictionary) else { continue }
            result[isPaper] = NSImage(cgImage: thumbnail, size: .zero)
        }
        return result
    }()
}

private struct MapAppearancePicker: View {
    @Binding var paper: Bool
    let dismiss: () -> Void
    @Environment(\.atlasMotion) private var motion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("地图外观").font(.headline)
            HStack(spacing: 10) {
                swatch(false, name: "海图蓝")
                swatch(true, name: "纸本色")
            }
        }
        .padding(16)
    }

    private func swatch(_ isPaper: Bool, name: String) -> some View {
        Button {
            withAnimation(motion.reveal) { paper = isPaper }
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                ZStack {
                    Color(nsColor: MapInks(paper: isPaper).ocean)
                    if let image = AtlasPlateThumbnails.images[isPaper] {
                        Image(nsImage: image).resizable().scaledToFill()
                    }
                }
                .frame(width: 104, height: 57)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.primary.opacity(0.18), lineWidth: 1))
                HStack {
                    Text(name).font(.callout.weight(.medium))
                    Spacer()
                    if paper == isPaper { Image(systemName: "checkmark.circle.fill").font(.system(size: 12)) }
                }
                .padding(.horizontal, 2)
            }
            .padding(4).frame(width: 112)
        }
        .buttonStyle(MapControlStyle(selected: paper == isPaper))
        .accessibilityLabel(name)
        .accessibilityAddTraits(paper == isPaper ? .isSelected : [])
        .accessibilityIdentifier(isPaper ? "map.appearance.paper" : "map.appearance.blue")
    }
}

@MainActor
private struct CanvasBridge: NSViewRepresentable {
    let catalog: GeoCatalog
    let visitedIDs: Set<String>
    let routes: [AtlasRoute]
    @Binding var selection: String?
    let paper: Bool
    let reduced: Bool
    let isActive: Bool
    let request: AtlasMapRequest?
    let obstacles: [CGRect]
    let note: MapNote?
    let differentiated: Bool
    let textScale: CGFloat
    let onPlayback: (String?) -> Void
    let onLeg: (Int) -> Void
    let onArrival: (String?) -> Void

    func makeNSView(context: Context) -> AtlasMapCanvas { AtlasMapCanvas(frame: .zero) }
    func updateNSView(_ view: AtlasMapCanvas, context: Context) {
        view.onSelection = { id in selection = id }
        view.onPlayback = { id in DispatchQueue.main.async { onPlayback(id) } }
        view.onPlaybackLeg = { index in DispatchQueue.main.async { onLeg(index) } }
        view.onArrival = { id in DispatchQueue.main.async { onArrival(id) } }
        view.update(catalog: catalog, visited: visitedIDs, routes: routes, selection: selection,
                    paper: paper, reduced: reduced, request: request, isActive: isActive,
                    obstacles: obstacles, differentiated: differentiated, textScale: textScale, note: note)
    }
    static func dismantleNSView(_ view: AtlasMapCanvas, coordinator: ()) { view.shutdown() }
}
