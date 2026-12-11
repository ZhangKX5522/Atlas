// Question — Where was I, when did I arrive, and what do I want to remember?
// Metaphor — A dated field note with its place written as a title and its surveyed outline in the margin.
// Temperature — Warm ink, quiet paper, and explicit confirmation when geography is uncertain.
// Stage — This writing sheet sits above the actual map. Secondary material folds into its appendix.
import SwiftUI

struct PhoneVisitEditor: View {
    let catalog: GeoCatalog
    @ObservedObject private var library: TravelLibrary
    private let creating: Bool
    @State private var original: Visit
    private let onSaved: (Visit) -> Void

    @State private var draft: Visit
    @State private var tagText: String
    @State private var latitude: String
    @State private var longitude: String
    @State private var origin: GeoPoint
    @State private var sourceCity: String
    @State private var appendix = false
    @State private var coordinates = false
    @State private var replacing = false
    @State private var creatingJourney = false
    @State private var endpoint: PhoneDateEndpoint?
    @State private var pending: [PreparedPhoto] = []
    @State private var importing = false
    @State private var saving = false
    @State private var failure: String?
    @State private var review: Visit?
    @State private var discard = false
    private let cancel: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduce

    init(catalog: GeoCatalog, library: TravelLibrary, visit: Visit?, initialPlace: GeoPlace?, journeyID: UUID?,
         cancel: @escaping () -> Void, onSaved: @escaping (Visit) -> Void) {
        self.catalog = catalog
        self.library = library
        self.creating = visit == nil
        var entry = visit ?? Visit()
        if visit == nil {
            entry.journeyID = journeyID
            if let initialPlace { Self.assign(initialPlace, to: &entry) }
        }
        _original = State(initialValue: entry)
        self.cancel = cancel
        self.onSaved = onSaved
        _draft = State(initialValue: entry)
        _tagText = State(initialValue: entry.tags.joined(separator: "、"))
        _sourceCity = State(initialValue: entry.city)
        _latitude = State(initialValue: Self.coordinateString(entry.latitude))
        _longitude = State(initialValue: Self.coordinateString(entry.longitude))
        _origin = State(initialValue: GeoPoint(longitude: entry.longitude, latitude: entry.latitude))
        _appendix = State(initialValue: !entry.photos.isEmpty || !entry.tags.isEmpty)
    }

