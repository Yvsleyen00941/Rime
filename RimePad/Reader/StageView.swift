import UIKit
import SwiftUI
import QuartzCore

/// Lays out the reader: frost across the whole window, the pages inside the insets, the controls at the bottom.
final class StageView: UIView {
    let frost = FrostView()
    /// Holds the PDF view; masked so pages fade softly where they meet the status bar or Home indicator.
    let content = UIView()
    let controls: ControlsStrip
    private let fade = CAGradientLayer()

    var insets: UIEdgeInsets = .zero {
        didSet { if insets != oldValue { setNeedsLayout() } }
    }

    init(pdfView: UIView, controls: ControlsStrip) {
        self.controls = controls
        super.init(frame: .zero)
        backgroundColor = .clear
        addSubview(frost)
        addSubview(content)
        addSubview(controls)
        pdfView.frame = content.bounds
        pdfView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        content.addSubview(pdfView)

        controls.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor, constant: 8),
            controls.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -8),
            controls.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -2),
            controls.heightAnchor.constraint(equalToConstant: 80),
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        frost.frame = bounds
        content.frame = bounds.inset(by: insets)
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

/// A strip along the bottom that holds the SwiftUI capsule. It's as wide as the window so the capsule can
/// pick the layout that fits, but touches beside the capsule fall through to the page.
final class ControlsStrip: UIView {
    let host: UIHostingController<ControlCapsule>
    private let reader: ReaderModel
    var onTouch: () -> Void = {}

    init(reader: ReaderModel) {
        self.reader = reader
        host = UIHostingController(rootView: ControlCapsule(reader: reader))
        super.init(frame: .zero)
        host.view.backgroundColor = .clear
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// The export button is always the capsule's last, so share sheets can point at it.
    var exportButtonRect: CGRect {
        let capsule = reader.capsuleFrame
        guard !capsule.isEmpty else { return CGRect(x: bounds.midX, y: bounds.maxY - 30, width: 1, height: 1) }
        return CGRect(x: capsule.maxX - 48, y: capsule.minY, width: 40, height: capsule.height)
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard reader.capsuleFrame.insetBy(dx: -4, dy: -4).contains(point), let hit = super.hitTest(point, with: event) else { return nil }
        onTouch()
        return hit
    }
}
