// Question — What should I write or confirm here?
// Metaphor — A field notebook with a ruled writing area and a dated entry.
// Temperature — Quiet paper, one ink accent, and large touch targets.
// Stage — These controls sit on the working sheet, above the user's map.
import SwiftUI

struct PhoneEditorField<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(PhoneInk.muted)
                .accessibilityAddTraits(.isHeader)
            content
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension View {
    func phoneWritingField() -> some View {
        padding(.horizontal, 12).padding(.vertical, 10)
            .background(PhoneInk.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct PhoneSaveBar: View {
    let title: String
    let id: String
    let ready: Bool
    let busy: Bool
    let save: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(PhoneInk.line).frame(height: 1)
            Button(action: save) {
                HStack {
                    if busy { ProgressView().controlSize(.small).tint(PhoneInk.paper) }
                    Text(busy ? "正在保存…" : title).font(.headline)
                }
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(PhoneInk.paper)
                .background(PhoneInk.accent, in: Capsule())
                .opacity(ready || busy ? 1 : 0.5)
            }
            .buttonStyle(.plain).disabled(!ready || busy).accessibilityIdentifier(id)
            .padding(.horizontal, 20).padding(.vertical, 8)
        }.background(PhoneInk.paper)
    }
}

enum PhoneDateEndpoint: String, Identifiable {
    case arrival, departure
    var id: Self { self }
    var title: String { self == .arrival ? "到访日期" : "离开日期" }

    static func label(_ date: Date) -> String {
        let p = TravelDay.calendar.dateComponents([.year, .month, .day], from: date)
        return "\(p.year ?? 0) 年 \(p.month ?? 1) 月 \(p.day ?? 1) 日"
    }
}

struct PhoneCivilDateSheet: View {
    let endpoint: PhoneDateEndpoint
    let lower: Date?
    let upper: Date?
    let commit: (Date) -> Void
    @State private var civilDay: Date
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduced

    init(endpoint: PhoneDateEndpoint, reference: Date, lower: Date?, upper: Date?, commit: @escaping (Date) -> Void) {
        self.endpoint = endpoint
        self.lower = lower
        self.upper = upper
        self.commit = commit
        _civilDay = State(initialValue: TravelDay.normalized(reference))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    Text(PhoneDateEndpoint.label(civilDay)).font(.title3.weight(.medium)).monospacedDigit()
                        .contentTransition(reduced ? .identity : .numericText())
                        .animation(reduced ? nil : .smooth(duration: 0.2), value: civilDay)
                        .accessibilityAddTraits(.isHeader)
                    calendar.labelsHidden().datePickerStyle(.graphical)
                        .accessibilityIdentifier("visit.calendar")
                    if let lower { Text("最早可选 " + PhoneDateEndpoint.label(lower)).font(.footnote).foregroundStyle(PhoneInk.muted) }
                    if let upper { Text("最晚可选 " + PhoneDateEndpoint.label(upper)).font(.footnote).foregroundStyle(PhoneInk.muted) }
                }.padding(.horizontal, 16).padding(.top, 12)
            }
            .background(PhoneInk.paper)
            .navigationTitle(endpoint.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("确定") { commit(TravelDay.normalized(civilDay)); dismiss() }
                        .accessibilityIdentifier("visit.calendar.apply")
                }
            }
        }
        .environment(\.calendar, TravelDay.calendar).environment(\.timeZone, .gmt)
        .tint(PhoneInk.accent)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(480), .large])
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private var calendar: some View {
        if let lower {
            DatePicker(endpoint.title, selection: $civilDay, in: TravelDay.calendar.startOfDay(for: lower)..., displayedComponents: .date)
        } else if let upper {
            let next = TravelDay.calendar.date(byAdding: .day, value: 1, to: TravelDay.calendar.startOfDay(for: upper)) ?? upper
            DatePicker(endpoint.title, selection: $civilDay, in: ...next.addingTimeInterval(-1), displayedComponents: .date)
        } else { DatePicker(endpoint.title, selection: $civilDay, displayedComponents: .date) }
    }
}
