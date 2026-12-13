#if DEBUG
import AppKit
import PDFKit
import SwiftUI

/// Debug builds only. Opened with `-RimeAskCheck <folder>` and one or two PDFs, Rime asks a make-believe Gemini a few
/// questions, photographs each step and writes what it found to check.txt. It never touches the Keychain or the network.
@MainActor
enum AskCheck {
    static func runIfAsked() {
        guard let path = UserDefaults.standard.string(forKey: "RimeAskCheck") else { return }
        let configuration = Gemini.configuration
        configuration.protocolClasses = [FakeGemini.self]
        Gemini.session = URLSession(configuration: configuration)
        GeminiKey.pretend("made-up-key")
        Task { await run(into: URL(fileURLWithPath: path, isDirectory: true)) }
    }

    private static var lines: [String] = []
    private static func check(_ what: String, _ passed: Bool, _ detail: String = "") {
        lines.append("\(passed ? "ok  " : "FAIL") \(what)\(detail.isEmpty ? "" : ": \(detail)")")
    }

    private static func run(into folder: URL) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSApp.appearance = NSAppearance(named: .aqua)
        defer {
            try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("check.txt"), atomically: true, encoding: .utf8)
            Shots.quit()
        }
        guard let controller = await Shots.frozenReader(), let window = controller.window else { return check("a frozen reader", false) }
        await Shots.pause(2.5)
        checkParts()
        switch UserDefaults.standard.string(forKey: "RimeAskStory") {
        case "slides": await slides(controller, window, folder)
        case "pair": await pair(controller, window, folder)
        case "hands": await hands(controller, window, folder)
        case "size": await size(controller)
        case "zoom": await zoomedIn(controller)
        case "settings": await settings(window, folder)
        default: await lecture(controller, window, folder)
        }
    }

    /// Again and again, because the page scrolls while the answer is still growing.
    private static func zoomedIn(_ controller: ReaderWindowController) async {
        let pane = controller.panes[0], asker = pane.asker
        for round in 1...10 {
            asker.closeAnswer()
            pane.pdfView.scrollToTop()
            pane.pdfView.zoom(to: pane.pdfView.fitScale * 1.9)
            await Shots.pause(0.5)
            await ask("Why do lakes freeze from the top down?", asker)
            checkPlaces(pane, "round \(round)")
            let top = (asker.open?.anchor).flatMap(pane.pdfView.distanceFromTop) ?? -1
            let open = pane.pdfView.bounds.height - pane.pdfView.coveredAtFoot
            check("round \(round): the words in the middle of what's in sight", top > open * 0.3 && top < open * 0.6, "\(Int(top)) of \(Int(open))")
        }
    }

    // MARK: Pieces

    private static func checkParts() {
        check("source line", SourceLine.split("SOURCE 12 | “A quote”\nThe answer", isComplete: false).map { $0.0 == SourceLine(page: 12, quote: "A quote") && $0.1 == "The answer" } ?? false)
        check("source still coming in", SourceLine.split("SOURCE 12 | A qu", isComplete: false) == nil)
        check("no source", SourceLine.split("SOURCE none\n\nThe answer", isComplete: false).map { $0.0 == nil && $0.1 == "The answer" } ?? false)
        check("source line forgotten", SourceLine.split("Water is heavy", isComplete: false).map { $0.0 == nil && $0.1 == "Water is heavy" } ?? false)
        check("an answer about sources", SourceLine.split("Sources of error are everywhere.\nSo check.", isComplete: true).map { $0.0 == nil && $0.1.hasPrefix("Sources of error") } ?? false)
        let text = "so ice is less dense: about 0.917 g/cm³, re-\nform the ﬁrst café 𝒳 end"
        let range = PDFReading.range(of: "0.917 g/cm³, reform the first cafe", in: text)
        check("quote across a line break, ligature and accent", range.map { (text as NSString).substring(with: $0) } == "0.917 g/cm³, re-\nform the ﬁrst café")
        check("long PDFs keep the pages around", PDFReading.pages(around: 5, sizes: Array(repeating: 100, count: 20), limit: 500) == 3...7)
        check("plain text for notes", AnswerText.plain("It **floats**:\n- one\n- two") == "It floats:\n– one\n– two")
    }

    private static func wait(_ what: String, seconds: Double = 8, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !done(), Date() < end { await Shots.pause(0.05) }
        check(what, done())
    }

    private static func ask(_ question: String, _ asker: Asker) async {
        if !asker.wantsKeyboard { asker.toggle() }
        asker.draft = question
        asker.submit()
        await wait("answered “\(question)”") { asker.open?.unfolded.state == .done }
        await Shots.pause(0.8)
    }

    private static func select(_ words: String, page index: Int, in pane: ReaderPane) {
        guard let page = pane.pdfView.document?.page(at: index), let range = PDFReading.range(of: words, in: page.string ?? "") else {
            return check("found “\(words)” to select", false)
        }
        pane.pdfView.setCurrentSelection(page.selection(for: range), animate: false)
        pane.pdfView.applyToolToSelection()
    }

    private static func tinted(_ pane: ReaderPane) -> String {
        (pane.pdfView.highlightedSelections ?? []).compactMap(\.string).joined().replacingOccurrences(of: "\n", with: " ")
    }

    /// Answers and menus stay clear of the controls, on screen, and off the words they're about.
    private static func checkPlaces(_ pane: ReaderPane, _ when: String) {
        guard let stage = pane.controls.superview, let layer = pane.view.subviews.compactMap({ $0 as? AskLayer }).first else { return check("a layer", false) }
        let controls = stage.convert(pane.controls.frame.insetBy(dx: 10, dy: 10), to: layer)
        for view in layer.subviews where !view.isHidden && view.alphaValue > 0.5 {
            let isMenu = view is NSHostingView<SelectionMenu>
            guard isMenu || view is NSHostingView<AnswerCard> else { continue }
            let frame = isMenu ? view.frame.insetBy(dx: 8, dy: 8) : view.frame
            check("\(when): \(isMenu ? "menu" : "answer") clear of the controls", !frame.intersects(controls), "\(frame.integral) and \(controls.integral)")
            check("\(when): \(isMenu ? "menu" : "answer") on screen", layer.bounds.contains(frame))
            for line in (isMenu ? pane.asker.selection : pane.asker.open?.anchor.lines)?.selectionsByLine() ?? [] {
                guard let page = line.pages.first else { continue }
                let words = layer.convert(pane.pdfView.convert(line.bounds(for: page), from: page), from: pane.pdfView)
                if frame.intersects(words) { check("\(when): off the words", false, "\(words.integral)") }
            }
        }
    }

    // MARK: A portrait lecture: answers beside the page

    private static func lecture(_ controller: ReaderWindowController, _ window: NSWindow, _ folder: URL) async {
        let pane = controller.panes[0], asker = pane.asker
        pane.revealControls()
        pane.reader.hoveringControls = true
        await Shots.pause(0.5)
        await Shots.capture(window, "01-tools", into: folder)
        pane.reader.perform(.tool(.highlight))
        await Shots.pause(0.6)
        await Shots.capture(window, "02-highlighter", into: folder)
        pane.reader.perform(.tool(.select))
        pane.reader.hoveringControls = false

        // Typing goes into the field, and not into the PDF's undo history.
        controller.ask(nil)
        await Shots.pause(0.6)
        let editor = window.firstResponder as? NSTextView
        check("the field has the keyboard", editor != nil, "\(String(describing: window.firstResponder))")
        editor?.insertText("Why do lakes freeze from the top down?", replacementRange: NSRange(location: NSNotFound, length: 0))
        await Shots.pause(2.6)
        check("typed text arrives", asker.draft == "Why do lakes freeze from the top down?", asker.draft)
        check("typing leaves the PDF alone", !pane.document.isDocumentEdited && pane.document.undoManager?.canUndo != true)
        check("the field stays while typing", !pane.controls.isHidden && pane.controls.alphaValue > 0.9)
        await Shots.capture(window, "03-question", into: folder)

        asker.submit()
        await Shots.pause(0.35)
        check("the capsule holds the question", asker.face == .thinking("Why do lakes freeze from the top down?"), "\(asker.face)")
        await Shots.capture(window, "04-thinking", into: folder)
        await wait("answered") { asker.open?.unfolded.state == .done }
        await Shots.pause(0.8)
        check("beside the page", !asker.isAtFoot)
        checkPlaces(pane, "answer")
        check("right lines tinted", tinted(pane).hasPrefix("Liquid water is in fact densest at about 4"), tinted(pane))
        check("the PDF has the keyboard back", window.firstResponder is PDFView || (window.firstResponder as? NSView)?.isDescendant(of: pane.pdfView) == true)
        await Shots.capture(window, "05-answer", into: folder)
        let sent = FakeGemini.last
        check("request", sent.model == "gemini-4-hydrogen" && sent.store == false && sent.keyInHeader && !sent.keyInURL, "\(sent.parts) parts, \(sent.bytes / 1024) KB, picture \(sent.hasPicture), pages in text \(sent.pageMarks)")

        // A note from it, and back.
        let before = pane.pdfView.document?.page(at: 0)?.annotations.count ?? 0
        if let turn = asker.open?.unfolded {
            check("kept as a note", asker.keepAsNote(turn))
            check("not kept twice", !asker.keepAsNote(turn))
        }
        await Shots.pause(0.3)
        await Shots.capture(window, "06-note", into: folder)
        pane.document.undoManager?.undo()
        check("the note can be undone", pane.pdfView.document?.page(at: 0)?.annotations.count == before)

        // Asking more in the same thread.
        if let thread = asker.open { asker.askMore(in: thread) }
        asker.draft = "Why 4 °C, and not 0 °C?"
        asker.submit()
        await Shots.pause(0.3)
        await Shots.capture(window, "07-more-waiting", into: folder)
        await wait("answered more") { asker.open?.unfolded.state == .done && asker.open?.turns.count == 2 }
        check("earlier answer sent along", FakeGemini.last.text.contains("Earlier in this conversation") && FakeGemini.last.text.contains("Water is heaviest"))
        await Shots.pause(0.8)
        await Shots.capture(window, "08-more", into: folder)

        // Selected text, with the small menu.
        select("This hidden, or latent, heat is released again when vapour condenses in clouds, and it powers thunderstorms and tropical cyclones.", page: 0, in: pane)
        check("menu on selected text", asker.selection != nil)
        await Shots.pause(0.5)
        checkPlaces(pane, "menu")
        await Shots.capture(window, "09-menu", into: folder)
        asker.ask(.simpler)
        await Shots.pause(0.2)
        check("answer opens at the selection", asker.open?.unfolded.state == .waiting && tinted(pane).hasPrefix("This hidden"))
        await wait("simpler") { asker.open?.unfolded.state == .done }
        check("selected passage sent", FakeGemini.last.text.contains("The passage the reader selected, on page 1") && !FakeGemini.last.instructions.contains("SOURCE"))
        await Shots.pause(0.8)
        await Shots.capture(window, "10-simpler", into: folder)

        // An answer from another page.
        await ask("What is rime?", asker)
        check("says which page", asker.open?.unfolded.elsewhere?.page == 1)
        await Shots.capture(window, "11-elsewhere", into: folder)
        if let turn = asker.open?.unfolded { asker.goToSource(of: turn) }
        await Shots.pause(1)
        check("went there", tinted(pane).hasPrefix("Rime forms differently"), tinted(pane))
        await Shots.capture(window, "12-went-there", into: folder)

        // Dark, with a long answer.
        NSApp.appearance = NSAppearance(named: .darkAqua)
        await Shots.pause(2.5)
        await ask("Give me everything in a long list", asker)
        await Shots.capture(window, "13-dark-long", into: folder)
        select("Salt lowers the freezing point", page: 1, in: pane)
        pane.revealControls()
        await Shots.pause(0.5)
        await Shots.capture(window, "14-dark-menu", into: folder)
        check("escape closes the menu", asker.escape() && asker.selection == nil && asker.open != nil)
        check("escape closes the answer", asker.escape() && asker.open == nil)
        check("nothing left to escape", !asker.escape())
        NSApp.appearance = NSAppearance(named: .aqua)
        await Shots.pause(2)
        await Shots.capture(window, "15-folded", into: folder)

        // Zoomed in, there's no margin left.
        pane.pdfView.scrollToTop()
        pane.pdfView.zoom(to: pane.pdfView.fitScale * 1.9)
        await Shots.pause(0.5)
        await ask("Why do lakes freeze from the top down?", asker)
        check("zoomed in: over the foot", asker.isAtFoot)
        checkPlaces(pane, "zoomed in")
        await Shots.capture(window, "16-zoomed-in", into: folder)
        pane.pdfView.zoom(to: pane.pdfView.fitScale)
        await Shots.pause(0.8)
        check("zoomed out: beside the page again", !asker.isAtFoot)
        await Shots.capture(window, "17-zoomed-out", into: folder)
        asker.closeAnswer()

        // Trouble.
        await ask("first model busy", asker)
        check("the next model answers when one is busy", FakeGemini.last.model == "gemini-3.8-flash", FakeGemini.last.model)
        asker.closeAnswer()
        for (question, expected) in [("all busy", "Gemini’s free limit is reached. Try again in a minute."), ("bad key", "Google didn’t accept this key."),
                                     ("refused", "Gemini won’t answer this one."), ("offline", "You’re offline."), ("empty", "Gemini isn’t available right now.")] {
            asker.toggle()
            asker.draft = question
            asker.submit()
            await Shots.pause(question == "empty" ? 3 : 1)
            if case .trouble(let message, let aboutKey) = asker.face {
                check("trouble, \(question)", message == expected && aboutKey == (question == "bad key"), message)
            } else {
                check("trouble, \(question)", false, "\(asker.face)")
            }
            if question == "all busy" || question == "bad key" { await Shots.capture(window, "18-\(question.replacingOccurrences(of: " ", with: "-"))", into: folder) }
            asker.putAway()
        }
        let count = asker.threads.count
        asker.toggle()
        asker.draft = "breaks off"
        asker.submit()
        await Shots.pause(1.5)
        check("an answer that breaks off says so", asker.open?.unfolded.state == .failed("The answer broke off."), "\(String(describing: asker.open?.unfolded.state))")
        await Shots.capture(window, "19-broke-off", into: folder)
        asker.retry()
        await Shots.pause(1.5)
        check("trying again keeps its place", asker.open?.unfolded.state == .failed("The answer broke off.") && asker.threads.count == count + 1)
        asker.closeAnswer()

        // Stopping halfway.
        asker.toggle()
        asker.draft = "Why do lakes freeze from the top down?"
        asker.submit()
        await Shots.pause(0.2)
        check("escape stops a question", asker.escape() && asker.face == .tools)
        let threads = asker.threads.count
        await Shots.pause(2)
        check("nothing arrives after stopping", asker.open == nil && asker.threads.count == threads)

        // No key yet.
        GeminiKey.pretend(nil)
        if !GeminiKey.exists {
            asker.toggle()
            await Shots.pause(0.6)
            check("asks for a key first", asker.face == .key)
            await Shots.capture(window, "20-key", into: folder)
            asker.putAway()
        }
        do { try await Gemini.check("wrong"); check("a wrong key is refused", false) } catch { check("a wrong key is refused", error as? Gemini.Failure == .badKey, error.localizedDescription) }
        do { try await Gemini.check("made-up-key"); check("a good key is accepted", true) } catch { check("a good key is accepted", false, "\(error)") }
        check("the file is as it was", pane.document.undoManager?.canUndo != true)
    }

    // MARK: Landscape slides: no margin

    private static func slides(_ controller: ReaderWindowController, _ window: NSWindow, _ folder: URL) async {
        let pane = controller.panes[0], asker = pane.asker
        controller.ask(nil)
        await Shots.pause(0.5)
        await Shots.capture(window, "s1-question", into: folder)
        await ask("Who pays the tax?", asker)
        check("over the foot", asker.isAtFoot)
        checkPlaces(pane, "slides")
        await Shots.capture(window, "s2-elsewhere", into: folder)
        if let turn = asker.open?.unfolded { asker.goToSource(of: turn) }
        await Shots.pause(1.2)
        await Shots.capture(window, "s3-went-there", into: folder)
        let top = asker.open.flatMap { pane.pdfView.distanceFromTop($0.anchor) } ?? 0
        check("the lines stay above the ice", top > 0 && top < pane.pdfView.bounds.height - pane.pdfView.coveredAtFoot, "\(top) of \(pane.pdfView.bounds.height - pane.pdfView.coveredAtFoot)")
        await ask("Give me everything in a long list", asker)
        await Shots.capture(window, "s4-long", into: folder)
        _ = asker.escape()
        await Shots.pause(0.6)
        await Shots.capture(window, "s5-closed", into: folder)
    }

    // MARK: With the mouse and the keyboard

    private static func hands(_ controller: ReaderWindowController, _ window: NSWindow, _ folder: URL) async {
        let pane = controller.panes[0], asker = pane.asker, pdfView = pane.pdfView
        // In the background macOS withholds text drags and typing, so those go straight to the view they'd end up at.
        func mouse(_ type: NSEvent.EventType, _ point: NSPoint, straight view: NSView? = nil) {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            if let view { view.mouseDown(with: event) } else { NSApp.postEvent(event, atStart: false) }
        }
        func view(at point: NSPoint) -> NSView? {
            window.contentView.flatMap { $0.hitTest($0.superview?.convert(point, from: nil) ?? point) }
        }
        func click(_ point: NSPoint) async {
            mouse(.mouseMoved, point)
            await Shots.pause(0.25)
            mouse(.leftMouseDown, point)
            mouse(.leftMouseUp, point)
            await Shots.pause(0.5)
        }
        func key(_ characters: String, code: UInt16) async {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, characters: characters,
                                                   charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code) else { return }
                if code == 53 {
                    NSApp.postEvent(event, atStart: false)   // Escape is caught on its way in
                } else if type == .keyDown {
                    window.firstResponder?.keyDown(with: event)
                }
            }
            await Shots.pause(0.15)
        }
        // The snowflake in the capsule sits 108 points right of the middle.
        let controls = pane.controls.frame
        await click(NSPoint(x: controls.midX + 124, y: controls.midY))
        check("clicking the snowflake opens the field", asker.face == .question, "\(asker.face)")
        if asker.face != .question { controller.ask(nil); await Shots.pause(0.4) }
        for letter in "Why?" { await key(String(letter), code: 0) }
        check("keys type into the field", asker.draft == "Why?", "\(asker.draft) \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "-")")
        mouse(.mouseMoved, NSPoint(x: 100, y: 700))
        await Shots.pause(2.4)
        check("the field stays when the pointer wanders off", asker.draft == "Why?" && pane.controls.alphaValue > 0.9)
        await key("\r", code: 36)
        await wait("Return asks") { asker.open?.unfolded.state == .done }
        await Shots.pause(0.6)

        // Dragging over words brings the menu; Explain asks.
        guard let page = pdfView.document?.page(at: 0), let range = PDFReading.range(of: "Phase Transitions of Water", in: String((page.string ?? "").dropFirst(0))),
              let words = page.selection(for: range) else { return check("words to drag over", false) }
        let box = pdfView.convert(pdfView.convert(words.bounds(for: page), from: page), to: nil)
        let paper = view(at: NSPoint(x: box.midX, y: box.midY))
        check("the page is under the pointer", paper?.isDescendant(of: pdfView) == true, "\(String(describing: paper.map { type(of: $0) }))")
        // The page follows the drag itself once pressed, so the rest has to be waiting already.
        for step in 1...8 { mouse(.leftMouseDragged, NSPoint(x: box.minX + 2 + (box.width - 4) * CGFloat(step) / 8, y: box.midY)) }
        mouse(.leftMouseUp, NSPoint(x: box.maxX - 2, y: box.midY))
        mouse(.leftMouseDown, NSPoint(x: box.minX + 2, y: box.midY), straight: paper)
        await Shots.pause(0.6)
        check("dragging over words brings the menu", asker.selection != nil, pdfView.currentSelection?.string ?? "nothing selected")
        await Shots.capture(window, "h1-menu", into: folder)
        if let layer = pane.view.subviews.compactMap({ $0 as? AskLayer }).first, let menu = layer.subviews.first(where: { $0 is NSHostingView<SelectionMenu> }) {
            let frame = menu.convert(menu.bounds, to: nil)
            await click(NSPoint(x: frame.minX + 60, y: frame.midY))
        }
        await wait("clicking Explain answers") { asker.open?.unfolded.title == "Explained" && asker.open?.unfolded.state == .done }
        check("the source line stays out of the answer", asker.open?.unfolded.text.contains("SOURCE") == false, asker.open?.unfolded.text ?? "")
        await Shots.pause(0.6)
        await Shots.capture(window, "h2-explained", into: folder)

        // Clicking plain paper closes the menu, not the answer.
        select("Water is the only common substance", page: 0, in: pane)
        await Shots.pause(0.3)
        let blank = NSPoint(x: box.midX, y: box.minY - 60)
        mouse(.leftMouseUp, blank)
        mouse(.leftMouseDown, blank, straight: view(at: blank))
        await Shots.pause(0.4)
        check("clicking the paper closes the menu", asker.selection == nil && asker.open != nil)

        // Scrolling over the answer moves the pages, and the answer with them.
        if let layer = pane.view.subviews.compactMap({ $0 as? AskLayer }).first, let card = layer.subviews.first(where: { $0 is NSHostingView<AnswerCard> && $0.alphaValue > 0.5 }) {
            let before = card.frame.minY, middle = NSPoint(x: card.frame.midX, y: card.frame.midY)
            let hit = layer.superview.flatMap { layer.hitTest(layer.convert(middle, to: $0)) }
            check("the answer is what's under the pointer", hit?.isDescendant(of: card) == true, "\(String(describing: hit.map { type(of: $0) }))")
            if let cg = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -120, wheel2: 0, wheel3: 0), let event = NSEvent(cgEvent: cg) {
                hit?.scrollWheel(with: event)
            }
            await Shots.pause(0.6)
            check("scrolling over the answer scrolls the page", card.frame.minY != before, "\(before) to \(card.frame.minY)")
        }
        await key("\u{1b}", code: 53)
        check("Escape closes the answer", asker.open == nil)
        // In the background shortcuts have no window to go to, so the menu's command is handed to this one.
        let command = NSApp.mainMenu?.items.compactMap(\.submenu).flatMap(\.items).first { $0.keyEquivalent == "k" && $0.keyEquivalentModifierMask == .command }
        if let action = command?.action { window.tryToPerform(action, with: command) }
        await Shots.pause(0.4)
        check("⌘K opens the field", asker.face == .question)
        await key("\u{1b}", code: 53)
        check("Escape closes the field", asker.face == .tools)
        // With the highlighter in hand, Escape puts it down first.
        pane.reader.perform(.tool(.highlight))
        await key("\u{1b}", code: 53)
        check("Escape puts the highlighter down", pane.reader.tool == .select)
        check("the file is as it was", !pane.document.isDocumentEdited)
    }

    // MARK: Settings

    private static func settings(_ reader: NSWindow, _ folder: URL) async {
        for (name, key) in [("with-key", "made-up-key"), ("without-key", nil)] as [(String, String?)] {
            GeminiKey.pretend(key)
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
            window.level = reader.level
            window.isReleasedWhenClosed = false
            window.orderFrontRegardless()
            await Shots.pause(0.8)
            await Shots.capture(window, name, into: folder)
            check("settings \(name)", true, "\(window.frame.size)")
            window.close()
        }
    }

    // MARK: Long and scanned PDFs

    private static func size(_ controller: ReaderWindowController) async {
        guard let pdf = controller.panes[0].pdfView.document else { return }
        let reading = PDFReading(pdf), clock = ContinuousClock()
        let ticker = Task {
            var last = clock.now, longest = Duration.zero
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                longest = max(longest, clock.now - last)
                last = clock.now
            }
            return longest
        }
        var parts: [Gemini.Part] = []
        let time = await clock.measure { parts = await reading.material(around: pdf.pageCount / 2, scope: .wholePDF) }
        ticker.cancel()
        let longest = await ticker.value
        let range = await reading.pages(around: pdf.pageCount / 2, scope: .wholePDF)
        let pictures = parts.filter { if case .jpeg = $0 { true } else { false } }.count
        let letters = parts.reduce(0) { if case .text(let text) = $1 { $0 + text.count } else { $0 } }
        check("read \(pdf.pageCount) pages", true, "\(time), longest pause \(longest), sends pages \(range.lowerBound + 1)–\(range.upperBound + 1), \(letters) letters, \(pictures) pictures")
        let missing = clock.measure { _ = reading.find("words that are nowhere to be found in this whole document", near: 3) }
        check("looking for words that aren't there", true, "\(missing)")
    }

    // MARK: Two PDFs

    private static func pair(_ controller: ReaderWindowController, _ window: NSWindow, _ folder: URL) async {
        for _ in 0..<50 where controller.panes.count < 2 { await Shots.pause(0.2) }
        guard controller.panes.count == 2 else { return check("two PDFs open", false) }
        await Shots.pause(2)
        let left = controller.panes[0], right = controller.panes[1]
        await ask("Why do lakes freeze from the top down?", left.asker)
        check("over the foot of the left PDF", left.asker.isAtFoot && right.asker.open == nil)
        await Shots.capture(window, "p1-left", into: folder)
        await ask("What is rime?", right.asker)
        checkPlaces(left, "left")
        checkPlaces(right, "right")
        await Shots.capture(window, "p2-both", into: folder)
        controller.close(right)
        await Shots.pause(1.5)
        check("alone again: beside the page", !left.asker.isAtFoot && left.asker.open != nil)
        await Shots.capture(window, "p3-alone", into: folder)
    }
}

