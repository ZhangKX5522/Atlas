// What part of my travels am I looking at? Keep the active chart or journal foremost.
// The atlas has a binding and open leaves; the world fills the cartographic leaf.
// Warm, quiet and legible. Navigation preserves the place the reader left.
import AppKit
import Combine
import SwiftUI

struct AtlasWindow: View {
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: AtlasState
    @State private var catalog: GeoCatalog?
    @State private var dataError: String?
    @State private var index = JournalIndex()
    @State private var saveReceipt: UUID?
    @State private var loadAttempt = 0
    @State private var opened: Set<AtlasSection> = [.map]
    @AppStorage("atlas.appearance") private var appearance = "system"
    @AppStorage("atlas.reduceMotion") private var disableMotion = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    private var motion: AtlasMotion { AtlasMotion(reduced: disableMotion || systemReduceMotion) }

    var body: some View {
        GeometryReader { bounds in
            HStack(spacing: 0) {
                AtlasSidebar(state: state, visitCount: index.timeline.count, justSaved: saveReceipt != nil,
                             width: bounds.size.width < 1030 ? 167 : 193)
                ZStack(alignment: .topLeading) {
                    if let catalog {
                        ForEach(AtlasSection.allCases) { section in
                            if opened.contains(section) || state.section == section {
                                let active = section == state.section
                                page(section, catalog: catalog, compact: bounds.size.width < 1030)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                    .opacity(active ? 1 : 0)
                                    .offset(y: active || motion.reduced ? 0 : (section.rawValue < state.section.rawValue ? -7 : 7))
                                    .allowsHitTesting(active)
                                    .accessibilityHidden(!active)
                                    .disabled(!active)
                                    .zIndex(active ? 1 : 0)
                                    .animation(motion.navigation, value: active)
                                    .transition(motion.transition)
                            }
                        }
                    } else if let dataError {
                        AtlasEmpty(symbol: "map", title: "地图资料暂时无法打开", detail: dataError, action: "重新载入") { loadAttempt += 1 }
                    } else {
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small)
                            Text("正在展开地图…").foregroundStyle(Ink.muted)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .animation(motion.navigation, value: state.section)
            }
        }
        .background(Ink.paper).foregroundStyle(Ink.text).tint(Ink.accent)
        .ignoresSafeArea(.container, edges: .top)
        .overlay(alignment: .bottomTrailing) {
            if library.isWorking {
                HStack { ProgressView().controlSize(.small); Text("正在处理资料库…") }
                    .padding(12).atlasGlass(radius: 14).padding(16).transition(motion.transition)
            }
        }
        .animation(motion.reveal, value: library.isWorking)
        .task(id: loadAttempt) {
            do {
                let loaded = try await Task.detached(priority: .userInitiated) { try GeoCatalog.load() }.value
                index = JournalIndex(visits: library.visits, journeys: library.journeys, catalog: loaded)
                dataError = nil
                withAnimation(motion.reveal) { catalog = loaded }
            } catch { dataError = error.localizedDescription }
        }
        .onReceive(Publishers.CombineLatest(library.$visits, library.$journeys)) { visits, journeys in
            index = JournalIndex(visits: visits, journeys: journeys, catalog: catalog)
        }
        .onChange(of: state.section, initial: true) { _, section in opened.insert(section) }
        .onChange(of: index.routes.map(\.id)) { _, ids in
            if let id = state.routeID, !ids.contains(id) { state.routeID = nil }
        }
        .sheet(isPresented: Binding(get: { state.sheet != nil }, set: { if !$0 { state.sheet = nil } })) {
            AtlasSheetHost(state: state, library: library, catalog: catalog, index: index,
                           initial: state.sheet ?? .search, didSave: confirmSave)
                .environment(\.atlasMotion, motion)
        }
        .alert("资料库提示", isPresented: Binding(get: { library.errorMessage != nil }, set: { if !$0 { library.errorMessage = nil } })) {
            Button("好") { library.errorMessage = nil }
        } message: { Text(library.errorMessage ?? "") }
        .sensoryFeedback(.success, trigger: saveReceipt) { _, new in new != nil }
        .task(id: saveReceipt) {
            guard saveReceipt != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            saveReceipt = nil
        }
        .environment(\.atlasMotion, motion)
        .transaction { transaction in
            if motion.reduced {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .preferredColorScheme(appearance == "system" ? nil : (appearance == "dark" ? .dark : .light))
    }

    private func confirmSave() {
        saveReceipt = UUID()
        AccessibilityNotification.Announcement("已保存到本机").post()
    }

    @ViewBuilder private func page(_ section: AtlasSection, catalog: GeoCatalog, compact: Bool) -> some View {
        if section == .map {
            WorldMapPage(state: state, catalog: catalog, index: index, isActive: state.section == .map)
        } else {
            let drillDown = (section == .journeys && state.openJourney != nil)
                || (section == .places && state.groupFilter != nil)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    Text(section.title)
                        .font(.custom("Songti SC", size: drillDown ? 22 : 36, relativeTo: drillDown ? .title3 : .largeTitle))
                        .foregroundStyle(drillDown ? Ink.muted : Ink.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    AtlasWindowActions(state: state, section: section)
                }.padding(.bottom, drillDown ? 12 : 20)
                switch section {
                case .journeys: JourneysPage(state: state, library: library, index: index, catalog: catalog)
                case .timeline: TimelinePage(state: state, index: index)
                case .places: PlacesPage(state: state, index: index, catalog: catalog)
                case .insights: InsightsPage(state: state, index: index, regionCount: catalog.countries.count)
                case .map: EmptyView()
                }
            }
            .padding(.horizontal, compact ? 23 : 32).padding(.top, compact ? 23 : 30).padding(.bottom, 16)
            .animation(motion.navigation, value: drillDown)
        }
    }
}

struct AtlasWindowActions: View {
    @ObservedObject var state: AtlasState
    let section: AtlasSection
    var onChart = false

    var body: some View {
        HStack(spacing: 8) {
            Button { state.sheet = .search } label: {
                Label("搜索地点", systemImage: "magnifyingglass")
                    .font(.body.weight(.medium)).padding(.horizontal, 13).frame(minHeight: 35)
                    .contentShape(Capsule())
            }.buttonStyle(.plain)
                .background {
                    if !onChart { Capsule().fill(Ink.selected.opacity(0.64)) }
                }
                .modifier(ChartActionSurface(enabled: onChart))
                .help("搜索地点（⌘K）").accessibilityIdentifier("search.open")
            let newJourney = section == .journeys && state.openJourney == nil
            Button {
                state.sheet = newJourney ? .journey(nil) : .visit(nil, nil, section == .journeys ? state.openJourney : nil)
            } label: {
                Label(newJourney ? "新建旅行" : "记录到访", systemImage: "plus")
            }.buttonStyle(AtlasAction(prominent: true)).accessibilityIdentifier("record.new")
        }
    }
}

private struct ChartActionSurface: ViewModifier {
    let enabled: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.atlasGlass(radius: 18, interactive: true) } else { content }
    }
}

