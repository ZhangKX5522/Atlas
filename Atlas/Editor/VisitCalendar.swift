// Question — On which civil day did I arrive or leave?
// Metaphor — A field almanac with a continuous stay marked across ruled weeks.
// Temperature — Warm paper, subdued adjacent months and a precise ink seal on the chosen date.
// Stage — This instrument floats next to the endpoint it changes; keyboard focus and range stay spatially legible.
import SwiftUI

/// Visit dates are Gregorian civil days, stored at noon UTC by the library.
enum EditorCalendar {
    static let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    static func date(year: Int, month: Int, day: Int) -> Date? {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        let parts = DateComponents(year: year, month: month, day: day, hour: 12)
        let calendar = TravelDay.calendar
        guard let date = calendar.date(from: parts),
              calendar.component(.year, from: date) == year,
              calendar.component(.month, from: date) == month,
              calendar.component(.day, from: date) == day else { return nil }
        return date
    }

    static func parse(_ input: String) -> Date? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "年", with: "-").replacingOccurrences(of: "月", with: "-")
            .replacingOccurrences(of: "日", with: "").replacingOccurrences(of: "/", with: "-")
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, (1...2).contains(parts[1].count),
              (1...2).contains(parts[2].count), parts.allSatisfy({ $0.allSatisfy(\.isNumber) }),
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]) else { return nil }
        return date(year: year, month: month, day: day)
    }

    static func iso(_ date: Date) -> String {
        let p = TravelDay.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }

    static func first(of date: Date) -> Date {
        let p = TravelDay.calendar.dateComponents([.year, .month], from: date)
        return self.date(year: p.year!, month: p.month!, day: 1)!
    }

    static func cells(in month: Date) -> [Date?] {
        let first = first(of: month)
        let calendar = TravelDay.calendar
        let offset = (calendar.component(.weekday, from: first) + 5) % 7
        return (0..<42).map { index in
            guard let value = calendar.date(byAdding: .day, value: index - offset, to: first),
                  calendar.component(.era, from: value) == 1,
                  calendar.component(.year, from: value) <= 9999 else { return nil }
            return value
        }
    }
}

struct VisitDateFields: View {
    @Binding var arrival: Date
    @Binding var departure: Date?
    @Environment(\.atlasMotion) private var motion
    @State private var open: Endpoint?

    private enum Endpoint: String { case arrival, departure }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("停留日期").font(.subheadline.weight(.semibold)).foregroundStyle(Ink.muted)
                Spacer()
                if let end = departure {
                    let days = (TravelDay.calendar.dateComponents([.day], from: arrival, to: end).day ?? 0) + 1
                    Text("共 \(days) 天").font(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                        .contentTransition(motion.reduced ? .identity : .numericText())
                }
            }
            HStack(spacing: 0) {
                endpoint(.arrival)
                Image(systemName: "arrow.right").font(.system(size: 12)).foregroundStyle(Ink.faint)
                    .accessibilityHidden(true)
                endpoint(.departure)
                if departure != nil {
                    Button {
                        withAnimation(motion.response) { departure = nil }
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.faint)
                            .frame(width: 28, height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.trailing, 5)
                    .accessibilityLabel("移除离开日期").help("移除离开日期")
                    .editorControl("visit.departure.remove")
                    .transition(motion.transition)
                }
            }
            .background(Ink.selected.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.rule.opacity(0.8)))
        }
    }

    private func endpoint(_ side: Endpoint) -> some View {
        let isArrival = side == .arrival
        let value: Date? = isArrival ? arrival : departure
        let title = isArrival ? "到访" : "离开"
        return Button {
            open = side
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isArrival ? "calendar" : (value == nil ? "calendar.badge.plus" : "calendar"))
                    .font(.system(size: 17, weight: .light)).foregroundStyle(Ink.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    if let value {
                        let parts = TravelDay.calendar.dateComponents([.month, .day, .year], from: value)
                        Text(title + " · " + String(parts.year!)).font(.caption.monospacedDigit()).foregroundStyle(Ink.muted)
                        Text("\(parts.month!) 月 \(parts.day!) 日").font(.title3.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(Ink.text).contentTransition(motion.reduced ? .identity : .numericText())
                    } else {
                        Text(title).font(.caption).foregroundStyle(Ink.muted)
                        Text("添加日期").font(.body).foregroundStyle(Ink.muted)
                    }
                }
                Spacer(minLength: 2)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Ink.faint).rotationEffect(.degrees(open == side ? 180 : 0))
                    .animation(motion.response, value: open)
            }
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(EditorHoverStyle(radius: 11))
        .accessibilityLabel(title + "日期").accessibilityValue(value.map(AtlasDates.string) ?? "未设置")
        .editorControl("visit." + side.rawValue)
        .popover(isPresented: Binding(get: { open == side }, set: { shown in
            if !shown && open == side { open = nil }
        }), arrowEdge: .bottom) {
            VisitCalendar(
                title: title + "日期", selection: value, reference: value ?? arrival,
                minimum: isArrival ? nil : arrival, maximum: isArrival ? departure : nil,
                rangeStart: arrival, rangeEnd: departure
            ) { chosen in
                withAnimation(motion.response) {
                    if isArrival { arrival = chosen } else { departure = chosen }
                }
                open = nil
            }
        }
    }
}

