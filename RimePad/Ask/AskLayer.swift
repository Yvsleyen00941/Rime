import UIKit
import PDFKit
import SwiftUI

/// Lies over one PDF and holds its answers: beside the page when there's room, otherwise on ice that grows
/// over the foot of it. Everything here follows the pages as they scroll and zoom.
final class AskLayer: UIView {
    private let asker: Asker
    private let pdfView: RimePDFView
    private weak var owner: UIViewController?
    private let space = AnswerSpace()
    private let footIce = FootIce()
    private let thread = ThreadLine()
    private var card: UIHostingController<AnswerCard>?
    private var shownThread: AskThread?
    private var cardHeight: CGFloat = 0
    private var marks: [ObjectIdentifier: FlakeMark] = [:]
    private var observers: [NSObjectProtocol] = []
    private var scrollWatch: [NSKeyValueObservation] = []
    private weak var watchedScrollView: UIScrollView?
    /// Once the reader scrolls, an answer that's still growing no longer moves the page.
    private var readerScrolled = false

    /// How far down answers may reach: the capsule, or the keyboard, takes the rest.
    var floor: CGFloat = 0 {
        didSet { if floor != oldValue { place() } }
    }

    #if DEBUG
    var cardFrame: CGRect? { card?.view.frame }
    #endif

    private enum Gap {
        static let page: CGFloat = 32        // between the page and an answer beside it
        static let edge: CGFloat = 20        // between an answer and the edge of the screen
        static let narrowest: CGFloat = 212
        static let widest: CGFloat = 330
        static let fade: CGFloat = 85        // how far the ice over the foot takes to thicken
    }