/// Changing from a place or visit to an editor keeps the native sheet and its window alive.
private struct AtlasSheetHost: View {
    @ObservedObject var state: AtlasState
    @ObservedObject var library: TravelLibrary
    let catalog: GeoCatalog?
    let index: JournalIndex
    let initial: AtlasSheet
    let didSave: () -> Void
    @Environment(\.atlasMotion) private var motion
    @State private var lastSheet: AtlasSheet?

    var body: some View {
        let sheet = state.sheet ?? lastSheet ?? initial
        ZStack {
            contents(sheet).id(sheet.id).transition(motion.transition)
        }
        .animation(motion.navigation, value: sheet.id)
        .onChange(of: sheet.id, initial: true) { _, _ in lastSheet = sheet }
        .foregroundStyle(Ink.text).tint(Ink.accent).environment(\.locale, Locale(identifier: "zh_CN"))
    }

    @ViewBuilder private func contents(_ sheet: AtlasSheet) -> some View {
        switch sheet {
        case .visit(let visit, let place, let journeyID):
            if let catalog {
                VisitEditor(library: library, catalog: catalog, visit: visit, initialJourneyID: journeyID, initialPlace: place) { saved in
                    didSave()
                    if visit == nil, state.section == .map { state.showRegion(saved.regionID) }
                }
            } else { ProgressView("正在载入地图…").padding(32) }
        case .journey(let journey):
            JourneyEditor(library: library, journey: journey, catalog: catalog) { id in
                didSave()
                if journey == nil && library.visits.contains(where: { $0.journeyIDs.contains(id) }) {
                    state.navigate(.journeys)
                    state.openJourney = id
                }
            }
        case .search:
            if let catalog {
                AtlasSearch(catalog: catalog, inspect: state.showPlace) { place in state.sheet = .visit(nil, place, nil) }
            } else { ProgressView("正在载入地图…").padding(32) }
        case .detail(let id):
            if let visit = library.visits.first(where: { $0.id == id }) {
                VisitDetail(visit: visit, library: library, journey: visit.journeyID.flatMap { index.journeyByID[$0] }, state: state)
            }
        case .settings: AtlasSettings(library: library)
        case .mapSources: AtlasSettings(library: library, initiallyShowsSources: true)
        }
    }
}
