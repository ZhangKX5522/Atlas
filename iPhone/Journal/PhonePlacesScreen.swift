// Where have I been, and which stays belong in this place?
// This is a geographical index with a real engraved outline beside each country.
// Quiet paper supports the names; the first and most recent visit anchor each index entry.
import SwiftUI

enum PhonePlaceDestination: Hashable {
    case statistics
    case place(String, city: Bool)
}

struct PhonePlacesScreen: View {
    let catalog: GeoCatalog
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: PhoneState
    @State private var cities = false
    @State private var query = ""

    var body: some View {
        NavigationStack {
            PhoneIndexReader(catalog: catalog, library: library) { index in
                let groups = cities ? index.cities : index.countries
                let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
                let shown = groups.filter {
                    keyword.isEmpty || ($0.name + " " + $0.subtitle + " " + (catalog.regionsByID[$0.regionID]?.englishName ?? ""))
                        .localizedCaseInsensitiveContains(keyword)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        Picker("地点类别", selection: $cities) {
                            Text("国家与地区").tag(false)
                            Text("城市").tag(true)
                        }.pickerStyle(.segmented).padding(.bottom, 16)
                        if shown.isEmpty {
                            if keyword.isEmpty {
                                PhoneJournalEmpty(symbol: "mappin.and.ellipse", title: cities ? "从一座城市写起" : "记下去过的第一个地方",
                                                  detail: "每次到访都会收进相应的地点。重游时，旧日的手记也会留在这里。",
                                                  action: "记录到访") { state.record(nil) }
                            } else {
                                PhoneJournalEmpty(symbol: "magnifyingglass", title: "没有找到这个地点",
                                                  detail: "试试另一个地名，或清除当前筛选。", action: "清除筛选") { query = "" }
                            }
                        } else {
                            ForEach(shown) { group in
                                NavigationLink(value: PhonePlaceDestination.place(group.id, city: cities)) {
                                    HStack(spacing: 14) {
                                        if !cities, let region = catalog.regionsByID[group.regionID] {
                                            RegionImprint(region: region).foregroundStyle(PhoneInk.accent).frame(width: 48, height: 44)
                                        }
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(group.name).font(.system(.title3, design: .serif, weight: .medium))
                                            if !group.subtitle.isEmpty { Text(group.subtitle).font(.subheadline).foregroundStyle(PhoneInk.muted) }
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        Text("\(group.visits.count) 次").font(.subheadline).monospacedDigit().foregroundStyle(PhoneInk.muted)
                                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(PhoneInk.muted)
                                    }.padding(.vertical, 14).contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityLabel("\(group.name)，\(group.subtitle)，\(group.visits.count) 次到访")
                                    .accessibilityIdentifier("phone.place.row." + group.id)
                                Divider().overlay(PhoneInk.line)
                            }
                        }
                    }.padding(.horizontal, 20).padding(.vertical, 12)
                }
                .background(PhoneInk.paper)
                .navigationTitle("地点索引")
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "搜索已到访地点")
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink(value: PhonePlaceDestination.statistics) {
                            Label("足迹统计", systemImage: "chart.xyaxis.line")
                        }.accessibilityLabel("足迹统计").accessibilityIdentifier("phone.places.insights")
                    }
                }
                .navigationDestination(for: PhonePlaceDestination.self) { destination in
                    switch destination {
                    case .statistics:
                        PhoneInsights(catalog: catalog, library: library, state: state)
                    case .place(let key, let city):
                        PhonePlaceDetail(key: key, city: city, catalog: catalog, library: library, state: state)
                    }
                }
            }
        }.tint(PhoneInk.accent).foregroundStyle(PhoneInk.text)
    }
}

private struct PhonePlaceDetail: View {
    let key: String
    let city: Bool
    let catalog: GeoCatalog
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: PhoneState

    var body: some View {
        PhoneIndexReader(catalog: catalog, library: library) { index in
            if let place = (city ? index.cities : index.countries).first(where: { $0.id == key }) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        HStack(alignment: .top, spacing: 15) {
                            VStack(alignment: .leading, spacing: 7) {
                                if !place.subtitle.isEmpty { Text(place.subtitle).font(.subheadline).foregroundStyle(PhoneInk.muted) }
                                Text(place.name).font(.system(.largeTitle, design: .serif, weight: .medium))
                                    .accessibilityAddTraits(.isHeader)
                                Text("\(place.visits.count) 次到访").font(.body).monospacedDigit().foregroundStyle(PhoneInk.accent)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                            if let region = catalog.regionsByID[place.regionID] {
                                RegionImprint(region: region).foregroundStyle(PhoneInk.accent).frame(width: 64, height: 65)
                            }
                        }
                        if let recent = place.visits.first {
                            Button {
                                if city { state.locate(recent) }
                                else if let region = catalog.regionsByID[place.regionID] { state.showPlace(catalog.place(for: region)) }
                                else { state.locate(recent) }
                            } label: { Label("在地图查看", systemImage: "map") }
                            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.large).padding(.vertical, 16)
                        }
                        Divider()
                        ForEach(place.visits) { visit in
                            PhoneVisitRow(visit: visit, subtitle: [String(AtlasDates.year(visit.arrival)), visit.journeyID.flatMap { index.journeyByID[$0]?.name }]
                                .compactMap { $0 }.joined(separator: " · ")) { state.showVisit(visit) }
                        }
                    }.padding(20)
                }.background(PhoneInk.paper)
                    .navigationTitle("到访记录").navigationBarTitleDisplayMode(.inline)
            } else {
                ContentUnavailableView("这里已没有到访记录", systemImage: "mappin.slash")
            }
        }
    }
}
