import AppKit

/// Opens PDFs the Rime way: one fills the screen, and two opened together sit side by side.
final class RimeDocumentController: NSDocumentController {
    typealias Completion = (NSDocument?, Bool, Error?) -> Void
    private var arriving: [(url: URL, completion: Completion)] = []

    /// PDFs picked together, in the Open panel or in Finder, arrive here one after another in the same turn
    /// of the run loop. They're gathered up and opened as a pair. Rime shows two at most.
    override func openDocument(withContentsOf url: URL, display displayDocument: Bool, completionHandler: @escaping Completion) {
        guard displayDocument else {
            super.openDocument(withContentsOf: url, display: false, completionHandler: completionHandler)
            return
        }
        arriving.append((url, completionHandler))
        if arriving.count == 1 { onMain { self.openArrivals() } }
    }

    private func openArrivals() {
        let batch = arriving
        arriving = []
        guard let first = batch.first else { return }
        for extra in batch.dropFirst(2) { extra.completion(nil, false, CocoaError(.userCancelled)) }
        super.openDocument(withContentsOf: first.url, display: true) { document, wasOpen, error in
            first.completion(document, wasOpen, error)
            guard batch.count > 1 else { return }
            let second = batch[1]
            onMain {
                guard let document = document as? ReaderDocument, let controller = ReaderWindowController.showing(document) else {
                    second.completion(nil, false, CocoaError(.userCancelled))
                    return
                }
                controller.openBeside(second.url, keeping: document, completion: second.completion)
            }
        }
    }
}
