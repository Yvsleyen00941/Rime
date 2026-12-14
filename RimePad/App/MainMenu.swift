import UIKit

/// The iPadOS menu bar (and the shortcuts a hardware keyboard shows when you hold ⌘), matching the Mac's menus.
/// Commands travel the responder chain to the reader, which is only in it while a PDF is open.
@MainActor
enum MainMenu {
    static let toolsMenu = UIMenu.Identifier("com.yorben.Rime.tools")
    static let goMenu = UIMenu.Identifier("com.yorben.Rime.go")

    static func install() {
        let configuration = UIMainMenuSystem.Configuration()
        configuration.newScenePreference = .removed   // one window, with room for two PDFs
        configuration.documentPreference = .removed
        configuration.printingPreference = .removed
        configuration.findingPreference = .removed
        configuration.toolbarPreference = .removed
        configuration.sidebarPreference = .removed
        configuration.inspectorPreference = .removed
        configuration.textFormattingPreference = .removed
        UIMainMenuSystem.shared.setBuildConfiguration(configuration) { build($0) }
    }

    private static func build(_ builder: UIMenuBuilder) {
        let settings = UIKeyCommand(title: "Settings…", action: #selector(AppDelegate.showSettings(_:)), input: ",", modifierFlags: .command)
        let settingsMenu = UIMenu(options: .displayInline, children: [settings])
        if builder.menu(for: .preferences) != nil {
            builder.replace(menu: .preferences, with: settingsMenu)
        } else {
            builder.insertSibling(settingsMenu, afterMenu: .about)
        }

        // File. iPadOS brings its own Open… (⌘O); while a PDF is open, the reader answers it.
        let close = UIKeyCommand(title: "Close", action: #selector(ReaderViewController.closeReader(_:)), input: "w", modifierFlags: .command)
        let beside = UIKeyCommand(title: "Open Beside…", action: #selector(ReaderViewController.openBeside(_:)), input: "o", modifierFlags: [.command, .alternate])
        let export = UIKeyCommand(title: "Export…", action: #selector(ReaderViewController.exportDocument(_:)), input: "e", modifierFlags: [.command, .shift])
        if builder.menu(for: .close) != nil { builder.remove(menu: .close) }
        builder.insertChild(UIMenu(options: .displayInline, children: [beside, close]), atStartOfMenu: .file)
        builder.insertChild(UIMenu(options: .displayInline, children: [export]), atEndOfMenu: .file)

        // View
        let zoomInAlias = UIKeyCommand(title: "Zoom In", action: #selector(ReaderViewController.zoomInStep(_:)), input: "=", modifierFlags: .command, propertyList: "=")
        zoomInAlias.attributes = .hidden   // ⌘= too, for keyboards where + needs Shift
        let zoom = UIMenu(options: .displayInline, children: [
            UIKeyCommand(title: "Actual Size", action: #selector(ReaderViewController.zoomActualSize(_:)), input: "0", modifierFlags: .command),
            UIKeyCommand(title: "Zoom to Fit", action: #selector(ReaderViewController.zoomToFit(_:)), input: "9", modifierFlags: .command),
            UIKeyCommand(title: "Zoom In", action: #selector(ReaderViewController.zoomInStep(_:)), input: "+", modifierFlags: .command),
            zoomInAlias,
            UIKeyCommand(title: "Zoom Out", action: #selector(ReaderViewController.zoomOutStep(_:)), input: "-", modifierFlags: .command),
        ])
        builder.insertChild(zoom, atStartOfMenu: .view)

        // Tools
        let ask = UIMenu(options: .displayInline, children: [
            UIKeyCommand(title: "Ask…", image: UIImage(systemName: "snowflake"), action: #selector(ReaderViewController.askAboutPDF(_:)), input: "k", modifierFlags: .command),
        ])
        let choose = #selector(ReaderViewController.chooseTool(_:))
        let tools = UIMenu(options: .displayInline, children: [
            UICommand(title: "Select Text", action: choose, propertyList: Tool.select.rawValue),
            UIKeyCommand(title: "Highlight", action: choose, input: "h", modifierFlags: [.command, .control], propertyList: Tool.highlight.rawValue),
            UIKeyCommand(title: "Underline", action: choose, input: "u", modifierFlags: [.command, .control], propertyList: Tool.underline.rawValue),
            UIKeyCommand(title: "Note", action: choose, input: "n", modifierFlags: [.command, .control], propertyList: Tool.note.rawValue),
        ])
        let pen = UIMenu(options: .displayInline, children: [
            UIKeyCommand(title: "Pen", action: choose, input: "p", modifierFlags: [.command, .control], propertyList: Tool.pen.rawValue),
            UIKeyCommand(title: "Eraser", action: choose, input: "e", modifierFlags: [.command, .control], propertyList: Tool.eraser.rawValue),
        ])
        let shapes = UIMenu(options: .displayInline, children: ShapeKind.allCases.map {
            UICommand(title: $0.title, image: UIImage(systemName: $0.symbol), action: #selector(ReaderViewController.chooseShape(_:)), propertyList: $0.rawValue)
        })
        builder.insertSibling(UIMenu(title: "Tools", identifier: toolsMenu, children: [tools, pen, shapes, ask]), afterMenu: .view)

        // Go
        let go = UIMenu(title: "Go", identifier: goMenu, children: [
            UIMenu(options: .displayInline, children: [
                UIKeyCommand(title: "Previous Page", action: #selector(ReaderViewController.previousPage(_:)), input: UIKeyCommand.inputUpArrow, modifierFlags: [.command, .alternate]),
                UIKeyCommand(title: "Next Page", action: #selector(ReaderViewController.nextPage(_:)), input: UIKeyCommand.inputDownArrow, modifierFlags: [.command, .alternate]),
            ]),
            UIMenu(options: .displayInline, children: [
                UICommand(title: "First Page", action: #selector(ReaderViewController.firstPage(_:))),
                UICommand(title: "Last Page", action: #selector(ReaderViewController.lastPage(_:))),
            ]),
        ])
        builder.insertSibling(go, afterMenu: toolsMenu)
    }
}
