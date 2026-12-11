// Question: Which pages hold the places and journeys I remember?
// Metaphor: dated field notes, numbered itineraries and a geographical index.
// Temperature: warm, calm and legible, including the pages still waiting for their first entry.
// Stage: the real itinerary occupies each journey cover; dates and places organize the adjacent records.
import SwiftUI

struct VisitRow: View {
    let visit: Visit
    let secondary: String
    var stopNumber: Int?
    var calendarMargin = false
    let action: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if calendarMargin {
                    let calendar = AtlasDates.calendar
                    VStack(spacing: 0) {
                        Text(String(format: "%02d", calendar.component(.day, from: visit.arrival)))
                            .font(.system(.title, design: .serif)).monospacedDigit()
                        Text("\(calendar.component(.month, from: visit.arrival))月")
                            .font(.caption).foregroundStyle(Ink.muted).monospacedDigit()
                    }.frame(minWidth: 47).foregroundStyle(Ink.accent)
                } else if let stopNumber {
                    Text(String(format: "%02d", stopNumber)).font(.system(.body, design: .serif))
                        .monospacedDigit().foregroundStyle(Ink.accent).frame(minWidth: 29)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(visit.placeName).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if !secondary.isEmpty {
                        Text(secondary).font(.callout).foregroundStyle(Ink.muted)
                            .lineLimit(typeSize >= .xxLarge ? nil : 2)
                    }
                    if calendarMargin && !visit.notes.isEmpty {
                        Text(visit.notes).font(.body).foregroundStyle(Ink.text)
                            .lineLimit(typeSize >= .xxLarge ? 3 : 2).lineSpacing(2)
                    }
                    if typeSize >= .xxLarge && !calendarMargin {
                        Text(AtlasDates.string(visit.arrival)).font(.caption).monospacedDigit().foregroundStyle(Ink.muted)
                    }
                }
                Spacer(minLength: 5)
                if !visit.photos.isEmpty {
                    Label("\(visit.photos.count)", systemImage: "photo")
                        .foregroundStyle(Ink.muted).font(.caption).monospacedDigit()
                }
                if !calendarMargin && typeSize < .xxLarge {
                    Text(AtlasDates.string(visit.arrival)).font(.callout).monospacedDigit().foregroundStyle(Ink.muted)
                }
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Ink.faint)
            }.padding(.vertical, 11)
        }.buttonStyle(JournalRowStyle())
            .accessibilityLabel([stopNumber.map { "第 \($0) 站" }, visit.placeName, secondary,
                AtlasDates.string(visit.arrival), calendarMargin && !visit.notes.isEmpty ? visit.notes : nil, visit.photos.isEmpty ? nil : "\(visit.photos.count) 张照片"]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "，"))
            .accessibilityIdentifier("visit.row." + visit.id.uuidString)
        Hairline()
    }
}

