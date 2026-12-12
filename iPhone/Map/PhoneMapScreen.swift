// 我去过哪里，下一笔记忆该落在哪里？边界与真实路线给出答案。
// 一张可单手翻动的旅行地图，最近一站写在地图下缘。
// 海图墨和暖纸维持安静的阅读温度，琥珀色专指已到访区域。
// 地图就是舞台。搜索与镜头工具浮在边缘，文字为手指和地名让出空间。
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct PhoneMapScreen: View {
    let catalog: GeoCatalog
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: PhoneState
    @EnvironmentObject private var location: PhoneLocation
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var systemReduce
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("atlas.map.paper") private var paper = false
    @AppStorage("atlas.reduceMotion") private var disableMotion = false
    @ScaledMetric(relativeTo: .callout) private var labelSize: CGFloat = 12
    @StateObject private var journal: PhoneMapJournal
    @State private var story: PhoneMapStory?
    @State private var share: PhoneMapShare?
    @State private var preparingShare = false
    @State private var locationSettings = false
    @State private var suggestedPlace: GeoPlace?
    @State private var frames: [String: CGRect] = [:]

    init(catalog: GeoCatalog, library: TravelLibrary, state: PhoneState) {
        self.catalog = catalog
        self.library = library
        self.state = state
        _journal = StateObject(wrappedValue: PhoneMapJournal(catalog: catalog, library: library))
    }

    private var reduce: Bool { systemReduce || disableMotion }
    private var transition: Animation? { reduce ? nil : .spring(duration: 0.28, bounce: 0) }

    var body: some View {
        GeometryReader { proxy in
            let index = journal.index
            let route = index.mapRoute(state.routeID)
            let landscape = proxy.size.width > proxy.size.height * 1.24
            ZStack {
                PhoneMapBridge(catalog: catalog, visited: index.visitedIDs,
                               routes: route.map { [$0] } ?? [],
                               selected: state.selected, paper: paper, reduced: reduce,
                               differentiated: differentiate || contrast == .increased,
                               active: state.tab == .map && !state.contents && phase == .active && state.sheet == nil,
                               fontScale: max(1, labelSize/12), obstacles: obstacles, annotation: localFrame("margin-note"),
                               strongInk: reduceTransparency || contrast == .increased, request: state.mapRequest,
                               onPlace: { place in withAnimation(transition) { state.selected = place } },
                               onStory: { item in
                                   guard route?.id == state.routeID else { return }
                                   withAnimation(transition) {
                                       if item == nil, route != nil { state.routeID = nil }
                                       story = item
                                   }
                               },
                               onConsumed: { id in if state.mapRequest?.id == id { state.mapRequest = nil } },
                               onShare: offerShare)
                    .phoneMapFrame("canvas").ignoresSafeArea(.container, edges: .all)
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        tool("book.closed","图集目录",id:"contents.open"){state.contents=true}.chartGlass(paper:paper)
                        chartMenu(index)
                            .phoneMapFrame("content")
                        Spacer(minLength: 3)
                        HStack(spacing: 0) {
                            tool("magnifyingglass", "搜索地点", id: "phone.map.search", action: state.search)
                            tool("plus", "记录到访", id: "phone.map.record") { state.record(state.selected) }
                        }.chartGlass(paper: paper).phoneMapFrame("actions")
                    }
                    Spacer(minLength: 4)
                    HStack(alignment: .bottom, spacing: 0) {
                        marginNote(index)
                            .fixedSize(horizontal: false, vertical: true)
                            .phoneMapFrame("margin-note")
                            .frame(maxWidth: landscape ? min(400, proxy.size.width * 0.58) : .infinity, alignment: .leading)
                        if landscape { Spacer(minLength: 50) }
                    }
                    .padding(.leading, landscape ? 12 : 10)
                    .padding(.bottom, landscape ? 1 : 9)
                }.padding(.horizontal, landscape ? 14 : 12).padding(.vertical, 9)
                VStack(spacing: 0) {
                    tool("plus", "放大地图", id: "phone.map.zoomIn") { send(.zoomIn) }
                    Divider().padding(.horizontal, 12)
                    tool("minus", "缩小地图", id: "phone.map.zoomOut") { send(.zoomOut) }
                    if !index.visitedIDs.isEmpty && !landscape {
                        Divider().padding(.horizontal, 12)
                        tool("scope", "定位所有足迹", id: "phone.map.fit") { send(.fitVisited) }
                    }
                }
                .frame(width: 44).chartGlass(paper: paper).phoneMapFrame("zoom")
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 12)
            }
            .coordinateSpace(name: "Atlas.Phone.Chart")
            .onPreferenceChange(PhoneMapFrames.self) { if frames != $0 { frames = $0 } }
        }
        .sheet(item: $share) { item in PhoneMapShareSheet(file: item.url) }
        .sheet(isPresented: $locationSettings) {
            NavigationStack {
                List {
                    PhoneLocationSection(library: library, showsHeader: false) { place in
                        locationSettings = false
                        state.showPlace(place)
                    }
                }
                .scrollContentBackground(.hidden).background(PhoneInk.paper)
                .navigationTitle("到访提醒").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { locationSettings = false }
                    }
                }
            }
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(location.enabled ? (location.backgroundEnabled ? 460 : 370) : 276), .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: discoveryBinding) { place in
            if let region = catalog.regionsByID[place.regionID] {
                PhoneLocationPrompt(place: place, region: region, library: library,
                                    arrival: location.pendingArrival(for: place)) { savedPlace in
                    suggestedPlace = nil
                    state.showPlace(savedPlace)
                } skip: {
                    location.skip(place)
                    suggestedPlace = nil
                }
            }
        }
        .task(id: discovery) {
            guard let place = discovery else { suggestedPlace = nil; return }
            // Let a dismissed editor or sharing sheet finish its transition first.
            do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
            guard !Task.isCancelled else { return }
            suggestedPlace = place
        }
        .onChange(of: library.visits) { _, _ in refreshJournal() }
        .onChange(of: library.journeys) { _, _ in refreshJournal() }
        .onChange(of: state.routeID) { _, id in
            if story?.routeID != id { story = nil }
        }
    }

    private var discovery: GeoPlace? {
        guard state.tab == .map, phase == .active, state.sheet == nil, state.selected == nil,
              state.mapRequest == nil, story == nil, state.routeID == nil, share == nil, !preparingShare,
              !locationSettings, location.reviewing == nil, !library.isWorking, library.errorMessage == nil,
              case .found(let place) = location.status,
              location.shouldSuggest(place, visits: library.visits) else { return nil }
        return place
    }

    private var discoveryBinding: Binding<GeoPlace?> {
        Binding(get: { suggestedPlace }, set: { new in
            if new == nil, let suggestedPlace, suggestedPlace == discovery { location.skip(suggestedPlace) }
            suggestedPlace = new
        })
    }

    private func refreshJournal() {
        journal.index = JournalIndex(visits: library.visits, journeys: library.journeys, catalog: catalog)
        if let id = state.routeID, !journal.index.routes.contains(where: { $0.id == id }) { state.routeID = nil }
    }

    private func localFrame(_ name: String) -> CGRect? {
        guard let frame = frames[name], let canvas = frames["canvas"] else { return nil }
        return frame.offsetBy(dx: -canvas.minX, dy: -canvas.minY)
    }

    private var obstacles: [CGRect] {
        frames.keys.compactMap { $0 == "canvas" ? nil : localFrame($0) }
    }

    private func offerShare(_ scope: AtlasExportScope, image: UIImage) {
        guard !preparingShare else { return }
        guard let bitmap = image.cgImage else {
            library.errorMessage = "无法读取地图图像，请重新导出。"
            return
        }
        preparingShare = true
        Task {
            defer { preparingShare = false }
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    try PhoneMapShare(scope: scope, bitmap: bitmap)
                }.value
                if state.tab == .map { share = file }
            } catch { library.errorMessage = "地图图片无法导出。" + error.localizedDescription }
        }
    }

    private func send(_ action: AtlasMapRequest.Action) { state.mapRequest = AtlasMapRequest(action: action) }
    private func chartMenu(_ index: JournalIndex) -> some View {
        Menu {
            Button { send(.world) } label: { Label("回到世界视图", systemImage: "globe.asia.australia") }
            if !index.visitedIDs.isEmpty {
                Button { send(.fitVisited) } label: { Label("定位所有足迹", systemImage: "scope") }
            }
            Button { locationSettings = true } label: {
                Label("自动发现新地区", systemImage: location.enabled ? "location.fill" : "location")
            }.accessibilityIdentifier("phone.map.discover")
            Menu {
                ForEach(AtlasExportScope.allCases, id: \.self) { scope in
                    Button(scope.title) { send(.exportPNG(scope)) }
                        .accessibilityIdentifier("phone.map.export." + scope.rawValue)
                }
            } label: { Label("导出地图图片", systemImage: "square.and.arrow.up") }
                .accessibilityIdentifier("phone.map.export")
                .disabled(preparingShare)
            Picker("地图外观", selection: $paper) {
                Text("海图蓝").tag(false)
                Text("纸本色").tag(true)
            }
            if !index.orderedJourneys.isEmpty {
                Menu("旅行手记", systemImage: "book.closed") {
                    ForEach(index.orderedJourneys) { journey in
                        Button(journey.name) { state.openJourney(journey) }
                    }
                }
                if state.routeID != nil {
                    Button("返回个人地图") { state.closeReplay() }
                }
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "map")

                Image(systemName: "chevron.down").font(.caption2.bold())
            }.padding(.horizontal, 13).frame(minHeight: 44).contentShape(Capsule())
        }
        .buttonStyle(.plain).chartGlass(paper: paper)
        .accessibilityLabel("地图内容、底图与旅行手记")
        .accessibilityIdentifier("phone.map.menu")
    }

    private func tool(_ symbol: String, _ label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.medium)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private var lettering: Color { Color(uiColor: PhoneChartInk(paper: paper).text) }

    @ViewBuilder private func marginNote(_ index: JournalIndex) -> some View {
        Group {
            if let story, story.routeID == state.routeID {
                VStack(alignment: .leading, spacing: 1) {
                    inscription(story.arrived ? story.title + " · 已抵达" : story.title + " · \(story.leg + 1) / \(story.total)")
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        placeTitle(story.arrived ? story.to : story.from + " → " + story.to)
                        Button { state.closeReplay() } label: {
                            Image(systemName: story.arrived ? "xmark" : "stop.fill")
                                .font(.subheadline.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel(story.arrived ? "收起回放" : "停止回放")
                    }
                }
            } else if let place = state.selected {
                VStack(alignment: .leading, spacing: 0) {
                    let area = place.id == place.countryID ? place.continent : place.countryName
                    if !area.isEmpty && area != place.name { inscription(area) }
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        placeTitle(place.name)
                        Button { withAnimation(transition) { state.selected = nil } } label: {
                            Image(systemName: "xmark").font(.subheadline.weight(.medium)).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("取消地点选择")
                    }
                    HStack(spacing: 20) {
                        Button { state.record(place) } label: {
                            Label("记录此地", systemImage: "plus").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }.accessibilityIdentifier("phone.map.recordPlace")
                        if let visit = visits(for: place, in: index).first {
                            Button { state.showVisit(visit) } label: {
                                Label("最近到访", systemImage: "arrow.up.right").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                            }.accessibilityHint("查看" + visit.placeName + "的最近记录")
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .labelStyle(.titleAndIcon)
                }
            } else if let last = index.timeline.first {
                Button { state.showVisit(last) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        inscription("最近到访 · " + AtlasDates.string(last.arrival))
                        titleLink(last.placeName)
                        HStack(spacing: 6) {
                            Image(systemName: "square.fill").imageScale(.small)
                                .foregroundStyle(Color(uiColor: PhoneChartInk(paper: paper).visit))
                                .accessibilityHidden(true)
                            Text("已到访 \(index.countries.count) 个国家与地区").monospacedDigit()
                        }.font(.caption.weight(.medium))
                    }
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("查看最近一次旅行记录")
            } else {
                Button { state.record(nil) } label: {
                    titleLink("记下第一站").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }.accessibilityHint("选择地点，填写日期并保存到访").accessibilityIdentifier("phone.map.firstStop")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(lettering)
        .tint(lettering)
    }

    private func inscription(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).tracking(0.55).monospacedDigit()
            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
    }

    private func placeTitle(_ text: String) -> some View {
        Text(text).font(.custom("Songti SC", size: 32, relativeTo: .title))
            .lineLimit(typeSize.isAccessibilitySize ? 3 : 2)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func titleLink(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            placeTitle(text)
            Image(systemName: "arrow.up.right").font(.callout.weight(.medium)).accessibilityHidden(true)
        }
    }

    private func visits(for place: GeoPlace, in index: JournalIndex) -> [Visit] {
        if place.id == place.countryID { return index.countries.first { $0.id == place.countryID }?.visits ?? [] }
        let matches = index.visitsByRegion[place.regionID] ?? []
        if place.id == place.regionID { return matches }
        return matches.filter { $0.cityID == place.id || (abs($0.latitude-place.coordinate.latitude) < 0.0001 && abs($0.longitude-place.coordinate.longitude) < 0.0001) }
    }
}

@MainActor
private final class PhoneMapJournal: ObservableObject {
    @Published var index: JournalIndex
    init(catalog: GeoCatalog, library: TravelLibrary) {
        index = JournalIndex(visits: library.visits, journeys: library.journeys, catalog: catalog)
    }
}

private struct PhoneMapFrames: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _,next in next }
    }
}

