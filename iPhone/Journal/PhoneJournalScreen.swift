// Which journey was that? The route and the dates identify it before the reader opens it.
// A pocket itinerary has a cartographic cover and dated pages. The tone stays warm.
// The full-width mapped itinerary leads the detail page and scrolls away with the route notes.
import SwiftUI

struct PhoneJournalScreen: View {
    let catalog: GeoCatalog
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: PhoneState
    @State private var section = 0
    @State private var query = ""
    @State private var year: Int?

    var body: some View {
        NavigationStack {
            PhoneIndexReader(catalog: catalog, library: library) { index in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Picker("手记视图", selection: $section) {
                            Text("旅行").tag(0)
                            Text("时间线").tag(1)
                        }.pickerStyle(.segmented).padding(.bottom, 20)
                        if section == 0 {
                            journeyList(index)
                        } else {
                            timeline(index)
                        }
                    }.padding(.horizontal, 20).padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .background(PhoneInk.paper)
                .navigationTitle("旅行手记")
                .navigationDestination(item: $state.openJourneyID) { id in
                    PhoneJourneyDetail(id: id, catalog: catalog, library: library, state: state)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            Button { state.editJourney(nil) } label: { Label("新建旅行", systemImage: "book.closed") }
                            Button { state.record(nil) } label: { Label("记录到访", systemImage: "mappin.and.ellipse") }
                        } label: { Image(systemName: "plus") }
                        .accessibilityLabel("添加旅行或到访").accessibilityIdentifier("phone.journal.add")
                    }
                }
            }
        }
        .tint(PhoneInk.accent).foregroundStyle(PhoneInk.text)
    }

    @ViewBuilder private func journeyList(_ index: JournalIndex) -> some View {
        if index.orderedJourneys.isEmpty {
            PhoneJournalEmpty(symbol: "book.pages", title: "把沿途的几站收在一起",
                              detail: library.visits.isEmpty ? "给旅行取个名字，记下沿途的每一站。" : "可以从已有的到访记录中挑选，也可以从第一站写起。",
                              action: "新建旅行") { state.editJourney(nil) }
        } else {
            ForEach(index.orderedJourneys) { journey in
                let stops = index.visitsByJourney[journey.id] ?? []
                let featured = index.orderedJourneys.first?.id == journey.id
                PhoneJourneyEntry(journey: journey, stops: stops, catalog: catalog, featured: featured) {
                    state.openJourney(journey)
                }
                Divider().overlay(PhoneInk.line).padding(.top, featured ? 14 : 0)
            }
        }
    }

    @ViewBuilder private func timeline(_ index: JournalIndex) -> some View {
        if index.timeline.isEmpty {
            PhoneJournalEmpty(symbol: "calendar", title: "记下抵达的那一天", detail: "一次到访就能开启时间线，以后写下的每一站都会按日期排在这里。", action: "记录到访") { state.record(nil) }
        } else {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(PhoneInk.muted)
                TextField("筛选地点、标签或笔记", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel("清除筛选").frame(minWidth: 32, minHeight: 44)
                }
            }.padding(.horizontal, 12).frame(minHeight: 44)
                .background(PhoneInk.surface, in: RoundedRectangle(cornerRadius: 10))
            Menu {
                Picker("年份", selection: $year) {
                    Text("全部年份").tag(nil as Int?)
                    ForEach(index.years, id: \.self) { Text(String($0)).tag(Optional($0)) }
                }
            } label: {
                Label(year.map(String.init) ?? "全部年份", systemImage: "calendar")
                    .font(.subheadline.weight(.medium)).frame(minHeight: 44)
            }.accessibilityLabel("筛选年份").accessibilityValue(year.map(String.init) ?? "全部年份")
            let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
            let visits = index.timeline.filter { v in
                (year == nil || AtlasDates.year(v.arrival) == year) && (keyword.isEmpty ||
                    ([v.placeName, v.countryName, v.city, v.notes] + v.tags)
                        .joined(separator: " ").localizedCaseInsensitiveContains(keyword))
            }
            if visits.isEmpty {
                PhoneJournalEmpty(symbol: "magnifyingglass", title: "没有找到这次到访", detail: "试试另一个地名、标签或年份。", action: "清除筛选") {
                    query = ""; year = nil
                }
            } else {
                let groups = Dictionary(grouping: visits) { AtlasDates.year($0.arrival) }
                ForEach(groups.keys.sorted(by: >), id: \.self) { year in
                    Text(String(year)).font(.system(.title, design: .serif)).monospacedDigit()
                        .padding(.top, 12).accessibilityAddTraits(.isHeader)
                    ForEach(groups[year] ?? []) { v in
                        PhoneVisitRow(visit: v, subtitle: [v.countryName == v.placeName ? nil : v.countryName, index.journeySummary(for: v)]
                            .compactMap { $0 }.joined(separator: " · ")) { state.showVisit(v) }
                    }
                }
            }
        }
    }
}