    var body: some View {
        NavigationStack {
            Group {
                if draft.regionID.isEmpty {
                    PhonePlaceIndex(catalog: catalog, prefix: "visit", heading: "你去了哪里？", select: choose)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 22) {
                            masthead
                            dates
                            PhoneEditorField(title: "到访手记") {
                                TextField("写下在这里的记忆…", text: $draft.notes, axis: .vertical)
                                    .lineLimit(3...10).phoneWritingField().accessibilityIdentifier("visit.notes")
                            }
                            attachmentSection
                        }.padding(.horizontal, 21).padding(.vertical, 16)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        PhoneSaveBar(title: creating ? "保存到访" : "保存修改", id: "visit.save",
                                     ready: ready, busy: saving, save: save)
                    }
                }
            }
            .disabled(saving)
            .background(PhoneInk.paper).foregroundStyle(PhoneInk.text)
            .navigationTitle(creating ? "记录到访" : "编辑到访").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { if dirty { discard = true } else { cancel() } }
                        .disabled(saving || importing).accessibilityIdentifier("visit.cancel")
                }
            }
            .confirmationDialog("放弃此页修改？", isPresented: $discard, titleVisibility: .visible) {
                Button("放弃修改", role: .destructive) { cancel() }
                Button("继续编辑", role: .cancel) {}
            }
            .alert("暂时无法完成", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("好") { failure = nil }
            } message: { Text(failure ?? "") }
            .alert("坐标位于所选边界之外", isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } }), presenting: review) { value in
                Button("核对坐标", role: .cancel) { appendix = true; coordinates = true; review = nil }
                Button("使用已确认的区域") { review = nil; commit(value) }.accessibilityIdentifier("visit.coordinates.confirm")
            } message: { value in
                Text("地图将点亮“" + (catalog.regionsByID[value.regionID]?.name ?? value.countryName) + "”，路线将使用你填写的坐标。")
            }
            .sheet(item: $endpoint) { side in
                PhoneCivilDateSheet(endpoint: side,
                                    reference: side == .arrival ? draft.arrival : (draft.departure ?? draft.arrival),
                                    lower: side == .departure ? draft.arrival : nil,
                                    upper: side == .arrival ? draft.departure : nil) { day in
                    if side == .arrival { draft.arrival = day } else { draft.departure = day }
                }
            }
            .sheet(isPresented: $replacing) {
                NavigationStack {
                    PhonePlaceIndex(catalog: catalog, prefix: "visit", heading: "更换地图地点") { place in
                        choose(place)
                        replacing = false
                    }
                    .navigationTitle("选择地点").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { replacing = false } } }
                }.tint(PhoneInk.accent).presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $creatingJourney) {
                PhoneJourneyEditor(library: library, journey: nil, cancel: { creatingJourney = false }) { journey in
                    draft.journeyID = journey.id
                    creatingJourney = false
                }
            }
        }
        .tint(PhoneInk.accent).interactiveDismissDisabled(dirty || saving || importing)
        .presentationDragIndicator(.visible)
        .animation(reduce ? nil : .smooth(duration: 0.24), value: draft.regionID.isEmpty)
        .animation(reduce ? nil : .smooth(duration: 0.24), value: appendix)
        .animation(reduce ? nil : .smooth(duration: 0.2), value: coordinates)
    }

    private var dirty: Bool {
        draft != original || tagText != original.tags.joined(separator: "、")
            || latitude != Self.coordinateString(origin.latitude) || longitude != Self.coordinateString(origin.longitude)
    }

    private var ready: Bool {
        !draft.placeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !importing && !saving && !library.isWorking
    }

    private var masthead: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Button { replacing = true } label: {
                        HStack(spacing: 6) {
                            Text([draft.countryName, draft.regionID].joined(separator: " · ")).font(.subheadline.weight(.medium))
                            Image(systemName: "chevron.down").font(.caption)
                        }.frame(minHeight: 44)
                    }.accessibilityLabel("更换地图地点，当前" + draft.countryName).accessibilityIdentifier("visit.changeRegion")
                    TextField("地点名称", text: $draft.placeName, axis: .vertical)
                        .font(.system(.largeTitle, design: .serif, weight: .semibold)).lineLimit(1...4)
                        .accessibilityIdentifier("visit.name")
                    Text(coordinateCaption).font(.caption.monospacedDigit()).foregroundStyle(PhoneInk.muted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize, let region = catalog.regionsByID[draft.regionID] {
                    RegionImprint(region: region).foregroundStyle(PhoneInk.accent)
                        .frame(width: 66, height: 74).accessibilityHidden(true)
                }
            }
            if catalog.regionsByID[draft.regionID] == nil {
                Text("当前目录缺少这条历史边界。可保留原编号，或更换为已核对的区域。")
                    .font(.footnote).foregroundStyle(PhoneInk.muted)
            }
            Rectangle().fill(PhoneInk.line).frame(height: 1).padding(.top, 9)
        }
    }

    private var coordinateCaption: String {
        let lat = Double(latitude.replacingOccurrences(of: ",", with: "."))
        let lon = Double(longitude.replacingOccurrences(of: ",", with: "."))
        guard let lat, let lon, lat.isFinite, lon.isFinite else { return "请核对路线坐标" }
        return String(format: "%.2f° %@   %.2f° %@", abs(lat), lat < 0 ? "S" : "N", abs(lon), lon < 0 ? "W" : "E")
    }

    private var dates: some View {
        PhoneEditorField(title: "停留日期") {
            VStack(alignment: .leading, spacing: 0) {
                dateButton(.arrival, value: draft.arrival)
                Divider().padding(.leading, 12)
                HStack(spacing: 0) {
                    dateButton(.departure, value: draft.departure)
                    if draft.departure != nil {
                        Button { draft.departure = nil } label: {
                            Image(systemName: "minus.circle").frame(width: 44, height: 44)
                        }.accessibilityLabel("移除离开日期").accessibilityIdentifier("visit.departure.remove")
                    }
                }
            }.padding(.horizontal, 8).background(PhoneInk.surface, in: RoundedRectangle(cornerRadius: 13))
        }
    }

    private func dateButton(_ side: PhoneDateEndpoint, value: Date?) -> some View {
        Button { endpoint = side } label: {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Text(side == .arrival ? "到访" : "离开").font(.subheadline).foregroundStyle(PhoneInk.muted)
                if !typeSize.isAccessibilitySize { Spacer() }
                Text(value.map(PhoneDateEndpoint.label) ?? "添加日期")
                    .font(.body.weight(value == nil ? .regular : .medium)).monospacedDigit()
                    .foregroundStyle(value == nil ? PhoneInk.accent : PhoneInk.text)
            }.padding(.horizontal, 6).padding(.vertical, 5).frame(maxWidth: .infinity, minHeight: 47, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(side.title).accessibilityValue(value.map(PhoneDateEndpoint.label) ?? "未设置")
        .accessibilityIdentifier("visit." + side.rawValue)
    }

    private var attachmentSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()
            DisclosureGroup(isExpanded: Binding(get: { appendix }, set: { value in
                if !importing { appendix = value }
            })) {
                VStack(alignment: .leading, spacing: 18) {
                    journeyField
                    PhoneEditorField(title: "标签") {
                        TextField("用顿号或逗号分隔", text: $tagText).phoneWritingField().accessibilityIdentifier("visit.tags")
                    }
                    PhoneVisitPhotos(library: library, photos: $draft.photos, pending: $pending, importing: $importing) { failure = $0 }
                    coordinateFields
                }.padding(.top, 10)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("旅行与附件").font(.headline).foregroundStyle(PhoneInk.text)
                    Text(appendixSummary).font(.caption).foregroundStyle(PhoneInk.muted)
                }.frame(minHeight: 44)
            }
            .accessibilityIdentifier("visit.appendix")
        }
    }

    private var appendixSummary: String {
        var facts = [String]()
        if let journey = library.journeys.first(where: { $0.id == draft.journeyID }) { facts.append(journey.name) }
        if !draft.photos.isEmpty { facts.append("\(draft.photos.count) 张照片") }
        return facts.isEmpty ? "所属旅行、标签、照片与路线坐标" : facts.joined(separator: " · ")
    }

    private var journeyField: some View {
        PhoneEditorField(title: "所属旅行") {
            Menu {
                Picker("所属旅行", selection: $draft.journeyID) {
                    Text("独立到访").tag(UUID?.none)
                    ForEach(library.journeys) { j in Text(j.name).tag(Optional(j.id)) }
                }
                Button { creatingJourney = true } label: { Label("新建旅行", systemImage: "plus") }
                    .accessibilityIdentifier("visit.newJourney")
            } label: {
                HStack {
                    Text(library.journeys.first { $0.id == draft.journeyID }?.name ?? "独立到访")
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityIdentifier("visit.journey")
        }
    }

    private var coordinateFields: some View {
        DisclosureGroup(isExpanded: $coordinates) {
            VStack(alignment: .leading, spacing: 12) {
                if catalog.regionsByID[draft.regionID]?.kind != .prefecture {
                    PhoneEditorField(title: "城市") {
                        TextField("城市名称（可选）", text: $draft.city).phoneWritingField().accessibilityIdentifier("visit.city")
                    }
                }
                PhoneEditorField(title: "纬度（−90 至 90）") {
                    coordinateInput("纬度", text: $latitude, id: "visit.latitude")
                }
                PhoneEditorField(title: "经度（−180 至 180）") {
                    coordinateInput("经度", text: $longitude, id: "visit.longitude")
                }
            }.padding(.top, 8)
        } label: { Text("城市与路线坐标").font(.subheadline.weight(.medium)).frame(minHeight: 44) }
        .accessibilityIdentifier("visit.coordinates")
    }

    private func coordinateInput(_ title: String, text: Binding<String>, id: String) -> some View {
        TextField(title, text: text).keyboardType(.numbersAndPunctuation).autocorrectionDisabled()
            .textInputAutocapitalization(.never).font(.body.monospacedDigit()).phoneWritingField()
            .accessibilityIdentifier(id)
    }

    private static func coordinateString(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...7)))
    }

    private static func assign(_ place: GeoPlace, to draft: inout Visit) {
        draft.placeName = place.name
        draft.city = place.cityName ?? ""
        draft.cityID = place.catalogCityID
        draft.countryID = place.countryID
        draft.countryName = place.countryName
        draft.regionID = place.regionID
        draft.latitude = place.coordinate.latitude
        draft.longitude = place.coordinate.longitude
    }

    private func choose(_ place: GeoPlace) {
        Self.assign(place, to: &draft)
        origin = place.coordinate
        sourceCity = draft.city
        latitude = Self.coordinateString(origin.latitude)
        longitude = Self.coordinateString(origin.longitude)
    }

    private func coordinate(_ input: String, original: Double) throws -> Double {
        if input == Self.coordinateString(original) { return original }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
        guard let value = Double(trimmed), value.isFinite else { throw LibraryError.message("请填写有效的十进制经纬度。") }
        return value
    }

    private func save() {
        guard ready else { return }
        do {
            var value = draft
            value.latitude = try coordinate(latitude, original: origin.latitude)
            value.longitude = try coordinate(longitude, original: origin.longitude)
            value.tags = tagText.components(separatedBy: CharacterSet(charactersIn: "、,，\n"))
            if value.city.trimmingCharacters(in: .whitespacesAndNewlines) != sourceCity {
                value.cityID = nil
                if !value.city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   value.latitude == origin.latitude, value.longitude == origin.longitude {
                    throw LibraryError.message("请为新填写的城市输入实际经纬度，再保存到访。")
                }
            }
            let record = try RecordValidation.visit(value)
            if (record.latitude != origin.latitude || record.longitude != origin.longitude),
               let region = catalog.regionsByID[record.regionID],
               !region.polygons.contains(where: { $0.contains(GeoPoint(longitude: record.longitude, latitude: record.latitude)) }) {
                review = record
            } else { commit(record) }
        } catch {
            failure = error.localizedDescription
        }
    }

    private func commit(_ value: Visit) {
        guard !saving, !importing else { return }
        saving = true
        let photos = pending
        Task {
            defer { saving = false }
            do {
                let stored = try await library.saveFromEditor(value, newPhotos: photos)
                onSaved(stored)
            } catch { failure = error.localizedDescription }
        }
    }
}
