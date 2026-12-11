// How much of the world is in this journal, and when did the footprint grow?
// A statistical atlas frontispiece leads with one number. Its time axis uses the real interval between visits.
// The ink stays quiet and measurable; each entry, continent and data point comes from the user's library.
import Charts
import SwiftUI

private struct PhonePeriod: Identifiable {
    let id: Int
    let footprint: Int
    let journeys: Int
}

struct PhoneInsights: View {
    let catalog: GeoCatalog
    @ObservedObject var library: TravelLibrary
    @ObservedObject var state: PhoneState
    @State private var journeys = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var numberSize: CGFloat = 72

    var body: some View {
        PhoneIndexReader(catalog: catalog, library: library) { index in
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .lastTextBaseline, spacing: 9) { hero(index.countries.count) }
                            VStack(alignment: .leading, spacing: 2) { hero(index.countries.count) }
                        }.accessibilityElement(children: .ignore)
                            .accessibilityLabel("已到访 \(index.countries.count) 个国家与地区")
                        if let oldest = index.timeline.last {
                            Text("从 " + AtlasDates.string(oldest.arrival) + " 写起" +
                                 (index.continents.isEmpty ? "。" : "，足迹已延伸到 \(index.continents.count) 个大洲。"))
                                .foregroundStyle(PhoneInk.muted).monospacedDigit()
                            Text("\(index.orderedJourneys.count) 段旅行  ·  \(index.cities.count) 座城市  ·  \(index.photosCount) 张照片")
                                .font(.subheadline).foregroundStyle(PhoneInk.muted).monospacedDigit()
                        }
                    }
                    Divider()
                    if index.timeline.isEmpty {
                        PhoneJournalEmpty(symbol: "chart.xyaxis.line", title: "第一站会成为第一个时间点",
                                          detail: "记下一次到访，以后可以回看足迹在哪一年延伸得最远。", action: "记录到访") { state.record(nil) }
                    } else {
                        Text("足迹的变化").font(.system(.title2, design: .serif, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        Picker("年度指标", selection: $journeys) {
                            Text("足迹增长").tag(false)
                            Text("旅行次数").tag(true)
                        }.pickerStyle(.segmented)
                        trend(index)
                        Divider()
                        Text("大洲分布").font(.system(.title2, design: .serif, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        let maximum = max(1, index.continents.values.max() ?? 1)
                        VStack(spacing: 11) {
                            ForEach(index.continents.keys.sorted(), id: \.self) { continent in
                                let count = index.continents[continent] ?? 0
                                HStack(spacing: 12) {
                                    Text(continent).font(.subheadline)
                                    GeometryReader { geo in
                                        Capsule().fill(PhoneInk.surface)
                                            .overlay(alignment: .leading) {
                                                Capsule().fill(PhoneInk.accent)
                                                    .frame(width: geo.size.width * CGFloat(count) / CGFloat(maximum))
                                            }
                                    }.frame(height: 5).accessibilityHidden(true)
                                    Text(String(count)).monospacedDigit().font(.subheadline)
                                }.accessibilityElement(children: .ignore).accessibilityLabel("\(continent)，\(count) 个国家与地区")
                            }
                        }
                        let mapped = index.countries.filter { catalog.regionsByID[$0.id]?.kind == .country }.count
                        Text(String(format: "已到访地图中 %.1f%% 的国家与地区（%d / %d）。中国大陆已到访 %d 个地级行政区或直辖市。",
                                    100 * Double(mapped) / Double(max(1, catalog.countries.count)), mapped, catalog.countries.count, index.mainlandCities))
                            .font(.footnote).foregroundStyle(PhoneInk.muted).monospacedDigit()
                        Divider()
                        Text("最常到访").font(.system(.title2, design: .serif, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        VStack(spacing: 1) {
                            if let country = index.countries.first { rank(country, city: false) }
                            if let city = index.cities.first { rank(city, city: true) }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }.background(PhoneInk.paper)
                .navigationTitle("足迹统计").navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private func hero(_ count: Int) -> some View {
        Text(String(count)).font(.system(size: numberSize, weight: .medium, design: .serif))
            .foregroundStyle(PhoneInk.accent).monospacedDigit()
            .contentTransition(reduceMotion ? .identity : .numericText())
        Text("个国家与地区").font(.system(.title3, design: .serif))
    }

    private func trend(_ index: JournalIndex) -> some View {
        let monthly = index.years.count == 1
        let component: Calendar.Component = monthly ? .month : .year
        func bucket(_ visit: Visit) -> Int { AtlasDates.calendar.component(component, from: visit.arrival) }
        let visits = Dictionary(grouping: index.timeline, by: bucket)
        let starts = Dictionary(grouping: index.visitsByJourney.values.compactMap(\.first), by: bucket)
        let keys = monthly ? Array(1...(visits.keys.max() ?? 1)) : visits.keys.sorted()
        var seen = Set<String>()
        let periods = keys.map { key in
            seen.formUnion((visits[key] ?? []).map(\.countryID))
            return PhonePeriod(id: key, footprint: seen.count, journeys: starts[key]?.count ?? 0)
        }
        let step = max(1, Int(ceil(Double(keys.count) / 5)))
        let ticks = keys.enumerated().compactMap { i, key in i.isMultiple(of: step) || i == keys.count - 1 ? key : nil }
        let unit = monthly ? "\(index.years.first ?? 0) 年，按月" : "按年"
        return VStack(alignment: .leading, spacing: 9) {
            Chart(periods) { period in
                if journeys {
                    BarMark(x: .value("时间", period.id), y: .value("旅行次数", period.journeys))
                        .foregroundStyle(PhoneInk.accent).cornerRadius(2)
                } else {
                    AreaMark(x: .value("时间", period.id), y: .value("累计国家与地区", period.footprint))
                        .interpolationMethod(.stepEnd).foregroundStyle(PhoneInk.accent.opacity(0.13))
                    LineMark(x: .value("时间", period.id), y: .value("累计国家与地区", period.footprint))
                        .interpolationMethod(.stepEnd).foregroundStyle(PhoneInk.accent)
                    PointMark(x: .value("时间", period.id), y: .value("累计国家与地区", period.footprint))
                        .foregroundStyle(PhoneInk.accent)
                }
            }
            .chartXScale(domain: (Double(keys.first ?? 0) - 0.5)...(Double(keys.last ?? 0) + 0.5))
            .chartYScale(domain: 0...max(1, periods.map { journeys ? $0.journeys : $0.footprint }.max() ?? 1))
            .chartXAxis {
                AxisMarks(values: ticks) { value in
                    if let key = value.as(Int.self) { AxisValueLabel { Text(monthly ? "\(key)月" : String(key)).monospacedDigit() } }
                }
            }
            .chartYAxis {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                    if let y = value.as(Double.self), y == y.rounded() { AxisValueLabel { Text(String(Int(y))).monospacedDigit() } }
                }
            }
            .accessibilityLabel(journeys ? "按出发日期统计旅行" : "国家与地区的累计足迹")
            .accessibilityValue(journeys ? "共有 \(index.visitsByJourney.count) 段有日期的旅行。" : "最近一次到访时累计 \(index.countries.count) 个国家与地区。")
            .frame(height: 150)
            Text(unit + (journeys ? "归入出发的旅行，以第一站的日期为准。" : "累计足迹，重复到访只计一次。"))
                .font(.footnote).foregroundStyle(PhoneInk.muted)
        }
    }

    private func rank(_ group: PlaceGroup, city: Bool) -> some View {
        NavigationLink(value: PhonePlaceDestination.place(group.id, city: city)) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(city ? "城市" : "国家与地区").font(.caption).foregroundStyle(PhoneInk.muted)
                    Text(group.name).font(.body.weight(.medium))
                }
                Spacer()
                Text("\(group.visits.count) 次").monospacedDigit().foregroundStyle(PhoneInk.muted)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(PhoneInk.muted)
            }.padding(.vertical, 8).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
