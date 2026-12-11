// Where have I been? Open the folded map, mark a place, then turn to its journal.
// The map takes the stage. Ink and warm paper follow the journal across native sheets and tabs.
import SwiftUI

@main
struct AtlasPhoneApp: App {
    @StateObject private var library: TravelLibrary
    @StateObject private var state = PhoneState()
    @State private var catalog: GeoCatalog?
    @State private var mapError: String?
    @State private var reload = 0
    @AppStorage("atlas.appearance") private var appearance = "system"
    @AppStorage("atlas.map.paper") private var paperMap = false

    private var windowAppearance: ColorScheme? {
        if state.tab == .map { return paperMap ? .light : .dark }
        return appearance == "dark" ? .dark : appearance == "light" ? .light : nil
    }

    init() {
        var directory: URL?
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let flag = args.firstIndex(of: "--atlas-ui-testing"), flag + 1 < args.count,
           let id = UUID(uuidString: args[flag + 1]) {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("Atlas-test-" + id.uuidString)
        }
        #endif
        _library = StateObject(wrappedValue: TravelLibrary(directory: directory))
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let catalog {
                    PhoneTabs(catalog: catalog, library: library, state: state)
                        .sheet(item: $state.sheet) { sheet in
                            switch sheet.content {
                            case .search:
                                PhoneSearch(catalog: catalog, cancel: { state.sheet = nil }) { place in state.showPlace(place) }
                            case let .visit(visit, place, journeyID):
                                PhoneVisitEditor(catalog: catalog, library: library, visit: visit, initialPlace: place, journeyID: journeyID, cancel: { state.sheet = nil }) { item in
                                    state.sheet = nil
                                    if state.tab == .map { state.locate(item) }
                                }
                            case let .detail(visit):
                                PhoneVisitDetail(visit: visit, catalog: catalog, library: library, state: state)
                            case let .journey(journey):
                                PhoneJourneyEditor(library: library, journey: journey, catalog: catalog, cancel: { state.sheet = nil }) { state.openJourney($0) }
                            }
                        }
                } else if let mapError {
                    ContentUnavailableView {
                        Label("地图未能打开", systemImage: "map")
                    } description: { Text(mapError) } actions: { Button("重新载入") { reload += 1 } }
                } else {
                    ZStack {
                        PhoneInk.paper.ignoresSafeArea()
                        VStack(spacing: 14) {
                            Text("Atlas").font(.system(.largeTitle, design: .serif).italic())
                            ProgressView("展开地图").font(.footnote)
                        }.foregroundStyle(PhoneInk.text)
                    }
                }
            }
            .modifier(PhoneMotionPreference())
            .tint(PhoneInk.accent)
            .preferredColorScheme(windowAppearance)
            .task(id: reload) {
                guard catalog == nil else { return }
                mapError = nil
                do { catalog = try await Task.detached(priority: .userInitiated) { try GeoCatalog.load() }.value }
                catch { mapError = error.localizedDescription }
            }
            .alert("资料库需要处理", isPresented: Binding(get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })) {
                Button("打开资料库") { state.tab = .library }
                Button("完成", role: .cancel) {}
            } message: { Text(library.errorMessage ?? "") }
        }
    }
}

private struct PhoneTabs: View {
    let catalog: GeoCatalog
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: PhoneState
    @StateObject private var location: PhoneLocation
    @Environment(\.scenePhase) private var phase

    @AppStorage("atlas.map.paper") private var paper = false

    init(catalog: GeoCatalog, library: TravelLibrary, state: PhoneState) {
        self.catalog = catalog
        self.library = library
        self.state = state
        _location = StateObject(wrappedValue: Self.locationService(catalog))
    }

    private static func locationService(_ catalog: GeoCatalog) -> PhoneLocation {
        #if DEBUG
        let process = ProcessInfo.processInfo
        let underTest = process.arguments.contains("--atlas-ui-testing")
            || process.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
        if underTest, let defaults = UserDefaults(suiteName: "atlas.location.testing") {
            defaults.removePersistentDomain(forName: "atlas.location.testing")
            return PhoneLocation(catalog: catalog, defaults: defaults, makeManager: { nil })
        }
        #endif
        return PhoneLocation(catalog: catalog)
    }

    var body: some View {
        TabView(selection: $state.tab) {
            PhoneMapScreen(catalog: catalog, library: library, state: state)
                .toolbarBackground(.hidden, for: .tabBar)
                .toolbarColorScheme(paper ? .light : .dark, for: .tabBar)
                .tabItem { Label("地图", systemImage: "map") }.tag(PhoneState.Tab.map)
            PhoneJournalScreen(catalog: catalog, library: library, state: state)
                .tabItem { Label("手记", systemImage: "book.pages") }.tag(PhoneState.Tab.journal)
            PhonePlacesScreen(catalog: catalog, library: library, state: state)
                .tabItem { Label("足迹", systemImage: "mappin.and.ellipse") }.tag(PhoneState.Tab.places)
            PhoneLibraryScreen(library: library, state: state)
                .tabItem { Label("资料库", systemImage: "archivebox") }.tag(PhoneState.Tab.library)
        }
        .environmentObject(location)
        .onChange(of: phase, initial: true) { _, phase in location.setActive(phase == .active) }
    }
}

private struct PhoneMotionPreference: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @AppStorage("atlas.reduceMotion") private var appReduced = false
    func body(content: Content) -> some View {
        content
            .environment(\.atlasMotion, .init(reduced: systemReduced || appReduced))
            .transaction { transaction in
                if systemReduced || appReduced { transaction.disablesAnimations = true }
            }
    }
}
