// Question: How much of the world have I seen, and how did it accumulate?
// Metaphor: the statistical frontispiece, time plot and index in a personal atlas.
// Temperature: measured and warm; the country count leads, related facts read as marginal notes.
// Stage: this page is an instrument for the recorded timeline. Its shape comes exclusively from actual visits.
import Charts
import SwiftUI

private struct PeriodCount: Identifiable {
    let id: Int
    let countries: Int
    let journeys: Int
}

struct InsightsPage: View {
    @ObservedObject var state: AtlasState
    let index: JournalIndex
    let regionCount: Int
    @State private var mode = 0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.atlasMotion) private var motion

    private var monthly: Bool { index.years.count == 1 }

    private var series: [PeriodCount] {
        guard !index.years.isEmpty else { return [] }
        let component: Calendar.Component = monthly ? .month : .year
        func period(_ visit: Visit) -> Int { AtlasDates.calendar.component(component, from: visit.arrival) }
        let visits = Dictionary(grouping: index.timeline, by: period)
        let journeyStarts = Dictionary(grouping: index.visitsByJourney.values.compactMap(\.first), by: period)
        // Show the months up to the last observed visit, then use observed years for longer journals.
        let periods = monthly ? Array(1...(visits.keys.max() ?? 1)) : visits.keys.sorted()
        var seen = Set<String>()
        return periods.map { key in
            seen.formUnion((visits[key] ?? []).map(\.countryID))
            return PeriodCount(id: key, countries: seen.count,
                               journeys: journeyStarts[key]?.count ?? 0)
        }
    }

    private var chartNote: String {
        let period = monthly ? "\(index.years.first ?? 0) 年，按月" : "按年"
        return mode == 0
            ? period + "累计足迹，重复到访只计一次。"
            : period + "归入出发的旅行，以第一站的日期为准。"
    }

    var body: some View {
        let periods = series
        let tickStride = max(1, Int(ceil(Double(periods.count) / 8)))
        let ticks = periods.enumerated().compactMap { i, period in
            i.isMultiple(of: tickStride) || i == periods.count - 1 ? period.id : nil
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .lastTextBaseline, spacing: 10) {
                        Text(String(index.countries.count))
                            .font(.custom("Baskerville", size: 76, relativeTo: .largeTitle)).monospacedDigit()
                            .foregroundStyle(Ink.accent)
                            .contentTransition(motion.reduced ? .identity : .numericText())
                            .animation(motion.response, value: index.countries.count)
                        Text("个国家与地区").font(.custom("Songti SC", size: 23, relativeTo: .title2))
                    }.accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("insights.countries")
                        .accessibilityLabel("已到访 \(index.countries.count) 个国家与地区")
                    if index.timeline.isEmpty {
                        Text("从你记下的第一站开始。").font(.body).foregroundStyle(Ink.muted)
                    } else {
                        if let first = index.timeline.last {
                            Text("从 " + AtlasDates.string(first.arrival) + " 写起" +
                                 (index.continents.isEmpty ? "。" : "，足迹已延伸到 \(index.continents.count) 个大洲。"))
                                .font(.body).foregroundStyle(Ink.muted).monospacedDigit()
                        }
                        Text("\(index.orderedJourneys.count) 段旅行  ·  \(index.cities.count) 座城市  ·  \(index.photosCount) 张照片")
                            .font(.callout).foregroundStyle(Ink.muted).monospacedDigit().padding(.top, 2)
                    }
                }
                Hairline()
                HStack {
                    Text("足迹的变化").font(.custom("Songti SC", size: 24, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
                    Spacer()
                    JournalSegment(title: "年度指标", options: ["足迹增长", "旅行次数"], selection: $mode)
                }
                if !periods.isEmpty {
                    Chart(periods) { item in
                        if mode == 0 {
                            AreaMark(x: .value("时间", item.id), y: .value("累计区域", item.countries))
                                .interpolationMethod(.stepEnd)
                                .foregroundStyle(Ink.accent.opacity(0.10))
                            LineMark(x: .value("时间", item.id), y: .value("累计区域", item.countries))
                                .interpolationMethod(.stepEnd).lineStyle(StrokeStyle(lineWidth: 2.2, lineJoin: .round)).foregroundStyle(Ink.accent)
                            PointMark(x: .value("时间", item.id), y: .value("累计区域", item.countries))
                                .foregroundStyle(Ink.accent)
                        } else {
                            BarMark(x: .value("时间", item.id), y: .value("行程", item.journeys))
                                .foregroundStyle(Ink.accent).cornerRadius(3)
                        }
                    }
                    .chartXScale(domain: (Double(periods.first?.id ?? 0) - 0.5)...(Double(periods.last?.id ?? 0) + 0.5))
                    .chartXAxis {
                        AxisMarks(values: ticks) { value in
                            if let key = value.as(Int.self) {
                                AxisValueLabel { Text(monthly ? "\(key)月" : String(key)).monospacedDigit() }
                            }
                        }
                    }
                    .chartYScale(
                        domain: 0...max(1, periods.map { mode == 0 ? $0.countries : $0.journeys }.max() ?? 1)
                    )
                    .chartYAxis {
                        AxisMarks(values: .automatic(desiredCount: 3)) { value in
                            AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6, dash: [3, 4]))
                            if let i = value.as(Double.self), i == i.rounded() {
                                AxisValueLabel { Text(String(Int(i))) }
                            }
                        }
                    }.frame(height: typeSize >= .xxLarge ? 144 : 122)
                        .accessibilityIdentifier("insights.trend")
                        .accessibilityLabel(mode == 0 ? "足迹增长" : "旅行次数")
                        .accessibilityValue(mode == 0
                            ? "截至最后一次到访，累计 \(index.countries.count) 个国家与地区。"
                            : "共 \(periods.reduce(0) { $0 + $1.journeys }) 段有出发日期的旅行。")
                        .id(mode).transition(.opacity)
                    Text(chartNote)
                        .font(.caption).foregroundStyle(Ink.muted).id(mode).transition(.opacity)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("记下一次到访，这里就会有第一个时间点。").font(.body).foregroundStyle(Ink.muted)
                        Button("记录到访") { state.sheet = .visit(nil, nil, nil) }.buttonStyle(AtlasAction())
                    }.padding(.vertical, 7)
                }
                Hairline()
                let columns = typeSize >= .xxLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 30))
                columns {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("大洲分布").font(.custom("Songti SC", size: 22, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
                        if index.continents.isEmpty {
                            Text("暂无到访大洲").font(.caption).foregroundStyle(Ink.muted)
                        }
                        ForEach(index.continents.keys.sorted(), id: \.self) { key in
                            HStack {
                                Text(key).frame(minWidth: 48, alignment: .leading)
                                GeometryReader { g in
                                    Capsule().fill(Ink.selected).overlay(alignment: .leading) {
                                        Capsule().fill(Ink.accent).frame(
                                            width: g.size.width * Double(index.continents[key] ?? 0)
                                                / Double(max(1, index.continents.values.max() ?? 1)))
                                    }
                                }.frame(height: 5).accessibilityHidden(true)
                                Text("\(index.continents[key] ?? 0)").monospacedDigit()
                            }.font(.callout).accessibilityElement(children: .combine)
                        }
                        Text(
                            String(
                                format: "已收录 %.1f%% 的地图区域（%d / %d）",
                                100 * Double(index.countries.count) / Double(max(1, regionCount)),
                                index.countries.count, regionCount)
                        )
                        .font(.caption).foregroundStyle(Ink.muted)
                        Text("中国大陆已到访 \(index.mainlandCities) 个地级行政区或直辖市。")
                            .font(.caption).monospacedDigit().foregroundStyle(Ink.muted)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("最常到访").font(.custom("Songti SC", size: 22, relativeTo: .title2)).accessibilityAddTraits(.isHeader)
                        if let country = index.countries.first {
                            rank(country, mode: 0)
                        } else {
                            Text("暂无到访记录").font(.caption).foregroundStyle(Ink.muted)
                        }
                        if let city = index.cities.first { rank(city, mode: 1) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }.padding(.bottom, 14).animation(motion.reveal, value: mode)
        }
    }
    private func rank(_ group: PlaceGroup, mode: Int) -> some View {
        Button {
            state.navigate(.places)
            state.placeMode = mode
            state.groupFilter = group.id
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(mode == 0 ? "国家与地区" : "城市").font(.caption).foregroundStyle(Ink.muted)
                    Text(group.name).font(.body.weight(.medium))
                }
                Spacer()
                Text("\(group.visits.count) 次").foregroundStyle(Ink.muted).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption)
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(JournalRowStyle())
    }
}
