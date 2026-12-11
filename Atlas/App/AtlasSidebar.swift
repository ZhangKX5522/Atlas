// Where do I go next? The current section has a persistent index tab.
// A cloth-bound atlas suggests the dark binding, separate from its paper leaves.
// Keep the binding quiet. The chart or open journal occupies the adjacent stage.
import SwiftUI

struct AtlasSidebar: View {
    @ObservedObject var state: AtlasState
    let visitCount: Int
    let justSaved: Bool
    let width: CGFloat
    @Environment(\.atlasMotion) private var motion
    @Namespace private var selection
    @State private var hovered: AtlasSection?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    CompassMark(ink: Ink.bindingText, needle: Ink.bindingGold)
                        .frame(width: 31, height: 38)
                    Text(verbatim: "Atlas")
                        .font(.system(size: 42, weight: .regular, design: .serif)).tracking(-2.4)
                        .accessibilityHidden(true)
                }
                Text("个人旅行图集").font(.caption.weight(.medium)).tracking(1.8)
                    .foregroundStyle(Ink.bindingMuted)
            }.padding(.leading, 22).padding(.top, 46).padding(.bottom, 28)
                .accessibilityElement(children: .ignore).accessibilityLabel("Atlas 个人旅行图集")

            VStack(spacing: 4) {
                ForEach(AtlasSection.allCases) { item in
                    let selected = state.section == item
                    Button { state.selectSection(item) } label: {
                        HStack(spacing: 11) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 15, weight: selected ? .semibold : .regular))
                                .frame(width: 21)
                            Text(item.title).font(.body.weight(selected ? .semibold : .regular))
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 38)
                        .foregroundStyle(selected ? Ink.bindingText : Ink.bindingMuted)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 8).fill(Ink.bindingSelection)
                                    .matchedGeometryEffect(id: "current-section", in: selection)
                            } else if hovered == item {
                                RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.065))
                            }
                        }
                        .overlay(alignment: .leading) {
                            if selected {
                                Capsule().fill(Ink.bindingGold).frame(width: 2, height: 17)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hovered = item } else if hovered == item { hovered = nil }
                    }
                    .accessibilityIdentifier("nav.\(item.rawValue)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(.horizontal, 11)
                .animation(motion.navigation, value: state.section)
                .animation(motion.response, value: hovered)
            Spacer(minLength: 10)
            Rectangle().fill(Ink.bindingMuted.opacity(0.23)).frame(height: 1).padding(.horizontal, 19)
                .accessibilityHidden(true)
            HStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 4) {
                        if justSaved {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(Ink.bindingGold).accessibilityHidden(true)
                        }
                        Text(justSaved ? "已保存到本机" : "本地资料库")
                    }.font(.subheadline.weight(.medium))
                        .animation(motion.response, value: justSaved)
                    Text("\(visitCount) 条到访记录").font(.caption.monospacedDigit()).foregroundStyle(Ink.bindingMuted)
                        .contentTransition(motion.reduced ? .identity : .numericText(value: Double(visitCount)))
                        .animation(motion.reveal, value: visitCount)
                }.accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button { state.sheet = .settings } label: {
                    Image(systemName: "gearshape").frame(width: 30, height: 32).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(Ink.bindingMuted)
                    .help("Atlas 设置").accessibilityLabel("Atlas 设置").accessibilityIdentifier("settings.open")
            }.padding(.horizontal, 19).padding(.vertical, 18)
        }
        .foregroundStyle(Ink.bindingText).frame(width: width).frame(maxHeight: .infinity)
        .background(Ink.binding)
        .overlay(alignment: .trailing) { Rectangle().fill(.black.opacity(0.18)).frame(width: 1).allowsHitTesting(false) }
    }
}
