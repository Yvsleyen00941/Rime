import UIKit
import UIKit.UIGestureRecognizerSubclass
import PDFKit
import SwiftUI
import PencilKit

/// PDFKit's view with Rime's markup tools, for touch, Apple Pencil and the pointer.
///
/// Reading is PDFKit's own: scrolling, pinch, double-tap zoom and text selection. With Highlight, Underline,
/// a shape or the pen chosen, one finger (or Apple Pencil) marks the page and two fingers scroll. If “Only Draw
/// with Apple Pencil” is on, fingers keep scrolling and only the Pencil marks. The pen is PencilKit's, on a canvas
/// over each page (see `InkLayer`).
final class RimePDFView: PDFView {
    weak var reader: ReaderModel?
    weak var presenter: UIViewController?
    var documentUndoManager: UndoManager?

    /// A tap that didn't land on a note: the reader shows or hides the controls.
    var onTap: () -> Void = {}
    /// A stroke started (true) or ended (false).
    var onStroke: (Bool) -> Void = { _ in }
    /// The page was dragged or pinched.
    var onScroll: (UIGestureRecognizer.State) -> Void = { _ in }
    var onNoteClosed: () -> Void = {}
    /// Pages were added or taken away.
    var onPagesChanged: () -> Void = {}
    /// Something was written or rubbed out.
    var onInkChanged: () -> Void = {}
    /// Asked first what a tap means; true if it was only meant to put the keyboard away.
    var takesTap: () -> Bool = { false }
    /// What can be asked about selected text, for the menu beside it.
    var questions: (PDFSelection) -> [UIMenuElement] = { _ in [] }
    /// How much of this view an answer covers at the bottom.
    var coveredAtFoot: CGFloat = 0
    /// The lines an open answer rests on.
    private var tinted: PDFSelection?

    private let markupPan = MarkupPanGestureRecognizer()
    let inkLayer = InkLayer()
    private let tap = UITapGestureRecognizer()
    private lazy var rules = GestureRules(view: self)
    private weak var hookedScrollView: UIScrollView?
    private var didFit = false
    private var fittedScale: CGFloat?
    private var lastSize = CGSize.zero
    private var drag: (annotation: PDFAnnotation, page: PDFPage, kind: ShapeKind, start: CGPoint)?
    private var marking: (page: PDFPage, start: CGPoint, selection: PDFSelection?)?
    private var noteSession: NoteSession?
    private var menuTarget: CGRect?

    var isEditingNote: Bool { noteSession != nil }

    override var undoManager: UndoManager? { documentUndoManager }

