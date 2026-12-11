// Question — Where was I, when was I there, and what do I want to remember?
// Metaphor — A gazetteer leaf: the confirmed place names the page and its surveyed outline stamps the margin.
// Temperature — Warm and unhurried. Dates and coordinates retain the precision of a printed atlas.
// Stage — The sheet rests over the actual map. The imprint follows the chosen boundary; the entry and optional appendix follow it.
import SwiftUI
import UniformTypeIdentifiers

struct VisitEditor: View {
    @ObservedObject private var library: TravelLibrary
    private let catalog: GeoCatalog
    @State private var recentPlaces = [GeoPlace]()
    private let creating: Bool
    private let onSaved: ((Visit) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasMotion) private var motion
    @State private var draft: Visit
    @State private var query = ""
    @State private var results: [GeoPlace] = []
    @State private var searching: Bool
    @State private var searchFinished = false
    @State private var tagText: String
    @State private var assets: [PreparedPhoto] = []
    @State private var previews: [String: NSImage] = [:]
    @State private var creatingJourney = false
    @State private var showAppendix: Bool
    @State private var searchSelection: String?
    @ScaledMetric(relativeTo: .body) private var margin: CGFloat = 26
    @State private var importing = false
    @State private var loadingPhotos = false
    @State private var showCoordinates = false
    @State private var failure: String?
    @State private var coordinateOverride = false
    @State private var coordinateWarning = false
    @State private var selectedCity: String
    @State private var origin: GeoPoint
    @FocusState private var searchFocused: Bool

    init(library: TravelLibrary, catalog: GeoCatalog, visit: Visit? = nil,
         initialRegionID: String? = nil, initialJourneyID: UUID? = nil, initialPlace: GeoPlace? = nil,
         onSaved: ((Visit) -> Void)? = nil) {
        self.library = library
        self.catalog = catalog
        self.creating = visit == nil
        self.onSaved = onSaved
        var draft = visit ?? Visit()
        if visit == nil {
            draft.journeyID = initialJourneyID
            let place = initialPlace ?? initialRegionID.flatMap { catalog.regionsByID[$0] }.map { catalog.place(for: $0) }
            if let place { Self.apply(place, to: &draft) }
        }
        self._draft = State(initialValue: draft)
        _showAppendix = State(initialValue: !draft.photos.isEmpty || !draft.tags.isEmpty)
        self._searching = State(initialValue: draft.regionID.isEmpty)
        self._selectedCity = State(initialValue: draft.city)
        self._origin = State(initialValue: GeoPoint(longitude: draft.longitude, latitude: draft.latitude))
        self._tagText = State(initialValue: draft.tags.joined(separator: "、"))
    }

