import AppKit
import PDFKit
import SwiftUI

/// Lies over one PDF and holds its answers: beside the page when there's room, otherwise on ice that grows
/// over the foot of it. Everything here follows the pages as they scroll and zoom.
final class AskLayer: NSView {
    private let asker: Asker
    private let pdfView: RimePDFView
    private let space = AnswerSpace()
    private let footIce = FootIce()
    private let thread = ThreadLine()
    private var card: NSHostingView<AnswerCard>?
    private var shownThread: AskThread?
    private var cardHeight: CGFloat = 0
    private var menuView: NSHostingView<SelectionMenu>?
    private var marks: [ObjectIdentifier: FlakeMark] = [:]
    private var observers: [NSObjectProtocol] = []
    private weak var watchedClip: NSClipView?
    /// Once the reader scrolls, an answer that's still growing no longer moves the page.
    private var readerScrolled = false

    private enum Gap {
        static let page: CGFloat = 45        // between the page and an answer beside it
        static let edge: CGFloat = 28        // between an answer and the edge of the screen
        static let narrowest: CGFloat = 220
        static let widest: CGFloat = 318
        static let capsule: CGFloat = 78     // the capsule and the air around it
        static let fade: CGFloat = 85        // how far the ice over the foot takes to thicken
    }

    init(asker: Asker, pdfView: RimePDFView) {
        self.asker = asker
        self.pdfView = pdfView
        super.init(frame: .zero)
        wantsLayer = true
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
        observers.append(center.addObserver(forName: .PDFViewSelectionChanged, object: pdfView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.pdfView.currentSelection == nil else { return }
                self.asker.hideSelectionMenu()
            }
        })
        followIce()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func stop() {
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    /// New wallpaper, or Dark Mode: the ice over the foot, the dotted line and the snowflakes change with it.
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

    override var isFlipped: Bool { true }

    // Only the answer, its marks and the menu take clicks. Everywhere else they go to the PDF.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }

    /// Scrolling over an answer scrolls the pages, unless the answer itself is long enough to scroll.
    override func scrollWheel(with event: NSEvent) {
        pdfView.documentView?.enclosingScrollView?.scrollWheel(with: event)
    }

    override func layout() {
        super.layout()
        watchScrolling()
        place()
    }

    /// PDFKit makes its scroll view when it first has a document, and may replace it later.
    private func watchScrolling() {
        guard let scrollView = pdfView.documentView?.enclosingScrollView, scrollView.contentView !== watchedClip else { return }
        let clip = scrollView.contentView
        watchedClip = clip
        clip.postsBoundsChangedNotifications = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.place() }
        })
        observers.append(center.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: scrollView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.readerScrolled = true }
        })
    }

    // MARK: What's on screen

    private func refresh() {
        watchScrolling()
        refreshCard()
        refreshMenu()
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
        if let leaving { fade(leaving, to: 0) { leaving.removeFromSuperview() } }

        guard let open = asker.open else {
            thread.isHidden = true
            footIce.melt()
            asker.isAtFoot = false
            pdfView.coveredAtFoot = 0
            return
        }
        measure()
        let card = NSHostingView(rootView: AnswerCard(asker: asker, thread: open, space: space))
        card.sizingOptions = []
        cardHeight = 60   // until SwiftUI has laid it out and tells
        card.alphaValue = 0
        addSubview(card)
        self.card = card
        place()
        fade(card, to: 1)
        revealAnchor()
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

    private func refreshMenu() {
        if asker.selection != nil {
            guard menuView == nil else { return }
            let menu = NSHostingView(rootView: SelectionMenu(asker: asker))
            menu.sizingOptions = [.intrinsicContentSize]
            menu.frame.size = menu.fittingSize
            menu.alphaValue = 0
            addSubview(menu)
            menuView = menu
            fade(menu, to: 1, duration: 0.15)
        } else if let leaving = menuView {
            menuView = nil
            fade(leaving, to: 0, duration: 0.12) { leaving.removeFromSuperview() }
        }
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

    private func fade(_ view: NSView, to alpha: CGFloat, duration: TimeInterval = 0.3, then completion: @escaping @MainActor () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            view.animator().alphaValue = alpha
        }, completionHandler: { MainActor.assumeIsolated { completion() } })
    }

    // MARK: Where it goes

    private func sheet(of page: PDFPage) -> NSRect {
        convert(pdfView.convert(page.bounds(for: pdfView.displayBox), from: page), from: pdfView)
    }

    /// Decides between beside the page and over its foot, and how big an answer can be there.
    private func measure() {
        guard let open = asker.open, let page = pdfView.document?.page(at: open.anchor.page) else { return }
        let free = bounds.width - sheet(of: page).maxX - Gap.page - Gap.edge
        let atFoot = free < Gap.narrowest
        if asker.isAtFoot != atFoot { asker.isAtFoot = atFoot }
        let width = atFoot ? min(bounds.width - 96, 560) : min(free, Gap.widest)
        let maxHeight = atFoot ? bounds.height * 0.36 : bounds.height - 110
        if space.width != width.rounded() { space.width = width.rounded() }
        if space.maxHeight != maxHeight.rounded() { space.maxHeight = maxHeight.rounded() }
    }

    private func place() {
        measure()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        placeCard()
        placeMarks()
        placeMenu()
        CATransaction.commit()
    }

    private func placeCard() {
        guard let card, let open = asker.open, let page = pdfView.document?.page(at: open.anchor.page),
              let anchor = pdfView.distanceFromTop(open.anchor) else { return }
        let size = NSSize(width: space.width, height: cardHeight)

        if asker.isAtFoot {
            let top = bounds.height - Gap.capsule - size.height
            card.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: top.rounded(), width: size.width, height: size.height)
            pdfView.coveredAtFoot = bounds.height - top + Gap.fade * 0.6
            thread.isHidden = true
            // Solid a little before the first words, so nothing on the page shines through them.
            let start = top - Gap.fade - 12
            footIce.frame = NSRect(x: 0, y: start, width: bounds.width, height: bounds.height - start)
            footIce.grow(fade: Gap.fade)
            return
        }
        footIce.melt()
        pdfView.coveredAtFoot = 0

        // Level with its line, kept on screen for as long as that line is on screen.
        let sheet = sheet(of: page)
        let natural = anchor - 4
        let highest: CGFloat = 24, lowest = max(bounds.height - size.height - 28, highest)
        let top: CGFloat = if natural < 0 {
            natural + highest
        } else if natural > bounds.height {
            natural - bounds.height + lowest
        } else {
            min(max(natural, highest), lowest)
        }
        card.frame = NSRect(x: (sheet.maxX + Gap.page).rounded(), y: top.rounded(), width: size.width, height: size.height)

        let hasLines = open.anchor.lines != nil
        thread.isHidden = !hasLines
        if hasLines {
            thread.frame = bounds
            thread.draw(from: NSPoint(x: textEdge(of: page, in: sheet) + 4, y: anchor + 7),
                        to: NSPoint(x: sheet.maxX + Gap.page - 13, y: top + 11), bend: sheet.maxX)
        }
    }

    /// Where the page's text ends on the right, so the dotted line never runs through words.
    private func textEdge(of page: PDFPage, in sheet: NSRect) -> CGFloat {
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
            let size = mark.frame.size
            var origin = NSPoint(x: min(sheet.maxX + 12, bounds.width - size.width - 4), y: anchor + 6 - size.height / 2)
            while taken.contains(where: { abs($0 - origin.y) < size.height }) { origin.y += size.height }
            taken.append(origin.y)
            mark.contentTintColor = IceInk.thread
            mark.isHidden = origin.y < -size.height || origin.y > bounds.height - pdfView.coveredAtFoot
            mark.setFrameOrigin(origin)
        }
    }

    private func placeMenu() {
        guard let menuView, let selection = asker.selection else { return }
        let lines = selection.selectionsByLine()
        guard let first = lines.first, let last = lines.last, let firstPage = first.pages.first, let lastPage = last.pages.last else { return }
        let upper = convert(pdfView.convert(first.bounds(for: firstPage), from: firstPage), from: pdfView)
        let lower = convert(pdfView.convert(last.bounds(for: lastPage), from: lastPage), from: pdfView)
        let size = menuView.frame.size
        let x = min(max(lower.midX - size.width / 2, 8), bounds.width - size.width - 8)
        let below = lower.maxY
        let y = below + size.height > bounds.height - Gap.capsule ? max(upper.minY - size.height, 8) : below
        menuView.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }
}

