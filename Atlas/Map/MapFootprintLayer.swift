#if os(iOS)
import UIKit
typealias PhoneFootprintLayer = MapFootprintLayer
#else
import AppKit
#endif

/// Paths and accessibility hatching stay attached to the map between camera samples.
/// The extra border lets small pans move a single parent layer without rebuilding any paths.
@MainActor
final class MapFootprintLayer: CALayer {
    private struct Entry {
        let id: String
        let shape: CAShapeLayer
    }

    private var entries: [Entry] = []
    private var coverage = CGRect.null
    private var coverageScale: CGFloat = 0
    private var lastScale: CGFloat = 0
    private var displayScale: CGFloat = 0
    private var revision: Int?
    private var showingFinePaths = false
    private var paper = false
    private var hatched = false
    private var fading = false

    func update(view: MapViewport, plate: MapPlate, features: [MapPlate.Feature], revision: Int,
                ink: MapInks, selection: Bool, hatch: Bool, opacity: [String: Double], displayScale: CGFloat) {
        let scale = view.scale
        let extent = view.extent
        let fine = scale > 10
        let rebuild = self.revision != revision || self.paper != ink.paper || self.hatched != hatch ||
            fine != showingFinePaths || !coverage.contains(extent) || self.displayScale != displayScale ||
            scale < coverageScale * 0.8 || scale > coverageScale * 1.25

        if rebuild {
            coverage = extent.insetBy(dx: -extent.width * 0.4, dy: -extent.height * 0.4)
            coverageScale = scale
            self.displayScale = displayScale
            self.revision = revision
            showingFinePaths = fine
            paper = ink.paper
            hatched = hatch
            for entry in entries { entry.shape.removeFromSuperlayer() }
            entries.removeAll(keepingCapacity: true)
            for feature in features {
                let coarse = !fine && !feature.coarseParts.isEmpty
                let parts = coarse ? feature.coarseParts : feature.parts
                let lower = Int(ceil((coverage.minX - 180) / 360))
                let upper = Int(floor((coverage.maxX + 180) / 360))
                guard lower <= upper else { continue }
                for copy in lower...upper {
                    let shift = CGFloat(copy) * 360
                    let clip = coverage.offsetBy(dx: -shift, dy: 0)
                    let path = CGMutablePath()
                    for (i, box) in parts.enumerated() where box.intersects(clip) {
                        path.addPath(plate.shape(of: feature, part: i, coarse: coarse))
                    }
                    guard !path.isEmpty else { continue }
                    let box = path.boundingBoxOfPath.insetBy(dx: -2 / scale, dy: -2 / scale).intersection(clip)
                    guard !box.isNull, !box.isEmpty else { continue }
                    let shape = CAShapeLayer()
                    shape.anchorPoint = .zero
                    // Keep the backing of a small prefecture sharp, and constrain a large
                    // country's backing to the nearby area even at maximum zoom.
                    shape.bounds = CGRect(x: 0, y: 0, width: box.width * scale, height: box.height * scale)
                    shape.position = CGPoint(x: (box.minX + shift - coverage.minX) * scale,
                                             y: (box.minY - coverage.minY) * scale)
                    shape.contentsScale = displayScale
                    var transform = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                                                      tx: -box.minX * scale, ty: -box.minY * scale)
                    shape.path = path.copy(using: &transform)
                    shape.fillRule = .evenOdd
                    shape.lineJoin = .round
                    shape.masksToBounds = true
                    shape.fillColor = selection ? ink.focus.withAlphaComponent(0.17).cgColor : ink.visit.cgColor
                    shape.strokeColor = selection ? ink.focus.cgColor : ink.visitEdge.cgColor
                    if hatch, let maskPath = shape.path { addHatching(to: shape, path: maskPath) }
                    addSublayer(shape)
                    entries.append(Entry(id: feature.region.id, shape: shape))
                }
            }
        }

        let magnification = scale / coverageScale
        anchorPoint = .zero
        position = view.screen(coverage.origin)
        setAffineTransform(CGAffineTransform(scaleX: magnification, y: magnification))
        if rebuild || lastScale != scale {
            for entry in entries { entry.shape.lineWidth = (selection ? 1.9 : 0.9) / magnification }
            lastScale = scale
        }
        if rebuild || fading || !opacity.isEmpty {
            for entry in entries { entry.shape.opacity = Float(opacity[entry.id] ?? 1) }
        }
        fading = !opacity.isEmpty
    }

    private func addHatching(to shape: CAShapeLayer, path: CGPath) {
        let box = shape.bounds
        let stripes = CAShapeLayer()
        stripes.frame = box
        stripes.contentsScale = displayScale
        let hatch = CGMutablePath()
        let spacing: CGFloat = 7
        for x in stride(from: floor((box.minX - box.height) / spacing) * spacing, through: box.maxX, by: spacing) {
            hatch.move(to: CGPoint(x: x, y: box.maxY))
            hatch.addLine(to: CGPoint(x: x + box.height, y: box.minY))
        }
        stripes.path = hatch
        stripes.lineWidth = 0.8
        stripes.strokeColor = CGColor(gray: 0, alpha: 0.46)
        stripes.fillColor = nil
        let mask = CAShapeLayer()
        mask.frame = box
        mask.contentsScale = displayScale
        mask.path = path
        mask.fillRule = .evenOdd
        stripes.mask = mask
        shape.addSublayer(stripes)
    }
}
