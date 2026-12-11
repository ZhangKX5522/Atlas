import UIKit

/// The annotation belongs to the page. Camera movement only changes the layers underneath it.
@MainActor
final class PhoneMapWashView: UIView {
    private var note: CGRect?
    private var ink = PhoneChartInk(paper: false)
    private var strong = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        contentMode = .redraw
    }

    required init?(coder: NSCoder) { nil }

    func update(note: CGRect?, within canvas: CGRect, ink: PhoneChartInk, strong: Bool) {
        guard let note, !note.isEmpty, note.intersects(canvas) else {
            isHidden = true
            return
        }
        isHidden = false
        let coverage = note.insetBy(dx: -note.width * 0.6 - 96, dy: -note.height * 0.5 - 78).intersection(canvas).integral
        let local = note.offsetBy(dx: -coverage.minX, dy: -coverage.minY)
        guard self.note != local || self.ink.paper != ink.paper || self.strong != strong || frame != coverage else { return }
        frame = coverage
        self.note = local
        self.ink = ink
        self.strong = strong
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard let note, let ctx = UIGraphicsGetCurrentContext() else { return }
        PhoneChartArtwork.annotationWash(in: ctx, bounds: bounds, note: note, ink: ink, strong: strong)
    }
}