    override init(frame: CGRect) {
        super.init(frame: frame)
        displayMode = .singlePageContinuous
        displayDirection = .vertical
        displaysPageBreaks = true
        pageBreakMargins = UIEdgeInsets(top: 14, left: 14, bottom: 14, right: 14)
        backgroundColor = .clear
        pageShadowsEnabled = true
        autoScales = false
        interpolationQuality = .high

        markupPan.addTarget(self, action: #selector(markupPanned(_:)))
        markupPan.maximumNumberOfTouches = 1
        markupPan.allowedTouchTypes = [UITouch.TouchType.direct, .pencil, .indirectPointer].map { NSNumber(value: $0.rawValue) }
        markupPan.delegate = rules
        markupPan.yieldsToHold = { [weak self] in self?.markup(at: $0) != nil }
        addGestureRecognizer(markupPan)
        pageOverlayViewProvider = inkLayer
        inkLayer.onStroke = { [weak self] in self?.onStroke($0) }
        inkLayer.onChange = { [weak self] in self?.inkChanged(on: $0) }
        tap.addTarget(self, action: #selector(tapped(_:)))
        tap.delegate = rules
        addGestureRecognizer(tap)
        addInteraction(UIContextMenuInteraction(delegate: rules))
        addInteraction(UIPointerInteraction(delegate: rules))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var document: PDFDocument? {
        willSet { inkLayer.reset() }
        didSet {
            minScaleFactor = 0.1
            maxScaleFactor = 8
        }
    }

    // MARK: Zoom

    /// The whole page on screen, but never wider than most of it, so landscape slides stay comfortable too.
    var fitScale: CGFloat {
        guard let page = currentPage ?? document?.page(at: 0) else { return 1 }
        var size = page.bounds(for: displayBox).size
        if page.rotation % 180 != 0 { size = CGSize(width: size.height, height: size.width) }
        let height = bounds.height - pageBreakMargins.top - pageBreakMargins.bottom - 10
        let width = bounds.width * 0.86
        return min(max(min(height / size.height, width / size.width), 0.1), 8)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        letFrostThrough()
        hookScrollView()
        guard document != nil, bounds.height > 100 else { return }
        if !didFit {
            didFit = true
            applyFit()
            // Start at the very top; PDFKit settles its layout a moment later, so make sure of it then too.
            scrollToTop()
            onMain { [weak self] in self?.scrollToTop() }
        } else if bounds.size != lastSize, let fittedScale, abs(scaleFactor - fittedScale) < 0.005 {
            // Turned or resized without having zoomed: keep the page fitted. The reader puts your place back.
            applyFit()
        }
        lastSize = bounds.size
    }

    private func applyFit() {
        minScaleFactor = 0.1
        maxScaleFactor = 8
        scaleFactor = fitScale
        fittedScale = scaleFactor
    }

    /// The spot at the top of the view, as a point on its page, so it can be found again after the view changes shape.
    var readingPlace: (page: PDFPage, point: CGPoint)? {
        let top = CGPoint(x: bounds.midX, y: bounds.minY + 1)
        guard let page = page(for: top, nearest: true) else { return nil }
        return (page, convert(top, to: page))
    }

    func restore(_ place: (page: PDFPage, point: CGPoint)) {
        guard let scrollView, document?.index(for: place.page) != NSNotFound else { return }
        layoutIfNeeded()
        let now = convert(place.point, from: place.page)
        let inset = scrollView.adjustedContentInset
        var offset = scrollView.contentOffset
        offset.y += now.y - bounds.minY - 1
        offset.y = min(max(offset.y, -inset.top), max(scrollView.contentSize.height - scrollView.bounds.height + inset.bottom, -inset.top))
        scrollView.setContentOffset(offset, animated: false)
    }

    func refit() {
        didFit = false
        setNeedsLayout()
    }

    func zoomToFit() {
        zoom(to: fitScale)
        fittedScale = scaleFactor
    }

    var pageScroller: UIScrollView? { scrollView }

    private var scrollView: UIScrollView? {
        if let found = documentView?.superview as? UIScrollView { return found }
        return subviews.lazy.compactMap { $0 as? UIScrollView }.first
    }

    /// PDFKit's scroll view can paint a backdrop of its own; keep it clear so the ice shows.
    private func letFrostThrough() {
        scrollView?.backgroundColor = .clear
        documentView?.backgroundColor = .clear
    }

    private func scrollToTop() {
        guard let scrollView else { return }
        let inset = scrollView.adjustedContentInset
        let maxX = max(scrollView.contentSize.width - scrollView.bounds.width + inset.right, -inset.left)
        let x = min(max(scrollView.contentOffset.x, -inset.left), maxX)
        scrollView.setContentOffset(CGPoint(x: x, y: -inset.top), animated: false)
    }

    private func hookScrollView() {
        guard let scrollView, scrollView !== hookedScrollView else { return }
        hookedScrollView = scrollView
        scrollView.panGestureRecognizer.addTarget(self, action: #selector(scrolled(_:)))
        scrollView.pinchGestureRecognizer?.addTarget(self, action: #selector(scrolled(_:)))
        toolChanged()
    }

    @objc private func scrolled(_ gesture: UIGestureRecognizer) {
        if gesture.state == .ended { quietTextSelection() }   // pages scrolled into view bring gestures of their own
        onScroll(gesture.state)
    }

    /// Changes the zoom while keeping the middle of the view where it is.
    func zoom(to scale: CGFloat) {
        let scale = min(max(scale, minScaleFactor), maxScaleFactor)
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        guard let scrollView, let page = page(for: middle, nearest: true) else {
            scaleFactor = scale
            return
        }
        let pagePoint = convert(middle, to: page)
        scaleFactor = scale
        layoutIfNeeded()
        let after = convert(pagePoint, from: page)
        let inset = scrollView.adjustedContentInset
        var offset = scrollView.contentOffset
        offset.x += after.x - middle.x
        offset.y += after.y - middle.y
        offset.x = min(max(offset.x, -inset.left), max(scrollView.contentSize.width - scrollView.bounds.width + inset.right, -inset.left))
        offset.y = min(max(offset.y, -inset.top), max(scrollView.contentSize.height - scrollView.bounds.height + inset.bottom, -inset.top))
        scrollView.setContentOffset(offset, animated: false)
    }

    // MARK: Tools

    /// Fingers mark the page with a dragging tool, unless the system says only Apple Pencil draws.
    func toolChanged() {
        let tool = reader?.tool ?? .select
        let fingersMark = tool.marks && !UIPencilInteraction.prefersPencilOnlyDrawing
        scrollView?.panGestureRecognizer.minimumNumberOfTouches = fingersMark ? 2 : 1
        // With the pen out, Apple Pencil only ever writes; fingers scroll.
        scrollView?.panGestureRecognizer.allowedTouchTypes = tool.inks ? Self.touchTypes([.direct, .indirectPointer]) : Self.allTouchTypes
        if tool.marks { showTint() }
        inkLayer.color = reader?.ink.color ?? InkColor.black.color
        inkLayer.tool = tool
        inkLayer.applyTool()
        isInMarkupMode = tool.inks   // the page canvases get the touches
        quietTextSelection()
    }

    private static func touchTypes(_ types: [UITouch.TouchType]) -> [NSNumber] { types.map { NSNumber(value: $0.rawValue) } }
    private static let allTouchTypes = touchTypes([.direct, .indirect, .pencil, .indirectPointer])

    /// While a marker, shape or the pen is out, dragging marks the page, so PDFKit's touch-and-hold text
    /// selection rests; that leaves touch and hold free for the markup menu. With the pen out, PDFKit's taps
    /// (double-tap zoom, links) leave Apple Pencil alone, so dotting an i or writing a colon never zooms.
    private func quietTextSelection() {
        let tool = reader?.tool ?? .select
        let fingersWrite = tool.inks && !UIPencilInteraction.prefersPencilOnlyDrawing
        let tapTypes = !tool.inks ? Self.allTouchTypes
            : fingersWrite ? Self.touchTypes([.indirectPointer]) : Self.touchTypes([.direct, .indirectPointer])
        var views = subviews
        while let view = views.popLast() {
            guard !(view is PKCanvasView) else { continue }
            for gesture in view.gestureRecognizers ?? [] {
                if gesture is UILongPressGestureRecognizer { gesture.isEnabled = !tool.marks }
                if gesture is UITapGestureRecognizer { gesture.allowedTouchTypes = tapTypes }
            }
            views.append(contentsOf: view.subviews)
        }
    }

    fileprivate func canStartStroke(at location: CGPoint) -> Bool {
        guard let tool = reader?.tool, tool.drags else { return false }
        return page(for: location, nearest: tool != .shape) != nil
    }

    fileprivate func accepts(_ touch: UITouch) -> Bool {
        !(touch.type == .direct && UIPencilInteraction.prefersPencilOnlyDrawing)
    }

    @objc private func markupPanned(_ pan: UIPanGestureRecognizer) {
        guard let reader else { return }
        let location = pan.location(in: self)
        let square = pan.modifierFlags.contains(.shift)
        switch pan.state {
        case .began:
            // From where the finger or Pencil first touched, not where the drag was recognised.
            let start = markupPan.touchDown
            onStroke(true)
            if reader.tool == .shape { beginShape(at: start) } else { beginMarking(at: start) }
            if reader.tool == .shape { updateShape(to: location, square: square) } else { updateMarking(to: location) }
        case .changed:
            if reader.tool == .shape { updateShape(to: location, square: square) } else { updateMarking(to: location) }
        case .ended:
            if drag != nil { finishShape(at: location) } else { finishMarking() }
            onStroke(false)
        default:
            cancelStroke()
            onStroke(false)
        }
    }

    // Highlight and underline: the text between where the stroke began and where it is now, word by word.

    private func beginMarking(at point: CGPoint) {
        guard let page = page(for: point, nearest: true) else { return }
        clearSelection()
        marking = (page, convert(point, to: page), nil)
    }

    private func updateMarking(to point: CGPoint) {
        guard var current = marking, let document, let reader, let page = page(for: point, nearest: true) else { return }
        let selection = document.selection(from: current.page, at: current.start, to: page, at: convert(point, to: page), with: .word)
        current.selection = selection
        marking = current
        if let selection, !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            selection.color = reader.color.color.withAlphaComponent(reader.tool == .highlight ? 0.5 : 0.3)
            highlightedSelections = [selection]
        } else {
            showTint()
        }
    }

    private func finishMarking() {
        defer {
            marking = nil
            showTint()
        }
        guard let reader, let selection = marking?.selection,
              !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let highlight = reader.tool == .highlight
        let items = Markup.textMarkup(highlight ? .highlight : .underline, over: selection, color: reader.color.color)
        guard !items.isEmpty else { return }
        add(items, actionName: highlight ? "Highlight" : "Underline")
    }

    // Shapes: drawn from where the stroke began to where it is now. Shift keeps sides equal.

    private func beginShape(at location: CGPoint) {
        guard let reader, let page = page(for: location, nearest: false) else { return }
        let point = clamped(convert(location, to: page), on: page)
        let shape = Markup.shape(reader.shape, color: reader.color.color)
        Markup.reshape(shape, kind: reader.shape, from: point, to: point, square: false)
        page.addAnnotation(shape)
        drag = (shape, page, reader.shape, point)
    }

    private func updateShape(to location: CGPoint, square: Bool) {
        guard let drag else { return }
        let point = clamped(convert(location, to: drag.page), on: drag.page)
        Markup.reshape(drag.annotation, kind: drag.kind, from: drag.start, to: point, square: square)
        annotationsChanged(on: drag.page)
    }

    private func finishShape(at location: CGPoint) {
        guard let current = drag else { return }
        drag = nil
        let end = clamped(convert(location, to: current.page), on: current.page)
        guard hypot(end.x - current.start.x, end.y - current.start.y) > 4 else {
            current.page.removeAnnotation(current.annotation)
            return
        }
        registerUndo("Add \(current.kind.title)") { $0.remove([(current.annotation, current.page)], actionName: "Add \(current.kind.title)") }
    }

    private func cancelStroke() {
        if let drag { drag.page.removeAnnotation(drag.annotation) }
        drag = nil
        marking = nil
        showTint()
    }

    private func clamped(_ point: CGPoint, on page: PDFPage) -> CGPoint {
        let box = page.bounds(for: .mediaBox)
        return CGPoint(x: min(max(point.x, box.minX), box.maxX), y: min(max(point.y, box.minY), box.maxY))
    }

    /// Text selected first, then Highlight or Underline chosen: the selection gets marked straight away.
    func applyToolToSelection() {
        guard let reader, let selection = currentSelection,
              !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let type: PDFAnnotationSubtype
        switch reader.tool {
        case .highlight: type = .highlight
        case .underline: type = .underline
        default: return
        }
        let items = Markup.textMarkup(type, over: selection, color: reader.color.color)
        guard !items.isEmpty else { return }
        add(items, actionName: reader.tool == .highlight ? "Highlight" : "Underline")
        clearSelection()
    }

    // MARK: Places answers belong to

    /// Where the reader is looking: about a third down the screen.
    var readingAnchor: Anchor {
        let spot = CGPoint(x: bounds.midX, y: bounds.height * 0.3)
        guard let page = page(for: spot, nearest: true), let document else { return Anchor(page: 0, top: 0) }
        let box = page.bounds(for: displayBox)
        return Anchor(page: document.index(for: page), top: min(max(convert(spot, to: page).y, box.minY), box.maxY))
    }

    /// How far below the top of this view the anchor is. Nil if its page is gone.
    func distanceFromTop(_ anchor: Anchor) -> CGFloat? {
        guard let page = document?.page(at: anchor.page) else { return nil }
        return convert(CGPoint(x: page.bounds(for: displayBox).midX, y: anchor.top), from: page).y
    }

    func shows(_ anchor: Anchor) -> Bool {
        distanceFromTop(anchor).map { $0 > 10 && $0 < bounds.height - 30 } ?? false
    }

    /// Scrolls just enough to have the anchor comfortably in view, above whatever covers the foot of the page.
    func reveal(_ anchor: Anchor) {
        let open = bounds.height - coveredAtFoot
        guard let top = distanceFromTop(anchor), top < 40 || top > open - 50, let scrollView else { return }
        let inset = scrollView.adjustedContentInset
        var offset = scrollView.contentOffset
        offset.y += top - open * 0.4
        offset.y = min(max(offset.y, -inset.top), max(scrollView.contentSize.height - scrollView.bounds.height + inset.bottom, -inset.top))
        guard abs(offset.y - scrollView.contentOffset.y) > 1 else { return }
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.45, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
            scrollView.contentOffset = offset
        }
    }

    /// Colours the lines an answer rests on. Only on screen: nothing is added to the file.
    func tint(_ lines: PDFSelection?) {
        tinted = lines?.copy() as? PDFSelection
        tinted?.color = UIColor(red: 0.80, green: 0.90, blue: 0.98, alpha: 1)
        showTint()
    }

    private func showTint() {
        highlightedSelections = tinted.map { [$0] }
    }

    /// Explain, Simpler, Example and Ask… come first in the menu iPadOS puts beside selected text.
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .context, reader?.tool == .select, let selection = currentSelection,
              (selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count > 1 else { return }
        let questions = questions(selection)
        guard !questions.isEmpty else { return }
        builder.insertChild(UIMenu(options: .displayInline, children: questions), atStartOfMenu: .root)
    }

    // MARK: Taps and notes

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, !takesTap() else { return }
        handleTap(at: gesture.location(in: self))
    }

    private func handleTap(at location: CGPoint) {
        if let page = page(for: location, nearest: false) {
            let point = convert(location, to: page)
            if let note = note(near: point, on: page) {
                editNote(note, on: page, isNew: false)
                return
            }
            if let reader, reader.tool == .note {
                let note = Markup.note(at: point, color: reader.color.color)
                page.addAnnotation(note)
                editNote(note, on: page, isNew: true)
                return
            }
        }
        onTap()
    }

    /// Notes are small on screen, so a tap close by counts too.
    private func note(near point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        let slop = 10 / max(scaleFactor, 0.1)
        return page.annotations.last { Markup.isNote($0) && $0.bounds.insetBy(dx: -slop, dy: -slop).contains(point) }
    }

    func closeNote() {
        if let note = presenter?.presentedViewController as? NoteController { note.dismiss(animated: false) }
    }

    private func editNote(_ note: PDFAnnotation, on page: PDFPage, isNew: Bool) {
        guard let presenter, noteSession == nil, presenter.presentedViewController == nil else {
            if isNew { page.removeAnnotation(note) }
            return
        }
        let session = NoteSession(note: note, page: page, isNew: isNew)
        weak var popover: UIViewController?
        let editor = NoteEditor(
            text: session.original,
            onChange: { [weak self] in
                note.contents = $0
                self?.annotationsChanged(on: page)
            },
            onDelete: { [weak self] in
                session.deleted = true
                popover?.dismiss(animated: true)
                if session.isNew {
                    page.removeAnnotation(note)
                } else {
                    note.contents = session.original
                    self?.remove([(note, page)], actionName: "Delete Note")
                }
            },
            onDone: { popover?.dismiss(animated: true) }
        )
        let controller = NoteController(rootView: editor)
        popover = controller
        controller.onClose = { [weak self] in self?.finishNote(session) }
        controller.popoverPresentationController?.sourceView = self
        controller.popoverPresentationController?.sourceRect = convert(note.bounds, from: page)
        noteSession = session
        presenter.present(controller, animated: true)
    }

    private func finishNote(_ session: NoteSession) {
        let text = session.note.contents ?? ""
        if session.deleted {
            // Already handled by Delete Note.
        } else if session.isNew {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                session.page.removeAnnotation(session.note)
            } else {
                registerUndo("Add Note") { $0.remove([(session.note, session.page)], actionName: "Add Note") }
            }
        } else if text != session.original {
            session.note.contents = session.original
            setNoteText(session.note, on: session.page, to: text)
        }
        noteSession = nil
        onNoteClosed()
    }

    // MARK: Editing annotations, with undo

    func add(_ items: [(PDFAnnotation, PDFPage)], actionName: String) {
        for (annotation, page) in items { page.addAnnotation(annotation) }
        registerUndo(actionName) { $0.remove(items, actionName: actionName) }
    }

    func remove(_ items: [(PDFAnnotation, PDFPage)], actionName: String) {
        for (annotation, page) in items { page.removeAnnotation(annotation) }
        registerUndo(actionName) { $0.add(items, actionName: actionName) }
    }

    private func setColors(_ items: [(PDFAnnotation, PDFPage)], _ colors: [UIColor]) {
        let previous = items.map(\.0.color)
        for ((annotation, page), color) in zip(items, colors) {
            annotation.color = color
            annotationsChanged(on: page)
        }
        registerUndo("Change Color") { $0.setColors(items, previous) }
    }

    private func setNoteText(_ note: PDFAnnotation, on page: PDFPage, to text: String) {
        let previous = note.contents ?? ""
        note.contents = text
        annotationsChanged(on: page)
        registerUndo("Edit Note") { $0.setNoteText(note, on: page, to: previous) }
    }

    private func registerUndo(_ name: String, _ handler: @escaping (RimePDFView) -> Void) {
        documentUndoManager?.registerUndo(withTarget: self, handler: handler)
        documentUndoManager?.setActionName(name)
    }

    // MARK: Touch and hold (or right-click) on markup: recolour, delete, edit a note

    /// The markup under a point in the view, with its page.
    private func markup(at location: CGPoint) -> (annotation: PDFAnnotation, page: PDFPage)? {
        guard let page = page(for: location, nearest: false) else { return nil }
        let point = convert(location, to: page)
        guard let annotation = note(near: point, on: page) ?? page.annotation(at: point), Markup.isMarkup(annotation) else { return nil }
        return (annotation, page)
    }

    fileprivate func markupMenu(at location: CGPoint) -> UIContextMenuConfiguration? {
        guard reader?.tool.inks != true, let (annotation, page) = markup(at: location) else { return nil }
        let group = Markup.group(of: annotation, on: page, in: document)
        menuTarget = group.filter { $0.1 === page }.map { convert($0.0.bounds, from: $0.1) }.reduce(CGRect.null) { $0.union($1) }
        return UIContextMenuConfiguration(identifier: "markup" as NSString, previewProvider: nil) { [weak self] _ in
            var children: [UIMenuElement] = []
            if Markup.isNote(annotation) {
                children.append(UIAction(title: "Edit Note", image: UIImage(systemName: "pencil")) { _ in
                    self?.editNote(annotation, on: page, isNew: false)
                })
            }
            // A Color submenu, as on the Mac, with the current colour ticked.
            let choices: [(title: String, color: UIColor)] = MarkupColor.allCases.map { ($0.title, $0.color) }
            let current = choices.first { $0.color.isEqual(annotation.color) || $0.color.matches(annotation.color) }?.title
            let colors = choices.map { choice in
                UIAction(title: choice.title, image: choice.color.swatch(diameter: 20), state: choice.title == current ? .on : .off) { _ in
                    self?.setColors(group, Array(repeating: choice.color, count: group.count))
                }
            }
            children.append(UIMenu(title: "Color", image: UIImage(systemName: "paintpalette"), children: colors))
            children.append(UIAction(title: "Delete", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                self?.remove(group, actionName: "Delete")
            })
            return UIMenu(children: children)
        }
    }

    /// Lifts just the markup that was pressed, not the whole page.
    fileprivate func markupPreview() -> UITargetedPreview? {
        guard let rect = menuTarget, !rect.isNull else { return nil }
        let parameters = UIPreviewParameters()
        parameters.visiblePath = UIBezierPath(roundedRect: rect.insetBy(dx: -6, dy: -6), cornerRadius: 8)
        parameters.backgroundColor = .clear
        return UITargetedPreview(view: self, parameters: parameters)
    }

    fileprivate var wantsCrosshair: Bool {
        reader?.tool == .shape || reader?.tool == .note || reader?.tool.inks == true
    }

    // MARK: Pen

    /// A finger tap shows or hides the controls, except where fingers write; Apple Pencil's taps are dots.
    fileprivate func tapAccepts(_ touch: UITouch) -> Bool {
        guard reader?.tool.inks == true else { return true }
        return touch.type == .indirectPointer || (touch.type == .direct && UIPencilInteraction.prefersPencilOnlyDrawing)
    }

    /// Writing on a notebook's last page puts fresh paper after it, so there's always a page ahead.
    private func inkChanged(on page: PDFPage) {
        onInkChanged()
        if inkLayer.drawing(for: page)?.strokes.isEmpty == false { appendPaperIfNeeded(after: page) }
    }

    // MARK: Notebook pages

    private func appendPaperIfNeeded(after page: PDFPage) {
        guard let document, let paper = Paper.of(document), document.index(for: page) == document.pageCount - 1,
              let fresh = paper.page(size: page.bounds(for: .mediaBox).size) else { return }
        insert(fresh, at: document.pageCount)
    }

    private func insert(_ page: PDFPage, at index: Int) {
        guard let document else { return }
        let offset = scrollView?.contentOffset
        document.insert(page, at: min(index, document.pageCount))
        layoutDocumentView()
        keepScrolled(at: offset)
        onPagesChanged()
    }

    /// Pages only ever come at the end, so the page you're on stays exactly where it was.
    private func keepScrolled(at offset: CGPoint?) {
        guard let offset, let scrollView else { return }
        let inset = scrollView.adjustedContentInset
        let maxY = max(scrollView.contentSize.height - scrollView.bounds.height + inset.bottom, -inset.top)
        scrollView.setContentOffset(CGPoint(x: offset.x, y: min(max(offset.y, -inset.top), maxY)), animated: false)
    }
}

/// Decides which touches mark the page and which PDFKit gets, and serves the markup menu and pointer.
private final class GestureRules: NSObject, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate, UIPointerInteractionDelegate {
    weak var view: RimePDFView?

