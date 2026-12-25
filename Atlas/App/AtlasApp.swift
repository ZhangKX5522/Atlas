import AppKit
import SwiftUI

enum AtlasSection: Int, CaseIterable, Identifiable {
    case map, journeys, timeline, places, insights
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .map: "世界地图"
        case .journeys: "旅行手记"
        case .timeline: "时间线"
        case .places: "地点索引"
        case .insights: "足迹统计"
        }
    }
    var symbol: String {
        switch self {
        case .map: "globe.europe.africa"
        case .journeys: "book.closed"
        case .timeline: "calendar.day.timeline.left"
        case .places: "mappin.and.ellipse"
        case .insights: "chart.bar.xaxis"
        }
    }

}

enum AtlasSheet: Identifiable {
    case visit(Visit?, GeoPlace?, UUID?)
    case journey(Journey?)
    case search
    case detail(UUID)
    case settings, mapSources
    var id: String {
        switch self {
        case .visit(let v, let p, let j):
            "edit-visit-" + (v?.id.uuidString ?? p?.id ?? j?.uuidString ?? "new")
        case .journey(let j): "edit-journey-" + (j?.id.uuidString ?? "new")
        case .search: "search"
        case .detail(let id): "detail-" + id.uuidString
        case .settings: "settings"
        case .mapSources: "map-sources"
        }
    }
}

@MainActor
final class AtlasState: ObservableObject {
    @Published var contents=false
    @Published var section: AtlasSection = .map {didSet{contents=false}}
    @Published var sheet: AtlasSheet?
    @Published var selectedRegion: String?
    @Published var selectedPlace: GeoPlace?
    @Published var mapRequest: AtlasMapRequest?
    @Published var routeID: String?
    @Published var openJourney: UUID?
    @Published var groupFilter: String?
    @Published var placeMode = 0
    /// Clicking a different section resumes its last location. Reselecting it returns to the index.
    func selectSection(_ destination: AtlasSection) {
        if section == destination {
            navigate(destination)
        } else {
            routeID = nil
            section = destination
            mapRequest = nil
        }
    }

    func navigate(_ destination: AtlasSection) {
        routeID = nil
        section = destination
        if destination == .journeys { openJourney = nil }
        if destination == .places { groupFilter = nil }
        mapRequest = nil
    }
    func exportMap(_ scope: AtlasExportScope) {
        section = .map
        mapRequest = AtlasMapRequest(action: .exportPNG(scope))
    }

    func showRegion(_ id: String) {
        routeID = nil
        section = .map
        selectedPlace = nil
        selectedRegion = id
        mapRequest = AtlasMapRequest(action: .focus(id))
    }
    func showPlace(_ place: GeoPlace) {
        showRegion(place.regionID)
        if place.id != place.regionID {
            selectedPlace = place
            mapRequest = AtlasMapRequest(
                action: .locate(
                    AtlasRouteStop(
                        name: place.name, latitude: place.coordinate.latitude,
                        longitude: place.coordinate.longitude)))
        }
    }
    func showVisit(_ visit: Visit) {
        showRegion(visit.regionID)
        let point = GeoPoint(longitude: visit.longitude, latitude: visit.latitude)
        selectedPlace = GeoPlace(
            id: visit.cityID ?? ("manual-" + visit.id.uuidString), name: visit.placeName, englishName: "",
            countryID: visit.countryID, countryName: visit.countryName, regionID: visit.regionID,
            cityName: visit.city.isEmpty ? nil : visit.city, coordinate: point, continent: "",
            subdivision: nil)
        mapRequest = AtlasMapRequest(
            action: .locate(
                AtlasRouteStop(name: visit.placeName, latitude: visit.latitude, longitude: visit.longitude)))
    }
    func showJourney(_ id: UUID) {
        navigate(.journeys)
        openJourney = id
    }

    func closeReplay() {
        routeID = nil
        mapRequest = AtlasMapRequest(action: .stop)
    }

    func replay(_ journey: Journey) {
        section = .map
        selectedPlace = nil
        selectedRegion = nil
        routeID = journey.id.uuidString
        mapRequest = AtlasMapRequest(action: .playRoute(journey.id.uuidString))
    }
}

@main
struct AtlasApp: App {
    @StateObject private var library: TravelLibrary
    @StateObject private var state = AtlasState()
    private let preferences: UserDefaults

    init() {
        #if DEBUG
            if let marker = ProcessInfo.processInfo.environment["ATLAS_TEST_LIBRARY"],
                let id = UUID(uuidString: marker)
            {
                preferences = UserDefaults(suiteName: "Atlas.UITest." + id.uuidString) ?? .standard
                _library = StateObject(
                    wrappedValue: TravelLibrary(
                        directory: FileManager.default.temporaryDirectory.appendingPathComponent(
                            "AtlasUITests-" + id.uuidString)))
            } else {
                preferences = .standard
                _library = StateObject(wrappedValue: TravelLibrary())
            }
        #else
            preferences = .standard
            _library = StateObject(wrappedValue: TravelLibrary())
        #endif
    }

    var body: some Scene {
        Window("Atlas", id: "atlas-library") {
            AtlasWindow(library: library, state: state)
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .defaultAppStorage(preferences)
                .frame(minWidth: 900, minHeight: 580)
        }.defaultSize(width: 1200, height: 760)
            .windowStyle(.hiddenTitleBar)
            .commands {
                CommandGroup(replacing: .newItem) {
                    Button("记录到访") { state.sheet = .visit(nil, nil, nil) }.keyboardShortcut("n")
                    Button("新建旅行") { state.sheet = .journey(nil) }.keyboardShortcut(
                        "n", modifiers: [.command, .shift])
                }
                CommandMenu("图集") {
                    Button("搜索地点…") { state.sheet = .search }.keyboardShortcut("k")
                    Divider()
                    ForEach(AtlasSection.allCases) { section in
                        Button(section.title) { state.selectSection(section) }.keyboardShortcut(
                            KeyEquivalent(Character(String(section.rawValue + 1))))
                    }
                    Divider()
                    Menu("导出地图图片") {
                        ForEach(AtlasExportScope.allCases, id: \.self) { scope in
                            Button(scope.title + "…") { state.exportMap(scope) }
                        }
                    }.disabled(state.sheet != nil)
                    Button("导出到访地点（GeoJSON）…") { GeoJSONExport.chooseDestination(for: library) }
                    Button("导出完整备份…") { library.exportUsingPanel() }
                    Button("从备份恢复…") { library.restoreUsingPanel() }
                }
                CommandGroup(replacing: .appSettings) {
                    Button("Atlas 设置…") { state.sheet = .settings }.keyboardShortcut(",")
                }
            }
    }
}