struct VisitCalendar: View {
    let title: String
    let selection: Date?
    let minimum: Date?
    let maximum: Date?
    let rangeStart: Date?
    let rangeEnd: Date?
    let commit: (Date) -> Void

    @Environment(\.atlasMotion) private var motion
    @Environment(\.dismiss) private var dismiss
    @FocusState private var gridFocused: Bool
    @State private var month: Date
    @State private var cursor: Date
    @State private var input: String
    @State private var inputError: String?
    @State private var choosingMonth = false
    @State private var year: Int
    @ScaledMetric(relativeTo: .body) private var cellHeight: CGFloat = 32
    @ScaledMetric(relativeTo: .body) private var panelWidth: CGFloat = 317

    init(title: String, selection: Date?, reference: Date, minimum: Date?, maximum: Date?,
         rangeStart: Date?, rangeEnd: Date?, commit: @escaping (Date) -> Void) {
        self.title = title
        self.selection = selection.map(TravelDay.normalized)
        self.minimum = minimum.map(TravelDay.normalized)
        self.maximum = maximum.map(TravelDay.normalized)
        self.rangeStart = rangeStart.map(TravelDay.normalized)
        self.rangeEnd = rangeEnd.map(TravelDay.normalized)
        self.commit = commit
        let initial = TravelDay.normalized(reference)
        _month = State(initialValue: EditorCalendar.first(of: initial))
        _cursor = State(initialValue: initial)
        _input = State(initialValue: EditorCalendar.iso(initial))
        _year = State(initialValue: TravelDay.calendar.component(.year, from: initial))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button {
                    withAnimation(motion.response) {
                        year = TravelDay.calendar.component(.year, from: month)
                        inputError = nil
                        choosingMonth.toggle()
                    }
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(choosingMonth ? "\(String(year)) 年" : monthTitle)
                            .font(.custom("Songti SC", size: 25, relativeTo: .title)).monospacedDigit()
                            .contentTransition(motion.reduced ? .identity : .numericText())
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(choosingMonth ? 180 : 0)).foregroundStyle(Ink.muted)
                    }.padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(.plain).help("选择年月")
                    .accessibilityLabel((choosingMonth ? String(year) + " 年" : monthTitle) + "，选择年月")
                    .editorControl("calendar.period")
                Spacer()
                HStack(spacing: 2) {
                    arrow(-1)
                    arrow(1)
                }.atlasGlass(radius: 13)
            }.padding(.bottom, 9)
            Group {
                if choosingMonth {
                    monthChoices.transition(motion.transition)
                } else {
                    days.transition(motion.transition)
                }
            }.frame(minHeight: cellHeight * 6 + 32, alignment: .top)
            Hairline().padding(.vertical, 9)
            HStack(spacing: 6) {
                TextField("YYYY-MM-DD", text: $input)
                    .font(.system(.subheadline, design: .monospaced)).textFieldStyle(.plain)
                    .frame(minWidth: 94, idealWidth: 104, maxWidth: panelWidth * 0.44).padding(.vertical, 5).padding(.leading, 8)
                    .onSubmit(applyInput)
                    .onChange(of: input) { _, _ in inputError = nil }
                    .accessibilityLabel("直接输入" + title).editorControl("calendar.input")
                    .help("输入年-月-日，按回车确定")
                Button(action: applyInput) {
                    Image(systemName: "return").font(.system(size: 11))
                        .frame(width: 25, height: 25)
                }.buttonStyle(EditorHoverStyle()).help("使用输入的日期")
                    .accessibilityLabel("使用输入的日期").editorControl("calendar.apply")
            }
            .background(Ink.selected.opacity(0.32), in: RoundedRectangle(cornerRadius: 7))
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) {
                Button("今天") { commit(TravelDay.today) }
                    .buttonStyle(AtlasAction()).controlSize(.small).disabled(!allowed(TravelDay.today))
                    .editorControl("calendar.today")
            }
            if let error = inputError {
                Text(error).font(.caption).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            } else if let rangeStart, let rangeEnd {
                Text(AtlasDates.string(rangeStart) + " — " + AtlasDates.string(rangeEnd))
                    .font(.caption.monospacedDigit()).foregroundStyle(Ink.muted).padding(.top, 8)
                    .accessibilityLabel("停留时间，从 " + AtlasDates.string(rangeStart) + " 至 " + AtlasDates.string(rangeEnd))
            } else if let minimum {
                Text("最早可选 " + AtlasDates.string(minimum)).font(.caption.monospacedDigit()).foregroundStyle(Ink.muted).padding(.top, 8)
            } else if let maximum {
                Text("最晚可选 " + AtlasDates.string(maximum)).font(.caption.monospacedDigit()).foregroundStyle(Ink.muted).padding(.top, 8)
            }
        }
        .padding(17).frame(width: panelWidth)
        .foregroundStyle(Ink.text)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
        .onAppear { gridFocused = true }
        .onExitCommand { dismiss() }
    }

    private var monthTitle: String {
        let parts = TravelDay.calendar.dateComponents([.year, .month], from: month)
        return "\(String(parts.year!)) 年 \(parts.month!) 月"
    }

    private func arrow(_ delta: Int) -> some View {
        let label = delta < 0 ? (choosingMonth ? "上一年" : "上个月") : (choosingMonth ? "下一年" : "下个月")
        return Button {
            withAnimation(motion.response) {
                if choosingMonth { year += delta }
                else if let target = shiftedMonth(delta) {
                    month = target
                    cursor = nearestAllowed(target)
                    input = EditorCalendar.iso(cursor)
                    inputError = nil
                }
            }
        } label: {
            Image(systemName: delta < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 11, weight: .semibold)).frame(width: 27, height: 27)
        }.buttonStyle(EditorHoverStyle(radius: 12))
        .disabled(choosingMonth ? !availableYears.contains(year + delta) : shiftedMonth(delta) == nil)
        .help(label).accessibilityLabel(label).editorControl(delta < 0 ? "calendar.previous" : "calendar.next")
    }

    private var availableYears: ClosedRange<Int> {
        let calendar = TravelDay.calendar
        return (minimum.map { calendar.component(.year, from: $0) } ?? 1)...(maximum.map { calendar.component(.year, from: $0) } ?? 9999)
    }

    private func shiftedMonth(_ delta: Int) -> Date? {
        guard let day = TravelDay.calendar.date(byAdding: .month, value: delta, to: month),
              TravelDay.calendar.component(.era, from: day) == 1,
              TravelDay.calendar.component(.year, from: day) <= 9999,
              monthAllowed(day) else { return nil }
        return day
    }

    private func monthAllowed(_ first: Date) -> Bool {
        if let minimum, first < EditorCalendar.first(of: minimum) { return false }
        if let maximum, first > EditorCalendar.first(of: maximum) { return false }
        return true
    }

    private var monthChoices: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 8) {
            ForEach(1...12, id: \.self) { number in
                if let first = EditorCalendar.date(year: year, month: number, day: 1) {
                    let active = first == month
                    Button {
                        withAnimation(motion.response) {
                            month = first
                            cursor = nearestAllowed(first)
                            input = EditorCalendar.iso(cursor)
                            inputError = nil
                            choosingMonth = false
                        }
                    } label: {
                        Text("\(number) 月").font(.body.weight(active ? .semibold : .regular)).monospacedDigit()
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .foregroundStyle(active ? Ink.onSolid : Ink.text)
                            .background(active ? Ink.solid : .clear, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(EditorHoverStyle(radius: 9)).disabled(!monthAllowed(first))
                    .accessibilityLabel("\(String(year)) 年 \(number) 月")
                    .editorControl("calendar.month.\(number)")
                }
            }
        }.padding(.top, 10)
    }

    private var days: some View {
        let dates = EditorCalendar.cells(in: month)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 7)
        return VStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(EditorCalendar.weekdays, id: \.self) { weekday in
                    Text(weekday).font(.caption.weight(.medium)).foregroundStyle(Ink.muted)
                        .frame(maxWidth: .infinity)
                }
            }.padding(.vertical, 2).accessibilityHidden(true)
            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(dates.indices, id: \.self) { i in
                    if let day = dates[i] { dayButton(day, column: i % 7) }
                    else { Color.clear.frame(height: cellHeight) }
                }
            }
            .transition(.opacity)
            .focusable().focused($gridFocused).focusEffectDisabled()
            .onMoveCommand { direction in
                let delta: Int
                switch direction {
                case .up: delta = -7
                case .down: delta = 7
                case .left: delta = -1
                case .right: delta = 1
                default: return
                }
                if let next = TravelDay.calendar.date(byAdding: .day, value: delta, to: cursor),
                   RecordValidation.validDate(next), allowed(next) {
                    cursor = next
                    input = EditorCalendar.iso(next)
                    inputError = nil
                    withAnimation(motion.response) { month = EditorCalendar.first(of: next) }
                }
            }
            .onKeyPress(.return) {
                guard gridFocused, allowed(cursor) else { return .ignored }
                commit(cursor)
                return .handled
            }
        }
    }

    private func nearestAllowed(_ value: Date) -> Date {
        if let minimum, value < minimum { return minimum }
        if let maximum, value > maximum { return maximum }
        return value
    }

    private func allowed(_ value: Date) -> Bool {
        nearestAllowed(value) == value
    }

    private func dayButton(_ date: Date, column: Int) -> some View {
        let selected = selection == date
        let today = TravelDay.calendar.isDate(date, inSameDayAs: TravelDay.today)
        let local = TravelDay.calendar.isDate(date, equalTo: month, toGranularity: .month)
        let inRange = rangeStart.map { date >= $0 } == true && rangeEnd.map { date <= $0 } == true
        let enabled = allowed(date)
        let startRadius: CGFloat = column == 0 || date == rangeStart ? 13 : 0
        let endRadius: CGFloat = column == 6 || date == rangeEnd ? 13 : 0
        return Button { commit(date) } label: {
            ZStack {
                if inRange {
                    UnevenRoundedRectangle(topLeadingRadius: startRadius, bottomLeadingRadius: startRadius,
                                           bottomTrailingRadius: endRadius, topTrailingRadius: endRadius)
                        .fill(Ink.selected.opacity(0.7)).frame(maxWidth: .infinity, maxHeight: cellHeight * 0.8)
                }
                if selected { Circle().fill(Ink.solid).frame(width: cellHeight - 3, height: cellHeight - 3) }
                if gridFocused && cursor == date {
                    Circle().strokeBorder(Ink.gold, lineWidth: 1.6).frame(width: cellHeight - 1, height: cellHeight - 1)
                }
                Text(String(TravelDay.calendar.component(.day, from: date)))
                    .font(.body.weight(selected || today ? .semibold : .regular))
                    .monospacedDigit().foregroundStyle(selected ? Ink.onSolid : local ? Ink.text : Ink.faint)
                if today {
                    Circle().fill(selected ? Ink.onSolid : Ink.gold).frame(width: 3, height: 3)
                        .offset(y: cellHeight * 0.32)
                }
            }
            .frame(maxWidth: .infinity, minHeight: cellHeight, maxHeight: cellHeight).contentShape(Rectangle())
        }
        .buttonStyle(EditorHoverStyle(radius: 12)).disabled(!enabled)
        .accessibilityLabel(AtlasDates.string(date) + (today ? "，今天" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .editorControl("calendar.day." + EditorCalendar.iso(date))
    }

    private func applyInput() {
        guard let date = EditorCalendar.parse(input) else {
            inputError = "请输入有效日期，例如 2024-02-29。"
            return
        }
        guard allowed(date) else {
            inputError = minimum.map { "离开日期应为 " + AtlasDates.string($0) + " 或之后。" }
                ?? "到访日期应在离开日期当天或之前。"
            return
        }
        commit(date)
    }
}