    init(view: RimePDFView) {
        self.view = view
    }

    private func isOwn(_ gesture: UIGestureRecognizer) -> Bool { gesture.view === view }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
        guard let view else { return false }
        if gesture is UIPanGestureRecognizer { return view.canStartStroke(at: gesture.location(in: view)) }
        return true
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let view else { return true }
        if gesture is UITapGestureRecognizer { return view.tapAccepts(touch) }
        guard gesture is UIPanGestureRecognizer else { return true }
        return view.accepts(touch)
    }

    // Taps share with PDFKit (links still work), and wait for its double tap so smart zoom doesn't flash the controls.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gesture is UITapGestureRecognizer && !isOwn(other)
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        gesture is UITapGestureRecognizer && !isOwn(other) && (other as? UITapGestureRecognizer)?.numberOfTapsRequired == 2
    }

    // While a marker is out, PDFKit's taps (links) wait until it's clear the touch isn't a stroke.
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        guard let view, gesture is UIPanGestureRecognizer, !isOwn(other) else { return false }
        return (view.reader?.tool.drags ?? false) && other is UITapGestureRecognizer
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        view?.markupMenu(at: location)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, highlightPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        view?.markupPreview()
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration, dismissalPreviewForItemWithIdentifier identifier: any NSCopying) -> UITargetedPreview? {
        view?.markupPreview()
    }

    // Shapes and notes get a crosshair over the page, like on the Mac.
    func pointerInteraction(_ interaction: UIPointerInteraction, regionFor request: UIPointerRegionRequest, defaultRegion: UIPointerRegion) -> UIPointerRegion? {
        guard let view, view.wantsCrosshair, view.page(for: request.location, nearest: false) != nil else { return nil }
        return defaultRegion
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        let path = UIBezierPath(rect: CGRect(x: -9, y: -0.75, width: 18, height: 1.5))
        path.append(UIBezierPath(rect: CGRect(x: -0.75, y: -9, width: 1.5, height: 18)))
        return UIPointerStyle(shape: .path(path))
    }
}

