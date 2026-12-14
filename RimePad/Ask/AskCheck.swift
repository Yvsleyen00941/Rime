#if DEBUG
import UIKit
import PDFKit

/// Debug builds only. Opened with `-RimeAskCheck YES`, `-RimeFakeGemini YES` and one or two PDFs, Rime asks a make-believe
/// Gemini a few questions, photographs each step and writes what it found to check.txt, all in its own folder.
@MainActor
enum AskCheck {
    private static var lines: [String] = []
    private static let folder = URL.documentsDirectory.appending(path: "check")

    static func runIfAsked(_ reader: ReaderViewController) {
        guard UserDefaults.standard.bool(forKey: "RimeAskCheck") else { return }
        Task {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            await pause(3.5)
            // `-RimeCheckSize 744x1133` tries it in a window of that size, such as an iPad mini's.
            let size = (UserDefaults.standard.string(forKey: "RimeCheckSize") ?? "").split(separator: "x").compactMap { Double($0) }
            if size.count == 2 {
                reader.view.frame = CGRect(x: 0, y: 0, width: size[0], height: size[1])
                reader.view.layoutIfNeeded()
                await pause(0.6)
            }
            if reader.isSplit { await pair(reader) } else { await single(reader) }
            lines.append("done")
            try? lines.joined(separator: "\n").write(to: folder.appending(path: "check.txt"), atomically: true, encoding: .utf8)
        }
    }

    // MARK: One PDF

