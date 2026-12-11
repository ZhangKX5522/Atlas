// Which entries belong together? The dates and the actual route answer as you choose.
// A monthly register opens from the title page of the travel journal.
// Paper and a single ink color keep the focus on the traveler's place names.
// The confirmed itinerary becomes a map on the page, before anything is written to disk.
import SwiftUI

extension TravelLibrary {
    func visitIDs(in journey: Journey?) -> Set<UUID> {
        guard let journey else { return [] }
        return Set(visits.lazy.filter { $0.journeyIDs.contains(journey.id) }.map(\.id))
    }
}

struct VisitJourneyOptions: View {
    @Binding var visit: Visit
    let journeys: [Journey]

    var body: some View {
        Button { visit.journeyIDs = [] } label: {
            if visit.journeyIDs.isEmpty { Label("独立到访", systemImage: "checkmark") }
            else { Text("独立到访") }
        }
        if !journeys.isEmpty { Divider() }
        ForEach(journeys) { journey in
            Toggle(journey.name, isOn: Binding(
                get: { visit.journeyIDs.contains(journey.id) },
                set: { included in
                    if included { visit.journeyIDs.insert(journey.id) }
                    else { visit.journeyIDs.remove(journey.id) }
                }
            ))
        }
    }
}

struct JourneyVisitsField: View {
    let catalog: GeoCatalog
    let visits: [Visit]
    let journeys: [Journey]
    @Binding var selection: Set<UUID>
    var willPresent: () -> Void = {}
    @State private var picking = false
    @State private var pendingSelection: Set<UUID>?
    @Environment(\.atlasMotion) private var motion

    var body: some View {
        let stops = visits.reversed().filter { selection.contains($0.id) }
        Button {
            willPresent()
            picking = true
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 9) {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .accessibilityHidden(true)
                    Text(stops.isEmpty ? "从已有记录导入" : "沿途 \(stops.count) 站")
                        .font(.body.weight(.semibold)).monospacedDigit()
                        .contentTransition(motion.reduced ? .identity : .numericText())
                    Spacer(minLength: 4)
                    if !stops.isEmpty { Text("调整").font(.callout) }
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .accessibilityHidden(true)
                }.frame(minHeight: 36)
                if !stops.isEmpty {
                    JourneyImprint(visits: stops, catalog: catalog, labeled: true, showBothEnds: true)
                        .frame(maxWidth: .infinity).frame(height: 112)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text(JournalDates.range(stops))
                        .font(.caption).monospacedDigit().foregroundStyle(Ink.muted)
                }
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(Ink.accent)
        .accessibilityHint("按到访日期收录，可选择多条记录")
        .accessibilityIdentifier("journey.import")
        .animation(motion.reveal, value: selection)
        .sheet(isPresented: $picking, onDismiss: {
            // Start the preview's drawing task only after the editor is visible again.
            if let pendingSelection {
                selection = pendingSelection
                self.pendingSelection = nil
            }
        }) {
            JourneyVisitPicker(visits: visits, journeys: journeys, selection: selection) {
                pendingSelection = $0
            }
        }
    }
}

struct JourneyVisitPicker: View {
    private struct Month: Identifiable {
        let id: Int
        var visits: [Visit]
        var title: String { "\(id / 100) 年 \(id % 100) 月" }
    }

