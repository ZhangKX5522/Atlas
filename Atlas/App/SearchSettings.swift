// Question — Which indexed place matches my memory? In settings, how is my local journal presented and kept?
// Metaphor — A gazetteer for discovery, and the colophon of a private atlas for preferences and provenance.
// Temperature — Warm, calm and specific about geography and local data.
// Stage — Search and preferences are working sheets over the atlas; genuine place outlines index the results.
import SwiftUI

extension GeoPlace {
    var indexContext: String {
        [englishName, subdivision, countryName].compactMap { $0 }.reduce(into: [String]()) { list, item in
            if !item.isEmpty, item != name, !list.contains(item) { list.append(item) }
        }.joined(separator: " · ")
    }
}

struct AtlasSearch: View {
    let catalog: GeoCatalog
    let inspect: (GeoPlace) -> Void
    let record: (GeoPlace) -> Void
    @State private var query = ""
    @State private var selected: String?
    @State private var results: [GeoPlace] = []
    @State private var resolved = ""
    @State private var section: GeoRegionKind?
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasMotion) private var motion

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var request: String { term.isEmpty ? (section?.rawValue ?? "") : "q:" + term }
    private var current: Bool { resolved == request }
    private var selection: GeoPlace? { current ? results.first(where: { $0.id == selected }) : nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("离线地名索引").font(.caption.weight(.semibold)).tracking(1.1).foregroundStyle(Ink.muted)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.caption.weight(.semibold)).padding(6)
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                    .accessibilityLabel("关闭搜索").help("关闭搜索")
            }.padding(.horizontal, 23).padding(.top, 17)
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.title3).foregroundStyle(Ink.accent)
                TextField("搜索地点", text: $query)
                    .font(.custom("Songti SC", size: 30, relativeTo: .largeTitle)).textFieldStyle(.plain)
                    .focused($typing).editorControl("search.query")
                    .accessibilityHint("输入中文、英文地名或行政区代码。上下键选择，回车查看。")
                    .onKeyPress(.downArrow) { moveSelection(1) }
                    .onKeyPress(.upArrow) { moveSelection(-1) }
                    .onSubmit { if let p = selection { show(p) } }
                if !query.isEmpty {
                    Button { query = ""; section = nil; typing = true } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Ink.muted).accessibilityLabel("清除搜索")
                }
            }.padding(.horizontal, 23).padding(.vertical, 13)
            Hairline()
            Group {
                if request.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("浏览目录").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.muted)
                        browse("国家与地区", count: catalog.countries.count, kind: .country)
                        Hairline()
                        browse("中国大陆地级区域", count: catalog.prefectures.count, kind: .prefecture)
                    }.padding(23).frame(maxHeight: .infinity, alignment: .topLeading)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        if section != nil && term.isEmpty {
                            Button {
                                section = nil
                                typing = true
                            } label: {
                                Label(section == .country ? "国家与地区" : "中国大陆地级区域", systemImage: "chevron.backward")
                                    .font(.caption.weight(.semibold))
                            }.buttonStyle(.plain).foregroundStyle(Ink.accent).padding(.horizontal, 22).padding(.top, 10)
                                .accessibilityLabel("返回地名索引")
                        }
                        if results.isEmpty && current {
                            Text("没有找到“" + term + "”").font(.title3.weight(.medium))
                                .padding(.horizontal, 22).padding(.top, 22)
                            Text("试试所属国家、地级行政区或英文地名。").foregroundStyle(Ink.muted)
                                .padding(.horizontal, 22).padding(.top, 6)
                            Spacer()
                        } else if results.isEmpty {
                            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollViewReader { scroll in
                                ScrollView {
                                    LazyVStack(spacing: 2) {
                                        ForEach(results) { place in resultRow(place) }
                                    }.padding(9)
                                }.onChange(of: selected) { _, id in
                                    if let id { scroll.scrollTo(id) }
                                }
                            }.disabled(!current)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Hairline()
            HStack(spacing: 9) {
                if let selection { Text(selection.regionID).font(.caption.monospaced()).foregroundStyle(Ink.muted) }
                Spacer()
                Button("记录到访") { if let p = selection { record(p) } }.buttonStyle(AtlasAction())
                    .disabled(selection == nil).editorControl("search.record")
                Button("在地图查看") { if let p = selection { show(p) } }.buttonStyle(AtlasAction(prominent: true))
                    .disabled(selection == nil).editorControl("search.inspect")
            }.padding(15)
        }
        .background(Ink.paper).journalSheet(width: 548, height: 425)
        .animation(motion.reveal, value: request.isEmpty)
        .onAppear { typing = true }
        .task(id: request) {
            let key = request
            guard !key.isEmpty else { results = []; selected = nil; resolved = ""; return }
            let text = term, category = section
            if !text.isEmpty { do { try await Task.sleep(for: .milliseconds(70)) } catch { return } }
            let found = await Task.detached(priority: .userInitiated) {
                if !text.isEmpty { return catalog.search(text, limit: 60) }
                let directory = category == .country ? catalog.countries : catalog.prefectures
                return directory.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                    .map { catalog.place(for: $0) }
            }.value
            guard !Task.isCancelled else { return }
            results = found; selected = found.first?.id; resolved = key
        }
    }

    private func browse(_ title: String, count: Int, kind: GeoRegionKind) -> some View {
        Button {
            section = kind
            typing = true
        } label: {
            HStack(spacing: 9) {
                Text(title).font(.custom("Songti SC", size: 23, relativeTo: .title2))
                Spacer()
                Text("\(count)").font(.body.monospacedDigit()).foregroundStyle(Ink.muted)
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(Ink.muted)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).editorControl("search.browse." + kind.rawValue)
    }

    private func resultRow(_ p: GeoPlace) -> some View {
        Button { selected = p.id } label: {
            HStack(spacing: 12) {
                if let region = catalog.regionsByID[p.regionID] {
                    RegionImprint(region: region).foregroundStyle(Ink.accent)
                        .frame(width: 31, height: 31).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.name).font(.body.weight(.semibold)).foregroundStyle(Ink.text)
                    Text(p.indexContext.isEmpty ? p.regionID : p.indexContext).font(.caption)
                        .foregroundStyle(Ink.muted).lineLimit(2)
                }
                Spacer()
                if selected == p.id { Image(systemName: "return").font(.caption).foregroundStyle(Ink.accent).accessibilityHidden(true) }
            }.padding(.horizontal, 12).padding(.vertical, 8)
                .background(selected == p.id ? Ink.selected : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(EditorHoverStyle()).id(p.id)
        .simultaneousGesture(TapGesture(count: 2).onEnded { if current { show(p) } })
        .accessibilityAddTraits(selected == p.id ? [.isSelected] : [])
        .accessibilityAction(named: "在地图查看") { show(p) }
        .editorControl("search.result." + p.id)
    }

    private func show(_ p: GeoPlace) { dismiss(); inspect(p) }
    private func moveSelection(_ offset: Int) -> KeyPress.Result {
        guard current, !results.isEmpty else { return .ignored }
        let index = results.firstIndex { $0.id == selected } ?? 0
        selected = results[min(results.count - 1, max(0, index + offset))].id
        return .handled
    }
}

struct AtlasSettings: View {
    @ObservedObject var library: TravelLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasMotion) private var motion
    @AppStorage("atlas.appearance") private var appearance = "system"
    @AppStorage("atlas.reduceMotion") private var reduce = false
    let initiallyShowsSources: Bool
    @State private var showSources: Bool
    @Namespace private var selection

    init(library: TravelLibrary, initiallyShowsSources: Bool = false) {
        self.library = library
        self.initiallyShowsSources = initiallyShowsSources
        _showSources = State(initialValue: initiallyShowsSources)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                CompassMark().frame(width: 37, height: 37)
                Text("Atlas 设置").font(.custom("Songti SC", size: 31, relativeTo: .largeTitle))
                Spacer()
                Button("完成") { dismiss() }.buttonStyle(AtlasAction()).keyboardShortcut(.cancelAction)
                    .editorControl("settings.close")
            }.padding(.horizontal, 24).padding(.vertical, 17)
            Hairline()
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if initiallyShowsSources {
                            sourcesSection
                            Hairline()
                        }
                        Text("阅读外观").font(.title3.weight(.semibold))
                        HStack(spacing: 10) {
                            appearanceOption("跟随系统", value: "system")
                            appearanceOption("浅色", value: "light")
                            appearanceOption("深色", value: "dark")
                        }
                        .accessibilityElement(children: .contain).editorControl("settings.appearance")
                        Toggle(isOn: $reduce) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("减少动态效果").font(.body.weight(.medium))
                                Text("同时遵循系统的动态效果偏好。").font(.caption).foregroundStyle(Ink.muted)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.toggleStyle(.switch).controlSize(.small).tint(Ink.accent)
                            .editorControl("settings.motion")
                        Hairline()
                        VStack(alignment: .leading, spacing: 6) {
                            Text("本地资料库").font(.title3.weight(.semibold))
                            Text("\(library.journeys.count) 段旅行 · \(library.visits.count) 条到访")
                                .font(.body.monospacedDigit()).foregroundStyle(Ink.text)
                            Text("备份包含旅行、到访和照片原件。恢复会替换当前资料库。").font(.caption).foregroundStyle(Ink.muted)
                        }
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) { archiveActions }
                            VStack(alignment: .leading, spacing: 8) { archiveActions }
                        }
                        if !initiallyShowsSources {
                            Hairline()
                            sourcesSection
                        }
                    }.padding(.horizontal, 24).padding(.vertical, 19)
                }
                .onChange(of: showSources) { _, visible in
                    if visible && !initiallyShowsSources { withAnimation(motion.reveal) { scroll.scrollTo("sources", anchor: .bottom) } }
                }
                .animation(motion.reveal, value: showSources)
            }
        }.journalSheet(width: 510, height: 482).background(Ink.paper)
    }

    @ViewBuilder private var archiveActions: some View {
        Button("导出完整备份…") { library.exportUsingPanel() }.buttonStyle(AtlasAction())
        Button("从备份恢复…") { library.restoreUsingPanel() }.buttonStyle(AtlasAction())
        Button("导出地点…") { GeoJSONExport.chooseDestination(for: library) }.buttonStyle(AtlasAction())
    }

    @ViewBuilder private var sourcesSection: some View {
        Button {
            showSources.toggle()
        } label: {
            HStack {
                Text("地图与许可").font(.headline)
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(showSources ? 90 : 0))
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(showSources ? "已展开" : "已收起").editorControl("settings.sources")
        if showSources {
            VStack(alignment: .leading, spacing: 7) {
                Text("世界边界、地名与地形来自 Natural Earth（公有领域）。")
                Text("中国行政区边界来自 Cheng、Xiao、Wang 和 Hu 的 CTAmap v2（2026，CC BY 4.0），经简化和裁切。")
                Text("边界采用资料来源的制图口径。岛屿与争议区域的显示可能随比例尺及数据版本变化。")
                HStack(spacing: 14) {
                    Link("Natural Earth", destination: URL(string: "https://www.naturalearthdata.com/about/terms-of-use/")!)
                    Link("CTAmap 数据", destination: URL(string: "https://doi.org/10.5281/zenodo.22179207")!)
                    Link("CC BY 4.0", destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!)
                }
            }.font(.caption).foregroundStyle(Ink.muted).lineSpacing(3)
                .editorControl("settings.sources.links").id("sources").transition(motion.transition)
        }
    }

    private func appearanceOption(_ title: String, value: String) -> some View {
        Button { appearance = value } label: {
            VStack(spacing: 7) {
                AppearancePrint(value: value)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                HStack(spacing: 5) {
                    if appearance == value {
                        Image(systemName: "checkmark").font(.caption2.bold())
                            .matchedGeometryEffect(id: "check", in: selection)
                    }
                    Text(title).font(.caption.weight(appearance == value ? .semibold : .regular))
                }.foregroundStyle(appearance == value ? Ink.accent : Ink.muted)
            }
            .padding(6).frame(maxWidth: .infinity)
            .background(Ink.sidebar.opacity(0.58), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                if appearance == value {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.accent, lineWidth: 1.5)
                        .matchedGeometryEffect(id: "frame", in: selection)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
            .animation(motion.response, value: appearance)
            .accessibilityLabel(title).accessibilityAddTraits(appearance == value ? [.isSelected] : [])
            .editorControl("settings.appearance." + value)
    }
}

/// The preview shows the actual light/dark relationship of the sidebar, chart and paper.
private struct AppearancePrint: View {
    let value: String
    @AppStorage("atlas.map.paper") private var mapPaper = false

    var body: some View {
        let miniature = AtlasPlateThumbnails.images[mapPaper].map { Image(nsImage: $0) }
        let ocean = Color(nsColor: MapInks(paper: mapPaper).ocean)
        return Canvas { context, size in
            let full = CGRect(origin: .zero, size: size)
            func draw(dark: Bool, clip: CGRect) {
                var page = context
                page.clip(to: Path(clip))
                let paper = dark ? Color(red: 0.13, green: 0.16, blue: 0.17) : Color(red: 0.97, green: 0.96, blue: 0.93)
                let rail = dark ? Color(red: 0.21, green: 0.24, blue: 0.24) : Color(red: 0.88, green: 0.90, blue: 0.86)
                page.fill(Path(full), with: .color(paper))
                page.fill(Path(CGRect(x: 0, y: 0, width: size.width * 0.24, height: size.height)), with: .color(rail))
                let chart = CGRect(x: size.width * 0.28, y: size.height * 0.15,
                                   width: size.width * 0.67, height: size.height * 0.69)
                let outline = Path(roundedRect: chart, cornerRadius: 3)
                page.clip(to: outline)
                if let miniature { page.draw(miniature, in: chart) }
                else { page.fill(outline, with: .color(ocean)) }
            }
            if value == "system" {
                draw(dark: false, clip: full)
                draw(dark: true, clip: CGRect(x: full.midX, y: 0, width: full.width * 0.5, height: full.height))
            } else { draw(dark: value == "dark", clip: full) }
        }.accessibilityHidden(true)
    }
}
