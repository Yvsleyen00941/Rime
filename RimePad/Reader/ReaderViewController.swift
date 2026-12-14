import UIKit
import PDFKit
import UniformTypeIdentifiers

/// An open PDF, or two side by side, covering the whole window with frost all around the pages.
/// It freezes in over your files when a PDF opens, and melts away again when you close it.
final class ReaderViewController: UIViewController, UIDocumentPickerDelegate, UIPencilInteractionDelegate {
    weak var library: LibraryViewController?
    private let stage = StageView()
    /// The PDF last touched: what the menu bar, shortcuts and Apple Pencil's double-tap act on.
    private var focused: ReaderPane
    private(set) var isFrozen = false
    private(set) var isClosing = false
    private var surfaceKey: FrostRenderer.Key?
    private var transition = 0
    private var resizeWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var bars = Preferences.bars
    /// Whether the PDF being picked goes beside the one on screen, or takes its place.
    private var picksBeside = false

    var panes: [ReaderPane] { stage.panes }
    var isSplit: Bool { panes.count > 1 }

    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }

    init(document: ReaderDocument) {
        focused = ReaderPane(document: document)
        super.init(nibName: nil, bundle: nil)
        // Over the files, not instead of them: while it freezes and melts, they show through.
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override func loadView() {
        view = stage
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        stage.onTouch = { [weak self] in self?.focused = $0 }
        stage.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
        view.addInteraction(UIPencilInteraction(delegate: self))
        // Thawed to begin with: nothing but the files behind.
        stage.content.alpha = 0
        add(focused)
        observe()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.refreshFrost()
            self.setNeedsStatusBarAppearanceUpdate()
        }
    }

    private func add(_ pane: ReaderPane, at index: Int? = nil) {
        pane.reader.perform = { [weak self, weak pane] command in
            guard let self, let pane else { return }
            self.perform(command, in: pane)
        }
        stage.add(pane, at: index)
        pane.settle(in: self, over: stage.frost)
        for pane in panes { pane.reader.isSplit = isSplit }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
        claimKeyboard()
    }

    /// The document browser, and a file picker that closes, take the keyboard back a moment after the reader appears.
    /// Without this, ⌘K, Escape and the other shortcuts would end up there.
    private func claimKeyboard() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, !self.isClosing, self.presentedViewController == nil, !self.panes.contains(where: { $0.asker.isTyping || $0.pdfView.isEditingNote }) else { return }
            self.becomeFirstResponder()
        }
    }

    override var canBecomeFirstResponder: Bool { true }
    override var undoManager: UndoManager? { focused.document.undoManager }

    // MARK: Freeze and melt

    /// Frost grows over your files from the window edges, then the pages fade in.
    func freezeIn(animated: Bool) {
        transition += 1
        let generation = transition
        FrostRenderer.shared.surface(size: view.bounds.size, scale: traitCollection.displayScale, dark: isDark) { [weak self] surface in
            guard let self, generation == self.transition else { return }
            self.surfaceKey = surface.key
            self.stage.frost.show(surface, crossfade: false)
            Ice.shared.show(surface)
            self.isFrozen = true
            self.updateBars()

            if !animated {
                self.stage.frost.setFrozen(true, duration: 0)
                self.stage.content.alpha = 1
            } else if self.reduceMotion {
                self.stage.frost.setFrozen(true, duration: 0)
                self.stage.content.alpha = 1
                self.view.alpha = 0
                UIView.animate(withDuration: 0.25) { self.view.alpha = 1 }
            } else {
                self.stage.frost.setFrozen(false, duration: 0)
                self.stage.content.alpha = 0
                self.stage.frost.setFrozen(true, duration: 0.95)
                UIView.animate(withDuration: 0.55, delay: 0.35, options: [.curveEaseOut, .allowUserInteraction]) {
                    self.stage.content.alpha = 1
                }
            }
            for pane in self.panes { pane.revealControls() }
        }
    }

    /// The reverse: the pages fade, the frost recedes to the edges, and your files are back.
    func meltAway(completion: @escaping () -> Void) {
        transition += 1
        guard isFrozen else {
            completion()
            return
        }
        isFrozen = false
        updateBars()
        for pane in panes {
            pane.pdfView.closeNote()
            pane.concealControls(leaving: true)
        }
        if reduceMotion {
            UIView.animate(withDuration: 0.2, animations: { self.view.alpha = 0 }) { _ in completion() }
        } else {
            UIView.animate(withDuration: 0.22) { self.stage.content.alpha = 0 }
            stage.frost.setFrozen(false, duration: 0.6) { completion() }
        }
    }

    /// Closing saves the markup and melts the ice away.
    func close() {
        guard !isClosing else { return }
        isClosing = true
        for pane in panes { pane.closeDocument() }
        meltAway { [weak self] in
            guard let self else { return }
            for pane in self.panes { pane.leave() }
            self.presentingViewController?.dismiss(animated: false)
        }
    }

    /// The PDF at `url` is already on screen.
    func isReading(_ url: URL) -> Bool {
        panes.contains { $0.document.fileURL.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() }
    }

    /// Another PDF opened while reading takes the place of the one you were in, without thawing in between.
    func show(_ document: ReaderDocument) {
        loadViewIfNeeded()   // the PDF already chosen may still be on its way to the screen
        let old = focused
        let pane = ReaderPane(document: document)
        let index = panes.firstIndex { $0 === old }
        old.closeDocument()
        stage.remove(old)
        old.leave()
        add(pane, at: index)
        focused = pane
        pane.revealControls()
        claimKeyboard()
    }

    // MARK: Two side by side

    /// Opens a PDF on the right. The one already there makes room for it.
    func show(beside document: ReaderDocument) {
        loadViewIfNeeded()
        guard !isSplit, let staying = panes.first else { return show(document) }
        let pane = ReaderPane(document: document)
        rearrange { add(pane) }
        staying.concealControls()
        focused = pane
        pane.revealControls()
        pane.view.alpha = 0
        UIView.animate(withDuration: 0.5, delay: reduceMotion ? 0 : 0.1, options: [.curveEaseOut, .allowUserInteraction]) {
            pane.view.alpha = 1
        }
        claimKeyboard()
    }

    /// Closes one of two PDFs; the other gets the whole window back.
    private func close(_ pane: ReaderPane) {
        guard isSplit else { return close() }
        guard panes.contains(where: { $0 === pane }) else { return }
        pane.closeDocument()
        pane.concealControls(leaving: true)
        UIView.animate(withDuration: 0.2) {
            pane.view.alpha = 0
        } completion: { _ in
            self.rearrange {
                self.stage.remove(pane)
                pane.leave()
                for pane in self.panes { pane.reader.isSplit = self.isSplit }
            }
            if let staying = self.panes.first { self.focused = staying }
            self.focused.revealControls()
            self.becomeFirstResponder()
        }
    }

    /// Changes which PDFs are on screen. One that stays keeps its place on the page while it glides to its new half.
    /// PDFKit lays its pages out again in one go, so what glides is a picture of how it looked, fading into the pages.
    private func rearrange(_ change: () -> Void) {
        let staying = panes
        let places = staying.map { $0.pdfView.readingPlace }
        let scales = staying.map(\.pdfView.scaleFactor)
        let pictures = staying.map { pane -> UIView? in
            guard isFrozen, !reduceMotion, let picture = pane.view.snapshotView(afterScreenUpdates: false) else { return nil }
            picture.frame = pane.view.frame
            return picture
        }
        change()
        stage.layoutIfNeeded()
        let restore = {
            for (pane, place) in zip(staying, places) where pane.view.superview != nil {
                if let place { pane.pdfView.restore(place) }
            }
        }
        restore()
        onMain { restore() }   // PDFKit settles its layout once more

        for ((pane, picture), scale) in zip(zip(staying, pictures), scales) {
            guard let picture, pane.view.superview != nil, scale > 0 else { continue }
            let start = picture.frame, end = pane.view.frame
            // The page got smaller or bigger. Picture and pages change size together, held at the top, so they cover each other.
            let growth = pane.pdfView.scaleFactor / scale
            stage.content.addSubview(picture)
            pane.view.transform = CGAffineTransform(translationX: start.midX - end.midX, y: end.height / 2 * (1 / growth - 1))
                .scaledBy(x: 1 / growth, y: 1 / growth)
            UIView.animate(withDuration: 0.45, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                picture.transform = CGAffineTransform(translationX: end.midX - start.midX, y: start.height / 2 * (growth - 1))
                    .scaledBy(x: growth, y: growth)
                picture.alpha = 0
                pane.view.transform = .identity
            } completion: { _ in picture.removeFromSuperview() }
        }
    }

    // MARK: Surroundings

    override var prefersStatusBarHidden: Bool { isFrozen && Preferences.bars == .hide }
    override var prefersHomeIndicatorAutoHidden: Bool { isFrozen && Preferences.bars == .hide }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var preferredStatusBarStyle: UIStatusBarStyle { isDark ? .lightContent : .darkContent }

    /// Turning the iPad (or resizing its window) keeps your place on the page.
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        let places = panes.compactMap { pane in pane.pdfView.readingPlace.map { (pane.pdfView, $0) } }
        super.viewWillTransition(to: size, with: coordinator)
        let restore = { for (pdfView, place) in places { pdfView.restore(place) } }
        coordinator.animate(alongsideTransition: { _ in restore() }, completion: { _ in
            // PDFKit settles its layout once more after the turn.
            restore()
            onMain { restore() }
        })
    }

    private func updateBars() {
        UIView.animate(withDuration: 0.3) { self.setNeedsStatusBarAppearanceUpdate() }
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        layoutForBars()
    }

    /// With the bars kept visible, the pages keep clear of them.
    private func layoutForBars() {
        guard isViewLoaded else { return }
        stage.insets = Preferences.bars == .show ? view.safeAreaInsets : .zero
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        layoutForBars()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Turned, or resized in Split View or Stage Manager: new frost for the new shape, once it settles.
        guard isFrozen, let key = surfaceKey,
              key.pixelWidth != Int((view.bounds.width * traitCollection.displayScale).rounded()) ||
              key.pixelHeight != Int((view.bounds.height * traitCollection.displayScale).rounded()) else { return }
        resizeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.refreshFrost() } }
        resizeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    /// Re-renders the frost after the backdrop, appearance or window size changed.
    func refreshFrost() {
        guard isFrozen, view.window != nil, view.bounds.width > 0 else { return }
        let size = view.bounds.size, scale = traitCollection.displayScale
        guard FrostRenderer.key(size: size, scale: scale, dark: isDark) != surfaceKey else { return }
        FrostRenderer.shared.surface(size: size, scale: scale, dark: isDark) { [weak self] surface in
            guard let self, self.isFrozen else { return }
            self.surfaceKey = surface.key
            self.stage.frost.show(surface, crossfade: true)
            Ice.shared.show(surface)
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.preferencesChanged() }
        })
        observers.append(center.addObserver(forName: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFrost() }
        })
    }

    private func preferencesChanged() {
        if Preferences.bars != bars {
            bars = Preferences.bars
            updateBars()
        }
        refreshFrost()
    }

    // MARK: Controls

    @objc private func hovered(_ gesture: UIHoverGestureRecognizer) {
        guard gesture.state == .began || gesture.state == .changed else { return }
        stage.pane(at: gesture.location(in: stage))?.revealControls()
    }

    private func perform(_ command: ReaderModel.Command, in pane: ReaderPane? = nil) {
        let pane = pane ?? focused
        let reader = pane.reader, pdfView = pane.pdfView
        switch command {
        case .close: return close(pane)
        case .openBeside: return openBeside(nil)
        case .zoomIn: pdfView.zoom(to: pdfView.scaleFactor * 1.25)
        case .zoomOut: pdfView.zoom(to: pdfView.scaleFactor / 1.25)
        case .zoomToFit: pdfView.zoomToFit()
        case .undo: pane.document.undoManager.undo()
        case .export(let format): export(format, from: pane)
        case .ask: pane.asker.toggle()
        case .tool(let tool): pane.choose(tool)
        case .shape(let kind):
            reader.shape = kind
            pane.choose(.shape)
        case .color(let color):
            reader.colors[reader.tool] = color
        case .ink(let color):
            reader.ink = color
            if reader.tool == .pen { pdfView.toolChanged() } else { pane.choose(.pen) }
        }
        pane.revealControls()
    }

    // MARK: Apple Pencil

    /// Double-tap on Apple Pencil does what it's set to in Settings: swap between the pen and the eraser,
    /// or go back to the previous tool.
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard isFrozen, !isClosing, presentedViewController == nil else { return }
        // With two PDFs open: the one Apple Pencil is over, if this iPad can tell.
        if let hover = tap.hoverPose, let pane = stage.pane(at: hover.location) { focused = pane }
        let pane = focused
        switch UIPencilInteraction.preferredTapAction {
        case .switchEraser:
            if pane.reader.tool == .eraser {
                perform(.tool(pane.previousTool == .eraser ? .pen : pane.previousTool))
            } else {
                perform(.tool(.eraser))
            }
        case .switchPrevious:
            perform(.tool(pane.previousTool))
        default:
            break
        }
    }

    // MARK: Export

    private func export(_ format: ExportFormat, from pane: ReaderPane) {
        do {
            let page = pane.pdfView.currentPage
            let url = try Export.write(format, of: pane.document, page: page, ink: page.flatMap { pane.pdfView.inkLayer.drawing(for: $0) })
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            share.popoverPresentationController?.sourceView = pane.controls
            share.popoverPresentationController?.sourceRect = pane.controls.exportButtonRect
            share.completionWithItemsHandler = { _, _, _, _ in
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            }
            present(share, animated: true)
        } catch {
            presentError(error)
        }
    }

    private func presentError(_ error: Error) {
        let error = error as NSError
        let alert = UIAlertController(title: error.localizedDescription, message: error.localizedRecoverySuggestion, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    // MARK: Menu bar and keyboard

    /// ⌘W: with two PDFs open, the one you're in.
    @objc func closeReader(_ sender: Any?) { close(focused) }
    @objc func askAboutPDF(_ sender: Any?) { perform(.ask) }
    @objc func zoomInStep(_ sender: Any?) { perform(.zoomIn) }
    @objc func zoomOutStep(_ sender: Any?) { perform(.zoomOut) }
    @objc func zoomToFit(_ sender: Any?) { perform(.zoomToFit) }
    @objc func zoomActualSize(_ sender: Any?) { focused.pdfView.zoom(to: 1) }
    @objc func previousPage(_ sender: Any?) { focused.pdfView.goToPreviousPage(sender) }
    @objc func nextPage(_ sender: Any?) { focused.pdfView.goToNextPage(sender) }
    @objc func firstPage(_ sender: Any?) { focused.pdfView.goToFirstPage(sender) }
    @objc func lastPage(_ sender: Any?) { focused.pdfView.goToLastPage(sender) }

    @objc func chooseTool(_ sender: UICommand) {
        if let raw = sender.propertyList as? Int, let tool = Tool(rawValue: raw) { perform(.tool(tool)) }
    }

    @objc func chooseShape(_ sender: UICommand) {
        if let raw = sender.propertyList as? Int, let kind = ShapeKind(rawValue: raw) { perform(.shape(kind)) }
    }

    /// Escape goes to a question that's open first, then puts the pen down, then closes an answer.
    @objc func escape(_ sender: Any?) {
        let penIsOut = panes.contains { $0.reader.tool != .select }
        if !focused.asker.wantsKeyboard, penIsOut {
            for pane in panes where pane.reader.tool != .select { perform(.tool(.select), in: pane) }
        } else {
            _ = focused.asker.escape()
        }
    }

    @objc func exportDocument(_ sender: Any?) {
        let pane = focused
        pane.revealControls()
        let sheet = UIAlertController(title: "Export", message: nil, preferredStyle: .actionSheet)
        for format in ExportFormat.allCases {
            sheet.addAction(UIAlertAction(title: format.title, style: .default) { [weak self] _ in self?.export(format, from: pane) })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = pane.controls
        sheet.popoverPresentationController?.sourceRect = pane.controls.exportButtonRect
        present(sheet, animated: true)
    }

    /// File ▸ Open… (⌘O) opens another PDF in this one's place.
    @objc func open(_ sender: Any?) { pick(beside: false) }

    /// Asks for a PDF to read beside the one on screen.
    @objc func openBeside(_ sender: Any?) { pick(beside: true) }

    private func pick(beside: Bool) {
        picksBeside = beside
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf])
        picker.delegate = self
        picker.allowsMultipleSelection = false
        // Start in the folder of the PDF that's open; the one that goes with it is often right there.
        if beside { picker.directoryURL = focused.document.fileURL.deletingLastPathComponent() }
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first { library?.open(url, beside: picksBeside) }
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { claimKeyboard() }

    override var keyCommands: [UIKeyCommand]? {
        guard focused.asker.canEscape || panes.contains(where: { $0.reader.tool != .select }) else { return [] }
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape(_:)))
        escape.wantsPriorityOverSystemBehavior = true
        return [escape]
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let readerActions: [Selector] = [
            #selector(closeReader(_:)), #selector(open(_:)), #selector(exportDocument(_:)), #selector(askAboutPDF(_:)),
            #selector(zoomInStep(_:)), #selector(zoomOutStep(_:)), #selector(zoomToFit(_:)), #selector(zoomActualSize(_:)),
            #selector(chooseTool(_:)), #selector(chooseShape(_:)),
            #selector(previousPage(_:)), #selector(nextPage(_:)), #selector(firstPage(_:)), #selector(lastPage(_:)),
        ]
        if action == #selector(openBeside(_:)) { return isFrozen && !isClosing && !isSplit }
        if readerActions.contains(action) { return isFrozen && !isClosing }
        return super.canPerformAction(action, withSender: sender)
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
        let reader = focused.reader
        switch command.action {
        case #selector(chooseTool(_:)):
            command.state = (command.propertyList as? Int) == reader.tool.rawValue ? .on : .off
        case #selector(chooseShape(_:)):
            command.state = reader.tool == .shape && (command.propertyList as? Int) == reader.shape.rawValue ? .on : .off
        default:
            break
        }
    }
}
