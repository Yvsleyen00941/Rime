import CoreGraphics
import Observation

/// What the floating controls show. The reader carries out their commands.
@Observable
final class ReaderModel {
    enum Command {
        case close, openBeside, ask, zoomIn, zoomOut, zoomToFit, undo
        case export(ExportFormat)
        case tool(Tool)
        case shape(ShapeKind)
        case color(MarkupColor)
        case ink(InkColor)
    }

    var pageIndex = 0
    var pageCount = 0
    var scale: CGFloat = 1
    var tool: Tool = .select
    var shape: ShapeKind = .rectangle
    var colors: [Tool: MarkupColor] = [.highlight: .yellow, .underline: .red, .note: .yellow, .shape: .red]
    var ink: InkColor = .black
    var canUndo = false
    var hoveringControls = false
    /// There's another PDF beside this one.
    var isSplit = false

    /// Where the capsule sits inside the controls strip, so touches beside it reach the page.
    @ObservationIgnored var capsuleFrame: CGRect = .zero
    /// And where its export button is, for share sheets to point at.
    @ObservationIgnored var exportFrame: CGRect = .zero
    @ObservationIgnored var perform: (Command) -> Void = { _ in }

    /// The colour the current tool draws with.
    var color: MarkupColor { colors[tool] ?? .yellow }
}

extension Tool {
    /// Tools that mark the page by dragging across it, with a finger or Apple Pencil.
    var drags: Bool { self == .highlight || self == .underline || self == .shape }
    /// The pen and its eraser, which follow a finger or Apple Pencil from the moment it touches down.
    var inks: Bool { self == .pen || self == .eraser }
    /// Any tool one finger uses on the page, so that two fingers scroll.
    var marks: Bool { drags || inks }
}