    init(asker: Asker, pdfView: RimePDFView) {
        self.asker = asker
        self.pdfView = pdfView
        super.init(frame: .zero)
        backgroundColor = .clear
        footIce.isHidden = true
        thread.isHidden = true
        addSubview(footIce)
        addSubview(thread)

        space.heightChanged = { [weak self] height in self?.cardGrew(to: height) }
        asker.didChange = { [weak self] in self?.refresh() }
        let center = NotificationCenter.default
        for name in [Notification.Name.PDFViewScaleChanged, .PDFViewDocumentChanged, .PDFViewDisplayModeChanged] {
            observers.append(center.addObserver(forName: name, object: pdfView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.place() }
            })
        }
        followIce()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// `ground` is the frost behind the pages, which the ice over the foot is a piece of.
    func settle(in owner: UIViewController, over ground: UIView) {
        self.owner = owner
        footIce.ground = ground
    }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        scrollWatch = []
        if let card { dismantle(card) }
        card = nil
    }

    /// Another sky, or Dark Mode: the ice over the foot, the dotted line and the snowflakes change with it.
    private func followIce() {
        withObservationTracking {
            _ = Ice.shared.frost
        } onChange: { [weak self] in
            onMain {
                self?.place()
                self?.followIce()
            }
        }
    }

    // Only the answer and its marks take touches. Everywhere else they go to the PDF.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        watchScrolling()
        place()
    }

    /// PDFKit makes its scroll view when it first has a document, and may replace it later.
    private func watchScrolling() {
        guard let scrollView = pdfView.pageScroller, scrollView !== watchedScrollView else { return }
        watchedScrollView = scrollView
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(dragged(_:)))
        scrollWatch = [
            scrollView.observe(\.contentOffset) { [weak self] _, _ in MainActor.assumeIsolated { self?.place() } },
            scrollView.observe(\.contentSize) { [weak self] _, _ in MainActor.assumeIsolated { self?.place() } },
        ]
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { readerScrolled = true }
    }

    // MARK: What's on screen

    private func refresh() {
        watchScrolling()
        refreshCard()
        refreshMarks()
        place()
    }

    private func refreshCard() {
        guard shownThread !== asker.open else {
            revealAnchor()
            return
        }
        let leaving = card
        card = nil
        shownThread = asker.open
        readerScrolled = false
        if let leaving {
            leaving.view.isUserInteractionEnabled = false
            fade(leaving.view, to: 0) { [weak self] in self?.dismantle(leaving) }
        }

        guard let open = asker.open else {
            thread.isHidden = true
            footIce.melt()
            asker.isAtFoot = false
            pdfView.coveredAtFoot = 0
            return
        }
        measure()
        let card = UIHostingController(rootView: AnswerCard(asker: asker, thread: open, space: space))
        card.sizingOptions = []
        card.safeAreaRegions = []   // it's put exactly where it belongs, also while the keyboard is up
        card.view.backgroundColor = .clear
        cardHeight = 60   // until SwiftUI has laid it out and tells
        card.view.alpha = 0
        owner?.addChild(card)
        addSubview(card.view)
        card.didMove(toParent: owner)
        self.card = card
        place()
        fade(card.view, to: 1)
        revealAnchor()
    }

    private func dismantle(_ card: UIHostingController<AnswerCard>) {
        card.willMove(toParent: nil)
        card.view.removeFromSuperview()
        card.removeFromParent()
    }

    private func cardGrew(to height: CGFloat) {
        guard let card, height != cardHeight else { return }
        // Not while SwiftUI is still in the middle of laying out.
        onMain { [weak self] in
            guard let self, self.card === card else { return }
            self.cardHeight = height.rounded(.up)
            self.place()
            self.revealAnchor()
        }
    }

    /// Keeps the tinted lines in sight above the ice while an answer opens and grows.
    private func revealAnchor() {
        guard let open = asker.open, open.anchor.lines != nil, !readerScrolled else { return }
        pdfView.reveal(open.anchor)
    }

    /// Answers that aren't open wait in the margin as a snowflake.
    private func refreshMarks() {
        let folded = asker.threads.filter { $0 !== asker.open }
        for (id, mark) in marks where !folded.contains(where: { ObjectIdentifier($0) == id }) {
            mark.removeFromSuperview()
            marks[id] = nil
        }
        for thread in folded where marks[ObjectIdentifier(thread)] == nil {
            let mark = FlakeMark(title: thread.unfolded.title) { [weak self] in self?.asker.show(thread) }
            addSubview(mark)
            marks[ObjectIdentifier(thread)] = mark
        }
    }

    private func fade(_ view: UIView, to alpha: CGFloat, then completion: @escaping () -> Void = {}) {
        UIView.animate(withDuration: 0.3, delay: 0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) {
            view.alpha = alpha
        } completion: { _ in completion() }
    }

    // MARK: Where it goes

    private func sheet(of page: PDFPage) -> CGRect {
        convert(pdfView.convert(page.bounds(for: pdfView.displayBox), from: page), from: pdfView)
    }

    /// Decides between beside the page and over its foot, and how big an answer can be there.
    private func measure() {
        guard let open = asker.open, let page = pdfView.document?.page(at: open.anchor.page) else { return }
        let free = bounds.width - sheet(of: page).maxX - Gap.page - Gap.edge
        let atFoot = free < Gap.narrowest
        if asker.isAtFoot != atFoot { asker.isAtFoot = atFoot }
        let width = atFoot ? min(bounds.width - 56, 600) : min(free, Gap.widest)
        // Besides its text an answer has a row of buttons.
        let maxHeight = atFoot ? max(floor * 0.4, 110) : floor - 90
        if space.width != width.rounded() { space.width = width.rounded() }
        if space.maxHeight != maxHeight.rounded() { space.maxHeight = maxHeight.rounded() }
    }

    private func place() {
        guard bounds.width > 0, floor > 0 else { return }
        measure()
        placeCard()
        placeMarks()
    }

    private func placeCard() {
        guard let card, let open = asker.open, let page = pdfView.document?.page(at: open.anchor.page),
              let anchor = pdfView.distanceFromTop(open.anchor) else { return }
        let size = CGSize(width: space.width, height: cardHeight)

        if asker.isAtFoot {
            let top = floor - size.height
            card.view.frame = CGRect(x: ((bounds.width - size.width) / 2).rounded(), y: top.rounded(), width: size.width, height: size.height)
            pdfView.coveredAtFoot = bounds.height - top + Gap.fade * 0.6
            thread.isHidden = true
            // Solid a little before the first words, so nothing on the page shines through them.
            let start = top - Gap.fade - 12
            footIce.frame = CGRect(x: 0, y: start, width: bounds.width, height: bounds.height - start)
            footIce.grow(fade: Gap.fade)
            return
        }
        footIce.melt()
        pdfView.coveredAtFoot = 0

        // Level with its line, kept on screen for as long as that line is on screen.
        let sheet = sheet(of: page)
        let natural = anchor - 4
        let highest: CGFloat = 26, lowest = max(floor - size.height, highest)
        let top: CGFloat = if natural < 0 {
            natural + highest
        } else if natural > bounds.height {
            natural - bounds.height + lowest
        } else {
            min(max(natural, highest), lowest)
        }
        card.view.frame = CGRect(x: (sheet.maxX + Gap.page).rounded(), y: top.rounded(), width: size.width, height: size.height)

        let hasLines = open.anchor.lines != nil
        thread.isHidden = !hasLines
        if hasLines {
            thread.frame = bounds
            thread.draw(from: CGPoint(x: textEdge(of: page, in: sheet) + 4, y: anchor + 7),
                        to: CGPoint(x: sheet.maxX + Gap.page - 11, y: top + 11), bend: sheet.maxX)
        }
    }

    /// Where the page's text ends on the right, so the dotted line never runs through words.
    private func textEdge(of page: PDFPage, in sheet: CGRect) -> CGFloat {
        let box = page.bounds(for: pdfView.displayBox)
        guard page.rotation == 0, let text = page.selection(for: box)?.bounds(for: page), text.width > 0 else { return sheet.maxX - 8 }
        let edge = convert(pdfView.convert(text, from: page), from: pdfView).maxX
        return min(edge, sheet.maxX - 8)
    }

    private func placeMarks() {
        // The open answer's dotted line keeps its spot; a snowflake at the same line moves down.
        var taken: [CGFloat] = []
        if !asker.isAtFoot, let open = asker.open, open.anchor.lines != nil, let anchor = pdfView.distanceFromTop(open.anchor) {
            taken.append(anchor + 6 - FlakeMark.size / 2)
        }
        for thread in asker.threads {
            guard let mark = marks[ObjectIdentifier(thread)] else { continue }
            guard let page = pdfView.document?.page(at: thread.anchor.page), let anchor = pdfView.distanceFromTop(thread.anchor) else {
                mark.isHidden = true
                continue
            }
            let sheet = sheet(of: page)
            let size = mark.bounds.size
            var origin = CGPoint(x: min(sheet.maxX - 6, bounds.width - size.width), y: anchor + 6 - size.height / 2)
            while taken.contains(where: { abs($0 - origin.y) < size.height * 0.75 }) { origin.y += size.height * 0.75 }
            taken.append(origin.y)
            mark.tintColor = IceInk.thread
            mark.isHidden = origin.y < -size.height || origin.y > bounds.height - pdfView.coveredAtFoot
            mark.frame.origin = origin
        }
    }
}