private struct PhoneJourneyEntry: View {
    let journey: Journey
    let stops: [Visit]
    let catalog: GeoCatalog
    let featured: Bool
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var spokenTitle: String {
        var parts = [journey.name, "\(stops.count) 站"]
        if let first = stops.first {
            parts += [JournalDates.range(stops), "从 " + first.placeName]
        }
        if stops.count > 1, let last = stops.last { parts.append("到 " + last.placeName) }
        return parts.joined(separator: "，")
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: featured ? 11 : 7) {
                if featured && !stops.isEmpty {
                    PhoneJourneyMap(visits: stops, catalog: catalog, detailed: true)
                        .frame(maxWidth: .infinity).frame(height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                }
                HStack(alignment: .center, spacing: 12) {
                    caption.frame(maxWidth: .infinity, alignment: .leading)
                    if !featured && !stops.isEmpty && !typeSize.isAccessibilitySize {
                        PhoneJourneyMap(visits: stops, catalog: catalog).frame(width: 77, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 5))
                    }
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(PhoneInk.muted)
                }
            }.padding(.vertical, featured ? 4 : 15).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(spokenTitle)
        .accessibilityIdentifier("phone.journey.row." + journey.id.uuidString)
    }

    private var caption: some View {
        let names = stops.prefix(4).map(\.placeName).joined(separator: " → ")
        let titleFont: Font = featured ? .system(.title, design: .serif, weight: .medium)
            : .system(.title3, design: .serif, weight: .medium)
        return VStack(alignment: .leading, spacing: 6) {
            Text(stops.isEmpty ? "尚未记录到访" : JournalDates.range(stops))
                .font(.caption).monospacedDigit().foregroundStyle(PhoneInk.muted)
            Text(journey.name).font(titleFont).foregroundStyle(PhoneInk.text)
            if !stops.isEmpty {
                Text("\(stops.count) 站  ·  " + names)
                    .font(.subheadline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    .foregroundStyle(PhoneInk.accent).monospacedDigit()
            }
            if featured, !journey.notes.isEmpty {
                Text(journey.notes).font(.subheadline).lineLimit(2).foregroundStyle(PhoneInk.muted)
            }
        }.multilineTextAlignment(.leading)
    }
}

private struct PhoneJourneyDetail: View {
    let id: UUID
    let catalog: GeoCatalog
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: PhoneState
    @State private var deleting = false
    @State private var organizing = false

    var body: some View {
        PhoneIndexReader(catalog: catalog, library: library) { index in
            if let journey = index.journeyByID[id] {
                let visits = index.visitsByJourney[id] ?? []
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !visits.isEmpty {
                            PhoneJourneyMap(visits: visits, catalog: catalog, detailed: true, style: .detail)
                                .id(id)
                                .frame(maxWidth: .infinity).frame(height: 195)
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            if !visits.isEmpty {
                                Text(JournalDates.range(visits)).font(.subheadline).foregroundStyle(PhoneInk.muted).monospacedDigit()
                            }
                            Text(journey.name).font(.system(.largeTitle, design: .serif, weight: .medium))
                                .accessibilityAddTraits(.isHeader).textSelection(.enabled)
                            if !journey.notes.isEmpty {
                                Text(journey.notes).font(.body).foregroundStyle(PhoneInk.muted).lineSpacing(3).textSelection(.enabled)
                            }
                            if visits.count > 1 {
                                Button { state.replay(journey) } label: { Label("回放路线", systemImage: "play.fill") }
                                    .buttonStyle(AtlasAction())
                                    .accessibilityIdentifier("phone.journey.replay")
                            }
                        }.padding(20)
                        VStack(alignment: .leading, spacing: 0) {
                            if visits.isEmpty {
                                PhoneJournalEmpty(symbol: "mappin.and.ellipse", title: "这段旅行的第一站在哪里？", detail: "写下抵达的地方，之后的每一站都会连成路线。", action: "添加一站") {
                                    state.record(nil, journeyID: id)
                                }
                            } else {
                                HStack {
                                    Text("沿途 \(visits.count) 站").font(.headline).monospacedDigit().accessibilityAddTraits(.isHeader)
                                    Spacer()
                                    Button { state.record(nil, journeyID: id) } label: {
                                        Label("添加一站", systemImage: "plus").font(.subheadline).frame(minHeight: 44)
                                    }
                                }
                                Divider()
                                ForEach(Array(visits.enumerated()), id: \.element.id) { position, visit in
                                    PhoneVisitRow(visit: visit, subtitle: visit.countryName == visit.placeName ? "" : visit.countryName, station: position + 1) { state.showVisit(visit) }
                                }
                            }
                            Button(role: .destructive) { deleting = true } label: {
                                Label("删除旅行…", systemImage: "trash")
                            }
                            .buttonStyle(AtlasAction()).accessibilityIdentifier("journey.delete")
                            .accessibilityHint("删除这本手记，保留到访记录与照片")
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.vertical, 18)
                        }.padding(.horizontal, 20).padding(.bottom, 15)
                    }
                }
                .background(PhoneInk.paper).navigationTitle("旅行").navigationBarTitleDisplayMode(.inline)
                .sheet(isPresented: $organizing) {
                    JourneyVisitPicker(visits: library.visits, journeys: library.journeys,
                                       selection: library.visitIDs(in: journey), actionTitle: "保存") { ids in
                        try await library.saveFromEditor(journey, including: ids)
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            if !library.visits.isEmpty {
                                Button { organizing = true } label: { Label("整理到访", systemImage: "checklist") }
                                    .accessibilityIdentifier("journey.organize")
                            }
                            Button { state.editJourney(journey) } label: { Label("编辑旅行", systemImage: "pencil") }
                            Button(role: .destructive) { deleting = true } label: { Label("删除旅行", systemImage: "trash") }
                        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("旅行操作")
                            .accessibilityIdentifier("journey.actions")
                    }
                }
                .sheet(isPresented: $deleting) {
                    AtlasDeleteConfirmation.journey(journey) {
                        try library.deleteJourney(id)
                        state.openJourneyID = nil
                    }
                }
            } else {
                ContentUnavailableView("找不到这段旅行", systemImage: "book.closed", description: Text("旅行可能已被删除。"))
            }
        }
    }
}
