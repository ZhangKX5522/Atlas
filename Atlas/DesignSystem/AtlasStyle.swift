// Which information needs attention? Hierarchy comes from type, ink and action weight.
// The visual vocabulary is a field atlas: warm leaves, dark binding, a brass compass.
// The reading surface is calm; places, dates and routes carry the narrative.
import AppKit
import SwiftUI

enum Ink {
    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        func color(_ hex: UInt32) -> NSColor {
            NSColor(
                srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        let lightColor = color(light)
        let darkColor = color(dark)
        return Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkColor : lightColor
            })
    }
    static let binding = adaptive(0x233B36, 0x172924)
    static let bindingText = adaptive(0xF5F1E4, 0xEEEFE1)
    static let bindingMuted = adaptive(0xBFCEC2, 0xB6C8BB)
    static let bindingGold = adaptive(0xE3BC7B, 0xD7B47C)
    static let bindingSelection = adaptive(0x3D574E, 0x314A40)
    static let paper = adaptive(0xFAF9F5, 0x20272A)
    static let sidebar = adaptive(0xF1F0EA, 0x1B2124)
    static let text = adaptive(0x202D31, 0xE8EBDF)
    static let muted = adaptive(0x586760, 0xB1BDB6)
    static let faint = adaptive(0x596761, 0xA8B8B1)
    static let rule = adaptive(0xD9DCD1, 0x404A48)
    static let selected = adaptive(0xDEE5DF, 0x334440)
    static let ocean = adaptive(0xABC7C7, 0x1A333F)
    static let journalLand = adaptive(0xF7F0DB, 0x597375)
    static let accent = adaptive(0x2F544F, 0xAACDBB)
    static let gold = adaptive(0x805D30, 0xD4B375)
    static let solid = adaptive(0x294943, 0xB8D5C4)
    static let onSolid = adaptive(0xFFFFFF, 0x183329)
}

struct CompassMark: View {
    var ink = Ink.accent
    var needle = Ink.gold
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 40
            context.scaleBy(x: scale, y: scale)
            func p(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x, y: y) }
            context.stroke(
                Path(ellipseIn: CGRect(x: 4, y: 4, width: 32, height: 32)), with: .color(ink),
                lineWidth: 1)
            for i in 0..<8 {
                let a = Double(i) * Double.pi / 4
                var tick = Path()
                tick.move(to: p(20 + 18 * cos(a), 20 + 18 * sin(a)))
                tick.addLine(to: p(20 + 14 * cos(a), 20 + 14 * sin(a)))
                context.stroke(tick, with: .color(ink), lineWidth: 1)
            }
            var pointer = Path()
            pointer.move(to: p(28, 7))
            pointer.addLine(to: p(23, 22))
            pointer.addLine(to: p(17, 18))
            pointer.closeSubpath()
            context.fill(pointer, with: .color(needle))
            var tail = Path()
            tail.move(to: p(12, 33))
            tail.addLine(to: p(23, 22))
            tail.addLine(to: p(17, 18))
            tail.closeSubpath()
            context.fill(tail, with: .color(ink))
        }.accessibilityHidden(true).allowsHitTesting(false)
    }
}

struct AtlasAction: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        Face(label: configuration.label, pressed: configuration.isPressed, prominent: prominent)
    }

    private struct Face: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let prominent: Bool
        @State private var hovering = false
        @Environment(\.atlasMotion) private var motion
        @Environment(\.isEnabled) private var enabled
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            let capsule = Capsule(style: .continuous)
            label
                .font(.body.weight(.medium))
                .padding(.horizontal, 14).frame(minHeight: 34)
                .foregroundStyle(prominent ? Ink.onSolid : Ink.text)
                .background {
                    capsule.fill(prominent ? Ink.solid : (hovering ? Ink.selected : Ink.paper))
                    if prominent {
                        capsule.fill(Color.white.opacity(pressed ? 0.0 : (hovering ? 0.11 : 0.025)))
                    }
                }
                .overlay {
                    capsule.strokeBorder(prominent ? Ink.onSolid.opacity(0.18) : (contrast == .increased ? Ink.muted : Ink.rule), lineWidth: 1)
                        .allowsHitTesting(false)
                }
                .contentShape(capsule)
                
                .scaleEffect(pressed && !motion.reduced ? 0.978 : 1)
                .opacity(enabled ? (pressed ? 0.88 : 1) : 0.54)
                .onHover { hovering = $0 }
                .animation(motion.response, value: hovering)
                .animation(motion.response, value: pressed)
        }
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Ink.rule).frame(height: 1).accessibilityHidden(true) }
}

struct AtlasEmpty: View {
    let symbol: String
    let title: String
    let detail: String
    var action: String?
    var perform: (() -> Void)?
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 32, weight: .light)).foregroundStyle(Ink.accent).accessibilityHidden(true)
            Text(title).font(.custom("Songti SC", size: 27, relativeTo: .title2)).foregroundStyle(Ink.text)
            Text(detail).font(.body).foregroundStyle(Ink.muted)
                .multilineTextAlignment(.center).lineSpacing(4).frame(maxWidth: 340)
            if let action, let perform {
                Button(action, action: perform).buttonStyle(AtlasAction()).padding(.top, 4)
            }
        }.frame(maxWidth: .infinity, minHeight: 218, maxHeight: .infinity)
    }
}