/// The dotted line from the page to an answer, ending in a small dot.
private final class ThreadLine: UIView {
    private let line = CAShapeLayer()
    private let dot = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        line.fillColor = nil
        line.lineWidth = 1.2
        line.lineCap = .round
        line.lineDashPattern = [0.01, 4.5]
        layer.addSublayer(line)
        layer.addSublayer(dot)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func draw(from start: CGPoint, to end: CGPoint, bend: CGFloat) {
        let path = CGMutablePath()
        path.move(to: start)
        if abs(start.y - end.y) < 3 {
            path.addLine(to: CGPoint(x: end.x, y: start.y))
        } else {
            // The answer had to move to stay on screen: the line follows it in a soft curve outside the page.
            let bend = min(max(bend, start.x), end.x)
            let middle = (bend + end.x) / 2
            path.addLine(to: CGPoint(x: bend, y: start.y))
            path.addCurve(to: end, control1: CGPoint(x: middle, y: start.y), control2: CGPoint(x: middle, y: end.y))
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.path = path
        let tip = path.currentPoint
        dot.path = CGPath(ellipseIn: CGRect(x: tip.x - 2.5, y: tip.y - 2.5, width: 5, height: 5), transform: nil)
        line.strokeColor = IceInk.thread.cgColor
        dot.fillColor = IceInk.thread.cgColor
        CATransaction.commit()
    }
}

/// Ice over the foot of a page. It's the very same frost as behind the pages, in the same place, so it looks as if
/// the ice itself grew up over the paper.
private final class FootIce: UIView {
    weak var ground: UIView?
    private let frost = CALayer()
    private let haze = CAGradientLayer()
    private let mist = CAGradientLayer()
    private var isGrown = false

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        frost.contentsGravity = .resizeAspectFill
        frost.masksToBounds = true
        layer.addSublayer(frost)
        layer.addSublayer(haze)
        layer.mask = mist
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Words under the ice can't be read, so they can't be touched either.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.contains(point) && point.y > 60
    }

