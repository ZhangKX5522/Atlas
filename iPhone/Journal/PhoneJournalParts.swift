// What completes this page? A real date, a named place and a margin that can be scanned by touch.
// The model is a pocket field journal. Warm paper carries the entries, and map ink marks the route.
// The components give geography and personal writing room to be read at every text size.
import Combine
import SwiftUI

/// Keep sorting, grouping and geographical identity in the shared journal model.
struct PhoneIndexReader<Content: View>: View {
    let catalog: GeoCatalog
    @ObservedObject var library: TravelLibrary
    @ViewBuilder var content: (JournalIndex) -> Content
    @State private var index: JournalIndex

    init(catalog: GeoCatalog, library: TravelLibrary, @ViewBuilder content: @escaping (JournalIndex) -> Content) {
        self.catalog = catalog
        self.library = library
        self.content = content
        _index = State(initialValue: JournalIndex())
    }

    var body: some View {
        content(index)
            .onChange(of: library.visits, initial: true) { _, _ in rebuild() }
            .onChange(of: library.journeys) { _, _ in rebuild() }
    }

    private func rebuild() {
        index = JournalIndex(visits: library.visits, journeys: library.journeys, catalog: catalog)
    }
}

struct PhoneJournalEmpty: View {
    let symbol: String
    let title: String
    let detail: String
    var action: String?
    var perform: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: symbol).font(.title).foregroundStyle(PhoneInk.accent).accessibilityHidden(true)
            Text(title).font(.system(.title2, design: .serif, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.body).foregroundStyle(PhoneInk.muted).fixedSize(horizontal: false, vertical: true)
            if let action, let perform {
                Button(action, action: perform).buttonStyle(AtlasAction(prominent: true)).padding(.top, 3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 24)
    }
}

struct PhoneVisitRow: View {
    let visit: Visit
    var subtitle: String
    var station: Int?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 14) {
                if let station {
                    Text(String(format: "%02d", station))
                        .font(.system(.title3, design: .serif)).monospacedDigit()
                        .foregroundStyle(PhoneInk.accent).frame(minWidth: 30)
                } else {
                    VStack(spacing: 1) {
                        Text(String(format: "%02d", AtlasDates.calendar.component(.day, from: visit.arrival)))
                            .font(.system(.title2, design: .serif)).monospacedDigit()
                        Text("\(AtlasDates.calendar.component(.month, from: visit.arrival))月")
                            .font(.caption).monospacedDigit().foregroundStyle(PhoneInk.muted)
                    }.foregroundStyle(PhoneInk.accent).frame(minWidth: 33)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(visit.placeName).font(.body.weight(.semibold)).foregroundStyle(PhoneInk.text)
                    if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(PhoneInk.muted) }
                    if station != nil {
                        Text(AtlasDates.string(visit.arrival)).font(.caption).monospacedDigit().foregroundStyle(PhoneInk.muted)
                    }
                    if station == nil && !visit.notes.isEmpty {
                        Text(visit.notes).font(.subheadline).lineLimit(2).foregroundStyle(PhoneInk.text)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if !visit.photos.isEmpty {
                    Image(systemName: "photo").font(.caption).foregroundStyle(PhoneInk.muted)
                }
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(PhoneInk.muted)
            }.padding(.vertical, 13).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel([station.map { "第 \($0) 站" }, visit.placeName, AtlasDates.string(visit.arrival),
                                 subtitle, visit.photos.isEmpty ? nil : "\(visit.photos.count) 张照片"]
                                 .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "，"))
            .accessibilityIdentifier("phone.visit.row." + visit.id.uuidString)
        Divider().overlay(PhoneInk.line).accessibilityHidden(true)
    }
}

struct PhoneJourneyMap: View {
    let visits: [Visit]
    let catalog: GeoCatalog
    var detailed = false
    var style: JourneyTrace.Style = .cover
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("atlas.reduceMotion") private var disableMotion = false

    var body: some View {
        JourneyImprint(visits: visits, catalog: catalog, labeled: detailed,
                       showBothEnds: detailed, style: style)
            .environment(\.atlasMotion, .init(reduced: reduceMotion || disableMotion))
    }
}
