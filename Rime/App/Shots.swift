#if DEBUG
import AppKit
import ScreenCaptureKit

/// Debug builds only. Opened with `-RimeShots <folder>`, Rime photographs its own window for the
/// README and the website, then quits. Only Rime's window is captured, so no permission is needed.
@MainActor
enum Shots {
    static func runIfAsked() {
        guard let path = UserDefaults.standard.string(forKey: "RimeShots") else { return }
        Task { await run(into: URL(fileURLWithPath: path, isDirectory: true)) }
    }

    private static func run(into folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApp.appearance = NSAppearance(named: .aqua)
        guard let controller = await frozenReader(), let window = controller.window,
              let stage = window.contentView as? StageView else {
            quit()
            return
        }
        let pane = controller.panes[0]
        let reader = pane.reader
        reader.hoveringControls = true

        // The sharpest screen with the notch, whichever one Rime opened on.
        if let builtIn = NSScreen.screens.first(where: isBuiltIn), window.screen != builtIn {
            window.setFrame(builtIn.frame, display: true)
            controller.screenChanged()
            pane.pdfView.refit()
        }
        await pause(3)

        // Reading with the pen picked up: the capsule shows the highlighter's colours.
        reader.perform(.tool(.highlight))
        await pause(1)
        await capture(window, "light-controls", into: folder)

        // The controls fade, and only the page is left.
        reader.perform(.tool(.select))
        reader.hoveringControls = false
        await pause(3)
        await capture(window, "light-reading", into: folder)

        // Zoomed out: the pages float on the ice.
        pane.pdfView.zoom(to: pane.pdfView.fitScale * 0.62)
        await pause(1.5)
        await capture(window, "light-pages", into: folder)

        // Dark Mode.
        pane.pdfView.zoom(to: pane.pdfView.fitScale)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        await pause(3)
        await capture(window, "dark-reading", into: folder)
        reader.hoveringControls = true
        wiggle(window)
        reader.perform(.tool(.shape))
        await pause(1)
        await capture(window, "dark-controls", into: folder)
        reader.perform(.tool(.select))

        // The freeze, slowed down, without the pages: frost growing in from the edges.
        NSApp.appearance = NSAppearance(named: .aqua)
        await pause(2.5)
        stage.content.alphaValue = 0
        pane.controls.isHidden = true
        stage.frost.setFrozen(false, duration: 0)
        await pause(0.5)
        stage.frost.setFrozen(true, duration: 6)
        for (i, delay) in [0.45, 0.3, 0.3].enumerated() {
            await pause(delay)
            await capture(window, "freezing-\(i + 1)", into: folder)
        }
        await pause(5)
        quit()
    }

    // MARK: Two side by side

    /// Opened with two PDFs and `-RimeSplitCheck <folder>`: walks through reading two PDFs side by side,
    /// photographing each step and writing what it found to check.txt. The window sits below the desktop
    /// meanwhile, so the run doesn't cover the screen.
    static func runSplitCheckIfAsked() {
        guard let path = UserDefaults.standard.string(forKey: "RimeSplitCheck") else { return }
        Task { await splitCheck(into: URL(fileURLWithPath: path, isDirectory: true)) }
    }

    /// Pictures or a self-check are being made: the window stays below the desktop.
    static var isChecking: Bool {
        ["RimeShots", "RimeSplitCheck", "RimeAskCheck"].contains { UserDefaults.standard.string(forKey: $0) != nil }
    }

    private static func splitCheck(into folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApp.appearance = NSAppearance(named: .aqua)
        var lines: [String] = []
        func note(_ line: String) { lines.append(line) }
        defer { try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("check.txt"), atomically: true, encoding: .utf8) }