    func grow(fade: CGFloat) {
        guard let ground else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frost.contents = Ice.shared.frost
        frost.frame = convert(ground.bounds, from: ground)
        // Towards another PDF it thins out, so the ice between the two stays one piece.
        let place = convert(bounds, to: ground), thin: CGFloat = 40 / max(bounds.width, 1)
        let full = IceCut.shade(dark: Ice.shared.isDark, alpha: Ice.shared.haze), none = IceCut.shade(dark: Ice.shared.isDark, alpha: 0)
        haze.frame = bounds
        haze.startPoint = CGPoint(x: 0, y: 0.5)
        haze.endPoint = CGPoint(x: 1, y: 0.5)
        haze.colors = [place.minX > 60 ? none : full, full, full, place.maxX < ground.bounds.width - 60 ? none : full]
        haze.locations = [0, NSNumber(value: thin), NSNumber(value: 1 - thin), 1]
        mist.frame = bounds
        mist.startPoint = CGPoint(x: 0.5, y: 0)
        mist.endPoint = CGPoint(x: 0.5, y: 1)
        mist.colors = [0, 0.35, 0.88, 1].map { CGColor(gray: 0, alpha: $0) }
        let end = fade / max(bounds.height, 1)
        mist.locations = [0, end * 0.35, end * 0.75, end].map { NSNumber(value: $0) }
        CATransaction.commit()

        guard !isGrown else { return }
        isGrown = true
        isHidden = false
        layer.removeAllAnimations()
        alpha = 1
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let rise = CABasicAnimation(keyPath: "position.y")
        rise.fromValue = mist.position.y + bounds.height
        rise.toValue = mist.position.y
        rise.duration = 0.5
        rise.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
        mist.add(rise, forKey: "rise")
    }

    func melt() {
        guard isGrown else { return }
        isGrown = false
        UIView.animate(withDuration: 0.3) {
            self.alpha = 0
        } completion: { _ in
            if !self.isGrown { self.isHidden = true }
        }
    }
}

/// A folded answer: a small snowflake beside its line. Tap it to read the answer again.
private final class FlakeMark: UIButton {
    static let size: CGFloat = 40   // the snowflake is smaller; this is what a finger needs

    init(title: String, handler: @escaping () -> Void) {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.size, height: Self.size))
        let symbol = UIImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        setImage(UIImage(systemName: "snowflake", withConfiguration: symbol), for: .normal)
        tintColor = IceInk.thread
        accessibilityLabel = "Answer: \(title)"
        toolTip = title
        isPointerInteractionEnabled = true
        addAction(UIAction { _ in handler() }, for: .touchUpInside)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