private extension View {
    func phoneMapFrame(_ name: String) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: PhoneMapFrames.self, value: [name: proxy.frame(in: .named("Atlas.Phone.Chart"))])
            }.accessibilityHidden(true).allowsHitTesting(false)
        }
    }
    func chartGlass(paper: Bool) -> some View { modifier(PhoneMapGlass(paper: paper)) }
}

private struct PhoneMapGlass: ViewModifier {
    let paper: Bool
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder func body(content: Content) -> some View {
        let capsule = Capsule()
        Group {
            if solid || contrast == .increased {
                content.background(Color(uiColor: PhoneChartInk(paper: paper).sea), in: capsule)
            } else if #available(iOS 26, *) {
                content.glassEffect(.regular.tint(Color(uiColor: PhoneChartInk(paper: paper).sea).opacity(paper ? 0.14 : 0.24)), in: capsule)
            } else {
                content.background(.regularMaterial, in: capsule)
            }
        }
        .foregroundStyle(Color(uiColor: PhoneChartInk(paper: paper).text))
        .environment(\.colorScheme, paper ? .light : .dark)
    }
}

private struct PhoneMapBridge: UIViewRepresentable {
    let catalog: GeoCatalog
    let visited: Set<String>
    let routes: [AtlasRoute]
    let selected: GeoPlace?
    let paper, reduced, differentiated, active: Bool
    let fontScale: CGFloat
    let obstacles: [CGRect]
    let annotation: CGRect?
    let strongInk: Bool
    let request: AtlasMapRequest?
    let onPlace: (GeoPlace?) -> Void
    let onStory: (PhoneMapStory?) -> Void
    let onConsumed: (UUID) -> Void
    let onShare: (AtlasExportScope, UIImage) -> Void
    func makeUIView(context: Context) -> PhoneMapCanvas { PhoneMapCanvas(frame: .zero) }
    func updateUIView(_ view: PhoneMapCanvas, context: Context) {
        view.onPlace = onPlace
        view.onShare = { scope, image in DispatchQueue.main.async { onShare(scope, image) } }
        view.onStory = { [weak view] value in
            DispatchQueue.main.async {
                guard let view, view.story == value else { return }
                onStory(value)
            }
        }
        view.onConsumed = { id in DispatchQueue.main.async { onConsumed(id) } }
        view.update(catalog: catalog, visited: visited, routes: routes, selected: selected, paper: paper,
                    reduced: reduced, differentiated: differentiated, active: active, fontScale: fontScale,
                    obstacles: obstacles, annotation: annotation, strongInk: strongInk, request: request)
    }
    static func dismantleUIView(_ view: PhoneMapCanvas, coordinator: ()) { view.suspend() }
}


final class PhoneMapShare: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    private let directory: URL

    init(scope: AtlasExportScope, bitmap: CGImage) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("Atlas-map-" + id.uuidString, isDirectory: true)
        url = directory.appendingPathComponent(scope.filename)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let attributes: [CFString: Any] = [kCGImagePropertyPNGDictionary: [
                kCGImagePropertyPNGTitle: "Atlas · " + scope.title,
                kCGImagePropertyPNGDescription: GeoCatalog.mapCreditDetail
            ]]
            CGImageDestinationAddImage(destination, bitmap, attributes as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    deinit { try? FileManager.default.removeItem(at: directory) }
}

private struct PhoneMapShareSheet: UIViewControllerRepresentable {
    let file: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        controller.view.accessibilityIdentifier = "phone.map.shareSheet"
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
