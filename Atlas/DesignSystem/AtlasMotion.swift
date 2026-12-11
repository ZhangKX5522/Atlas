// What changed, and where did it go? Movement traces the new location or state.
// A page settling and a marker being placed supply the spring timing.
// The atlas stays calm. Glass belongs over the map; paper carries sustained reading.
import SwiftUI

struct AtlasMotion: Sendable {
    var reduced = false

    var response: Animation? { reduced ? nil : .spring(duration: 0.18, bounce: 0.02) }
    var reveal: Animation? { reduced ? nil : .spring(duration: 0.26, bounce: 0) }
    var navigation: Animation? { reduced ? nil : .spring(duration: 0.36, bounce: 0) }

    var transition: AnyTransition {
        reduced ? .opacity : .opacity.combined(with: .offset(y: 6))
    }
}

private struct AtlasMotionKey: EnvironmentKey {
    static let defaultValue = AtlasMotion()
}

extension EnvironmentValues {
    var atlasMotion: AtlasMotion {
        get { self[AtlasMotionKey.self] }
        set { self[AtlasMotionKey.self] = newValue }
    }
}

/// Use on floating controls so the chart and journal stay on their own reading surface.
private struct AtlasGlassSurface: ViewModifier {
    let radius: CGFloat
    let tint: Color?
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.atlasMotion) private var motion

    @ViewBuilder func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if reduceTransparency {
            content
                .background(Ink.paper, in: shape)
                .backgroundStyle(Ink.paper)
                .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.48 : 0.26), lineWidth: 1).allowsHitTesting(false))
        } else if #available(macOS 26.0, *) {
            let glass = tint.map { Glass.regular.tint($0) } ?? Glass.regular
            content
                .glassEffect(glass.interactive(interactive && !motion.reduced), in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(Color.primary.opacity(0.55), lineWidth: 1).allowsHitTesting(false)
                    }
                }
        } else {
            content
                .background(.regularMaterial, in: shape)
                .background { shape.fill(tint ?? .clear) }
                .overlay(shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.48 : 0.16), lineWidth: 1).allowsHitTesting(false))
                .shadow(color: .black.opacity(0.07), radius: 6, y: 2)
        }
    }
}

extension View {
    func atlasGlass(radius: CGFloat = 16, tint: Color? = nil, interactive: Bool = false) -> some View {
        modifier(AtlasGlassSurface(radius: radius, tint: tint, interactive: interactive))
    }

    @ViewBuilder func atlasGlassGroup(spacing: CGFloat = 8) -> some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { self }
        } else {
            self
        }
    }
}
