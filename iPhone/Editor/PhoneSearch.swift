// Question — Which place and which boundary belong in this memory?
// Metaphor — A gazetteer whose entries carry the same geographic imprint as the map.
// Temperature — Warm paper and precise names, including context for ambiguous cities.
// Stage — This sheet sits above the map or the page the traveler is writing.
import SwiftUI

struct PhoneSearch: View {
    let catalog: GeoCatalog
    let cancel: () -> Void
    let select: (GeoPlace) -> Void

    var body: some View {
        NavigationStack {
            PhonePlaceIndex(catalog: catalog, prefix: "search", heading: "地名索引") { place in
                select(place)
            }
            .navigationTitle("搜索地点")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: cancel).accessibilityIdentifier("search.cancel")
                }
            }
        }
        .tint(PhoneInk.accent)
        .presentationDragIndicator(.visible)
    }
}

struct PhonePlaceIndex: View {
    let catalog: GeoCatalog
    let prefix: String
    let heading: String
    let select: (GeoPlace) -> Void
    @State private var query = ""
    @State private var category: GeoRegionKind?
    @State private var results: [GeoPlace] = []
    @State private var resolved = ""
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduced

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var request: String { term.isEmpty ? (category?.rawValue ?? "") : "query:" + term }
    private var categoryName: String { category == .prefecture ? "中国大陆地级区域" : "国家与地区" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text(heading).font(.system(.largeTitle, design: .serif, weight: .semibold))
                    .foregroundStyle(PhoneInk.text).accessibilityAddTraits(.isHeader)
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(PhoneInk.muted).accessibilityHidden(true)
                    TextField("城市、国家或行政区代码", text: $query)
                        .focused($focused).autocorrectionDisabled().textInputAutocapitalization(.never)
                        .submitLabel(.search).onSubmit { focused = false }
                        .accessibilityLabel("搜索地点")
                        .accessibilityIdentifier(prefix == "visit" ? "visit.search" : "search.query")
                    if !query.isEmpty {
                        Button { query = ""; category = nil; focused = true } label: {
                            Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                        }.accessibilityLabel("清除搜索").foregroundStyle(PhoneInk.muted)
                    }
                }
                .padding(.horizontal, 12).frame(minHeight: 47)
                .background(PhoneInk.surface, in: RoundedRectangle(cornerRadius: 12))
            }.padding(.horizontal, 21).padding(.top, 12).padding(.bottom, 14)
            Rectangle().fill(PhoneInk.line).frame(height: 1)
            if request.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("浏览离线目录").font(.caption.weight(.semibold)).foregroundStyle(PhoneInk.muted)
                        browse("国家与地区", kind: .country, count: catalog.countries.count)
                        Divider()
                        browse("中国大陆地级区域", kind: .prefecture, count: catalog.prefectures.count)
                    }.padding(21)
                }
            } else {
                if term.isEmpty, category != nil {
                    Button {
                        category = nil
                    } label: {
                        Label(categoryName, systemImage: "chevron.backward")
                            .font(.subheadline.weight(.medium)).frame(minHeight: 44)
                    }
                    .padding(.horizontal, 21).accessibilityLabel("返回全部目录")
                }
                if resolved != request {
                    ProgressView("正在查找地点").frame(maxWidth: .infinity).padding(.top, 28)
                    Spacer()
                } else if results.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("没有找到“" + term + "”").font(.headline)
                        Text("试试英文地名或所属地区。也可以先选国家或地级区域，再填写地点名称与坐标。")
                            .font(.subheadline).foregroundStyle(PhoneInk.muted)
                    }.padding(21)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(results) { p in
                                Button { focused = false; select(p) } label: {
                                    HStack(spacing: 14) {
                                        if let region = catalog.regionsByID[p.regionID] {
                                            RegionImprint(region: region).foregroundStyle(PhoneInk.accent)
                                                .frame(width: 35, height: 35).accessibilityHidden(true)
                                        }
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(p.name).font(.body.weight(.semibold)).foregroundStyle(PhoneInk.text)
                                            Text(context(p)).font(.caption).foregroundStyle(PhoneInk.muted)
                                        }
                                        Spacer(minLength: 8)
                                        Image(systemName: "chevron.right").font(.caption)
                                            .foregroundStyle(PhoneInk.muted).accessibilityHidden(true)
                                    }
                                    .padding(.vertical, 11).frame(minHeight: 54).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier(prefix + (prefix == "visit" ? ".place." : ".result.") + p.id)
                                Divider().accessibilityHidden(true)
                            }
                        }.padding(.horizontal, 21)
                    }.scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .background(PhoneInk.paper).foregroundStyle(PhoneInk.text)
        .animation(reduced ? nil : .smooth(duration: 0.22), value: request.isEmpty)
        .task(id: request) {
            let key = request
            guard !key.isEmpty else { resolved = ""; results = []; return }
            let text = term, selectedCategory = category
            if !text.isEmpty {
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
            }
            let found = await Task.detached(priority: .userInitiated) {
                if !text.isEmpty { return catalog.search(text, limit: 75) }
                let regions = selectedCategory == .country ? catalog.countries : catalog.prefectures
                return regions.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(catalog.place(for:))
            }.value
            guard !Task.isCancelled else { return }
            results = found
            resolved = key
        }
    }

    private func context(_ place: GeoPlace) -> String {
        [place.englishName, place.subdivision, place.countryName, place.regionID].compactMap { $0 }
            .reduce(into: [String]()) { parts, next in
                if !next.isEmpty, next != place.name, !parts.contains(next) { parts.append(next) }
            }.joined(separator: " · ")
    }

    private func browse(_ title: String, kind: GeoRegionKind, count: Int) -> some View {
        Button { focused = false; category = kind } label: {
            HStack(spacing: 9) {
                Text(title).font(.system(.title3, design: .serif, weight: .medium))
                Spacer()
                Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(PhoneInk.muted)
                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(PhoneInk.muted)
            }.frame(minHeight: 48).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier(prefix + ".browse." + kind.rawValue)
    }
}