    private static func single(_ reader: ReaderViewController) async {
        let pane = reader.panes[0], asker = pane.asker, pdfView = pane.pdfView
        check("tools to begin with", asker.face == .tools)

        // ⌘K and Escape, the way the menu bar and the keyboard send them.
        let askKey = #selector(ReaderViewController.askAboutPDF(_:)), escapeKey = #selector(ReaderViewController.escape(_:))
        check("⌘K can reach the reader", reader.canPerformAction(askKey, withSender: nil) && UIApplication.shared.sendAction(askKey, to: nil, from: nil, for: nil))
        await pause(1.2)
        check("⌘K opens the field", asker.isTyping)
        check("Escape is there", reader.keyCommands?.contains { $0.action == escapeKey } == true)
        check("Escape can reach the reader", UIApplication.shared.sendAction(escapeKey, to: nil, from: nil, for: nil))
        await pause(0.8)
        check("Escape brings the tools back", asker.face == .tools && !asker.isTyping)

        asker.toggle()
        await pause(1.4)
        check("the field has the keyboard", asker.isTyping)
        clearOfKeyboard(pane, reader, "typing")
        photo("1-question", reader)
        asker.draft = "Why do lakes freeze from the top down?"
        asker.submit()
        await pause(0.25)
        photo("2-thinking", reader)
        await answered(asker)
        check("keyboard put away", !asker.isTyping)
        check("the whole PDF and a picture went along", FakeGemini.last.pageMarks == pdfView.document?.pageCount && FakeGemini.last.hasPicture, "\(FakeGemini.last.pageMarks) pages")
        check("the key only in the header", FakeGemini.last.keyInHeader && !FakeGemini.last.keyInURL)
        check("its sentence tinted", tinted(pane).contains("densest at about 4 °C"), tinted(pane))
        places(pane, "answer")
        photo("3-answer", reader)

        if let thread = asker.open {
            asker.askMore(in: thread)
            await pause(1)
            clearOfKeyboard(pane, reader, "asking more")
            places(pane, "answer above the keyboard")
            photo("4-ask-more", reader)
            asker.draft = "Why at 4 °C, and not at 0 °C?"
            asker.submit()
            await answered(asker)
            check("both answers together", thread.turns.count == 2 && asker.open === thread)
            places(pane, "two answers")
            let notes = pdfView.document?.page(at: 0)?.annotations.filter { $0.type == "Text" }.count ?? 0
            check("kept as a note", asker.keepAsNote(thread.unfolded) && (pdfView.document?.page(at: 0)?.annotations.filter { $0.type == "Text" }.count ?? 0) > notes)
            check("only once", !asker.keepAsNote(thread.unfolded))
            check("undo takes it back", pane.document.undoManager.canUndo)
            pane.document.undoManager.undo()
            photo("5-two-answers", reader)
        }

        select("Evaporation costs far more", page: 0, in: pane)
        if let selection = pdfView.currentSelection {
            check("four questions about selected text", pdfView.questions(selection).map(\.title) == ["Explain", "Simpler", "Example", "Ask…"])
            asker.ask(.simpler, about: selection)
            await answered(asker)
            places(pane, "selected text")
            photo("6-selected-text", reader)
        }

        asker.closeAnswer()
        if let first = pdfView.document?.page(at: 0) { pdfView.go(to: CGRect(x: 0, y: first.bounds(for: .cropBox).maxY - 1, width: 1, height: 1), on: first) }
        await pause(0.6)
        await ask("What is rime?", asker)
        if let turn = asker.open?.unfolded, turn.elsewhere != nil {
            photo("7-elsewhere", reader)
            asker.goToSource(of: turn)
            await pause(1)
            check("went to the page it came from", turn.anchor.page == 1 && pdfView.shows(turn.anchor))
            places(pane, "on the other page")
            photo("8-at-its-source", reader)
        } else {
            check("comes from another page", false)
        }

        await ask("A long list, please", asker)
        places(pane, "long answer")
        photo("9-long", reader)
        pdfView.zoom(to: pdfView.fitScale * 1.8)
        await pause(0.6)
        places(pane, "zoomed in")
        check("zoomed in: over the foot of the page", asker.isAtFoot)
        photo("10-zoomed", reader)
        pdfView.zoomToFit()
        await pause(0.6)

        asker.closeAnswer()
        await pause(0.6)
        check("closed", asker.open == nil && tinted(pane).isEmpty && pdfView.coveredAtFoot == 0)
        photo("11-folded", reader)

        for (question, message) in [("all busy", "limit"), ("offline", "internet"), ("bad key", "key")] {
            if !asker.wantsKeyboard { asker.toggle() }
            asker.draft = question
            asker.submit()
            await wait("“\(question)” says why") { if case .trouble = asker.face { true } else { false } }
            await pause(0.5)
            if case .trouble(let text, _) = asker.face { lines.append("     \(message): \(text)") }
            photo("12-\(question.replacingOccurrences(of: " ", with: "-"))", reader)
            check("escape closes it", asker.canEscape && asker.escape() && asker.face == .tools)
        }

        // Without a key the capsule asks for one first.
        GeminiKey.pretend(nil)
        if !GeminiKey.exists {
            asker.toggle()
            await pause(1.4)
            check("asks for a key", asker.face == .key)
            clearOfKeyboard(pane, reader, "key")
            photo("13-key", reader)
            asker.putAway()
            select("Evaporation costs far more", page: 0, in: pane)
            check("no questions in the menu without a key", pdfView.currentSelection.map { pdfView.questions($0).isEmpty } ?? false)
        }
        GeminiKey.pretend("made-up-key")

        pdfView.clearSelection()
        for tool in [Tool.highlight, .shape, .pen] {
            pane.choose(tool)
            await pause(0.6)
            fits(pane, "\(tool)")
            photo("14-\(tool)", reader)
        }
        await ask("Why do lakes freeze from the top down?", asker)
        places(pane, "with the pen out")
        check("the pen stays out", pane.reader.tool == .pen)
        photo("15-pen-and-answer", reader)
        pane.choose(.select)
    }

    // MARK: Two PDFs

    private static func pair(_ reader: ReaderViewController) async {
        let left = reader.panes[0], right = reader.panes[1]
        for (pane, name) in [(left, "left"), (right, "right")] {
            check("\(name) knows it's split", pane.reader.isSplit)
            check("\(name) shows whole pages", abs(pane.pdfView.scaleFactor - pane.pdfView.fitScale) < 0.01, "\(pane.pdfView.scaleFactor) of \(pane.pdfView.fitScale)")
            fits(pane, name)
        }
        check("halves", abs(left.view.frame.width - right.view.frame.width) <= 1 && left.view.frame.maxX == right.view.frame.minX)
        check("two different files", left.document.fileURL != right.document.fileURL)
        check("the keyboard's shortcuts arrive here", reader.isFirstResponder)
        left.revealControls()
        right.revealControls()
        await pause(0.4)
        photo("p1-pair", reader)

        for tool in [Tool.highlight, .shape, .pen] {
            left.choose(tool)
            await pause(0.6)
            fits(left, "left with \(tool)")
            photo("p2-\(tool)", reader)
        }
        left.choose(.select)
        await ask("Why do lakes freeze from the top down?", left.asker)
        places(left, "left")
        check("the right one keeps its tools", right.asker.face == .tools && right.asker.open == nil)
        photo("p3-left-answer", reader)
        right.asker.toggle()
        await pause(1.4)
        clearOfKeyboard(right, reader, "right")
        check("only the one you type in comes up", left.controls.frame.maxY > right.controls.frame.maxY + 100)
        photo("p4-right-typing", reader)
        right.asker.putAway()
        await pause(1)

        let scale = left.pdfView.scaleFactor
        right.reader.perform(.close)
        await pause(1.5)
        check("one left", reader.panes.count == 1 && reader.panes[0] === left && !left.reader.isSplit)
        check("it has the whole window", left.view.frame.width == reader.view.bounds.width)
        check("and whole pages again", left.pdfView.scaleFactor >= scale && abs(left.pdfView.scaleFactor - left.pdfView.fitScale) < 0.01)
        places(left, "alone again")
        left.revealControls()
        await pause(0.5)
        photo("p5-alone", reader)
    }