struct JourneysPage: View {
    @ObservedObject var state: AtlasState
    @ObservedObject var library: TravelLibrary
    let index: JournalIndex
    var catalog: GeoCatalog? = nil
    @State private var deleting: Journey?
    @State private var organizing: Journey?
    @Environment(\.atlasMotion) private var motion

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let id = state.openJourney, let journey = index.journeyByID[id] {
                detail(journey).id(id).transition(detailTransition)
            } else {
                journeyList.transition(motion.transition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(motion.navigation, value: state.openJourney)
        .sheet(item: $organizing) { journey in
            JourneyVisitPicker(visits: library.visits, journeys: library.journeys,
                               selection: library.visitIDs(in: journey), actionTitle: "保存修改") { ids in
                try await library.saveFromEditor(journey, including: ids)
            }
        }
        .sheet(item: $deleting) { journey in
            AtlasDeleteConfirmation.journey(journey) {
                try library.deleteJourney(journey.id)
                state.openJourney = nil
            }
        }
    }

    private var detailTransition: AnyTransition {
        motion.reduced ? .opacity : .offset(x: 14).combined(with: .opacity)
    }

    private func detail(_ journey: Journey) -> some View {
        let visits = index.visitsByJourney[journey.id] ?? []
        return GeometryReader { viewport in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    JournalBackButton(title: "所有旅行") { state.openJourney = nil }
                    Text(journey.name).font(.custom("Songti SC", size: 35, relativeTo: .largeTitle))
                        .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
                        .textSelection(.enabled).padding(.top, 11)
                    if !visits.isEmpty {
                        Text(JournalDates.range(visits)).font(.callout).foregroundStyle(Ink.muted)
                            .monospacedDigit().padding(.top, 4)
                        JourneyImprint(visits: visits, catalog: catalog, labeled: true,
                                       showBothEnds: true, style: .detail)
                            .frame(maxWidth: .infinity)
                            .frame(height: min(205, max(113, viewport.size.height * 0.32)))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay {
                                RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.rule.opacity(0.8), lineWidth: 0.6)
                            }
                            .padding(.top, 12)
                    }
                    if !journey.notes.isEmpty {
                        Text(journey.notes).font(.body).foregroundStyle(Ink.muted)
                            .lineSpacing(3).textSelection(.enabled).padding(.top, 10)
                    }
                    HStack(spacing: 10) {
                        Text(visits.isEmpty ? "沿途地点" : "沿途 \(visits.count) 站").font(.headline).monospacedDigit()
                        Spacer()
                        if !library.visits.isEmpty {
                            Button { organizing = journey } label: {
                                Label("整理到访", systemImage: "checklist")
                            }.buttonStyle(AtlasAction()).accessibilityIdentifier("journey.organize")
                                .help("从已有记录导入，或调整这本手记中的到访")
                        }
                        if visits.count > 1 {
                            Button { state.replay(journey) } label: {
                                Label("播放路线", systemImage: "play.fill")
                            }.buttonStyle(AtlasAction()).accessibilityIdentifier("journey.play")
                        }
                        Menu {
                            Button("编辑旅行") { state.sheet = .journey(journey) }
                            Button(role: .destructive) { deleting = journey } label: {
                                Label("删除旅行…", systemImage: "trash")
                            }
                        } label: {
                            Image(systemName: "ellipsis").font(.body.weight(.semibold))
                                .frame(width: 34, height: 34).contentShape(Circle())
                        }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                            .atlasGlass(radius: 17, interactive: true)
                            .accessibilityLabel("旅行操作").help("旅行操作").accessibilityIdentifier("journey.actions")
                    }.padding(.vertical, 9)
                    Hairline()
                    if visits.isEmpty {
                        AtlasEmpty(
                            symbol: "point.topleft.down.to.point.bottomright.curvepath", title: "写下第一站",
                            detail: "为这段旅行添加地点，按到访日期连成路线。", action: "添加一站"
                        ) { state.sheet = .visit(nil, nil, journey.id) }
                    } else {
                        ForEach(Array(visits.enumerated()), id: \.element.id) { offset, visit in
                            VisitRow(visit: visit, secondary: visit.countryName == visit.placeName ? "" : visit.countryName, stopNumber: offset + 1) {
                                state.sheet = .detail(visit.id)
                            }
                        }
                    }
                    Button(role: .destructive) { deleting = journey } label: {
                        Label("删除旅行…", systemImage: "trash")
                    }
                    .buttonStyle(AtlasAction())
                    .accessibilityIdentifier("journey.delete")
                    .help("删除这本手记，保留到访记录与照片")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.vertical, 18)
                }
            }
        }
    }

    @ViewBuilder private var journeyList: some View {
        if index.orderedJourneys.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Hairline()
                AtlasEmpty(
                    symbol: "book.pages", title: "把沿途的几站收在一起",
                    detail: library.visits.isEmpty ? "给旅行取个名字，记下沿途的每一站。" : "可以从已有的到访记录中挑选，也可以从第一站写起。",
                    action: "新建旅行"
                ) { state.sheet = .journey(nil) }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(index.orderedJourneys) { journey in
                            let stops = index.visitsByJourney[journey.id] ?? []
                            let first = index.orderedJourneys.first?.id == journey.id
                            Button { state.openJourney = journey.id } label: {
                                JourneyCover(journey: journey, visits: stops, prominent: first, catalog: catalog)
                            }
                            .buttonStyle(JournalRowStyle())
                            .accessibilityLabel([journey.name, "\(stops.count) 站", JournalDates.range(stops),
                                stops.first.map { "从" + $0.placeName }, stops.count > 1 ? stops.last.map { "到" + $0.placeName } : nil]
                                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "，"))
                            .accessibilityIdentifier("journey.row." + journey.id.uuidString)
                            Hairline()
                        }
                    }
                }
            }
        }
    }
}

