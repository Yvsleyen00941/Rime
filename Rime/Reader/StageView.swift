import AppKit
import QuartzCore

/// Lays out the window: frost across the whole screen, the pages inside the insets, each PDF's controls
/// at the bottom beneath it. With two PDFs, each gets half of the reading area.
final class StageView: NSView {
    let frost = FrostView()
    /// Holds the panes; masked so pages fade softly where they meet the notch, menu bar or Dock.
    let content = NSView()
    private(set) var panes: [ReaderPane] = []
    private var placements: [ObjectIdentifier: (centerX: NSLayoutConstraint, bottom: NSLayoutConstraint)] = [:]
    private let fade = CAGradientLayer()
    /// While panes glide to new places, layout leaves their frames to the animation.
    private var gliding = false

    var insets = NSEdgeInsetsZero {
        didSet {
            for placement in placements.values { placement.bottom.constant = -(insets.bottom + 16) }
            needsLayout = true
        }
    }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        content.wantsLayer = true
        addSubview(frost)
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Panes

    /// Adds a pane on the right, already in its final place; the panes before it move when `arrange` is called.
    func add(_ pane: ReaderPane) {
        panes.append(pane)
        pane.view.frame = paneFrames().last ?? content.bounds
        content.addSubview(pane.view)
        pane.controls.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pane.controls)
        let placement = (
            centerX: pane.controls.centerXAnchor.constraint(equalTo: leadingAnchor, constant: controlsCenter(for: pane.view.frame)),
            bottom: pane.controls.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -(insets.bottom + 16))
        )
        NSLayoutConstraint.activate([placement.centerX, placement.bottom])
        placements[ObjectIdentifier(pane)] = placement
    }

    func remove(_ pane: ReaderPane) {
        panes.removeAll { $0 === pane }
        pane.view.removeFromSuperview()
        pane.controls.removeFromSuperview()
        placements[ObjectIdentifier(pane)] = nil
    }

    /// The size each pane will have once arranged.
    func size(of pane: ReaderPane) -> NSSize {
        guard let index = panes.firstIndex(where: { $0 === pane }) else { return pane.view.frame.size }
        return paneFrames()[index].size
    }

    /// The pane for a point in this view's coordinates: whichever half of the screen it's in.
    func pane(at point: NSPoint) -> ReaderPane? {
        let x = point.x - content.frame.minX
        return panes.first { x < $0.view.frame.maxX } ?? panes.last
    }

    /// Moves the panes and their controls to their places, gliding there when animated.
    func arrange(animated: Bool, completion: @escaping @MainActor () -> Void = {}) {
        guard animated else {
            needsLayout = true
            layoutSubtreeIfNeeded()
            completion()
            return
        }
        gliding = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.45
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
            for (pane, frame) in zip(panes, paneFrames()) {
                pane.view.animator().frame = frame
                placements[ObjectIdentifier(pane)]?.centerX.animator().constant = controlsCenter(for: frame)
            }
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.gliding = false
                self.needsLayout = true
                completion()
            }
        })
    }

    /// The reading area shared out in equal columns, in the content view's coordinates.
    private func paneFrames() -> [NSRect] {
        let area = contentFrame.size
        let count = CGFloat(max(panes.count, 1))
        return panes.indices.map { index in
            let left = (area.width * CGFloat(index) / count).rounded()
            let right = (area.width * CGFloat(index + 1) / count).rounded()
            return NSRect(x: left, y: 0, width: right - left, height: area.height)
        }
    }

    private func controlsCenter(for paneFrame: NSRect) -> CGFloat {
        contentFrame.minX + paneFrame.midX
    }

    private var contentFrame: NSRect {
        NSRect(
            x: insets.left, y: insets.bottom,
            width: bounds.width - insets.left - insets.right,
            height: bounds.height - insets.top - insets.bottom
        )
    }

    // MARK: Layout

    override func layout() {
        frost.frame = bounds
        content.frame = contentFrame
        if !gliding {
            for (pane, frame) in zip(panes, paneFrames()) {
                pane.view.frame = frame
                placements[ObjectIdentifier(pane)]?.centerX.constant = controlsCenter(for: frame)
            }
        }
        super.layout()
        updateFade()
    }

    private func updateFade() {
        guard insets.top > 0 || insets.bottom > 0 else {
            content.layer?.mask = nil
            return
        }
        let edge = 22 / max(content.bounds.height, 1)
        let clear = NSColor.clear.cgColor, opaque = NSColor.black.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = content.bounds
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        fade.colors = [insets.bottom > 0 ? clear : opaque, opaque, opaque, insets.top > 0 ? clear : opaque]
        fade.locations = [0, NSNumber(value: insets.bottom > 0 ? edge : 0), NSNumber(value: insets.top > 0 ? 1 - edge : 1), 1]
        content.layer?.mask = fade
        CATransaction.commit()
    }
}
