import AppKit
import PDFKit
import UniformTypeIdentifiers

/// The reading screen: a borderless window the size of the screen, with frost all around the pages.
/// It holds one PDF, or two side by side. It freezes in when Rime is in front and melts away
/// when you switch to another app.
final class ReaderWindowController: NSWindowController, NSWindowDelegate {
    static var all: [ReaderWindowController] {
        NSDocumentController.shared.documents.flatMap(\.windowControllers).compactMap { $0 as? ReaderWindowController }
    }

    /// The window a document is read in, whether it fills the screen or sits beside another.
    static func showing(_ document: ReaderDocument) -> ReaderWindowController? {
        all.first { $0.panes.contains { $0.document === document } }
    }

    private let stage = StageView()
    private(set) var isFrozen = false
    private var surfaceKey: FrostRenderer.Key?
    private var transition = 0
    private var eventMonitor: Any?
    private var bars = Preferences.bars
    /// The PDF that keys and menu commands go to: the one the pointer is over.
    private weak var activePane: ReaderPane?
    /// The file the window belongs to. A PDF read beside it has no window of its own.
    private weak var home: ReaderDocument?
    /// Undo for words typed in the question field, kept out of the PDF's own history.
    private let typingUndo = UndoManager()

    var panes: [ReaderPane] { stage.panes }
    var isSplit: Bool { panes.count > 1 }

    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    private var isDark: Bool {
        (window?.effectiveAppearance ?? NSApp.effectiveAppearance).bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }
    private var focusedPane: ReaderPane? { activePane ?? panes.first }

    init(document: ReaderDocument) {
        super.init(window: IceWindow(screen: NSScreen.main ?? NSScreen.screens[0]))
        shouldCloseDocument = true
        window?.contentView = stage
        window?.delegate = self
        home = document
        installEventMonitor()
        layoutForBars()
        add(ReaderPane(document: document))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Freeze and melt

    override func showWindow(_ sender: Any?) {
        present(animated: true)
    }

    /// Brings the window in. Animated, frost grows over the desktop from the screen edges and then the pages fade in.
    func present(animated: Bool) {
        guard let window else { return }
        // Already frozen (or freezing): just come forward, without cancelling the fade-in in progress.
        if isFrozen, window.isVisible {
            window.makeKeyAndOrderFront(nil)
            return
        }
        transition += 1
        let generation = transition
        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let takingOver = Self.all.contains { $0 !== self && $0.isFrozen }

        FrostRenderer.shared.surface(for: screen, dark: isDark) { [weak self] surface in
            guard let self, generation == self.transition else { return }
            window.setFrame(screen.frame, display: false)
            self.surfaceKey = surface.key
            self.stage.frost.show(surface, crossfade: false)
            Ice.shared.show(surface)
            self.isFrozen = true
            AppDelegate.updatePresentation()
            self.layoutForBars()

            if takingOver || !animated {
                // Another document was already frozen here: swap in place, no thaw in between.
                self.stage.frost.setFrozen(true, duration: 0)
                self.stage.content.alphaValue = 1
                window.alphaValue = 1
                window.makeKeyAndOrderFront(nil)
            } else if self.reduceMotion {
                self.stage.frost.setFrozen(true, duration: 0)
                self.stage.content.alphaValue = 1
                window.alphaValue = 0
                window.makeKeyAndOrderFront(nil)
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.25
                    window.animator().alphaValue = 1
                }
            } else {
                self.stage.frost.setFrozen(false, duration: 0)
                self.stage.content.alphaValue = 0
                window.alphaValue = 1
                window.makeKeyAndOrderFront(nil)
                self.stage.frost.setFrozen(true, duration: 0.95)
                onMain(after: 0.35) { [weak self] in
                    guard let self, generation == self.transition else { return }
                    NSAnimationContext.runAnimationGroup { context in
                        context.duration = 0.55
                        context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                        self.stage.content.animator().alphaValue = 1
                    }
                }
            }
            if let pane = self.focusedPane {
                window.makeFirstResponder(pane.pdfView)
                pane.revealControls()
            }
            for pane in self.panes where pane.asker.holdsCapsule { pane.revealControls() }
            self.closeOtherDocuments()
        }
    }

