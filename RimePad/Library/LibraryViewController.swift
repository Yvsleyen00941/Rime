import UIKit
import SwiftUI
import UniformTypeIdentifiers

/// The first thing you see: your PDFs in the system's document browser, as the Mac starts with the Open panel.
/// Picking one freezes it in over the browser. New Notes makes a notebook of blank paper to write in.
final class LibraryViewController: UIDocumentBrowserViewController, UIDocumentBrowserViewControllerDelegate {
    private(set) weak var reader: ReaderViewController?
    private var pendingURL: URL?
    private var hasAppeared = false

    init() {
        super.init(forOpening: [.pdf])
        delegate = self
        allowsDocumentCreation = true
        localizedCreateDocumentActionTitle = "New Notes"
        defaultDocumentAspectRatio = Paper.a4.width / Paper.a4.height
        allowsPickingMultipleItems = false
        let settings = UIBarButtonItem(image: UIImage(systemName: "gearshape"), primaryAction: UIAction { [weak self] _ in
            self?.showSettings()
        })
        settings.accessibilityLabel = "Settings"
        additionalLeadingNavigationBarButtonItems = [settings]
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        FrostRenderer.shared.prewarm(size: view.bounds.size, scale: traitCollection.displayScale, dark: traitCollection.userInterfaceStyle == .dark)
        if let url = pendingURL {
            pendingURL = nil
            reveal(url)
        }
        #if DEBUG
        // For testing and screenshots: `-RimeOpen <name>` opens a PDF from Rime's own folder at launch, and
        // `-RimeOpenBeside <name>` another one beside it. With `-RimeFakeGemini YES` questions get make-believe answers.
        if let name = UserDefaults.standard.string(forKey: "RimeOpen"), !name.isEmpty, !openedAtLaunch {
            openedAtLaunch = true
            if UserDefaults.standard.bool(forKey: "RimeFakeGemini") {
                FakeGemini.takeOver()
                GeminiKey.pretend("made-up-key")
            }
            open(URL.documentsDirectory.appending(path: name))
            if let other = UserDefaults.standard.string(forKey: "RimeOpenBeside"), !other.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.open(URL.documentsDirectory.appending(path: other), beside: true) }
            }
        }
        #endif
    }

    #if DEBUG
    private var openedAtLaunch = false
    #endif

    // MARK: Opening

    func documentBrowser(_ controller: UIDocumentBrowserViewController, didPickDocumentsAt documentURLs: [URL]) {
        if let url = documentURLs.first { open(url) }
    }

    // MARK: New notes

    /// New Notes: lined or plain paper, made here and put in the folder you're browsing.
    func documentBrowser(_ controller: UIDocumentBrowserViewController, didRequestDocumentCreationWithHandler importHandler: @escaping (URL?, UIDocumentBrowserViewController.ImportMode) -> Void) {
        let choice = UIAlertController(title: "New Notes", message: nil, preferredStyle: .alert)
        for paper in Paper.allCases {
            let action = UIAlertAction(title: paper.title, style: .default) { [weak self] _ in
                do {
                    importHandler(try Self.makeNotebook(paper), .move)
                } catch {
                    importHandler(nil, .none)
                    self?.showError(error)
                }
            }
            choice.addAction(action)
            if paper == .lined { choice.preferredAction = action }
        }
        choice.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in importHandler(nil, .none) })
        topmost.present(choice, animated: true)
    }

    private static func makeNotebook(_ paper: Paper) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: "Notes.pdf")
        try paper.notebook().write(to: url)
        return url
    }

    func documentBrowser(_ controller: UIDocumentBrowserViewController, didImportDocumentAt sourceURL: URL, toDestinationURL destinationURL: URL) {
        open(destinationURL)
    }

    func documentBrowser(_ controller: UIDocumentBrowserViewController, failedToImportDocumentAt documentURL: URL, error: (any Error)?) {
        showError(error ?? CocoaError(.fileWriteUnknown))
    }

    /// A PDF sent from Files or another app: shown in the browser first, then opened.
    func reveal(_ url: URL) {
        guard hasAppeared else {
            pendingURL = url
            return
        }
        revealDocument(at: url, importIfNeeded: true) { [weak self] revealed, error in
            onMain {
                if let revealed {
                    self?.open(revealed)
                } else if let error {
                    self?.showError(error)
                }
            }
        }
    }

    /// Opens a PDF. While you're reading, it takes the place of the one on screen, or comes beside it.
    func open(_ url: URL, beside: Bool = false) {
        if let reader, !reader.isClosing, reader.isReading(url) {
            if beside { showAlreadyOpen(url) }
            return
        }
        let document = ReaderDocument(fileURL: url)
        document.openReading { [weak self] success in
            guard let self else { return }
            guard success else {
                self.showError(document.lastError ?? CocoaError(.fileReadUnknown))
                return
            }
            if let reader = self.reader, !reader.isClosing {
                if beside { reader.show(beside: document) } else { reader.show(document) }
                return
            }
            let reader = ReaderViewController(document: document)
            reader.library = self
            self.reader = reader
            self.topmost.present(reader, animated: false) {
                reader.freezeIn(animated: true)
                #if DEBUG
                AskCheck.runIfAsked(reader)
                #endif
            }
        }
    }

    // MARK: Settings

    func showSettings() {
        let top = topmost
        guard !(top is SettingsController) else { return }
        top.present(SettingsController(), animated: true)
    }

    private var topmost: UIViewController {
        var top: UIViewController = self
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }

    /// A PDF can't be beside itself: both would be writing in the same file.
    private func showAlreadyOpen(_ url: URL) {
        let alert = UIAlertController(title: "“\(url.deletingPathExtension().lastPathComponent)” is already open", message: "Choose another PDF to read beside it.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        topmost.present(alert, animated: true)
    }

    private func showError(_ error: Error) {
        let error = error as NSError
        let alert = UIAlertController(title: error.localizedDescription, message: error.localizedRecoverySuggestion, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        topmost.present(alert, animated: true)
    }
}

final class SettingsController: UIHostingController<SettingsView> {
    init() {
        super.init(rootView: SettingsView())
        modalPresentationStyle = .formSheet
        preferredContentSize = CGSize(width: 560, height: 500)
    }

    @MainActor required dynamic init?(coder: NSCoder) { fatalError("init(coder:) is not used") }
}