    // MARK: Pieces

    private static func check(_ what: String, _ passed: Bool, _ detail: String = "") {
        lines.append("\(passed ? "ok  " : "FAIL") \(what)\(detail.isEmpty ? "" : ": \(detail)")")
    }

    private static func pause(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private static func wait(_ what: String, until done: () -> Bool) async {
        let end = Date().addingTimeInterval(8)
        while !done(), Date() < end { await pause(0.05) }
        check(what, done())
    }

    private static func ask(_ question: String, _ asker: Asker) async {
        if !asker.wantsKeyboard { asker.toggle() }
        asker.draft = question
        asker.submit()
        await answered(asker)
    }

    private static func answered(_ asker: Asker) async {
        await wait("answered") { asker.open?.unfolded.state == .done }
        await pause(0.8)
    }

    private static func select(_ words: String, page index: Int, in pane: ReaderPane) {
        guard let page = pane.pdfView.document?.page(at: index), let range = PDFReading.range(of: words, in: page.string ?? "") else {
            return check("found “\(words)” to select", false)
        }
        pane.pdfView.setCurrentSelection(page.selection(for: range), animate: false)
    }

    private static func tinted(_ pane: ReaderPane) -> String {
        (pane.pdfView.highlightedSelections ?? []).compactMap(\.string).joined().replacingOccurrences(of: "\n", with: " ")
    }

    private static func capsule(_ pane: ReaderPane) -> CGRect { pane.controls.convert(pane.reader.capsuleFrame, to: nil) }

    private static func fits(_ pane: ReaderPane, _ when: String) {
        let capsule = capsule(pane), space = pane.view.convert(pane.view.bounds, to: nil)
        check("\(when): capsule fits its part of the window", capsule.minX >= space.minX && capsule.maxX <= space.maxX && capsule.width > 100, "\(Int(capsule.width)) of \(Int(space.width))")
    }

    private static func clearOfKeyboard(_ pane: ReaderPane, _ reader: ReaderViewController, _ when: String) {
        let keyboard = reader.view.keyboardLayoutGuide.layoutFrame, capsule = capsule(pane)
        check("\(when): capsule above the keyboard", capsule.maxY <= keyboard.minY && keyboard.minY - capsule.maxY < 40, "\(Int(capsule.maxY)) and \(Int(keyboard.minY)) of \(Int(reader.view.bounds.height))")
        fits(pane, when)
    }

    /// Answers stay on screen, clear of the controls, and off the words they're about.
    private static func places(_ pane: ReaderPane, _ when: String) {
        guard let card = pane.askLayer.cardFrame else { return check("\(when): an answer", false) }
        let capsule = pane.controls.convert(pane.reader.capsuleFrame, to: pane.askLayer)
        check("\(when): clear of the controls", !card.intersects(capsule), "\(card.integral) and \(capsule.integral)")
        check("\(when): on screen", pane.askLayer.bounds.contains(card), "\(card.integral) in \(pane.askLayer.bounds.integral)")
        for line in pane.asker.open?.anchor.lines?.selectionsByLine() ?? [] {
            guard let page = line.pages.first else { continue }
            let words = pane.askLayer.convert(pane.pdfView.convert(line.bounds(for: page), from: page), from: pane.pdfView)
            check("\(when): its words in sight", words.maxY > 0 && words.maxY < pane.askLayer.bounds.height - pane.pdfView.coveredAtFoot && !words.intersects(card), "\(words.integral)")
        }
    }

    private static func photo(_ name: String, _ reader: ReaderViewController) {
        guard let window = reader.view.window else { return }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
        try? image.jpegData(compressionQuality: 0.85)?.write(to: folder.appending(path: "\(name).jpg"))
    }
}
#endif
