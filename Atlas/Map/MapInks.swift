#if os(iOS)
import UIKit
typealias PhoneChartInk = MapInks
#else
import AppKit
#endif

/// The same two chart palettes drive interactive layers, exported maps and offline plates.
@MainActor
struct MapInks {
    #if os(iOS)
    typealias NativeColor = UIColor
    #else
    typealias NativeColor = NSColor
    #endif

    let paper: Bool
    let ocean, land, border, visited, visitEdge, selected: NativeColor
    let latitude, text, oceanText, landText, visitedText: NativeColor

    private static func color(red: CGFloat, green: CGFloat, blue: CGFloat) -> NativeColor {
        #if os(iOS)
        UIColor(red: red, green: green, blue: blue, alpha: 1)
        #else
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1)
        #endif
    }

    private static func color(_ rgb: UInt32) -> NativeColor {
        color(red: CGFloat((rgb >> 16) & 255) / 255,
              green: CGFloat((rgb >> 8) & 255) / 255,
              blue: CGFloat(rgb & 255) / 255)
    }

    init(paper: Bool) {
        self.paper = paper
        func ink(_ night: UInt32, _ day: UInt32) -> NativeColor {
            Self.color(paper ? day : night)
        }
        ocean = ink(0x1b3442, 0xd7e1df)
        land = ink(0x6e8790, 0xf0ead7)
        border = ink(0x344e59, 0xabaa98)
        visited = ink(0xd7ab68, 0xb0763d)
        visitEdge = ink(0xf5d59c, 0x674422)
        selected = ink(0xffecc5, 0x53421b)
        latitude = ink(0x80a8b6, 0x698788)
        text = ink(0xf2f0e7, 0x253a3b)
        oceanText = ink(0xbbd2d6, 0x3c5d66)
        landText = ink(0x071c22, 0x444c40)
        visitedText = ink(0x19130e, 0x19130e)
    }

    func routeColor(id: String) -> NativeColor {
        let tones: [UInt32] = paper ? [0x823b2c, 0x245f59, 0x695075, 0x765325] : [0xffce87, 0xb3e6df, 0xe5c3db, 0xf6b6a3]
        let hash = id.utf8.reduce(UInt32(2166136261)) { ($0 ^ UInt32($1)) &* 16777619 }
        let rgb = tones[Int(hash % UInt32(tones.count))]
        return Self.color(rgb)
    }

    var sea: NativeColor { ocean }
    var visit: NativeColor { visited }
    var focus: NativeColor { selected }
    var landLabel: NativeColor { landText }
    var seaLabel: NativeColor { oceanText }
    func route(_ id: String) -> NativeColor { routeColor(id: id) }

    /// The translucent wash follows the lettering, keeping nearby relief visible.
    func annotationWash(in ctx: CGContext, bounds: CGRect, note: CGRect, strong: Bool) {
        guard !note.isEmpty, note.intersects(bounds) else { return }
        let shade = paper ? Self.color(red: 0.978, green: 0.963, blue: 0.915)
                          : Self.color(red: 0.048, green: 0.106, blue: 0.146)
        let colors = [shade.withAlphaComponent(strong ? 0.97 : 0.89).cgColor,
                      shade.withAlphaComponent(strong ? 0.95 : 0.83).cgColor,
                      shade.withAlphaComponent(strong ? 0.50 : 0.41).cgColor,
                      shade.withAlphaComponent(0).cgColor]
        let rx = note.width + 94, ry = note.height + 72
        // Keep the farthest glyph inside the readable part of the wash, including at accessibility sizes.
        let corner = hypot(0.55 * note.width / rx, (0.5 * note.height + 3) / ry)
        let shoulder = max(0.48, min(0.77, corner + 0.015))
        let stops: [CGFloat] = [0, shoulder, shoulder + (1 - shoulder) * 0.48, 1]
        guard let wash = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                    colors: colors as CFArray, locations: stops) else { return }
        ctx.saveGState()
        ctx.translateBy(x: note.midX - note.width * 0.05, y: note.midY + 3)
        ctx.scaleBy(x: rx, y: ry)
        ctx.drawRadialGradient(wash, startCenter: .zero, startRadius: 0,
                              endCenter: .zero, endRadius: 1, options: [])
        ctx.restoreGState()
    }
}