/// The marking stroke. Touch and hold on existing markup without moving, and it steps aside so the markup's
/// menu can open; anywhere else a stroke may start as slowly as you like.
final class MarkupPanGestureRecognizer: UIPanGestureRecognizer {
    var yieldsToHold: (CGPoint) -> Bool = { _ in false }
    private var holdWork: DispatchWorkItem?
    /// Where the touch began, in the view.
    private(set) var touchDown = CGPoint.zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        guard holdWork == nil, let view, let touch = touches.first else { return }
        touchDown = touch.location(in: view)
        guard yieldsToHold(touchDown) else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == .possible else { return }
            self.state = .failed
        }
        holdWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if let view, let touch = touches.first {
            let point = touch.location(in: view)
            if hypot(point.x - touchDown.x, point.y - touchDown.y) > 8 { holdWork?.cancel() }
        }
    }

    override func reset() {
        super.reset()
        holdWork?.cancel()
        holdWork = nil
    }
}

/// Keeps track of one note being edited in its popover.
private final class NoteSession {
    let note: PDFAnnotation
    let page: PDFPage
    let isNew: Bool
    let original: String
    var deleted = false

    init(note: PDFAnnotation, page: PDFPage, isNew: Bool) {
        self.note = note
        self.page = page
        self.isNew = isNew
        self.original = note.contents ?? ""
    }
}

