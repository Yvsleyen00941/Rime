import UIKit
import SwiftUI
import QuartzCore

/// Lays out the reader: frost across the whole window, the pages inside the insets, each PDF's controls at the
/// bottom beneath it. With two PDFs, each gets half of the reading area.
final class StageView: UIView {
    let frost = FrostView()
    /// Holds the panes; masked so pages fade softly where they meet the status bar or Home indicator.
    let content = UIView()
    private(set) var panes: [ReaderPane] = []
    private let fade = CAGradientLayer()
    /// The PDF that's being touched.
    var onTouch: (ReaderPane) -> Void = { _ in }

    var insets: UIEdgeInsets = .zero {
        didSet { if insets != oldValue { setNeedsLayout() } }
    }

    init() {
        super.init(frame: .zero)
        backgroundColor = .clear
        addSubview(frost)
        addSubview(content)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Panes

    func add(_ pane: ReaderPane, at index: Int? = nil) {
        panes.insert(pane, at: index ?? panes.count)
        content.addSubview(pane.view)
        addSubview(pane.controls)
        pane.controls.attach(to: self)
        setNeedsLayout()
    }

    func remove(_ pane: ReaderPane) {
        panes.removeAll { $0 === pane }
        setNeedsLayout()
    }

    /// Whichever half of the window a point is in.
    func pane(at point: CGPoint) -> ReaderPane? {
        let x = point.x - content.frame.minX
        return panes.first { x < $0.view.frame.maxX } ?? panes.last
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if event?.type == .touches, let pane = pane(at: point) { onTouch(pane) }
        return hit
    }

    /// The reading area shared out in equal columns, in the content view's coordinates.
    private func paneFrames() -> [CGRect] {
        let count = CGFloat(max(panes.count, 1))
        return panes.indices.map { index in
            let left = (content.bounds.width * CGFloat(index) / count).rounded()
            let right = (content.bounds.width * CGFloat(index + 1) / count).rounded()
            return CGRect(x: left, y: 0, width: right - left, height: content.bounds.height)
        }
    }

    // MARK: Layout

    override func layoutSubviews() {
        frost.frame = bounds
        content.frame = bounds.inset(by: insets)
        for (pane, frame) in zip(panes, paneFrames()) {
            // By bounds and center, which also hold while a pane is gliding to its place.
            pane.view.bounds.size = frame.size
            pane.view.center = CGPoint(x: frame.midX, y: frame.midY)
            pane.controls.place(under: convert(frame, from: content))
        }
        super.layoutSubviews()
        for pane in panes {
            // Answers stop a little above the capsule, or above the keyboard with the capsule on it.
            let capsuleTop = pane.controls.frame.maxY - ControlsStrip.gap - ControlsStrip.capsuleHeight
            pane.askLayer.floor = (capsuleTop - content.frame.minY - 14).rounded()
        }
        updateFade()
    }

    private func updateFade() {
        guard insets.top > 0 || insets.bottom > 0 else {
            content.layer.mask = nil
            return
        }
        let edge = 22 / max(content.bounds.height, 1)
        let clear = UIColor.clear.cgColor, opaque = UIColor.black.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = content.bounds
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        fade.colors = [insets.top > 0 ? clear : opaque, opaque, opaque, insets.bottom > 0 ? clear : opaque]
        fade.locations = [0, NSNumber(value: insets.top > 0 ? edge : 0), NSNumber(value: insets.bottom > 0 ? 1 - edge : 1), 1]
        content.layer.mask = fade
        CATransaction.commit()
    }
}

/// A strip along the bottom of a PDF that holds its SwiftUI capsule. It's as wide as the PDF's part of the window,
/// so the capsule can pick the layout that fits, but touches beside the capsule fall through to the page.
final class ControlsStrip: UIView {
    static let capsuleHeight: CGFloat = 52
    /// Between the capsule and the bottom of the strip.
    static let gap: CGFloat = 12

    let host: UIHostingController<ControlCapsule>
    private let reader: ReaderModel
    var onTouch: () -> Void = {}
    private var leading: NSLayoutConstraint?
    private var width: NSLayoutConstraint?
    private var aboveKeyboard: NSLayoutConstraint?

    /// Whether the capsule makes way for the keyboard. Only while a question is typed in it.
    var risesWithKeyboard = false {
        didSet {
            guard risesWithKeyboard != oldValue, let aboveKeyboard else { return }
            aboveKeyboard.isActive = risesWithKeyboard
            superview?.setNeedsLayout()
        }
    }

    init(reader: ReaderModel, asker: Asker) {
        self.reader = reader
        host = UIHostingController(rootView: ControlCapsule(reader: reader, asker: asker))
        super.init(frame: .zero)
        host.safeAreaRegions = []   // the strip itself is put clear of the Home indicator and the keyboard
        host.view.backgroundColor = .clear
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    fileprivate func attach(to stage: StageView) {
        translatesAutoresizingMaskIntoConstraints = false
        let leading = leadingAnchor.constraint(equalTo: stage.leadingAnchor)
        let width = widthAnchor.constraint(equalToConstant: 0)
        let bottom = bottomAnchor.constraint(equalTo: stage.safeAreaLayoutGuide.bottomAnchor, constant: -2)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([leading, width, bottom, heightAnchor.constraint(equalToConstant: 160)])
        aboveKeyboard = bottomAnchor.constraint(lessThanOrEqualTo: stage.keyboardLayoutGuide.topAnchor)
        aboveKeyboard?.isActive = risesWithKeyboard
        self.leading = leading
        self.width = width
    }

    fileprivate func place(under frame: CGRect) {
        leading?.constant = frame.minX + 8
        width?.constant = max(frame.width - 16, 0)
    }

    /// Where the export button is, so share sheets can point at it.
    var exportButtonRect: CGRect {
        reader.exportFrame.isEmpty ? CGRect(x: bounds.midX, y: bounds.maxY - 30, width: 1, height: 1) : reader.exportFrame
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard reader.capsuleFrame.insetBy(dx: -4, dy: -4).contains(point), let hit = super.hitTest(point, with: event) else { return nil }
        onTouch()
        return hit
    }
}
