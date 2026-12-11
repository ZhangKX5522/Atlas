// Where have I been, and what do I remember here? The lit regions and the last visit answer.
// A geographic sheet with a removable place slip, drawn from the actual boundaries and journal.
// Quiet ink, amber visits and warm paper. The live map reaches every edge of the work area.
import SwiftUI

struct WorldMapPage: View {
    @ObservedObject var state: AtlasState
    let catalog: GeoCatalog
    let index: JournalIndex
    let isActive: Bool
    @Environment(\.atlasMotion) private var motion
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("atlas.map.paper") private var paper = false
    @State private var toolsOpen = false
    @State private var obstacles: [String: CGRect] = [:]
    private var route: AtlasRoute? { index.routes.first { $0.id == state.routeID } }

    var body: some View {
        GeometryReader { bounds in
            ZStack {
                AtlasMapView(catalog: catalog, visitedIDs: index.visitedIDs,
                             routes: route.map { [$0] } ?? index.routes,
                             selection: Binding(get: { state.selectedRegion }, set: { region in
                                 state.selectedPlace = nil
                                 state.selectedRegion = region
                             }), request: state.mapRequest, reduceMotion: motion.reduced, isActive: isActive,
                             labelObstacles: Array(obstacles.values))
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        chartMenu.atlasMapObstacle("chart-menu")
                        Spacer(minLength: 0)
                        AtlasWindowActions(state: state, section: .map, onChart: true)
                            .atlasMapObstacle("window-actions")
                    }.foregroundStyle(.primary)
                        .environment(\.colorScheme, paper ? .light : .dark)
                        .padding(.horizontal, 20).padding(.top, 17)
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) {
                        placeSlip
                            .atlasMapObstacle("place-slip")
                            .frame(maxWidth: min(typeSize >= .xxLarge ? 400 : 334, bounds.size.width - 130), alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 21).padding(.bottom, bounds.size.height < 650 ? 43 : 50)
                }
            }
            .coordinateSpace(name: AtlasMapSpace.name)
            .onPreferenceChange(MapObstacleFrames.self) { frames in
                if obstacles != frames { obstacles = frames }
            }
        }
        .clipped()
        .onChange(of: isActive) { _, active in if !active { toolsOpen = false } }
    }

    @ViewBuilder private var placeSlip: some View {
        let selected = state.selectedRegion.flatMap { catalog.regionsByID[$0] }
        let latest = index.timeline.first
        VStack(alignment: .leading, spacing: 0) {
            if let region = selected {
                selectionSlip(region)
            } else if let route, let journeyID = UUID(uuidString: route.id) {
                routeSlip(route, journeyID: journeyID)
            } else if let latest {
                recentSlip(latest)
                Hairline().padding(.horizontal, 15)
                HStack(spacing: 0) {
                    metric(index.countries.count, "国家与地区", .places)
                    metric(index.cities.count, "城市", .places, mode: 1)
                    metric(index.orderedJourneys.count, "旅行", .journeys)
                    metric(index.timeline.count, "到访", .timeline)
                }.padding(.horizontal, 7).padding(.vertical, 5)
            } else {
                Button { state.sheet = .search } label: {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("你的第一站在哪里？")
                                .font(.custom("Songti SC", size: 25, relativeTo: .title2)).foregroundStyle(Ink.text)
                            Text("点选一个地区，或搜索去过的城市。")
                                .font(.subheadline).foregroundStyle(Ink.muted)
                        }
                        Image(systemName: "arrow.up.right").font(.body.weight(.medium)).foregroundStyle(Ink.accent)
                    }.padding(.horizontal, 16).padding(.vertical, 14).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("打开地点搜索").accessibilityIdentifier("map.firstPlace")
            }
        }
        .foregroundStyle(Ink.text)
        .background(Ink.paper, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Ink.rule, lineWidth: 1).allowsHitTesting(false) }
        .shadow(color: .black.opacity(0.13), radius: 6, y: 2)
        .animation(motion.reveal, value: state.selectedRegion)
        .animation(motion.reveal, value: state.selectedPlace?.id)
        .animation(motion.reveal, value: latest?.id)
        .animation(motion.reveal, value: route?.id)
    }

    private func metric(_ count: Int, _ title: String, _ page: AtlasSection, mode: Int = 0) -> some View {
        Button {
            state.navigate(page)
            if page == .places { state.placeMode = mode }
        } label: {
            VStack(spacing: 1) {
                Text("\(count)").font(.system(.title3, design: .serif).weight(.medium)).monospacedDigit()
                    .contentTransition(motion.reduced ? .identity : .numericText(value: Double(count)))
                Text(title).font(.caption2).foregroundStyle(Ink.muted)
            }.frame(maxWidth: .infinity, minHeight: 34).contentShape(Rectangle())
        }.buttonStyle(.atlasMenu).accessibilityLabel("\(title)，\(count)")
    }

    private func routeSlip(_ route: AtlasRoute, journeyID: UUID) -> some View {
        let stops = index.visitsByJourney[journeyID] ?? []
        return Button {
            state.navigate(.journeys)
            state.openJourney = journeyID
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("旅行路线 · \(stops.count) 站").font(.caption.weight(.medium)).monospacedDigit()
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.caption.weight(.semibold))
                }.foregroundStyle(Ink.muted)
                if let first = stops.first, let last = stops.last {
                    Text(first.placeName + " → " + last.placeName)
                        .font(.custom("Songti SC", size: 23, relativeTo: .title2))
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Text(first.arrival == last.arrival ? AtlasDates.string(first.arrival)
                         : AtlasDates.string(first.arrival) + " – " + AtlasDates.string(last.arrival))
                        .font(.caption.monospacedDigit()).foregroundStyle(Ink.muted).lineLimit(2)
                }
            }.padding(.horizontal, 16).padding(.vertical, 13).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("打开" + route.title + "的行程").accessibilityIdentifier("map.route.summary")
    }

    private func recentSlip(_ visit: Visit) -> some View {
        Button { state.sheet = .detail(visit.id) } label: {
            HStack(spacing: 11) {
                if let region = catalog.regionsByID[visit.regionID] { imprint(region) }
                VStack(alignment: .leading, spacing: 3) {
                    Text("最近到访").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                    Text(visit.placeName).font(.custom("Songti SC", size: 27, relativeTo: .title2))
                        .lineLimit(2).multilineTextAlignment(.leading)
                    Text(AtlasDates.string(visit.arrival)).font(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
            }.padding(.horizontal, 15).padding(.vertical, 11).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("查看这次到访").accessibilityIdentifier("map.recent")
    }

    private func imprint(_ region: GeoRegion) -> some View {
        RegionImprint(region: region)
            .foregroundStyle(Ink.accent)
            .padding(5).frame(width: 46, height: 46)
            .background(Ink.selected.opacity(0.66), in: RoundedRectangle(cornerRadius: 7))
            .accessibilityHidden(true)
    }

    private func selectionSlip(_ region: GeoRegion) -> some View {
        let visits = region.kind == .country
            ? index.countries.first { $0.id == region.id }?.visits ?? []
            : index.visitsByRegion[region.id] ?? []
        let place = state.selectedPlace
        let matches = place.map { picked in visits.filter { visit in
            if visit.cityID == picked.id { return true }
            return abs(visit.latitude - picked.coordinate.latitude) < 0.0001
                && abs(visit.longitude - picked.coordinate.longitude) < 0.0001
        }} ?? visits
        let subtitle = [place?.countryName ?? region.englishName, region.continent].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 11) {
                imprint(region)
                VStack(alignment: .leading, spacing: 4) {
                    Text(place?.name ?? region.name).font(.custom("Songti SC", size: 28, relativeTo: .title2))
                        .lineLimit(2).help(place?.name ?? region.name).accessibilityAddTraits(.isHeader)
                    if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(Ink.muted).lineLimit(2) }
                }
                Spacer(minLength: 0)
                Button {
                    state.selectedPlace = nil; state.selectedRegion = nil
                } label: { Image(systemName: "xmark").font(.caption.weight(.semibold)).frame(width: 27, height: 27) }
                .buttonStyle(.atlasMenu).help("取消选择").accessibilityLabel("取消选择")
            }.padding(.horizontal, 13).padding(.vertical, 11)
            Hairline().padding(.horizontal, 13)
            HStack(spacing: 7) {
                if let visit = matches.first {
                    Button { state.sheet = .detail(visit.id) } label: {
                        Label("\(matches.count) 次到访", systemImage: "book.pages")
                            .monospacedDigit().padding(.horizontal, 5).frame(minHeight: 30)
                    }.buttonStyle(.atlasMenu).accessibilityHint("查看最近一次到访")
                } else {
                    Text("尚无到访记录").font(.caption).foregroundStyle(Ink.muted)
                }
                Spacer(minLength: 2)
                Button { state.sheet = .visit(nil, place ?? catalog.place(for: region), nil) } label: {
                    Label("记录此地", systemImage: "plus").padding(.horizontal, 6).frame(minHeight: 30)
                }.buttonStyle(.atlasMenu).foregroundStyle(Ink.accent)
            }.font(.subheadline.weight(.medium)).padding(.horizontal, 13).padding(.vertical, 4)
        }.accessibilityIdentifier("map.selection")
    }

    private var chartMenu: some View {
        Button { toolsOpen.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: "map").font(.system(size: 13, weight: .medium))
                Text(route?.title ?? "个人足迹")
                    .font(.body.weight(.semibold)).lineLimit(1)
                    .frame(maxWidth: route == nil ? nil : 180, alignment: .leading)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }.padding(.horizontal, 13).frame(minHeight: 35).contentShape(Capsule())
        }.buttonStyle(.plain)
            .foregroundStyle(.primary)
            .atlasGlass(radius: 17, tint: paper ? .white.opacity(0.12) : .black.opacity(0.20), interactive: true)
            .help("选择地图内容或导出图片").accessibilityIdentifier("map.menu")
            .popover(isPresented: $toolsOpen, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("地图内容").font(.headline).padding(.horizontal, 9).padding(.vertical, 6)
                    menuRow("所有足迹", symbol: "globe", selected: route == nil) { choose(nil) }
                    if !index.routes.isEmpty {
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(index.routes) { item in
                                    menuRow(item.title, symbol: "point.topleft.down.to.point.bottomright.curvepath",
                                            selected: route?.id == item.id) { choose(item) }
                                }
                            }
                        }.frame(height: min(185, CGFloat(index.routes.count) * 35))
                    }
                    Divider().padding(.vertical, 3)
                    Text("导出图片").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, 9).padding(.vertical, 3)
                    ForEach(AtlasExportScope.allCases, id: \.self) { scope in
                        menuRow(scope.title + "…", symbol: scope == .world ? "globe" : "map") {
                            toolsOpen = false
                            state.exportMap(scope)
                        }.accessibilityIdentifier("map.export." + scope.rawValue)
                    }
                    Divider().padding(.vertical, 3)
                    menuRow("地图资料与来源", symbol: "info.circle") {
                        toolsOpen = false
                        state.sheet = .mapSources
                    }
                }.padding(10).frame(width: 242)
            }
    }

    private func choose(_ route: AtlasRoute?) {
        toolsOpen = false
        state.routeID = route?.id
        state.mapRequest = AtlasMapRequest(action: .stop)
    }

    private func menuRow(_ label: String, symbol: String, selected: Bool = false,
                         perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 18)
                Text(label).lineLimit(1)
                Spacer(minLength: 4)
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }.padding(.horizontal, 9).frame(height: 32).contentShape(Rectangle())
        }.buttonStyle(.atlasMenu).accessibilityAddTraits(selected ? .isSelected : [])
    }

}

private struct MapMenuRowStyle: ButtonStyle {
    @State private var hovered = false
    @Environment(\.atlasMotion) private var motion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(.primary.opacity(configuration.isPressed ? 0.15 : (hovered ? 0.09 : 0)),
                        in: RoundedRectangle(cornerRadius: 8))
            .onHover { hovered = $0 }
            .animation(motion.response, value: hovered)
    }
}

private extension ButtonStyle where Self == MapMenuRowStyle {
    static var atlasMenu: Self { Self() }
}