struct TimelinePage: View {
    @ObservedObject var state: AtlasState
    let index: JournalIndex
    @State private var query = ""
    @State private var year: Int?
    @Environment(\.atlasMotion) private var motion

    var body: some View {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let list = index.timeline.filter { v in
            (year == nil || AtlasDates.year(v.arrival) == year)
                && (keyword.isEmpty || [v.placeName, v.countryName, v.notes, v.city, v.tags.joined(separator: " ")]
                    .joined(separator: " ").localizedCaseInsensitiveContains(keyword))
        }
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                JournalSearchField(placeholder: "筛选地点、标签或笔记", query: $query).frame(maxWidth: 270)
                Spacer()
                Menu {
                    Picker("年份", selection: $year) {
                        Text("全部年份").tag(nil as Int?)
                        ForEach(index.years, id: \.self) { Text(String($0)).tag(Optional($0)) }
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "calendar").foregroundStyle(Ink.accent)
                        Text(year.map(String.init) ?? "全部年份")
                        Image(systemName: "chevron.down").font(.caption2)
                    }.font(.system(size: 12, weight: .medium)).padding(.horizontal, 12).frame(height: 33)
                        .contentShape(Capsule())
                }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .atlasGlass(radius: 17, interactive: true).accessibilityLabel("年份")
                    .accessibilityValue(year.map(String.init) ?? "全部年份")
            }.padding(.bottom, 13)
            Hairline()
            if list.isEmpty {
                AtlasEmpty(
                    symbol: "calendar", title: index.timeline.isEmpty ? "时间线从一次到访开始" : "没有符合条件的记录",
                    detail: index.timeline.isEmpty ? "记下一个地方和抵达的日子，第一份手记就有了日期。" : "试试其他年份或关键词。",
                    action: index.timeline.isEmpty ? "记录到访" : "清除筛选"
                ) {
                    if index.timeline.isEmpty { state.sheet = .visit(nil, nil, nil) }
                    else { query = ""; year = nil }
                }.transition(motion.transition)
            } else {
                let groups = Dictionary(grouping: list) { AtlasDates.year($0.arrival) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(groups.keys.sorted(by: >), id: \.self) { y in
                            HStack(alignment: .lastTextBaseline, spacing: 11) {
                                Text(String(y)).font(.system(.largeTitle, design: .serif)).monospacedDigit()
                                    .foregroundStyle(Ink.accent)
                                Text("\(groups[y]?.count ?? 0) 次到访").font(.callout).foregroundStyle(Ink.muted).monospacedDigit()
                            }.padding(.vertical, 12).accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
                            ForEach(groups[y] ?? []) { v in
                                VisitRow(
                                    visit: v,
                                    secondary: [v.countryName == v.placeName ? nil : v.countryName, index.journeySummary(for: v),
                                                v.tags.first.map { "#" + $0 }]
                                        .compactMap { $0 }.joined(separator: " · "), calendarMargin: true
                                ) { state.sheet = .detail(v.id) }
                            }
                        }
                    }
                }.transition(.opacity)
            }
        }
        .animation(motion.reveal, value: year)
        .animation(motion.response, value: list.isEmpty)
    }
}

struct PlacesPage: View {
    @ObservedObject var state: AtlasState
    let index: JournalIndex
    var catalog: GeoCatalog? = nil
    @State private var query = ""
    @Environment(\.atlasMotion) private var motion