    private static func apply(_ place: GeoPlace, to draft: inout Visit) {
        draft.placeName = place.name
        draft.countryName = place.countryName
        draft.countryID = place.countryID
        draft.regionID = place.regionID
        draft.city = place.cityName ?? ""
        draft.cityID = place.catalogCityID
        draft.latitude = place.coordinate.latitude
        draft.longitude = place.coordinate.longitude
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 19) {
                    destination
                    if !draft.regionID.isEmpty, !searching {
                        VisitDateFields(arrival: $draft.arrival, departure: $draft.departure)
                        EditorField(title: "到访手记") {
                            EditorNote(title: "到访手记", prompt: "写下在这里的记忆…", text: $draft.notes,
                                       id: "visit.notes", height: 76)
                        }
                        Hairline()
                        appendix
                    }
                }
                .padding(.horizontal, margin).padding(.vertical, 23)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Hairline()
            if let failure {
                EditorFailure(text: failure).padding(.horizontal, 24).padding(.top, 8)
                    .transition(motion.transition)
            }
            EditorFooter(primaryTitle: creating ? "保存到访" : "保存修改", saveID: "visit.save",
                         disabled: draft.regionID.isEmpty || searching || draft.placeName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loadingPhotos,
                         busy: library.isWorking, cancel: { dismiss() }, save: save) {
                if loadingPhotos {
                    ProgressView().controlSize(.small)
                    Text("正在读取照片…").foregroundStyle(Ink.muted)
                }
            }
        }
        .journalSheet(width: 568, height: preferredHeight)
        .background(Ink.paper).interactiveDismissDisabled(library.isWorking)
        .environment(\.timeZone, .gmt).environment(\.calendar, TravelDay.calendar)
        .animation(motion.reveal, value: searching)
        .animation(motion.response, value: failure)
        .animation(motion.response, value: showCoordinates)
        .animation(motion.reveal, value: showAppendix)
        .animation(motion.reveal, value: draft.photos.map(\.id))
        .onAppear { searchFocused = searching }
        .task(id: searching) {
            guard searching else { return }
            let records = library.visits
            recentPlaces = await Task.detached(priority: .utility) { Self.recent(in: records, catalog: catalog) }.value
        }
        .sheet(isPresented: $creatingJourney) {
            JourneyEditor(library: library) { draft.journeyID = $0 }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image], allowsMultipleSelection: true, onCompletion: importPhotos)
        .alert("坐标位于所选边界之外", isPresented: $coordinateWarning) {
            Button("核对坐标", role: .cancel) { showAppendix = true; showCoordinates = true }
            Button("使用已确认的区域") { coordinateOverride = true; save() }
        } message: { Text("离岸地点或概化边界附近可能出现偏差。保存后地图将点亮你选择的区域，路线将使用填写的坐标。") }
    }

    private var preferredHeight: CGFloat {
        if !searching { return 568 }
        if !query.isEmpty { return 445 }
        return recentPlaces.isEmpty ? 265 : 395
    }

    private var appendix: some View {
        VStack(alignment: .leading, spacing: 13) {
            Button {
                showAppendix.toggle()
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "paperclip").foregroundStyle(Ink.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("旅行与附件").font(.headline).foregroundStyle(Ink.text)
                        Text(appendixSummary).font(.caption).foregroundStyle(Ink.muted)
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                        .rotationEffect(.degrees(showAppendix ? 180 : 0)).foregroundStyle(Ink.muted)
                }.padding(.vertical, 3).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityValue(showAppendix ? "已展开" : "已收起")
            .editorControl("visit.appendix")
            if showAppendix {
                VStack(alignment: .leading, spacing: 15) {
                    journeyAssignment
                    EditorField(title: "标签") {
                        EditorLineField(title: "标签", prompt: "用顿号或逗号分隔", text: $tagText, id: "visit.tags")
                    }
                    photos
                    coordinates
                }.transition(motion.transition)
            }
        }
    }

    private var appendixSummary: String {
        let journey = library.journeys.first { $0.id == draft.journeyID }?.name
        let tags = tagText.split(whereSeparator: { "、,，".contains($0) }).count
        var pieces = [String]()
        if let journey { pieces.append(journey) }
        if !draft.photos.isEmpty { pieces.append("\(draft.photos.count) 张照片") }
        if tags > 0 { pieces.append("\(tags) 个标签") }
        return pieces.isEmpty ? "所属旅行、标签、照片与路线坐标" : pieces.joined(separator: " · ")
    }

    private var destination: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text(creating ? "记录到访" : "编辑到访")
                    .font(.caption.weight(.semibold)).tracking(1.1).foregroundStyle(Ink.muted)
                Spacer()
                if searching {
                    Text(AtlasDates.string(draft.arrival)).font(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                } else {
                    Button { searching = true; query = ""; searchFocused = true } label: {
                        Label("更换区域", systemImage: "arrow.triangle.2.circlepath").font(.caption)
                    }.buttonStyle(.plain).foregroundStyle(Ink.accent).editorControl("visit.changeRegion")
                }
            }
            if searching {
                Text(draft.regionID.isEmpty ? "你去了哪里？" : "选择新的地图地点")
                    .font(.custom("Songti SC", size: 36, relativeTo: .largeTitle)).foregroundStyle(Ink.text)
                    .accessibilityAddTraits(.isHeader)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                    TextField("搜索城市、国家或地区", text: $query).focused($searchFocused)
                        .textFieldStyle(.plain).editorControl("visit.search")
                        .onKeyPress(.downArrow) { moveSearch(1) }
                        .onKeyPress(.upArrow) { moveSearch(-1) }
                        .onSubmit {
                            if searchFinished, let p = results.first(where: { $0.id == searchSelection }) { choose(p) }
                        }
                    if !draft.regionID.isEmpty {
                        Button("取消更换") { searching = false; query = "" }.buttonStyle(.link)
                    }
                }.editorSurface(focused: searchFocused)
                if !results.isEmpty, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 0) {
                                ForEach(results) { p in
                                    Button { choose(p) } label: {
                                        HStack(spacing: 10) {
                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(p.name).font(.body.weight(.semibold)).foregroundStyle(Ink.text)
                                                Text(p.indexContext).font(.caption).foregroundStyle(Ink.muted)
                                            }
                                            Spacer()
                                            if searchSelection == p.id { Image(systemName: "return").font(.caption).foregroundStyle(Ink.accent) }
                                        }
                                        .padding(.horizontal, 10).padding(.vertical, 8)
                                        .background(searchSelection == p.id ? Ink.selected : .clear, in: RoundedRectangle(cornerRadius: 6))
                                        .contentShape(Rectangle())
                                    }.buttonStyle(EditorHoverStyle()).id(p.id).editorControl("visit.place." + p.id)
                                }
                            }
                        }
                        .frame(height: min(CGFloat(results.count) * 55, 244))
                        .onChange(of: searchSelection) { _, id in if let id { proxy.scrollTo(id) } }
                    }.disabled(!searchFinished)
                } else if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && searchFinished {
                    Text("没有匹配项。可先选所属国家或地级行政区，再填写地点名称与坐标。")
                        .font(.callout).foregroundStyle(Ink.muted)
                } else if query.isEmpty {
                    Text("可用中文、英文或行政区代码搜索。").font(.callout).foregroundStyle(Ink.muted)
                    if !recentPlaces.isEmpty {
                        Hairline().padding(.top, 10)
                        Text("最近记录").font(.caption.weight(.semibold)).foregroundStyle(Ink.muted)
                        ForEach(recentPlaces, id: \.id) { p in
                            Button { choose(p) } label: {
                                HStack { Text(p.name); Spacer(); Text(p.countryName).font(.caption).foregroundStyle(Ink.muted) }
                                    .padding(.vertical, 4).contentShape(Rectangle())
                            }.buttonStyle(.plain).editorControl("visit.recent." + p.id)
                        }
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 15) {
                    VStack(alignment: .leading, spacing: 8) {
                        EditorTitle(prompt: "地点名称", label: "地点名称", text: $draft.placeName, id: "visit.name")
                        Text(regionLine).font(.subheadline.weight(.medium)).foregroundStyle(Ink.muted)
                        Text(coordinateLine).font(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                            .accessibilityLabel("路线坐标 " + coordinateLine)
                    }
                    if let region = catalog.regionsByID[draft.regionID] {
                        RegionImprint(region: region).foregroundStyle(Ink.accent)
                            .frame(width: 80, height: 76).accessibilityHidden(true)
                    }
                }
                if catalog.regionsByID[draft.regionID] == nil {
                    Text("当前目录缺少这条记录的历史边界。可保留原编号，或更换为经核对的现行区域。")
                        .font(.caption).foregroundStyle(Ink.muted)
                }
                Hairline().padding(.top, 5)
            }
        }
        .task(id: query) {
            searchFinished = false
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else {
                results = []
                return
            }
            do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
            let found = await Task.detached(priority: .userInitiated) { catalog.search(q, limit: 60) }.value
            guard !Task.isCancelled else { return }
            results = found
            searchSelection = found.first?.id
            searchFinished = true
        }
    }

    private var regionLine: String {
        [catalog.regionsByID[draft.regionID]?.name, draft.countryName, draft.regionID]
            .compactMap { $0 }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: " · ")
    }

    private var coordinateLine: String {
        String(format: "%.2f° %@   %.2f° %@", abs(draft.latitude), draft.latitude < 0 ? "S" : "N",
               abs(draft.longitude), draft.longitude < 0 ? "W" : "E")
    }

    nonisolated private static func recent(in visits: [Visit], catalog: GeoCatalog) -> [GeoPlace] {
        var seen = Set<String>()
        var found: [GeoPlace] = []
        for v in visits.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            guard let region = catalog.regionsByID[v.regionID] else { continue }
            let place: GeoPlace
            if v.city.isEmpty { place = catalog.place(for: region) }
            else {
                place = GeoPlace(id: v.cityID ?? v.id.uuidString, name: v.city, englishName: "", countryID: region.countryID,
                                 countryName: v.countryName, regionID: region.id, cityName: v.city,
                                 coordinate: GeoPoint(longitude: v.longitude, latitude: v.latitude),
                                 continent: region.continent, subdivision: region.subdivision)
            }
            if seen.insert(place.regionID + "/" + (place.cityName ?? "")).inserted { found.append(place) }
            if found.count == 3 { break }
        }
        return found
    }

    private func moveSearch(_ offset: Int) -> KeyPress.Result {
        guard searchFinished, !results.isEmpty else { return .ignored }
        let i = results.firstIndex(where: { $0.id == searchSelection }) ?? 0
        searchSelection = results[max(0, min(results.count - 1, i + offset))].id
        return .handled
    }

    private func choose(_ place: GeoPlace) {
        Self.apply(place, to: &draft)
        selectedCity = draft.city
        origin = place.coordinate
        coordinateOverride = false
        searching = false
        query = ""
        failure = nil
    }

    private var coordinates: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showCoordinates.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "scope")
                    Text("城市与路线坐标")
                    Image(systemName: "chevron.down").font(.system(size: 9))
                        .rotationEffect(.degrees(showCoordinates ? 180 : 0))
                }.foregroundStyle(Ink.muted).font(.system(size: 12)).padding(.vertical, 3)
            }.buttonStyle(.plain).accessibilityValue(showCoordinates ? "已展开" : "已收起")
            if showCoordinates {
                VStack(alignment: .leading, spacing: 8) {
                    if catalog.regionsByID[draft.regionID]?.kind == .country {
                        EditorLineField(title: "城市", prompt: "城市（可选）", text: $draft.city, id: "visit.city")
                    }
                    HStack(spacing: 12) {
                        coordinateField("纬度", value: $draft.latitude)
                        coordinateField("经度", value: $draft.longitude)
                    }
                    Text("添加目录外城市时，请填写实际位置。")
                        .font(.caption).foregroundStyle(Ink.muted)
                }.transition(motion.transition)
            }
        }
    }

    private func coordinateField(_ name: String, value: Binding<Double>) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.caption).foregroundStyle(Ink.muted)
            TextField(name, value: value, format: .number.precision(.fractionLength(0...6)))
                .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                .accessibilityLabel(name)
        }.editorSurface()
    }

    private var journeyAssignment: some View {
        EditorField(title: "所属旅行") {
            HStack(spacing: 12) {
                Menu {
                    Button { draft.journeyID = nil } label: {
                        if draft.journeyID == nil { Label("独立到访", systemImage: "checkmark") }
                        else { Text("独立到访") }
                    }
                    if !library.journeys.isEmpty { Divider() }
                    ForEach(library.journeys) { journey in
                        Button { draft.journeyID = journey.id } label: {
                            if draft.journeyID == journey.id { Label(journey.name, systemImage: "checkmark") }
                            else { Text(journey.name) }
                        }
                    }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: draft.journeyID == nil ? "mappin" : "book.pages").foregroundStyle(Ink.accent)
                        Text(library.journeys.first { $0.id == draft.journeyID }?.name ?? "独立到访").lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium))
                    }
                    .padding(.horizontal, 11).frame(height: 32)
                    .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.visible)
                .padding(.horizontal, 11).frame(maxWidth: 270, minHeight: 32, alignment: .leading)
                .atlasGlass(radius: 10, interactive: true)
                .accessibilityLabel("所属旅行").accessibilityIdentifier("visit.journey")
                Button { creatingJourney = true } label: {
                    Label("新建旅行", systemImage: "plus")
                }.buttonStyle(AtlasAction()).accessibilityIdentifier("visit.newJourney")
            }
        }
    }

    private var photos: some View {
        EditorField(title: "照片") {
            if !draft.photos.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(draft.photos) { photo in photoView(photo) }
                    }.padding(.vertical, 2)
                }.transition(motion.transition)
            }
            Button { importing = true } label: { Label("添加照片", systemImage: "photo.badge.plus") }
                .buttonStyle(AtlasAction()).disabled(loadingPhotos || draft.photos.count >= PhotoAsset.maximumCount).accessibilityIdentifier("visit.photos")
        }
    }

    private func photoView(_ photo: VisitPhoto) -> some View {
        let thumbnail = previews[photo.id] ?? library.thumbnail(for: photo, maxPixels: 150)
        return VStack(alignment: .leading, spacing: 3) {
            ZStack(alignment: .topTrailing) {
                if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFill().frame(width: 75, height: 55).clipped() }
                Button {
                    draft.photos.removeAll { $0.id == photo.id }
                    assets.removeAll { $0.photo.id == photo.id }
                    previews[photo.id] = nil
                } label: { Image(systemName: "xmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.7)) }
                    .buttonStyle(.plain).padding(2).accessibilityLabel("移除照片 " + photo.filename)
            }
            Text(photo.filename).font(.caption2).lineLimit(1).frame(width: 75, alignment: .leading)
        }
    }

    private func importPhotos(_ result: Result<[URL], Error>) {
        do {
            let urls = try result.get()
            guard urls.count + draft.photos.count <= PhotoAsset.maximumCount else { throw LibraryError.message("每次到访最多可保存 24 张照片。") }
            loadingPhotos = true
            Task {
                defer { loadingPhotos = false }
                do {
                    let photos = try await Task.detached(priority: .userInitiated) { try urls.map(PhotoAsset.prepare) }.value
                    for asset in photos where !draft.photos.contains(where: { $0.id == asset.photo.id }) {
                        if let cg = PhotoAsset.thumbnail(asset.data, maxPixels: 150) {
                            previews[asset.photo.id] = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
                        }
                        assets.append(asset)
                        draft.photos.append(asset.photo)
                    }
                    failure = nil
                } catch { failure = error.localizedDescription }
            }
        } catch { if (error as NSError).code != NSUserCancelledError { failure = error.localizedDescription } }
    }

    private func save() {
        draft.tags = tagText.components(separatedBy: CharacterSet(charactersIn: ",，、\n"))
        do {
            var value = draft
            if draft.city != selectedCity { value.cityID = nil }
            let validated = try RecordValidation.visit(value)
            if draft.city != selectedCity && !draft.city.isEmpty && draft.latitude == origin.latitude && draft.longitude == origin.longitude {
                throw LibraryError.message("请为目录外的城市填写实际经纬度。")
            }
            if !coordinateOverride, (draft.latitude != origin.latitude || draft.longitude != origin.longitude),
               let region = catalog.regionsByID[draft.regionID],
               !region.polygons.contains(where: { $0.contains(GeoPoint(longitude: draft.longitude, latitude: draft.latitude)) }) {
                coordinateWarning = true
                return
            }
            Task {
                do {
                    let saved = try await library.saveFromEditor(validated, newPhotos: assets)
                    dismiss()
                    onSaved?(saved)
                } catch { failure = error.localizedDescription }
            }
        } catch { failure = error.localizedDescription }
    }
}
