import UIKit
import PDFKit
import UniformTypeIdentifiers

/// One open PDF, covering the whole window with frost all around the pages.
/// It freezes in over your files when a PDF opens, and melts away again when you close it.
final class ReaderViewController: UIViewController, UIDocumentPickerDelegate, UIPencilInteractionDelegate {
    private(set) var document: ReaderDocument
    weak var library: LibraryViewController?
    let reader = ReaderModel()
    let pdfView = RimePDFView(frame: .zero)
    private let controls: ControlsStrip
    private var stage: StageView!
    private(set) var isFrozen = false
    private(set) var isClosing = false
    private var surfaceKey: FrostRenderer.Key?
    private var transition = 0
    private var controlsShown = false
    private var concealWork: DispatchWorkItem?
    private var revealWork: DispatchWorkItem?
    /// The tool before the current one, for Apple Pencil's double-tap.
    private var previousTool: Tool = .select
    private var resizeWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    private var undoObservers: [NSObjectProtocol] = []
    private var bars = Preferences.bars
    /// The capsule's menus (export, and colours or shapes in a narrow window) give no sign they're open,
    /// so the controls stay a while after any touch on them.
    private var lastControlsTouch = Date.distantPast

    private var reduceMotion: Bool { UIAccessibility.isReduceMotionEnabled }
    private var isDark: Bool { traitCollection.userInterfaceStyle == .dark }

    init(document: ReaderDocument) {
        self.document = document
        controls = ControlsStrip(reader: reader)
        super.init(nibName: nil, bundle: nil)
        // Over the files, not instead of them: while it freezes and melts, they show through.
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        (observers + undoObservers).forEach(NotificationCenter.default.removeObserver)
    }