    /// The reverse: the pages fade, the frost recedes to the edges, and the window steps aside.
    func melt(completion: (() -> Void)? = nil) {
        transition += 1
        let generation = transition
        guard let window, window.isVisible, isFrozen else {
            completion?()
            return
        }
        isFrozen = false
        AppDelegate.updatePresentation()
        for pane in panes {
            pane.pdfView.closeNote()
            pane.concealControls(hideCursor: false)
        }

        let finish = { [weak self] in
            if let self, generation == self.transition {
                window.orderOut(nil)
                window.alphaValue = 1
                self.stage.content.alphaValue = 1
            }
            completion?()
        }
        if reduceMotion {
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.2
                window.animator().alphaValue = 0
            }, completionHandler: { MainActor.assumeIsolated { finish() } })
        } else {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.22
                self.stage.content.animator().alphaValue = 0
            }
            stage.frost.setFrozen(false, duration: 0.6) { finish() }
        }
    }

    func appDidBecomeActive() {
        if isFrozen, window?.isVisible == true {
            refreshFrost()
        } else {
            present(animated: true)
        }
    }

    /// ⌘W: with two PDFs open, the one you're pointing at closes and the other takes the screen again.
    /// With one, the whole window melts away.
    func closeCommand() {
        if isSplit, let pane = focusedPane {
            close(pane)
        } else {
            closeWithMelt()
        }
    }

    /// Closing saves first (Rime autosaves like Preview), then melts the ice away.
    func closeWithMelt() {
        guard let document = document as? NSDocument else {
            close()
            return
        }
        document.canClose(withDelegate: self, shouldClose: #selector(closeDecision(_:shouldClose:contextInfo:)), contextInfo: nil)
    }

    @objc private func closeDecision(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        guard shouldClose else { return }
        melt { document.close() }
    }

    /// One screen of reading at a time: once this window holds the screen, other windows save and close.
    private func closeOtherDocuments() {
        for other in Self.all where other !== self {
            (other.document as? ReaderDocument)?.closeAfterSaving()
        }
    }

    // MARK: Two side by side

    /// Asks for a PDF to read beside the one on screen.
    @objc func openBeside(_ sender: Any?) {
        guard panes.count == 1, let lead = panes.first?.document else {
            NSSound.beep()
            return
        }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.prompt = "Open Beside"
        panel.message = "Choose a PDF to read beside “\(lead.displayName ?? "this one")”."
        panel.directoryURL = lead.fileURL?.deletingLastPathComponent()
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            onMain { self?.openBeside(url) }
        }
    }

    /// Opens `url` on the right. If two PDFs are already open, the one that isn't `keeping` makes room for it.
    func openBeside(_ url: URL, keeping kept: ReaderDocument? = nil, completion: RimeDocumentController.Completion? = nil) {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: false) { [weak self] document, wasOpen, error in
            onMain {
                if let completion {
                    completion(document, wasOpen, error)
                } else if let error {
                    NSApp.presentError(error)
                }
                guard let self, let document = document as? ReaderDocument else { return }
                if !self.isSplit {
                    self.show(beside: document)
                } else if !self.panes.contains(where: { $0.document === document }),
                          let leaving = self.panes.first(where: { $0.document !== kept }) {
                    self.close(leaving) { [weak self] in self?.show(beside: document) }
                } else {
                    Self.closeIfUnseen(document)
                }
            }
        }
    }

    /// A document opened for a pane that never came, closed again so it doesn't linger without a window.
    private static func closeIfUnseen(_ document: ReaderDocument) {
        if document.windowControllers.isEmpty, showing(document) == nil { document.close() }
    }

    private func show(beside document: ReaderDocument) {
        guard panes.count == 1, document.windowControllers.allSatisfy({ $0 === self }) else {
            NSSound.beep()
            Self.closeIfUnseen(document)
            return
        }
        let pane = ReaderPane(document: document)
        let animated = isFrozen && window?.isVisible == true && !reduceMotion
        rearrange(animated: animated) {
            add(pane)
            pane.view.alphaValue = animated ? 0 : 1
        }
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.5
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                pane.view.animator().alphaValue = 1
            }
        }
        focus(pane)
        for other in panes where other !== pane { other.concealControls(hideCursor: false) }
        pane.revealControls()
    }

    /// Closes one of two PDFs; the other glides back to the middle of the screen.
    func close(_ pane: ReaderPane, then completion: (@MainActor () -> Void)? = nil) {
        guard isSplit else {
            closeWithMelt()
            return
        }
        let shared = panes.contains { $0 !== pane && $0.document === pane.document }
        let remove = { [weak self] in
            guard let self, self.panes.contains(where: { $0 === pane }) else { return }
            pane.stopReading()
            pane.document.undoManager?.removeAllActions(withTarget: pane.pdfView)
            if !shared, pane.document === self.home,
               let heir = self.panes.first(where: { $0 !== pane })?.document {
                // The window belonged to this file; it passes to the one that stays.
                pane.document.removeWindowController(self)
                heir.addWindowController(self)
                self.home = heir
            }
            let animated = self.isFrozen && self.window?.isVisible == true && !self.reduceMotion
            let finish = { [weak self] in
                guard let self else { return }
                self.rearrange(animated: animated) { self.stage.remove(pane) }
                if !shared { pane.document.close() }
                if let staying = self.panes.first { self.focus(staying) }
                completion?()
            }
            guard animated else { return finish() }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.22
                pane.view.animator().alphaValue = 0
                pane.controls.animator().alphaValue = 0
            }, completionHandler: { MainActor.assumeIsolated { finish() } })
        }
        if shared {
            remove()
        } else {
            pane.document.prepareToClose { shouldClose in
                onMain { if shouldClose { remove() } }
            }
        }
    }

    private func add(_ pane: ReaderPane) {
        pane.reader.perform = { [weak self, weak pane] command in
            guard let self, let pane else { return }
            self.perform(command, in: pane)
        }
        stage.add(pane)
        activePane = activePane ?? pane
    }

    /// Changes which panes are on screen. Panes that showed whole pages keep showing whole pages at their new size:
    /// those that get smaller zoom out first, those that get bigger zoom in once they've grown.
    private func rearrange(animated: Bool, _ change: () -> Void) {
        let fitted = panes.filter(\.pdfView.isFitted)
        let atTop = panes.filter(\.pdfView.isAtTop)
        let refit = { (pane: ReaderPane, scale: CGFloat) in
            pane.pdfView.zoom(to: scale)
            if atTop.contains(where: { $0 === pane }) { pane.pdfView.scrollToTop() }
        }
        change()
        for pane in panes { pane.reader.isSplit = isSplit }
        for pane in fitted where panes.contains(where: { $0 === pane }) {
            let fit = pane.pdfView.fitScale(for: stage.size(of: pane))
            if fit < pane.pdfView.scaleFactor { refit(pane, fit) }
        }
        stage.arrange(animated: animated) { [weak self] in
            guard let self else { return }
            for pane in fitted where self.panes.contains(where: { $0 === pane }) {
                refit(pane, pane.pdfView.fitScale)
            }
        }
    }

    private func focus(_ pane: ReaderPane) {
        activePane = pane
        guard let window else { return }
        if let responder = window.firstResponder as? NSView, responder.isDescendant(of: pane.view) { return }
        window.makeFirstResponder(pane.pdfView)
    }

    /// Whatever the pointer is over becomes the PDF that keys and menus act on, and shows its controls.
    private func pointerMoved(to location: NSPoint) {
        // A question being typed keeps its PDF, wherever the pointer goes. The controls can reach past the middle
        // when a pane is narrow; while on them, they keep their PDF too.
        guard let pane = panes.first(where: \.asker.isTyping) ?? panes.first(where: \.reader.hoveringControls) ?? stage.pane(at: stage.convert(location, from: nil)) else { return }
        if pane !== activePane { focus(pane) }
        for other in panes where other !== pane { other.concealControlsIfIdle(hideCursor: false) }
        pane.revealControls()
    }

    // MARK: Surroundings

    /// Pages always avoid the notch, and the menu bar and Dock too when those stay visible.
    func layoutForBars() {
        guard let screen = window?.screen ?? NSScreen.main else { return }
        var insets = NSEdgeInsets(top: screen.safeAreaInsets.top, left: 0, bottom: 0, right: 0)
        if Preferences.bars == .show {
            let frame = screen.frame, visible = screen.visibleFrame
            insets.top = max(insets.top, frame.maxY - visible.maxY)
            insets.bottom = visible.minY - frame.minY
            insets.left = visible.minX - frame.minX
            insets.right = frame.maxX - visible.maxX
        }
        stage.insets = insets
    }

    func preferencesChanged() {
        guard Preferences.bars != bars else { return }
        bars = Preferences.bars
        AppDelegate.updatePresentation()
        layoutForBars()
        // The bars take a moment to come back before their final size is known.
        onMain(after: 0.5) { [weak self] in self?.layoutForBars() }
    }

    func screenChanged() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        window.setFrame(screen.frame, display: true)
        layoutForBars()
        refreshFrost()
    }

    /// Re-renders the frost after the wallpaper, appearance or screen changed.
    func refreshFrost() {
        guard isFrozen, let screen = window?.screen else { return }
        guard FrostRenderer.key(for: screen, dark: isDark) != surfaceKey else { return }
        FrostRenderer.shared.surface(for: screen, dark: isDark) { [weak self] surface in
            guard let self, self.isFrozen else { return }
            self.surfaceKey = surface.key
            self.stage.frost.show(surface, crossfade: true)
            Ice.shared.show(surface)
        }
    }

    // MARK: Controls

    private func installEventMonitor() {
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, event.window === self.window else { return event }
                switch event.type {
                case .mouseMoved, .leftMouseDown, .rightMouseDown:
                    self.pointerMoved(to: event.locationInWindow)
                case .leftMouseDragged:
                    self.focusedPane?.revealControls()
                case .scrollWheel:
                    for pane in self.panes where !pane.reader.hoveringControls && !pane.asker.holdsCapsule { pane.concealControls(hideCursor: true) }
                case .keyDown where event.keyCode == 53 && self.escapeFromAsking():
                    return nil
                case .keyDown where event.keyCode == 53 && self.panes.contains(where: { $0.reader.tool != .select }):
                    // Escape puts the pen down.
                    for pane in self.panes { pane.reader.tool = .select }
                    return nil
                default:
                    break
                }
                return event
            }
        }
    }

    /// Escape goes to a question or menu that's open first, then to the tool in hand, then to an open answer.
    private func escapeFromAsking() -> Bool {
        // While a word is still being composed, Escape belongs to the keyboard.
        if (window?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        guard let pane = focusedPane else { return false }
        let busy = pane.asker.wantsKeyboard || pane.asker.selection != nil
        if !busy, panes.contains(where: { $0.reader.tool != .select }) { return false }
        return pane.asker.escape()
    }

    private func perform(_ command: ReaderModel.Command, in pane: ReaderPane) {
        let pdfView = pane.pdfView
        switch command {
        case .zoomIn: pdfView.zoom(to: pdfView.scaleFactor * 1.25)
        case .zoomOut: pdfView.zoom(to: pdfView.scaleFactor / 1.25)
        case .zoomToFit: pdfView.zoom(to: pdfView.fitScale)
        case .export: pane.document.export(page: pdfView.currentPage)
        case .openBeside: openBeside(nil)
        case .close: close(pane)
        case .ask:
            focus(pane)
            pane.asker.toggle()
        case .tool(let tool): choose(tool, in: pane)
        case .shape(let kind):
            pane.reader.shape = kind
            choose(.shape, in: pane)
        case .color(let color):
            pane.reader.colors[pane.reader.tool] = color
        }
    }

    private func choose(_ tool: Tool, in pane: ReaderPane) {
        pane.reader.tool = tool
        pane.asker.hideSelectionMenu()
        pane.pdfView.applyToolToSelection()
        focus(pane)
        window?.makeFirstResponder(pane.pdfView)
    }

    // MARK: Menu actions (they act on the PDF the pointer is over)

    @objc func zoomInStep(_ sender: Any?) { focusedPane.map { perform(.zoomIn, in: $0) } }
    @objc func zoomOutStep(_ sender: Any?) { focusedPane.map { perform(.zoomOut, in: $0) } }
    @objc func zoomToFit(_ sender: Any?) { focusedPane.map { perform(.zoomToFit, in: $0) } }
    @objc func ask(_ sender: Any?) { focusedPane.map { perform(.ask, in: $0) } }
    @objc func zoomActualSize(_ sender: Any?) { focusedPane?.pdfView.zoom(to: 1) }

    @objc func chooseTool(_ sender: NSMenuItem) {
        if let tool = Tool(rawValue: sender.tag), let pane = focusedPane { perform(.tool(tool), in: pane) }
    }

    @objc func chooseShape(_ sender: NSMenuItem) {
        if let kind = ShapeKind(rawValue: sender.tag), let pane = focusedPane { perform(.shape(kind), in: pane) }
    }

    // These would otherwise reach only the window's own document, which is the left PDF.
    @objc func exportDocument(_ sender: Any?) { focusedPane.map { perform(.export, in: $0) } }
    @objc func save(_ sender: Any?) { focusedPane?.document.save(sender) }

    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let reader = focusedPane?.reader
        switch item.action {
        case #selector(chooseTool(_:)):
            item.state = reader?.tool.rawValue == item.tag ? .on : .off
        case #selector(chooseShape(_:)):
            item.state = reader?.tool == .shape && reader?.shape.rawValue == item.tag ? .on : .off
        case #selector(openBeside(_:)):
            return panes.count == 1
        default:
            break
        }
        return true
    }

    // MARK: Window

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        if window.firstResponder is NSTextView { return typingUndo }
        return focusedPane?.document.undoManager ?? (document as? NSDocument)?.undoManager
    }

    func windowWillClose(_ notification: Notification) {
        isFrozen = false
        transition += 1
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
        // A PDF read beside the window's own has no window of its own, so it closes with this one.
        for pane in panes {
            pane.stopReading()
            if pane.document !== home { pane.document.closeAfterSaving() }
        }
        onMain { AppDelegate.updatePresentation() }
    }
}