    var body: some View {
        let groups = state.placeMode == 0 ? index.countries : index.cities
        ZStack(alignment: .topLeading) {
            if let id = state.groupFilter, let group = groups.first(where: { $0.id == id }) {
                detail(group).id(group.id)
                    .transition(motion.reduced ? .opacity : .offset(x: 14).combined(with: .opacity))
            } else {
                placesList(groups).transition(motion.transition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(motion.navigation, value: state.groupFilter)
    }

    private func detail(_ group: PlaceGroup) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            JournalBackButton(title: "所有地点") { state.groupFilter = nil }
            HStack(spacing: 16) {
                if let region = catalog?.regionsByID[group.regionID] {
                    RegionImprint(region: region).foregroundStyle(Ink.accent)
                        .frame(width: 66, height: 56).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.name).font(.custom("Songti SC", size: 34, relativeTo: .largeTitle)).accessibilityAddTraits(.isHeader)
                    Text([group.subtitle, "\(group.visits.count) 次到访"].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(Ink.muted)
                }
                Spacer()
                Button {
                    if state.placeMode == 1, let v = group.visits.first { state.showVisit(v) }
                    else { state.showRegion(group.regionID) }
                } label: { Label("在地图查看", systemImage: "map") }.buttonStyle(AtlasAction())
            }.padding(.vertical, 12)
            Hairline()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(group.visits) { v in
                        VisitRow(visit: v, secondary: v.city.isEmpty ? v.countryName : v.city) {
                            state.sheet = .detail(v.id)
                        }
                    }
                }
            }
        }
    }

    private func placesList(_ groups: [PlaceGroup]) -> some View {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayed = groups.filter { keyword.isEmpty || ($0.name + " " + $0.subtitle).localizedCaseInsensitiveContains(keyword) }
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                JournalSegment(title: "按地理层级", options: ["国家与地区", "城市"], selection: $state.placeMode)
                Spacer()
                JournalSearchField(placeholder: "筛选已到访地点", query: $query).frame(maxWidth: 190)
            }.padding(.bottom, 13)
            Hairline()
            if displayed.isEmpty {
                AtlasEmpty(
                    symbol: "mappin.and.ellipse", title: keyword.isEmpty ? "还没有收录地点" : "没有匹配的地点",
                    detail: keyword.isEmpty ? "每次到访都会归入相应地点，再次到访也能在这里找到。" : "试试其他地名或国家名称。",
                    action: keyword.isEmpty ? "记录到访" : "清除筛选"
                ) { if keyword.isEmpty { state.sheet = .visit(nil, nil, nil) } else { query = "" } }
                .transition(motion.transition)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(displayed) { group in
                            Button { state.groupFilter = group.id } label: {
                                HStack(spacing: 16) {
                                    if state.placeMode == 0, let region = catalog?.regionsByID[group.regionID] {
                                        RegionImprint(region: region).foregroundStyle(Ink.accent)
                                            .frame(width: 55, height: 43).accessibilityHidden(true)
                                    }
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(group.name).font(.custom("Songti SC", size: 23, relativeTo: .title2))
                                            .fixedSize(horizontal: false, vertical: true)
                                        Text([group.subtitle, group.visits.first.map { "最近到访于 " + AtlasDates.string($0.arrival) }]
                                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.callout).monospacedDigit().foregroundStyle(Ink.muted)
                                    }
                                    Spacer()
                                    Text("\(group.visits.count) 次").font(.body).monospacedDigit().foregroundStyle(Ink.accent)
                                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Ink.faint)
                                }.padding(.vertical, 12)
                            }.buttonStyle(JournalRowStyle()).accessibilityIdentifier("place.row." + group.id)
                            Hairline()
                        }
                    }
                }.id(state.placeMode).transition(.opacity)
            }
        }
        .animation(motion.reveal, value: state.placeMode)
        .animation(motion.response, value: displayed.isEmpty)
    }
}

private struct JournalBackButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left").font(.caption2.weight(.semibold))
                Text(title)
            }.font(.caption.weight(.medium)).foregroundStyle(Ink.accent)
                .padding(.horizontal, 11).frame(height: 28).contentShape(Capsule())
        }.buttonStyle(.plain).atlasGlass(radius: 14, interactive: true)
    }
}