    override func loadView() {
        pdfView.reader = reader
        pdfView.presenter = self
        stage = StageView(pdfView: pdfView, controls: controls)
        view = stage
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        addChild(controls.host)
        controls.host.didMove(toParent: self)
        reader.perform = { [weak self] in self?.perform($0) }
        controls.onTouch = { [weak self] in
            self?.lastControlsTouch = Date()
            self?.revealControls()
        }
        pdfView.onTap = { [weak self] in self?.toggleControls() }
        pdfView.onStroke = { [weak self] began in
            guard let self else { return }
            self.revealWork?.cancel()
            if began {
                self.concealControls()
            } else if self.reader.tool.inks {
                self.revealAfterWriting()
            } else {
                self.revealControls()
            }
        }
        pdfView.onPagesChanged = { [weak self] in
            self?.syncReader()
            self?.document.updateChangeCount(.done)
        }
        pdfView.onInkChanged = { [weak self] in self?.document.updateChangeCount(.done) }
        pdfView.onScroll = { [weak self] state in self?.scrolled(state) }
        pdfView.onNoteClosed = { [weak self] in self?.revealControls() }
        stage.addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:))))
        view.addInteraction(UIPencilInteraction(delegate: self))

        // Thawed to begin with: nothing but the files behind.
        stage.content.alpha = 0
        controls.alpha = 0
        controls.isHidden = true

        attach(document)
        observe()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _: UITraitCollection) in
            self.refreshFrost()
            self.setNeedsStatusBarAppearanceUpdate()
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        becomeFirstResponder()
    }

    override var canBecomeFirstResponder: Bool { true }
    override var undoManager: UndoManager? { document.undoManager }

    // MARK: Freeze and melt

    /// Frost grows over your files from the window edges, then the pages fade in.
    func freezeIn(animated: Bool) {
        transition += 1
        let generation = transition
        FrostRenderer.shared.surface(size: view.bounds.size, scale: traitCollection.displayScale, dark: isDark) { [weak self] surface in
            guard let self, generation == self.transition else { return }
            self.surfaceKey = surface.key
            self.stage.frost.show(surface, crossfade: false)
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
            self.revealControls()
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
        pdfView.closeNote()
        concealControls()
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
        document.closeReading()
        meltAway { [weak self] in
            self?.presentingViewController?.dismiss(animated: false)
        }
    }

    /// One PDF at a time: another one opened while reading takes this one's place, without thawing in between.
    func show(_ newDocument: ReaderDocument) {
        let old = document
        pdfView.closeNote()
        // The canvases are about to move on to the new PDF, so the old one keeps its strokes for its last save.
        let oldInk = pdfView.inkLayer.annotationsForSaving(in: old.pdf)
        old.inkAnnotations = { oldInk }
        document = newDocument
        attach(newDocument)
        pdfView.toolChanged()
        old.closeReading()
        revealControls()
    }

    private func attach(_ document: ReaderDocument) {
        // Notebooks open with the pen out, ready to write; other PDFs for reading.
        reader.tool = Paper.of(document.pdf) != nil ? .pen : .select
        previousTool = .select
        pdfView.documentUndoManager = document.undoManager
        pdfView.document = document.pdf
        document.inkAnnotations = { [weak self, weak document] in
            guard let self, let document else { return [] }
            return self.pdfView.inkLayer.annotationsForSaving(in: document.pdf)
        }
        pdfView.refit()
        document.onReload = { [weak self] pdf in
            guard let self, self.document === document else { return }
            self.pdfView.document = pdf
            self.pdfView.refit()
            self.syncReader()
        }
        undoObservers.forEach(NotificationCenter.default.removeObserver)
        let center = NotificationCenter.default
        undoObservers = [Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange].map { name in
            center.addObserver(forName: name, object: document.undoManager, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncUndo() }
            }
        }
        syncReader()
        syncUndo()
    }

    // MARK: Surroundings

    override var prefersStatusBarHidden: Bool { isFrozen && Preferences.bars == .hide }
    override var prefersHomeIndicatorAutoHidden: Bool { isFrozen && Preferences.bars == .hide }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation { .fade }
    override var preferredStatusBarStyle: UIStatusBarStyle { isDark ? .lightContent : .darkContent }

    /// Turning the iPad (or resizing its window) keeps your place on the page.
    override func viewWillTransition(to size: CGSize, with coordinator: any UIViewControllerTransitionCoordinator) {
        let place = pdfView.readingPlace
        super.viewWillTransition(to: size, with: coordinator)
        guard let place else { return }
        coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.pdfView.restore(place)
        }, completion: { [weak self] _ in
            // PDFKit settles its layout once more after the turn.
            self?.pdfView.restore(place)
            onMain { self?.pdfView.restore(place) }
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
        }
    }

    private func observe() {
        let center = NotificationCenter.default
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged, .PDFViewDocumentChanged] {
            observers.append(center.addObserver(forName: name, object: pdfView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncReader() }
            })
        }
        observers.append(center.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.preferencesChanged() }
        })
        observers.append(center.addObserver(forName: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshFrost() }
        })
        // “Only Draw with Apple Pencil” may have changed in Settings while Rime was away.
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pdfView.toolChanged() }
        })
    }

    private func preferencesChanged() {
        if Preferences.bars != bars {
            bars = Preferences.bars
            updateBars()
        }
        refreshFrost()
    }

    private func syncReader() {
        guard let pdf = pdfView.document else { return }
        reader.pageCount = pdf.pageCount
        if let page = pdfView.currentPage { reader.pageIndex = pdf.index(for: page) }
        reader.scale = pdfView.scaleFactor
        pdfView.inkLayer.zoomed(to: pdfView.scaleFactor)
    }

    private func syncUndo() {
        reader.canUndo = document.undoManager.canUndo
    }

    // MARK: Controls

    @objc private func hovered(_ gesture: UIHoverGestureRecognizer) {
        if gesture.state == .began || gesture.state == .changed { revealControls() }
    }

    private func scrolled(_ state: UIGestureRecognizer.State) {
        switch state {
        case .began: concealControls()
        case .ended, .cancelled, .failed: if reader.tool != .select { revealControls() }
        default: break
        }
    }

    private func toggleControls() {
        if controlsShown, !keepControls { concealControls() } else { revealControls() }
    }

    /// For testing and screenshots: `-RimeKeepControls YES` keeps the capsule on screen.
    private var keepControls: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "RimeKeepControls")
        #else
        false
        #endif
    }

    private func revealControls() {
        guard isFrozen else { return }
        if !controlsShown {
            controlsShown = true
            controls.isHidden = false
            UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.controls.alpha = 1
            }
        }
        scheduleConceal()
    }

    /// While you read, the controls fade after a moment. While you mark up, they stay until a stroke or a scroll.
    private func scheduleConceal() {
        concealWork?.cancel()
        guard reader.tool == .select, !UIAccessibility.isVoiceOverRunning, !keepControls else { return }
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.reader.hoveringControls || self.pdfView.isEditingNote || self.presentedViewController != nil
                    || Date().timeIntervalSince(self.lastControlsTouch) < 6 {
                    self.scheduleConceal()
                } else {
                    self.concealControls()
                }
            }
        }
        concealWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    /// While you write, the controls stay away; after a pause they come back, for another colour or the eraser.
    private func revealAfterWriting() {
        revealWork?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.revealControls() } }
        revealWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func concealControls() {
        concealWork?.cancel()
        guard controlsShown, !UIAccessibility.isVoiceOverRunning || !isFrozen else { return }
        controlsShown = false
        UIView.animate(withDuration: 0.5, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
            self.controls.alpha = 0
        }, completion: { _ in
            if !self.controlsShown { self.controls.isHidden = true }
        })
    }

    private func perform(_ command: ReaderModel.Command) {
        switch command {
        case .close: close()
        case .zoomIn: pdfView.zoom(to: pdfView.scaleFactor * 1.25)
        case .zoomOut: pdfView.zoom(to: pdfView.scaleFactor / 1.25)
        case .zoomToFit: pdfView.zoomToFit()
        case .undo: document.undoManager.undo()
        case .export(let format): export(format)
        case .tool(let tool): choose(tool)
        case .shape(let kind):
            reader.shape = kind
            choose(.shape)
        case .color(let color):
            reader.colors[reader.tool] = color
        case .ink(let color):
            reader.ink = color
            if reader.tool == .pen { pdfView.toolChanged() } else { choose(.pen) }
        }
        if case .close = command { return }
        revealControls()
    }

    private func choose(_ tool: Tool) {
        if tool != reader.tool { previousTool = reader.tool }
        reader.tool = tool
        pdfView.toolChanged()
        pdfView.applyToolToSelection()
    }

    // MARK: Apple Pencil

    /// Double-tap on Apple Pencil does what it's set to in Settings: swap between the pen and the eraser,
    /// or go back to the previous tool.
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard isFrozen, !isClosing, presentedViewController == nil else { return }
        switch UIPencilInteraction.preferredTapAction {
        case .switchEraser:
            if reader.tool == .eraser {
                perform(.tool(previousTool == .eraser ? .pen : previousTool))
            } else {
                perform(.tool(.eraser))
            }
        case .switchPrevious:
            perform(.tool(previousTool))
        default:
            break
        }
    }

    // MARK: Export

    private func export(_ format: ExportFormat) {
        do {
            let page = pdfView.currentPage
            let url = try Export.write(format, of: document, page: page, ink: page.flatMap { pdfView.inkLayer.drawing(for: $0) })
            let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
            share.popoverPresentationController?.sourceView = controls
            share.popoverPresentationController?.sourceRect = controls.exportButtonRect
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

    @objc func closeReader(_ sender: Any?) { close() }
    @objc func zoomInStep(_ sender: Any?) { perform(.zoomIn) }
    @objc func zoomOutStep(_ sender: Any?) { perform(.zoomOut) }
    @objc func zoomToFit(_ sender: Any?) { perform(.zoomToFit) }
    @objc func zoomActualSize(_ sender: Any?) { pdfView.zoom(to: 1) }
    @objc func previousPage(_ sender: Any?) { pdfView.goToPreviousPage(sender) }
    @objc func nextPage(_ sender: Any?) { pdfView.goToNextPage(sender) }
    @objc func firstPage(_ sender: Any?) { pdfView.goToFirstPage(sender) }
    @objc func lastPage(_ sender: Any?) { pdfView.goToLastPage(sender) }

    @objc func chooseTool(_ sender: UICommand) {
        if let raw = sender.propertyList as? Int, let tool = Tool(rawValue: raw) { perform(.tool(tool)) }
    }

    @objc func chooseShape(_ sender: UICommand) {
        if let raw = sender.propertyList as? Int, let kind = ShapeKind(rawValue: raw) { perform(.shape(kind)) }
    }

    /// Escape puts the pen down.
    @objc func putPenDown(_ sender: Any?) { perform(.tool(.select)) }

    @objc func exportDocument(_ sender: Any?) {
        revealControls()
        let sheet = UIAlertController(title: "Export", message: nil, preferredStyle: .actionSheet)
        for format in ExportFormat.allCases {
            sheet.addAction(UIAlertAction(title: format.title, style: .default) { [weak self] _ in self?.export(format) })
        }
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = controls
        sheet.popoverPresentationController?.sourceRect = controls.exportButtonRect
        present(sheet, animated: true)
    }

    /// File ▸ Open… (⌘O) opens another PDF in this one's place.
    @objc func open(_ sender: Any?) {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf])
        picker.delegate = self
        picker.allowsMultipleSelection = false
        present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        if let url = urls.first { library?.open(url) }
    }

    override var keyCommands: [UIKeyCommand]? {
        guard reader.tool != .select else { return [] }
        let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(putPenDown(_:)))
        escape.wantsPriorityOverSystemBehavior = true
        return [escape]
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        let readerActions: [Selector] = [
            #selector(closeReader(_:)), #selector(open(_:)), #selector(exportDocument(_:)),
            #selector(zoomInStep(_:)), #selector(zoomOutStep(_:)), #selector(zoomToFit(_:)), #selector(zoomActualSize(_:)),
            #selector(chooseTool(_:)), #selector(chooseShape(_:)),
            #selector(previousPage(_:)), #selector(nextPage(_:)), #selector(firstPage(_:)), #selector(lastPage(_:)),
        ]
        if readerActions.contains(action) { return isFrozen && !isClosing }
        return super.canPerformAction(action, withSender: sender)
    }

    override func validate(_ command: UICommand) {
        super.validate(command)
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
