import UIKit
import PDFKit

/// One PDF on the ice: its file, its pages, its own controls and the answers to your questions about it.
/// The reader holds one pane, or two side by side.
@MainActor
final class ReaderPane {
    let document: ReaderDocument
    let reader = ReaderModel()
    let pdfView = RimePDFView(frame: .zero)
    /// Holds the PDF view with its answers over it. The stage gives it the whole reading area, or its half.
    let view = UIView()
    let controls: ControlsStrip
    let asker: Asker
    let askLayer: AskLayer
    /// The tool before the current one, for Apple Pencil's double-tap.
    var previousTool: Tool = .select
    private weak var owner: ReaderViewController?
    private var controlsShown = false
    private var concealWork: DispatchWorkItem?
    private var revealWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    /// The capsule's menus (export, and colours or shapes in a narrow window) give no sign they're open,
    /// so the controls stay a while after any touch on them.
    private var lastControlsTouch = Date.distantPast

    init(document: ReaderDocument) {
        self.document = document
        asker = Asker(pdfView: pdfView)
        askLayer = AskLayer(asker: asker, pdfView: pdfView)
        controls = ControlsStrip(reader: reader, asker: asker)
        controls.alpha = 0
        controls.isHidden = true
        pdfView.reader = reader
        for part in [pdfView, askLayer] {
            part.frame = view.bounds
            part.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(part)
        }

        // Notebooks open with the pen out, ready to write; other PDFs for reading.
        reader.tool = Paper.of(document.pdf) != nil ? .pen : .select
        pdfView.documentUndoManager = document.undoManager
        pdfView.document = document.pdf
        pdfView.refit()
        document.inkAnnotations = { [weak self] in self?.ink ?? [] }
        document.onReload = { [weak self] in self?.documentDidReload($0) }
        listen()
        observe()
        syncReader()
        syncUndo()
    }

    /// What's written on the pages now, for the file.
    private var ink: [(index: Int, annotation: PDFAnnotation)] { pdfView.inkLayer.annotationsForSaving(in: document.pdf) }

    /// Joins the reader that shows it. `ground` is the frost behind the pages.
    func settle(in owner: ReaderViewController, over ground: UIView) {
        self.owner = owner
        pdfView.presenter = owner
        owner.addChild(controls.host)
        controls.host.didMove(toParent: owner)
        askLayer.settle(in: owner, over: ground)
        pdfView.toolChanged()
    }

    /// Saves the markup and lets go of the file. The pages stay on screen until `leave()`.
    func closeDocument() {
        pdfView.closeNote()
        asker.close()
        // The canvases may be gone before the last save asks for them, so the file gets its strokes now.
        let ink = ink
        document.inkAnnotations = { ink }
        document.onReload = nil
        document.closeReading()
    }

    /// Off the screen for good.
    func leave() {
        concealWork?.cancel()
        revealWork?.cancel()
        askLayer.stop()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        controls.host.willMove(toParent: nil)
        view.removeFromSuperview()
        controls.removeFromSuperview()
        controls.host.removeFromParent()
    }

    private func listen() {
        controls.onTouch = { [weak self] in
            self?.lastControlsTouch = Date()
            self?.revealControls()
        }
        pdfView.takesTap = { [weak self] in
            // While you're typing a question, a tap on the page only puts the keyboard away.
            guard let owner = self?.owner, owner.panes.contains(where: { $0.asker.isTyping }) else { return false }
            return owner.becomeFirstResponder()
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
        pdfView.questions = { [weak asker] selection in
            guard let asker, GeminiKey.exists else { return [] }
            let quick = Asker.Quick.allCases.map { quick in
                UIAction(title: quick.label, image: quick == .explain ? UIImage(systemName: "snowflake") : nil) { _ in
                    asker.ask(quick, about: selection)
                }
            }
            return quick + [UIAction(title: "Ask…") { _ in asker.ask(about: selection) }]
        }
        asker.needsCapsule = { [weak self] in self?.revealControls() }
        followKeyboard()
    }

    private func observe() {
        let center = NotificationCenter.default
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged, .PDFViewDocumentChanged] {
            observers.append(center.addObserver(forName: name, object: pdfView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncReader() }
            })
        }
        for name in [Notification.Name.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            observers.append(center.addObserver(forName: name, object: document.undoManager, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncUndo() }
            })
        }
        // “Only Draw with Apple Pencil” may have changed in Settings while Rime was away.
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.pdfView.toolChanged() }
        })
    }

    private func documentDidReload(_ pdf: PDFDocument) {
        pdfView.document = pdf
        pdfView.refit()
        asker.documentDidReload()
        syncReader()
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

    func choose(_ tool: Tool) {
        if tool != reader.tool { previousTool = reader.tool }
        reader.tool = tool
        pdfView.toolChanged()
        pdfView.applyToolToSelection()
    }

    /// While a question is being typed the capsule sits above the keyboard. It stays up until the keyboard has gone
    /// down, so the two move together.
    private func followKeyboard() {
        let typing = withObservationTracking { asker.wantsKeyboard } onChange: { [weak self] in
            onMain { self?.followKeyboard() }
        }
        if typing {
            controls.risesWithKeyboard = true
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, !self.asker.wantsKeyboard else { return }
                self.controls.risesWithKeyboard = false
            }
        }
    }

    // MARK: Showing and hiding the controls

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

    func revealControls() {
        guard let owner, owner.isFrozen else { return }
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
                if self.reader.hoveringControls || self.pdfView.isEditingNote || self.owner?.presentedViewController != nil
                    || self.asker.holdsCapsule || Date().timeIntervalSince(self.lastControlsTouch) < 6 {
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

    /// A question you're asking stays on screen, unless the PDF itself is leaving.
    func concealControls(leaving: Bool = false) {
        guard leaving || !asker.holdsCapsule && !UIAccessibility.isVoiceOverRunning else { return }
        concealWork?.cancel()
        guard controlsShown else { return }
        controlsShown = false
        UIView.animate(withDuration: leaving ? 0.2 : 0.5, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction], animations: {
            self.controls.alpha = 0
        }, completion: { _ in
            if !self.controlsShown { self.controls.isHidden = true }
        })
    }
}