/// The note card, in a popover beside the note. iPadOS draws popovers as glass.
final class NoteController: UIHostingController<NoteEditor>, UIPopoverPresentationControllerDelegate {
    var onClose: () -> Void = {}
    private var closed = false

    override init(rootView: NoteEditor) {
        super.init(rootView: rootView)
        modalPresentationStyle = .popover
        sizingOptions = .preferredContentSize
        popoverPresentationController?.permittedArrowDirections = [.left, .right]
        popoverPresentationController?.delegate = self
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard !closed else { return }
        closed = true
        onClose()
    }

    // Stay a popover even in a narrow Split View window.
    func adaptivePresentationStyle(for controller: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        .none
    }
}

extension UIColor {
    /// Same colour, give or take the rounding a round trip through a PDF file brings.
    func matches(_ other: UIColor) -> Bool {
        var a = (r: CGFloat(0), g: CGFloat(0), b: CGFloat(0), alpha: CGFloat(0))
        var b = a
        guard getRed(&a.r, green: &a.g, blue: &a.b, alpha: &a.alpha),
              other.getRed(&b.r, green: &b.g, blue: &b.b, alpha: &b.alpha) else { return false }
        return abs(a.r - b.r) < 0.02 && abs(a.g - b.g) < 0.02 && abs(a.b - b.b) < 0.02
    }
}

extension MarkupColor {
    /// A dot of the colour, for menus.
    var swatchImage: UIImage { color.swatch(diameter: 20) }
}
