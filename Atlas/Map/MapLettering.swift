import AppKit

/// Collision space for geographic lettering. All measurements are flipped window points, never map coordinates.
struct MapLettering {
    private let bounds: CGRect
    let surfaces: [CGRect]
    let textScale: CGFloat
    private var occupied: [CGRect]
    private var destinationNames: [String: [CGPoint]] = [:]

    init(size: CGSize, surfaces: [CGRect], textScale: CGFloat = 1) {
        self.textScale = max(1, textScale)
        bounds = CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 6)
        // Drop the per-button measurements inside a tool or a sheet; only its outside edge matters.
        let visible = surfaces.filter { !$0.isEmpty && !$0.isNull }
        var outside: [CGRect] = []
        for box in visible where !outside.contains(where: { $0.contains(box) }) {
            outside.removeAll { box.contains($0) }
            outside.append(box)
        }
        self.surfaces = outside.map { $0.insetBy(dx: -4, dy: -4) }
        occupied = self.surfaces
    }

    mutating func reserve(_ size: CGSize, centers: [CGPoint], padding: CGFloat = 2) -> CGRect? {
        for center in centers {
            let rect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                              width: size.width, height: size.height)
            let margin = rect.insetBy(dx: -padding, dy: -padding)
            if bounds.contains(rect) && !occupied.contains(where: { $0.intersects(margin) }) {
                occupied.append(margin)
                return rect
            }
        }
        return nil
    }

    mutating func reserveDestination(_ name: String, at point: CGPoint, size: CGSize, centers: [CGPoint]) -> CGRect? {
        if destinationNames[name, default: []].contains(where: { hypot($0.x - point.x, $0.y - point.y) < 42 }) { return nil }
        guard let box = reserve(size, centers: centers) else { return nil }
        destinationNames[name, default: []].append(point)
        return box
    }

    /// Repeated even-odd clips subtract the *union* of intersecting HUD rectangles.
    func clipGrid(in context: CGContext, chart: CGRect) {
        for surface in surfaces where surface.intersects(chart) {
            context.addRect(chart)
            context.addRect(surface.intersection(chart))
            context.clip(using: .evenOdd)
        }
    }
}