    private let visits: [Visit]
    private let names: [UUID: String]
    private let confirm: (Set<UUID>) async throws -> Void
    private let actionTitle: String
    @State private var selection: Set<UUID>
    @State private var query = ""
    @State private var selectedOnly = false
    @State private var months: [Month] = []
    @State private var visible = Set<UUID>()
    @State private var error: String?
    @State private var saving = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.atlasMotion) private var motion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(visits: [Visit], journeys: [Journey], selection: Set<UUID>, actionTitle: String = "完成",
         confirm: @escaping (Set<UUID>) async throws -> Void) {
        self.visits = visits
        names = Dictionary(uniqueKeysWithValues: journeys.map { ($0.id, $0.name) })
        self.confirm = confirm
        self.actionTitle = actionTitle
        _selection = State(initialValue: selection)
    }

    var body: some View {
        #if os(iOS)
        NavigationStack {
            register
                .navigationTitle("选择到访记录").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(actionTitle, action: apply).accessibilityIdentifier("journey.import.apply")
                    }
                }
        }
        .tint(Ink.accent).presentationDragIndicator(.visible)
        .disabled(saving).interactiveDismissDisabled(saving)
        #else
        VStack(spacing: 0) {
            Text("选择到访记录").font(.custom("Songti SC", size: 26, relativeTo: .title))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.top, 20)
            register
            Hairline()
            EditorFooter(primaryTitle: actionTitle, saveID: "journey.import.apply",
                         busy: saving, cancel: { dismiss() }, save: apply) {
                if saving { ProgressView().controlSize(.small) }
            }
        }
        .journalSheet(width: 505, height: 554).background(Ink.paper)
        .foregroundStyle(Ink.text).tint(Ink.accent)
        .disabled(saving).interactiveDismissDisabled(saving)
        #endif
    }

    private var register: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted).accessibilityHidden(true)
                TextField("搜索地点、标签或手记", text: $query)
                    .textFieldStyle(.plain).autocorrectionDisabled()
                    .accessibilityIdentifier("journey.import.search")
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(Ink.muted).accessibilityLabel("清除搜索")
                }
            }
            .padding(.horizontal, 12).frame(minHeight: 42)
            .background(Ink.muted.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .padding(.top, 12)
            HStack(spacing: 10) {
                Button { selectedOnly.toggle() } label: {
                    Label("已选 \(selection.count) 站", systemImage: selectedOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        .monospacedDigit().contentTransition(motion.reduced ? .identity : .numericText())
                }
                .accessibilityLabel(selectedOnly ? "显示全部记录" : "仅看已选记录")
                .accessibilityValue("\(selection.count) 站").accessibilityIdentifier("journey.import.review")
                .accessibilityAddTraits(selectedOnly ? .isSelected : [])
                Spacer(minLength: 0)
                if !visible.isEmpty {
                    selectButton(visible, all: query.isEmpty && !selectedOnly ? "全选" : "全选结果")
                        .accessibilityIdentifier("journey.import.all")
                }
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(Ink.accent).buttonStyle(.plain)
            .frame(minHeight: 44).animation(motion.reveal, value: selection.count)
            Divider()
            if months.isEmpty {
                ContentUnavailableView(selectedOnly && selection.isEmpty ? "还没有选中记录" : "没有匹配的记录",
                                       systemImage: selectedOnly ? "checkmark.circle" : "magnifyingglass")
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                        ForEach(months) { month in
                            Section {
                                ForEach(month.visits) { visit in
                                    row(visit)
                                    Divider().padding(.leading, 48)
                                }
                            } header: {
                                HStack {
                                    Text(month.title).font(.subheadline.weight(.semibold)).monospacedDigit()
                                        .accessibilityAddTraits(.isHeader)
                                    Spacer()
                                    if months.count > 1, month.visits.count > 1 {
                                        selectButton(Set(month.visits.map(\.id)), all: query.isEmpty ? "选整月" : "选本组")
                                            .font(.caption.weight(.medium)).foregroundStyle(Ink.accent)
                                            .buttonStyle(.plain)
                                    }
                                }
                                .frame(minHeight: 42).background(Ink.paper)
                            }
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
            }
            Divider()
            Text("按到访时间排列。同一条记录可收进多本手记。")
                .font(.footnote).foregroundStyle(Ink.muted)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
        }
        .padding(.horizontal, 22).background(Ink.paper).foregroundStyle(Ink.text)
        .onChange(of: query, initial: true) { _, _ in filter() }
        .onChange(of: selectedOnly) { _, _ in filter() }
        .alert("未能更新旅行", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("好") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func selectButton(_ ids: Set<UUID>, all: String) -> some View {
        let complete = ids.isSubset(of: selection)
        return Button {
            if complete { selection.subtract(ids) }
            else { selection.formUnion(ids) }
            if selectedOnly { filter() }
        } label: {
            Text(complete ? "取消全选" : all).frame(minHeight: 40).contentShape(Rectangle())
        }
    }

    private func row(_ visit: Visit) -> some View {
        let chosen = selection.contains(visit.id)
        let day = AtlasDates.calendar.component(.day, from: visit.arrival)
        var details = [String]()
        if visit.countryName != visit.placeName { details.append(visit.countryName) }
        if !visit.city.isEmpty && visit.city != visit.placeName { details.append(visit.city) }
        if let end = visit.departure { details.append("至 " + AtlasDates.string(end)) }
        for id in visit.journeyIDs.sorted() {
            if let name = names[id] { details.append(name) }
        }
        if !visit.tags.isEmpty { details.append(visit.tags.prefix(2).map { "#" + $0 }.joined(separator: " ")) }
        if !visit.notes.isEmpty { details.append(String(visit.notes.prefix(48))) }
        let subtitle = details.joined(separator: " · ")
        return Button {
            if chosen { selection.remove(visit.id) } else { selection.insert(visit.id) }
            if selectedOnly { filter() }
        } label: {
            HStack(spacing: 12) {
                Text(String(format: "%02d", day)).font(.system(.title2, design: .serif))
                    .monospacedDigit().foregroundStyle(chosen ? Ink.accent : Ink.muted)
                    .frame(minWidth: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(visit.placeName).font(.body.weight(.medium))
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(Ink.muted)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    }
                }.multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundStyle(chosen ? Ink.accent : Ink.muted)
                    .contentTransition(motion.reduced ? .identity : .symbolEffect(.replace))
                    .animation(motion.reveal, value: chosen)
            }
            .frame(minHeight: 44).padding(.vertical, 7).contentShape(Rectangle())
        }
        #if os(macOS)
        .buttonStyle(EditorHoverStyle())
        #else
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel([visit.placeName, AtlasDates.string(visit.arrival), subtitle]
            .filter { !$0.isEmpty }.joined(separator: "，"))
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("journey.import.row." + visit.id.uuidString)
    }

    private func filter() {
        let keyword = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var sections: [Month] = []
        var ids = Set<UUID>()
        // TravelLibrary is already in reverse chronological order. Rebuild the
        // month index only when filtering, not on each tap in a long register.
        for visit in visits {
            if selectedOnly && !selection.contains(visit.id) { continue }
            if !keyword.isEmpty {
                let fields = [visit.placeName, visit.city, visit.countryName, visit.regionID, visit.countryID, visit.notes] + visit.tags
                guard fields.contains(where: { $0.localizedCaseInsensitiveContains(keyword) }) ||
                    visit.journeyIDs.contains(where: { names[$0]?.localizedCaseInsensitiveContains(keyword) == true })
                else { continue }
            }
            let parts = AtlasDates.calendar.dateComponents([.year, .month], from: visit.arrival)
            let month = (parts.year ?? 0) * 100 + (parts.month ?? 0)
            if sections.last?.id != month { sections.append(Month(id: month, visits: [])) }
            sections[sections.count - 1].visits.append(visit)
            ids.insert(visit.id)
        }
        months = sections
        visible = ids
    }

    private func apply() {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do {
                try await confirm(selection)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
