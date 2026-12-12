// Where have I been, and what do I remember here? The lit regions and the last visit answer.
// A travel chart annotated at its margin with the current leg, place or latest journal entry.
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
    @State private var story: MapRouteStory?
    @State private var obstacles: [String: CGRect] = [:]
    private var lettering: Color { Color(nsColor: MapInks(paper: paper).text) }
    private var route: AtlasRoute? { index.mapRoute(state.routeID) }

    var body: some View {
        GeometryReader { bounds in
            ZStack {
                AtlasMapView(catalog: catalog, visitedIDs: index.visitedIDs,
                             routes: route.map { [$0] } ?? [],
                             selection: Binding(get: { state.selectedRegion }, set: { region in
                                 state.selectedPlace = nil
                                 state.selectedRegion = region
                             }), request: state.mapRequest, reduceMotion: motion.reduced, isActive: isActive,
                             labelObstacles: Array(obstacles.values), noteFrame: obstacles["place-slip"],
                             onStory: { next in
                                 if next == nil, let previous = story, previous.routeID == state.routeID {
                                     state.routeID = nil
                                 }
                                 story = next
                             })
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        Button {state.contents=true} label:{Label("目录",systemImage:"book.closed").padding(.horizontal,14).frame(height:35)}
                            .buttonStyle(.plain).atlasGlass(radius:18,interactive:true).padding(.leading,72).accessibilityIdentifier("contents.open")
                        chartMenu.atlasMapObstacle("chart-menu")
                        Spacer(minLength: 0)
                        AtlasWindowActions(state: state, section: .map, onChart: true)
                            .atlasMapObstacle("window-actions")
                    }.overlay {if bounds.size.width>980 {Text("Atlas").font(.custom("Baskerville",size:30)).foregroundStyle(lettering).allowsHitTesting(false)}}.foregroundStyle(.primary)
                        .environment(\.colorScheme, paper ? .light : .dark)
                        .padding(.horizontal, 20).padding(.top, 17)
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) {
                        marginNote
                            .fixedSize(horizontal: false, vertical: true)
                            .atlasMapObstacle("place-slip")
                            .frame(maxWidth: max(0, min(typeSize >= .xxLarge ? 490 : 412, bounds.size.width - 140)),
                                   alignment: .leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 24).padding(.bottom, bounds.size.height < 650 ? 59 : 68)
                }
            }
            .overlay(alignment:.bottom){
                if route==nil && bounds.size.width>960 {
                    Button {state.navigate(.journeys)} label:{Label("翻阅手记",systemImage:"books.vertical").padding(.horizontal,18).frame(height:40)}
                    .buttonStyle(.plain).atlasGlass(radius:20,interactive:true).padding(.bottom,18)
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

    private var marginNote: some View {
        let selected = state.selectedRegion.flatMap { catalog.regionsByID[$0] }
        let latest = index.timeline.first
        return VStack(alignment: .leading, spacing: 4) {
            if let story, story.routeID == route?.id {
                playbackNote(story)
                    .transition(motion.transition)
            } else if let selected {
                selectedNote(selected)
                    .transition(motion.transition)
            } else if let route, let journeyID = UUID(uuidString: route.id) {
                routeNote(route, journeyID: journeyID)
                    .transition(motion.transition)
            } else if let latest {
                recentNote(latest)
                    .transition(motion.transition)
            } else {
                Button { state.sheet = .visit(nil, nil, nil) } label: {
                    titleLink("记下第一站")
                        .frame(minHeight: 42, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ChartTitleStyle())
                .accessibilityHint("选择地点，填写日期并保存到访")
                .accessibilityIdentifier("map.firstPlace")
                .help("记录第一次到访")
                .transition(motion.transition)
            }
        }
        .foregroundStyle(lettering).tint(lettering)
        .environment(\.colorScheme, paper ? .light : .dark)
        .animation(motion.reveal, value: story)
        .animation(motion.reveal, value: state.selectedRegion)
        .animation(motion.reveal, value: state.selectedPlace?.id)
        .animation(motion.reveal, value: latest?.id)
        .animation(motion.reveal, value: route?.id)
        .animation(motion.reveal, value: paper)
    }

    private func inscription(_ text: String) -> some View {
        Text(text).font(.caption.weight(.semibold)).tracking(0.45).monospacedDigit()
            .lineLimit(2).multilineTextAlignment(.leading)
            .foregroundStyle(lettering.opacity(0.9))
    }

    private func placeTitle(_ text: String) -> some View {
        Text(text).font(.custom("Songti SC", size: 46, relativeTo: .title))
            .lineLimit(2).multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(motion.reduced ? .identity : .opacity)
            .help(text)
    }

    private func titleLink(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            placeTitle(text)
            Image(systemName: "arrow.up.right").font(.body.weight(.semibold)).accessibilityHidden(true)
        }
    }

    private func dismissNote(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.callout.weight(.semibold))
                .frame(width: 28, height: 28).contentShape(Circle())
        }.buttonStyle(.atlasMenu).accessibilityLabel(label).help(label)
    }

    private func playbackNote(_ story: MapRouteStory) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            inscription(story.arrived ? story.title + " · 已抵达" : story.title)
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                placeTitle(story.arrived ? story.to : story.from + " → " + story.to)
                    .accessibilityAddTraits(.isHeader)
                if story.arrived {
                    dismissNote("收起回放") { state.closeReplay() }
                        .accessibilityIdentifier("map.replay.close")
                }
            }
        }
    }

    private func routeNote(_ route: AtlasRoute, journeyID: UUID) -> some View {
        let stops = index.visitsByJourney[journeyID] ?? []
        return Button {
            state.showJourney(journeyID)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                inscription("旅行路线 · \(stops.count) 站")
                if let first = stops.first, let last = stops.last {
                    titleLink(first.placeName + " → " + last.placeName)
                    inscription(first.arrival == last.arrival ? AtlasDates.string(first.arrival)
                                : AtlasDates.string(first.arrival) + " – " + AtlasDates.string(last.arrival))
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(ChartTitleStyle()).accessibilityHint("打开" + route.title + "的行程")
        .accessibilityIdentifier("map.route.summary")
    }

    private func recentNote(_ visit: Visit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { state.sheet = .detail(visit.id) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    inscription("最近到访 · " + AtlasDates.string(visit.arrival))
                    titleLink(visit.placeName)
                }.contentShape(Rectangle())
            }
            .buttonStyle(ChartTitleStyle())
            .accessibilityHint("查看这次到访").accessibilityIdentifier("map.recent")
            HStack(spacing: 7) {
                metric(index.countries.count, "国家与地区", .places)
                metric(index.cities.count, "城市", .places, mode: 1)
                metric(index.orderedJourneys.count, "旅行", .journeys)
                metric(index.timeline.count, "到访", .timeline)
            }
            .padding(.leading, -5)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("我的足迹")
        }
    }

    private func metric(_ count: Int, _ title: String, _ page: AtlasSection, mode: Int = 0) -> some View {
        Button {
            state.navigate(page)
            if page == .places { state.placeMode = mode }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(count)").font(.callout.weight(.semibold)).monospacedDigit()
                    .contentTransition(motion.reduced ? .identity : .numericText(value: Double(count)))
                Text(title).font(.caption.weight(.medium))
            }.frame(minHeight: 28).padding(.horizontal, 5).contentShape(Rectangle())
        }.buttonStyle(.atlasMenu).accessibilityLabel("\(title)，\(count)")
    }

    private func selectedNote(_ region: GeoRegion) -> some View {
        let visits = region.kind == .country
            ? index.countries.first { $0.id == region.id }?.visits ?? []
            : index.visitsByRegion[region.id] ?? []
        let place = state.selectedPlace
        let matches = place.map { picked in visits.filter { visit in
            if visit.cityID == picked.id { return true }
            return abs(visit.latitude - picked.coordinate.latitude) < 0.0001
                && abs(visit.longitude - picked.coordinate.longitude) < 0.0001
        }} ?? visits
        let name = place?.name ?? region.name
        let subtitle = [place?.countryName ?? region.englishName, region.continent]
            .filter { !$0.isEmpty && $0 != name }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            if !subtitle.isEmpty { inscription(subtitle) }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                placeTitle(name).accessibilityAddTraits(.isHeader)
                dismissNote("取消选择") {
                    state.selectedPlace = nil
                    state.selectedRegion = nil
                }
            }
            HStack(spacing: 14) {
                Button { state.sheet = .visit(nil, place ?? catalog.place(for: region), nil) } label: {
                    Label("记录此地", systemImage: "plus").padding(.horizontal, 6).frame(minHeight: 29)
                }.buttonStyle(.atlasMenu)
                if let visit = matches.first {
                    Button { state.sheet = .detail(visit.id) } label: {
                        Label("\(matches.count) 次到访", systemImage: "book.pages")
                            .monospacedDigit().padding(.horizontal, 6).frame(minHeight: 29)
                    }.buttonStyle(.atlasMenu).accessibilityHint("查看最近一次到访").help("查看最近一次到访")
                } else {
                    Text("尚无到访记录").font(.caption).foregroundStyle(lettering.opacity(0.9))
                }
            }.font(.callout.weight(.semibold)).padding(.leading, -6)
        }.accessibilityIdentifier("map.selection")
    }

    private var chartMenu: some View {
        Button { toolsOpen.toggle() } label: {
            HStack(spacing: 8) {
                Image(systemName: "map").font(.system(size: 13, weight: .medium))
                Text(route?.title ?? "个人地图")
                    .font(.body.weight(.semibold)).lineLimit(1)
                    .frame(maxWidth: route == nil ? nil : 180, alignment: .leading)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }.padding(.horizontal, 13).frame(minHeight: 35).contentShape(Capsule())
        }.buttonStyle(.plain)
            .foregroundStyle(.primary)
            .atlasGlass(radius: 18, tint: MapInks(paper: paper).glassTint, interactive: true)
            .help("打开旅行手记或导出图片").accessibilityIdentifier("map.menu")
            .popover(isPresented: $toolsOpen, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    if route != nil {
                        menuRow("返回个人地图", symbol: "globe") {
                            toolsOpen = false
                            state.closeReplay()
                        }
                    }
                    if !index.orderedJourneys.isEmpty {
                        Text("旅行手记").font(.headline).padding(.horizontal, 9).padding(.vertical, 6)
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 2) {
                                ForEach(index.orderedJourneys) { item in
                                    menuRow(item.name, symbol: "book.closed", selected: route?.id == item.id.uuidString) {
                                        toolsOpen = false
                                        state.showJourney(item.id)
                                    }
                                }
                            }
                        }.frame(height: min(185, CGFloat(index.orderedJourneys.count) * 35))
                        Divider().padding(.vertical, 3)
                    }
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

private struct ChartTitleStyle: ButtonStyle {
    @Environment(\.atlasMotion) private var motion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .offset(x: hovered && !motion.reduced ? 3 : 0)
            .onHover { hovered = $0 }
            .animation(motion.response, value: hovered)
            .animation(motion.response, value: configuration.isPressed)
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
