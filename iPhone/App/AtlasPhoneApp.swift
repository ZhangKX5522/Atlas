// Where have I been? Open the folded map, mark a place, then turn to its journal.
// The map takes the stage. Ink and warm paper follow the journal across native sheets and tabs.
import SwiftUI

@main
struct AtlasPhoneApp: App {
  @UIApplicationDelegateAdaptor(PhoneAppDelegate.self) private var appDelegate
  @StateObject private var library = PhoneServices.shared.library
  @StateObject private var state = PhoneState()
  @State private var location: PhoneLocation?
  @State private var mapError: String?
  @State private var reload = 0
  @AppStorage("atlas.appearance") private var appearance = "system"
  @AppStorage("atlas.map.paper") private var paperMap = false

  private var windowAppearance: ColorScheme? {
    if state.tab == .map { return paperMap ? .light : .dark }
    return appearance == "dark" ? .dark : appearance == "light" ? .light : nil
  }

  var body: some Scene {
    WindowGroup {
      Group {
        if let location {
          let catalog = location.catalog
          PhoneTabs(catalog: catalog, library: library, state: state, location: location)
            .sheet(item: $state.sheet) { sheet in
              switch sheet.content {
              case .search:
                PhoneSearch(catalog: catalog, cancel: { state.sheet = nil }) { place in
                  state.showPlace(place)
                }
              case .visit(let visit, let place, let journeyID):
                PhoneVisitEditor(
                  catalog: catalog, library: library, visit: visit, initialPlace: place,
                  journeyID: journeyID, cancel: { state.sheet = nil }
                ) { item in
                  state.sheet = nil
                  if state.tab == .map { state.locate(item) }
                }
              case .detail(let visit):
                PhoneVisitDetail(visit: visit, catalog: catalog, library: library, state: state)
              case .journey(let journey):
                PhoneJourneyEditor(
                  library: library, journey: journey, catalog: catalog,
                  cancel: { state.sheet = nil }
                ) { state.openJourney($0) }
              }
            }
        } else if let mapError {
          ContentUnavailableView {
            Label("地图未能打开", systemImage: "map")
          } description: {
            Text(mapError)
          } actions: {
            Button("重新载入") { reload += 1 }
          }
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
        guard location == nil else { return }
        mapError = nil
        do { location = try await PhoneServices.shared.service() } catch {
          mapError = error.localizedDescription
        }
      }
      .alert(
        "资料库需要处理",
        isPresented: Binding(
          get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })
      ) {
        Button("打开资料库") { state.tab = .library }
        Button("完成", role: .cancel) {}
      } message: {
        Text(library.errorMessage ?? "")
      }
    }
  }
}

struct PhoneTabs: View {
  let catalog: GeoCatalog
  @ObservedObject var library: TravelLibrary
  @ObservedObject var state: PhoneState
  @ObservedObject var location: PhoneLocation
  @Environment(\.scenePhase) private var phase

  @AppStorage("atlas.map.paper") private var paper = false

  var body: some View {
    ZStack {
      PhoneMapScreen(catalog: catalog, library: library, state: state)
        .opacity(state.tab == .map ? 1 : 0).allowsHitTesting(state.tab == .map && !state.contents)
        .accessibilityHidden(state.tab != .map || state.contents)
      if state.tab != .map {
        Group {
          switch state.tab {
          case .journal: PhoneJournalScreen(catalog: catalog, library: library, state: state)
          case .places: PhonePlacesScreen(catalog: catalog, library: library, state: state)
          case .year:
            NavigationStack {
              PhoneIndexReader(catalog: catalog, library: library) { index in
                YearGlobe(index: index, catalog: catalog)
                  .background(Color(red: 0.046, green: 0.12, blue: 0.13).ignoresSafeArea())
                  .toolbar {
                    NavigationLink("详细统计") {
                      PhoneInsights(catalog: catalog, library: library, state: state)
                    }
                  }
              }
            }.environment(\.colorScheme, .dark)
          case .library: PhoneLibraryScreen(library: library, state: state)
          case .map: EmptyView()
          }
        }.safeAreaInset(edge: .bottom, spacing: 0) {
          HStack(spacing: 25) {
            Button {
              state.contents = true
            } label: {
              Label("目录", systemImage: "book.closed")
            }.accessibilityIdentifier("chapter.contents")
            Button {
              state.tab = .map
            } label: {
              Label("地图", systemImage: "map")
            }
          }.font(.callout.weight(.medium)).padding(.horizontal, 20).frame(height: 44).background(
            .regularMaterial, in: Capsule()
          ).padding(.vertical, 5)
        }.accessibilityHidden(state.contents)
          .transition(
            .opacity.combined(
              with: .scale(scale: 0.94, anchor: state.tab == .year ? .bottom : .center)))
      }
      if state.contents {
        AtlasContents(
          index: JournalIndex(visits: library.visits, journeys: library.journeys, catalog: catalog),
          catalog: catalog, close: { state.contents = false }
        ) { i in
          state.contents = false
          state.openJourneyID = nil
          switch i {
          case 0: state.tab = .map
          case 1, 2:
            state.journalMode = i - 1
            state.tab = .journal
          case 3: state.tab = .places
          case 4: state.tab = .year
          default: state.tab = .library
          }
        }.transition(.opacity.combined(with: .scale(scale: 0.98))).zIndex(3)
      }
    }
    .animation(.smooth(duration: 0.32), value: state.tab)
    .animation(.smooth(duration: 0.32), value: state.contents)
    .sheet(
      item: Binding(
        get: {
          // Keep any unsaved editor in place until the user finishes with it.
          state.sheet == nil ? location.reviewing : nil
        },
        set: { value in
          if value == nil && state.sheet == nil { location.dismissReview() }
        })
    ) { arrival in
      if let region = catalog.regionsByID[arrival.regionID] {
        PhoneLocationPrompt(
          place: catalog.place(for: region), region: region, library: library, arrival: arrival
        ) { place in
          location.reviewing = nil
          state.showPlace(place)
        } skip: {
          location.skip(catalog.place(for: region))
          location.reviewing = nil
        }
        .environmentObject(location)
      }
    }
    .environmentObject(location)
    .onChange(of: library.visits) { _, _ in location.removeRecordedReminders() }
    .onReceive(
      NotificationCenter.default.publisher(
        for: UIApplication.backgroundRefreshStatusDidChangeNotification)
    ) { _ in
      Task { await location.restoreBackground() }
    }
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
