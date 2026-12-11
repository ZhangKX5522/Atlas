// Question: How can I find a particular entry without losing my place?
// Metaphor: a finder tab, index line and pencil margin in a printed gazetteer.
// Temperature: quiet, with one visible selection and a restrained press response.
// Stage: controls stay in the margin; the records and plates carry the geography.
import SwiftUI

/// A pair of mutually exclusive filters with a shared moving selection.
struct JournalSegment: View {
    let title: String
    let options: [String]
    @Binding var selection: Int
    @Namespace private var highlight
    @FocusState private var focused: Int?
    @Environment(\.atlasMotion) private var motion

    var body: some View {
        HStack(spacing: 1) {
            ForEach(options.indices, id: \.self) { index in
                Button {
                    selection = index
                } label: {
                    Text(options[index])
                        .font(.callout.weight(selection == index ? .semibold : .regular))
                        .foregroundStyle(selection == index ? Ink.onSolid : Ink.text)
                        .padding(.horizontal, 12).frame(minHeight: 27)
                        .background {
                            if selection == index {
                                Capsule().fill(Ink.solid).matchedGeometryEffect(id: "selected", in: highlight)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: index)
                .onKeyPress(.leftArrow) { moveFocus(from: index, by: -1) }
                .onKeyPress(.rightArrow) { moveFocus(from: index, by: 1) }
                .accessibilityAddTraits(selection == index ? [.isSelected] : [])
            }
        }
        .padding(3).atlasGlass(radius: 18)
        .animation(motion.response, value: selection)
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }

    private func moveFocus(from index: Int, by direction: Int) -> KeyPress.Result {
        let next = index + direction
        guard options.indices.contains(next) else { return .ignored }
        selection = next
        focused = next
        return .handled
    }
}

struct JournalSearchField: View {
    let placeholder: String
    @Binding var query: String
    @FocusState private var focused: Bool
    @Environment(\.atlasMotion) private var motion

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(focused ? Ink.accent : Ink.muted)
            TextField(placeholder, text: $query)
                .textFieldStyle(.plain).focused($focused).accessibilityLabel(placeholder)
            if !query.isEmpty {
                Button {
                    query = ""
                    focused = true
                } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted) }
                .buttonStyle(.plain).help("清除筛选").accessibilityLabel("清除筛选")
                .transition(motion.transition)
            }
        }
        .font(.callout).padding(.horizontal, 10).frame(minHeight: 33)
        .background(Ink.sidebar.opacity(0.65), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(focused ? Ink.accent : Ink.rule, lineWidth: focused ? 1.3 : 0.7))
        .animation(motion.response, value: focused).animation(motion.response, value: query.isEmpty)
    }
}

struct JournalRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Face(label: configuration.label, pressed: configuration.isPressed)
    }

    private struct Face: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        @State private var hovering = false
        @Environment(\.atlasMotion) private var motion

        var body: some View {
            label
                .padding(.horizontal, 9)
                .background {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Ink.selected.opacity(pressed ? 0.80 : hovering ? 0.48 : 0))
                }
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(motion.response, value: hovering)
                .animation(motion.response, value: pressed)
        }
    }
}