/// Stands in for Google in the self-check.
private final class FakeGemini: URLProtocol {
    struct Request {
        var model = "", store: Bool?, parts = 0, bytes = 0, hasPicture = false, keyInHeader = false, keyInURL = false
        var text = "", instructions = "", pageMarks = 0
    }

    static var last = Request()
    private var stopped = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { stopped = true }

    override func startLoading() {
        let key = request.value(forHTTPHeaderField: "x-goog-api-key")
        guard request.httpMethod == "POST" else {
            if key == "made-up-key" { return reply(200, #"{"models":[]}"#) }
            return reply(400, #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}"#)
        }
        let body = Self.body(of: request)
        let json = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let input = json["input"] as? [[String: Any]] ?? []
        var sent = Request()
        sent.model = json["model"] as? String ?? ""
        sent.store = json["store"] as? Bool
        sent.parts = input.count
        sent.bytes = body.count
        sent.hasPicture = input.contains { $0["type"] as? String == "image" }
        sent.keyInHeader = key != nil
        sent.keyInURL = request.url?.absoluteString.contains("key") ?? false
        sent.text = input.compactMap { $0["text"] as? String }.joined(separator: "\n")
        sent.instructions = json["system_instruction"] as? String ?? ""
        sent.pageMarks = sent.text.components(separatedBy: "[Page ").count - 1
        Self.last = sent
        let question = input.last?["text"] as? String ?? ""

        func error(_ status: Int, _ code: String) { reply(status, "{\"error\":{\"code\":\"\(code)\",\"message\":\"No.\"}}") }
        if question.contains("all busy") || question.contains("first model busy") && sent.model == "gemini-4-hydrogen" { return error(429, "rate_limit_exceeded") }
        if question.contains("bad key") { return error(401, "authentication") }
        if question.contains("offline") { client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)); return }
        if question.contains("refused") { return stream([#"{"event_type":"error","error":{"code":"safety","message":"No."}}"#]) }
        if question.contains("empty") { return stream([#"{"event_type":"interaction.completed","interaction":{"status":"completed"}}"#]) }
        if question.contains("breaks off") {
            return stream(["SOURCE none\nWater is heaviest at ", "about 4 °C, so"].map(Self.delta) + [#"{"event_type":"error","error":{"code":"api_error","message":"No."}}"#])
        }
        let answer = if question.contains("long list") {
            "SOURCE none\nThese are the main points:\n" + (1...24).map { "- Point \($0): something about **this** that takes a little while to read" }.joined(separator: "\n")
        } else if question.contains("rime") {
            "SOURCE 2 | Rime forms differently. In freezing fog the droplets are supercooled\nRime is the white ice that builds up when **supercooled** fog droplets freeze the moment they touch something cold. The wind keeps bringing new droplets, so it grows into the wind."
        } else if question.contains("4 °C, and not") {
            "Two effects compete. Cooling packs the molecules closer, but near freezing the hydrogen bonds start building an open lattice that pushes them apart. At about 4 °C the two balance out, and water is at its densest."
        } else if question.contains("simpler words") {
            "Turning water into vapour costs a lot of energy. That energy isn’t lost: it hides in the vapour. When the vapour turns back into drops inside a cloud, all that heat comes out again, and it’s strong enough to drive a storm."
        } else if question.contains("tax") {
            "SOURCE 4 | The less elastic side of the market carries most of the tax\nWhoever reacts least to a price change. If buyers need the product anyway, like petrol, they pay most of the tax. If they can easily switch, most of it falls on the sellers."
        } else {
            "SOURCE 1 | “Liquid water is in fact densest at about 4 °C. As a lake cools in autumn, water at 4 °C sinks to the bottom,”\nWater is heaviest at about 4 °C. As a lake cools, that water sinks and the colder, lighter water stays on top, so the surface reaches 0 °C first. The ice then floats there and insulates everything below it."
        }
        var events = [#"{"event_type":"interaction.created","interaction":{"id":"x"}}"#, #"{"index":0,"step":{"type":"thought"},"event_type":"step.start"}"#,
                      #"{"index":0,"delta":{"signature":"abc","type":"thought_signature"},"event_type":"step.delta"}"#, #"{"index":1,"step":{"type":"model_output"},"event_type":"step.start"}"#]
        var rest = Substring(answer)
        while !rest.isEmpty {
            events.append(Self.delta(String(rest.prefix(40))))
            rest = rest.dropFirst(40)
        }
        stream(events + [#"{"event_type":"interaction.completed","interaction":{"status":"completed"}}"#])
    }

    private static func delta(_ text: String) -> String {
        let data = try! JSONSerialization.data(withJSONObject: ["event_type": "step.delta", "index": 1, "delta": ["type": "text", "text": text]])
        return String(decoding: data, as: UTF8.self)
    }

    private func reply(_ status: Int, _ body: String) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private func stream(_ events: [String]) {
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "text/event-stream"])!, cacheStoragePolicy: .notAllowed)
        Thread.sleep(forTimeInterval: 0.5)
        for event in events where !stopped {
            client?.urlProtocol(self, didLoad: Data("data: \(event)\n\n".utf8))
            Thread.sleep(forTimeInterval: 0.03)
        }
        guard !stopped else { return }
        client?.urlProtocol(self, didLoad: Data("event: done\ndata: [DONE]\n\n".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func body(of request: URLRequest) -> Data {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data(), buffer = [UInt8](repeating: 0, count: 65_536)
        while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { data.append(contentsOf: buffer[0..<count]) }
        return data
    }
}
#endif
