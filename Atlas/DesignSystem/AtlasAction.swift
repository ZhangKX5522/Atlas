// What will this tap do? The label names the action, including what a deletion removes.
// A paper journal uses dark ink on pale stock and reversed lettering on a dark seal.
// Quiet controls frame the work. The destructive tint is reserved for removal.
// The same actions appear on the map, on a writing sheet and in the travel journal.
import SwiftUI

/// The label and its backing always change together. The glass remains visible at
/// the edge, with a controlled amount of the underlying page behind the letters.
struct AtlasActionInk {
    let foreground: Color
    let fill: Color
    let coverage: Double

    init(scheme: ColorScheme, prominent: Bool, destructive: Bool, enabled: Bool) {
        let dark = scheme == .dark
        func pair(_ day: UInt32, _ night: UInt32) -> Color {
            let hex = dark ? night : day
            return Color(.sRGB, red: Double((hex >> 16) & 255) / 255,
                         green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
        }
        if !enabled {
            foreground = pair(0x495B57, 0xBAC7C0)
            fill = pair(0xE4E7E3, 0x2F393B)
            coverage = 1
        } else if prominent {
            foreground = destructive ? pair(0xFFFFFF, 0x471812) : pair(0xFFFFFF, 0x122D28)
            fill = destructive ? pair(0x912B28, 0xF6BCAB) : pair(0x214C47, 0xB8D5C4)
            coverage = dark ? 0.80 : 0.91
        } else {
            foreground = destructive ? pair(0x792721, 0xFFD4CA) : pair(0x172E2D, 0xF4F5EA)
            fill = pair(0xF6F5EE, 0x243032)
            coverage = destructive ? (dark ? 0.93 : 0.80) : (dark ? 0.88 : 0.74)
        }
    }
}

struct AtlasAction: ButtonStyle {
    var prominent = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var systemReduce
    @Environment(\.atlasMotion) private var motion
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    private var reduced: Bool { systemReduce || motion.reduced }
    private var solid: Bool { reduceTransparency || contrast == .increased || !enabled }
    private let capsule = Capsule(style: .continuous)
    #if os(iOS)
    private let height: CGFloat = 44
    #else
    private let height: CGFloat = 34
    #endif

    func makeBody(configuration: Configuration) -> some View {
        let ink = AtlasActionInk(scheme: scheme, prominent: prominent,
                                 destructive: configuration.role == .destructive, enabled: enabled)
        let pressed = configuration.isPressed
        let stroke = contrast == .increased ? 0.75 : (pressed ? 0.52 : (hovering && enabled ? 0.35 : 0.16))
        let response: Animation? = reduced ? nil : .spring(duration: 0.18, bounce: 0.02)
        configuration.label
            .font(.body.weight(prominent ? .semibold : .medium))
            .padding(.horizontal, 14).padding(.vertical, 4).frame(minHeight: height)
            .foregroundStyle(ink.foreground).tint(ink.foreground)
            .background { backing(ink).allowsHitTesting(false) }
            .overlay {
                capsule.strokeBorder(ink.foreground.opacity(stroke), lineWidth: 1).allowsHitTesting(false)
            }
            .contentShape(capsule)
            .scaleEffect(pressed && !reduced ? 0.978 : 1)
            .onHover { hovering = $0 }
            .animation(response, value: hovering)
            .animation(response, value: pressed)
    }

    @ViewBuilder private func backing(_ ink: AtlasActionInk) -> some View {
        if solid {
            capsule.fill(ink.fill)
        } else if #available(iOS 26.0, macOS 26.0, *) {
            capsule.inset(by: 1.5).fill(ink.fill.opacity(ink.coverage))
                .glassEffect(.regular.tint(ink.fill.opacity(0.32)).interactive(!reduced), in: capsule)
        } else {
            capsule.fill(.regularMaterial).overlay { capsule.fill(ink.fill.opacity(ink.coverage)) }
        }
    }
}

/// Both platforms keep the cancel action beside an explicit, named confirmation.
/// A failed deletion keeps its context visible so the user can retry or cancel.
struct AtlasDeleteConfirmation: View {
    let title: String
    let explanation: String
    let actionTitle: String
    let identifier: String
    let confirm: () throws -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var failure: String?
    #if os(iOS)
    @State private var sheetHeight: CGFloat = 188
    #endif

    static func journey(_ journey: Journey, confirm: @escaping () throws -> Void) -> Self {
        Self(title: "删除「" + journey.name + "」？",
             explanation: "删除这本旅行手记后，沿途的到访记录和照片仍可在时间线中查看。",
             actionTitle: "删除旅行", identifier: "journey.delete", confirm: confirm)
    }

    static func visit(_ visit: Visit, confirm: @escaping () throws -> Void) -> Self {
        Self(title: "删除「" + visit.placeName + "」的这次到访？",
             explanation: visit.journeyIDs.count > 1
                ? "此记录将从全部 \(visit.journeyIDs.count) 本手记中删除，仅由它引用的照片也会移除。"
                : "此记录和仅由它引用的照片会被移除。同一地点的其他到访会保留。",
             actionTitle: "删除这次到访", identifier: "visit.delete", confirm: confirm)
    }

    var body: some View {
        #if os(iOS)
        ScrollView {
            contents.padding(.top, 6)
                .onGeometryChange(for: CGFloat.self) { ceil($0.size.height) } action: { value in
                    if value > 0 { sheetHeight = value }
                }
        }
            .scrollBounceBehavior(.basedOnSize)
            .presentationBackground(Ink.paper)
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(sheetHeight), .large])
            .presentationDragIndicator(.visible)
        #else
        contents.frame(width: 420).fixedSize(horizontal: false, vertical: true).background(Ink.paper)
        #endif
    }

    private var contents: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.weight(.semibold)).lineLimit(3)
                .fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
            Text(explanation).font(.body).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { buttons }.fixedSize(horizontal: true, vertical: false)
                VStack(spacing: 10) { buttons }
            }
            .frame(maxWidth: .infinity, alignment: .trailing).padding(.top, 10)
        }
        .foregroundStyle(Ink.text)
        .padding(24).frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var buttons: some View {
        Button("取消", role: .cancel) { dismiss() }
            .buttonStyle(AtlasAction()).keyboardShortcut(.cancelAction)
            .accessibilityIdentifier(identifier + ".cancel")
        Button(role: .destructive) {
            do {
                try confirm()
                dismiss()
            } catch {
                failure = error.localizedDescription
                AccessibilityNotification.Announcement(error.localizedDescription).post()
            }
        } label: {
            Label(actionTitle, systemImage: "trash")
        }
        .buttonStyle(AtlasAction(prominent: true))
        .accessibilityIdentifier(identifier + ".confirm")
    }
}
