// Question — What am I writing, and can I safely keep it?
// Metaphor — A field notebook, with a ruled title, a quiet margin, and one signature action.
// Temperature — Warm paper, legible ink and restrained feedback.
// Stage — The native writing sheet floats over the map. Its controls share the page.
import SwiftUI

// Accessibility identifiers also locate real controls in window-local integration tests.
// Measurements are opt-in. No measuring views are installed in the shipping UI.
private struct MeasuresEditorControls: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var measuresEditorControls: Bool {
        get { self[MeasuresEditorControls.self] }
        set { self[MeasuresEditorControls.self] = newValue }
    }
}

private struct EditorControlAnchor: NSViewRepresentable {
    final class Anchor: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func isAccessibilityElement() -> Bool { false }
    }
    let identifier: String
    func makeNSView(context: Context) -> Anchor { Anchor() }
    func updateNSView(_ view: Anchor, context: Context) {
        view.identifier = NSUserInterfaceItemIdentifier("atlas.measure." + identifier)
    }
}

private struct EditorControl: ViewModifier {
    let id: String
    @Environment(\.measuresEditorControls) var measures
    func body(content: Content) -> some View {
        content.accessibilityIdentifier(id)
            .background {
                if measures { EditorControlAnchor(identifier: id).allowsHitTesting(false).accessibilityHidden(true) }
            }
    }
}

extension View {
    func editorControl(_ id: String) -> some View { modifier(EditorControl(id: id)) }

    /// Ideal sheet size leaves room for the content while allowing a compact host to propose less space.
    func journalSheet(width: CGFloat, height: CGFloat) -> some View {
        frame(minWidth: 340, idealWidth: width, maxWidth: width * 1.22,
              minHeight: min(330, height), idealHeight: height, maxHeight: height * 1.18)
    }
}

struct EditorTitle: View {
    let prompt: String
    let label: String
    @Binding var text: String
    let id: String
    var focusOnAppear = false
    @FocusState private var focused: Bool
    @Environment(\.atlasMotion) private var motion

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(.custom("Songti SC", size: 37, relativeTo: .largeTitle))
            .foregroundStyle(Ink.text)
            .focused($focused)
            .padding(.vertical, 4)
            .overlay(alignment: .bottomLeading) {
                Rectangle().fill(focused ? Ink.accent : Ink.rule).frame(height: focused ? 1.2 : 0.6)
            }
            .accessibilityLabel(label).editorControl(id)
            .animation(motion.response, value: focused)
            .onAppear { if focusOnAppear { focused = true } }
    }
}

struct EditorField<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Ink.muted)
            content
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EditorFailure: View {
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.circle").accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.font(.callout).foregroundStyle(.red).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EditorHoverStyle: ButtonStyle {
    var radius: CGFloat = 7
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        HoverLabel(label: configuration.label, pressed: configuration.isPressed, enabled: enabled, radius: radius)
    }

    private struct HoverLabel<Label: View>: View {
        let label: Label
        let pressed: Bool
        let enabled: Bool
        let radius: CGFloat
        @State private var hovered = false
        @Environment(\.atlasMotion) private var motion

        var body: some View {
            label
                .background(
                    RoundedRectangle(cornerRadius: radius)
                        .fill(enabled && (pressed || hovered) ? Ink.accent.opacity(pressed ? 0.13 : 0.08) : .clear)
                )
                .opacity(enabled ? 1 : 0.36)
                .contentShape(RoundedRectangle(cornerRadius: radius))
                .onHover { hovered = $0 }
                .animation(motion.response, value: hovered)
                .animation(motion.response, value: pressed)
        }
    }
}

private struct EditorSurface: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast
    let focused: Bool
    @Environment(\.atlasMotion) private var motion

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(Ink.sidebar.opacity(0.44), in: RoundedRectangle(cornerRadius: 8))
            .overlay(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(focused ? Ink.accent : contrast == .increased ? Ink.muted : Ink.rule,
                                  lineWidth: focused ? 1.4 : 0.8)
                    .allowsHitTesting(false)
            )
            .animation(motion.response, value: focused)
    }
}

extension View {
    func editorSurface(focused: Bool = false) -> some View { modifier(EditorSurface(focused: focused)) }
}

struct EditorLineField: View {
    let title: String
    let prompt: String
    @Binding var text: String
    let id: String
    var focusOnAppear = false
    @FocusState private var focused: Bool

    var body: some View {
        TextField(prompt, text: $text)
            .font(.body).textFieldStyle(.plain).focused($focused)
            .editorSurface(focused: focused)
            .accessibilityLabel(title).editorControl(id)
            .onAppear { if focusOnAppear { focused = true } }
    }
}

struct EditorNote: View {
    let title: String
    let prompt: String
    @Binding var text: String
    let id: String
    let height: CGFloat
    @FocusState private var focused: Bool

    var body: some View {
        TextEditor(text: $text).font(.body).scrollContentBackground(.hidden)
            .focused($focused).frame(height: height)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(prompt).font(.body).foregroundStyle(Ink.faint)
                        .padding(.leading, 5).padding(.top, 2)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .editorSurface(focused: focused)
            .accessibilityLabel(title).editorControl(id)
    }
}

struct EditorFooter<Status: View>: View {
    let primaryTitle: String
    let saveID: String
    var disabled = false
    var busy = false
    let cancel: () -> Void
    let save: () -> Void
    @ViewBuilder var status: Status

    var body: some View {
        HStack(spacing: 9) {
            status
            Spacer()
            Button("取消", action: cancel).buttonStyle(AtlasAction())
                .keyboardShortcut(.cancelAction).disabled(busy)
            Button(primaryTitle, action: save)
                .keyboardShortcut(.defaultAction).buttonStyle(AtlasAction(prominent: true))
                .disabled(disabled || busy).editorControl(saveID)
        }
        .padding(.horizontal, 23).padding(.vertical, 12)
        .background(Ink.sidebar.opacity(0.32))
    }
}