/// The dotted line from the page to an answer, ending in a small dot.
private final class ThreadLine: NSView {
    private let line = CAShapeLayer()
    private let dot = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        line.fillColor = nil
        line.lineWidth = 1.2
        line.lineCap = .round
        line.lineDashPattern = [0.01, 4.5]
        layer?.addSublayer(line)
        layer?.addSublayer(dot)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func draw(from start: NSPoint, to end: NSPoint, bend: CGFloat) {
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
        line.path = path
        let tip = path.currentPoint
        dot.path = CGPath(ellipseIn: CGRect(x: tip.x - 2.5, y: tip.y - 2.5, width: 5, height: 5), transform: nil)
        line.strokeColor = IceInk.thread.cgColor
        dot.fillColor = IceInk.thread.cgColor
    }
}

/// Ice over the foot of a page. It's the very same frost as behind the pages, in the same place, so it looks as if
/// the ice itself grew up over the paper.
private final class FootIce: NSView {
    private let frost = CALayer()
    private let haze = CALayer()
    private let mist = CAGradientLayer()
    private var isGrown = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        frost.contentsGravity = .resize
        layer?.addSublayer(frost)
        layer?.addSublayer(haze)
        layer?.mask = mist
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // Words under the ice can't be read, so they can't be clicked either.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard !isHidden, let superview else { return nil }
        let local = convert(point, from: superview)
        return bounds.contains(local) && local.y < bounds.height - 60 ? self : nil
    }

    func grow(fade: CGFloat) {
        guard let stage = window?.contentView else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frost.contents = Ice.shared.frost
        frost.frame = convert(stage.bounds, from: stage)
        haze.frame = bounds
        haze.backgroundColor = Ice.shared.isDark ? CGColor(red: 0.06, green: 0.06, blue: 0.10, alpha: Ice.shared.haze) : CGColor(gray: 1, alpha: Ice.shared.haze)
        mist.frame = bounds
        mist.startPoint = CGPoint(x: 0.5, y: 1)
        mist.endPoint = CGPoint(x: 0.5, y: 0)
        mist.colors = [0, 0.35, 0.88, 1].map { CGColor(gray: 0, alpha: $0) }
        let end = fade / max(bounds.height, 1)
        mist.locations = [0, end * 0.35, end * 0.75, end].map { NSNumber(value: $0) }
        CATransaction.commit()

        guard !isGrown else { return }
        isGrown = true
        isHidden = false
        alphaValue = 1
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let rise = CABasicAnimation(keyPath: "position.y")
        rise.fromValue = mist.position.y - bounds.height
        rise.toValue = mist.position.y
        rise.duration = 0.5
        rise.timingFunction = CAMediaTimingFunction(controlPoints: 0.32, 0.72, 0, 1)
        mist.add(rise, forKey: "rise")
    }

    func melt() {
        guard isGrown else { return }
        isGrown = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.3
            self.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isGrown else { return }
                self.isHidden = true
            }
        })
    }
}

/// A folded answer: a small snowflake beside its line. Click it to read the answer again.
private final class FlakeMark: NSButton {
    static let size: CGFloat = 24
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: NSRect(x: 0, y: 0, width: Self.size, height: Self.size))
        image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Answer: \(title)")?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .medium))
        isBordered = false
        imagePosition = .imageOnly
        contentTintColor = IceInk.thread
        toolTip = title
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    @objc private func clicked() { handler() }
}
