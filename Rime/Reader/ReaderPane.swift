import AppKit
import PDFKit
import SwiftUI

/// One PDF on the ice: its file, the view it's read in, its own controls and the answers to your questions about it.
/// A reader window holds one pane, or two side by side.
@MainActor
final class ReaderPane {
    let document: ReaderDocument
    let reader = ReaderModel()
    let pdfView = RimePDFView(frame: .zero)
    /// Holds the PDF view. The stage gives it the whole reading area, or its half.
    let view = NSView()
    let controls: NSView
    let asker: Asker
    private let askLayer: AskLayer
    private var controlsShown = true
    private var concealWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []

    init(document: ReaderDocument) {
        self.document = document
        asker = Asker(pdfView: pdfView)
        askLayer = AskLayer(asker: asker, pdfView: pdfView)
        pdfView.document = document.pdf
        pdfView.reader = reader
        pdfView.file = document
        pdfView.frame = view.bounds
        pdfView.autoresizingMask = [.width, .height]
        view.addSubview(pdfView)
        askLayer.frame = view.bounds
        askLayer.autoresizingMask = [.width, .height]
        view.addSubview(askLayer)
        let controls = NSHostingView(rootView: ControlCapsule(reader: reader, asker: asker))
        controls.sizingOptions = [.intrinsicContentSize]
        self.controls = controls
        asker.needsCapsule = { [weak self] in self?.revealControls() }

        let center = NotificationCenter.default
        for name in [Notification.Name.PDFViewPageChanged, .PDFViewScaleChanged, .PDFViewDocumentChanged] {
            observers.append(center.addObserver(forName: name, object: pdfView, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncReader() }
            })
        }
        observers.append(center.addObserver(forName: ReaderDocument.didReload, object: document, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.documentDidReload() }
        })
        syncReader()
    }

    /// Called when the pane leaves the screen for good.
    func stopReading() {
        concealWork?.cancel()
        asker.close()
        askLayer.stop()
        pdfView.closeNote()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    private func documentDidReload() {
        pdfView.document = document.pdf
        pdfView.refit()
        asker.documentDidReload()
        syncReader()
    }

    private func syncReader() {
        guard let pdf = pdfView.document else { return }
        reader.pageCount = pdf.pageCount
        if let page = pdfView.currentPage { reader.pageIndex = pdf.index(for: page) }
        reader.scale = pdfView.scaleFactor
    }

    // MARK: Controls

    func revealControls() {
        if !controlsShown {
            controlsShown = true
            controls.isHidden = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.2
                self.controls.animator().alphaValue = 1
            }
        }
        scheduleConceal()
    }

    /// Fades the controls, unless the pointer is on them, a note is open or a question is being asked.
    func concealControlsIfIdle(hideCursor: Bool) {
        if reader.hoveringControls || pdfView.isEditingNote || asker.holdsCapsule {
            if controlsShown { scheduleConceal() }
        } else {
            concealControls(hideCursor: hideCursor)
        }
    }

    func concealControls(hideCursor: Bool) {
        concealWork?.cancel()
        guard controlsShown else { return }
        controlsShown = false
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.5
            self.controls.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.controlsShown else { return }
                self.controls.isHidden = true
            }
        })
        if hideCursor, pdfView.window?.isKeyWindow == true, reader.tool == .select {
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    private func scheduleConceal() {
        concealWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.concealControlsIfIdle(hideCursor: true) }
        }
        concealWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
    }
}
