import UIKit
import PDFKit

/// A PDF in Files. Markup is written back into the file and autosaved in place, as Rime does on the Mac.
/// Undo is the document's own, so every change marks it as edited.
final class ReaderDocument: UIDocument {
    private(set) var pdf = PDFDocument()
    private(set) var lastError: Error?
    /// The file was edited elsewhere (on your Mac, say) and has been read again.
    var onReload: ((PDFDocument) -> Void)?
    /// While the PDF is open its pen strokes live on PencilKit canvases; they go back into the file as ink annotations.
    var inkAnnotations: () -> [(index: Int, annotation: PDFAnnotation)] = { [] }
    private var accessingScope = false

    /// Opens the file, holding on to the access Files granted for it until the document closes.
    func openReading(completion: @escaping (Bool) -> Void) {
        accessingScope = fileURL.startAccessingSecurityScopedResource()
        open { [weak self] success in
            if !success { self?.endAccess() }
            completion(success)
        }
    }

    /// Saves any markup, then lets go of the file.
    func closeReading(completion: (() -> Void)? = nil) {
        guard documentState != .closed else {
            endAccess()
            completion?()
            return
        }
        close { [weak self] _ in
            self?.endAccess()
            completion?()
        }
    }

    private func endAccess() {
        if accessingScope { fileURL.stopAccessingSecurityScopedResource() }
        accessingScope = false
    }

    override func load(fromContents contents: Any, ofType typeName: String?) throws {
        guard let data = contents as? Data, let pdf = PDFDocument(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        guard !pdf.isLocked else {
            throw NSError(domain: NSCocoaErrorDomain, code: CocoaError.fileReadNoPermission.rawValue, userInfo: [
                NSLocalizedDescriptionKey: "“\(fileURL.lastPathComponent)” is protected with a password.",
                NSLocalizedRecoverySuggestionErrorKey: "Rime can’t open locked PDFs yet. Open it in Preview to unlock it.",
            ])
        }
        self.pdf = pdf
        onReload?(pdf)
    }

    override func contents(forType typeName: String) throws -> Any {
        try fileData()
    }

    /// The PDF as it should be on disk: with the pen strokes written in. They go into a copy, so the pages on
    /// screen never redraw while saving.
    func fileData() throws -> Data {
        guard let data = pdf.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        let ink = inkAnnotations()
        guard !ink.isEmpty else { return data }
        guard let copy = PDFDocument(data: data) else { throw CocoaError(.fileWriteUnknown) }
        for item in ink { copy.page(at: item.index)?.addAnnotation(item.annotation) }
        guard let full = copy.dataRepresentation() else { throw CocoaError(.fileWriteUnknown) }
        return full
    }

    override func handleError(_ error: Error, userInteractionPermitted: Bool) {
        lastError = error
        super.handleError(error, userInteractionPermitted: userInteractionPermitted)
    }
}