        guard let controller = await frozenReader(), let window = controller.window else {
            note("FAIL no frozen reader")
            return quit()
        }
        for _ in 0..<50 where controller.panes.count < 2 { await pause(0.2) }
        func describe() -> String {
            let names = controller.panes.map { pane in
                "\(pane.document.displayName ?? "?") @\(String(format: "%.2f", pane.pdfView.scaleFactor)) fit \(String(format: "%.2f", pane.pdfView.fitScale)) split=\(pane.reader.isSplit) frame=\(NSStringFromRect(pane.view.frame))"
            }
            let docs = NSDocumentController.shared.documents.map { $0.displayName ?? "?" }
            return "panes=[\(names.joined(separator: " | "))] window=\((controller.document as? NSDocument)?.displayName ?? "-") docs=\(docs)"
        }
        func point(atFraction x: CGFloat) {
            guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: window.frame.width * x, y: window.frame.height * 0.5),
                                                 modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
            else { return }
            NSApp.postEvent(event, atStart: false)
        }
        func undoTarget() -> String {
            let manager = controller.windowWillReturnUndoManager(window)
            return controller.panes.first { $0.document.undoManager === manager }?.document.displayName ?? "none"
        }

        note("opened: \(describe())")
        guard controller.panes.count == 2 else {
            note("FAIL expected two panes")
            return quit()
        }
        let left = controller.panes[0], right = controller.panes[1]
        let rightURL = right.document.fileURL
        await pause(2.5)
        await capture(window, "1-opened-together", into: folder)

        point(atFraction: 0.25)
        await pause(0.7)
        note("pointer left: undo goes to \(undoTarget()), left controls alpha \(left.controls.alphaValue) hidden \(left.controls.isHidden), right alpha \(right.controls.alphaValue)")
        await capture(window, "2-pointer-left", into: folder)

        // A selection on the left survives the pointer moving over to the right.
        if let page = left.pdfView.document?.page(at: 0) {
            left.pdfView.setCurrentSelection(page.selection(for: page.bounds(for: .cropBox).insetBy(dx: 40, dy: 200)), animate: false)
        }
        point(atFraction: 0.75)
        await pause(0.7)
        note("pointer right: undo goes to \(undoTarget()), left selection kept \(left.pdfView.currentSelection?.string?.isEmpty == false), right alpha \(right.controls.alphaValue), left alpha \(left.controls.alphaValue)")
        await capture(window, "3-pointer-right", into: folder)
        left.pdfView.clearSelection()

        // Marking up the right PDF goes into the right PDF's file and undo history only.
        if let page = right.pdfView.document?.page(at: 0) {
            right.reader.tool = .highlight
            right.pdfView.setCurrentSelection(page.selection(for: page.bounds(for: .cropBox).insetBy(dx: 40, dy: 120)), animate: false)
            right.pdfView.applyToolToSelection()
            right.reader.tool = .select
        }
        note("after highlight on right: right canUndo \(right.document.undoManager?.canUndo ?? false) edited \(right.document.isDocumentEdited), left canUndo \(left.document.undoManager?.canUndo ?? false) edited \(left.document.isDocumentEdited)")
        right.document.undoManager?.undo()
        note("after undo: right canUndo \(right.document.undoManager?.canUndo ?? false)")

        await pause(2.8)
        note("idle: left hidden \(left.controls.isHidden) right hidden \(right.controls.isHidden)")
        await capture(window, "4-reading", into: folder)

        NSApp.appearance = NSAppearance(named: .darkAqua)
        await pause(2.5)
        await capture(window, "5-dark", into: folder)
        NSApp.appearance = NSAppearance(named: .aqua)
        await pause(2.5)

        right.reader.perform(.zoomIn)
        right.reader.perform(.zoomIn)
        note("zoomed right only: \(describe())")

        // The ✕ on the right PDF: the left one glides back to the middle.
        right.reader.perform(.close)
        await pause(0.35)
        await capture(window, "6-closing", into: folder)
        await pause(1.2)
        note("closed right: \(describe())")
        await capture(window, "7-one-again", into: folder)

        // The same PDF twice, e.g. the questions beside the answers.
        if let url = left.document.fileURL { controller.openBeside(url) }
        await pause(0.25)
        await capture(window, "8-opening-beside", into: folder)
        await pause(1.5)
        note("same file twice: \(describe()) same document \(controller.panes.count == 2 && controller.panes[0].document === controller.panes[1].document)")
        await capture(window, "9-same-file-twice", into: folder)
        controller.close(controller.panes[0])
        await pause(1.2)
        note("closed one of the twins: \(describe())")

        // Close the window's own file: the window passes to the other PDF.
        if let rightURL { controller.openBeside(rightURL) }
        await pause(1.5)
        note("reopened right: \(describe())")
        controller.close(controller.panes[0])
        await pause(1.5)
        note("closed left (the window's own): \(describe()) all=\(ReaderWindowController.all.count)")
        await capture(window, "10-left-closed", into: folder)
        quit()
    }

    /// Quits from the run loop: terminating inside this task would block the melt it waits for.
    static func quit() {
        NSApp.perform(#selector(NSApplication.terminate(_:)), with: nil, afterDelay: 0)
    }

    static func frozenReader() async -> ReaderWindowController? {
        for _ in 0..<100 {
            if let reader = ReaderWindowController.all.first(where: \.isFrozen) { return reader }
            await pause(0.2)
        }
        return nil
    }

    private static func isBuiltIn(_ screen: NSScreen) -> Bool {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        return CGDisplayIsBuiltin(number.uint32Value) != 0
    }

    /// A mouse move inside the window, so the controls come back.
    private static func wiggle(_ window: NSWindow) {
        guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: NSPoint(x: window.frame.width / 2, y: 200),
                                             modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)
        else { return }
        NSApp.postEvent(event, atStart: false)
    }

    static func pause(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    static func capture(_ window: NSWindow, _ name: String, into folder: URL) async {
        do {
            let content = try await SCShareableContent.currentProcess
            guard let target = content.windows.first(where: { $0.windowID == CGWindowID(window.windowNumber) }) else { return }
            let scale = window.screen?.backingScaleFactor ?? 2
            let config = SCStreamConfiguration()
            config.width = Int(window.frame.width * scale)
            config.height = Int(window.frame.height * scale)
            config.showsCursor = false
            config.ignoreShadowsSingleWindow = true
            config.colorSpaceName = CGColorSpace.sRGB
            let image = try await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: config)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent("\(name).png"))
        } catch {
            NSLog("Shots: \(name) failed: \(error)")
        }
    }
}
#endif
