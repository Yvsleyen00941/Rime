import SwiftUI

/// The floating controls: a slim piece of ice that appears when the pointer moves and fades away while you read.
/// The snowflake turns it into a field to ask about the PDF.
struct ControlCapsule: View {
    let reader: ReaderModel
    let asker: Asker

    var body: some View {
        Group {
            switch asker.face {
            case .tools: tools
            case .question: QuestionField(asker: asker)
            case .key: KeyField(asker: asker)
            case .thinking(let question): ThinkingRow(question: question, asker: asker)
            case .trouble(let message, let isAboutKey): TroubleRow(message: message, isAboutKey: isAboutKey, asker: asker)
            }
        }
        .transition(.opacity)
        .frame(height: 34)
        .background { IceSlab() }
        .fixedSize()
        .padding(10)
        .onHover { reader.hoveringControls = $0 }
        .animation(.snappy(duration: 0.3), value: reader.tool)
        .animation(.snappy(duration: 0.3), value: asker.face)
    }

    private var tools: some View {
        HStack(spacing: 1) {
            Text("\(reader.pageIndex + 1) / \(max(reader.pageCount, 1))")
                .monospacedDigit()
                .foregroundStyle(IceInk.secondary)
                .padding(.horizontal, 5)

            separator
            CapsuleButton(symbol: "minus.magnifyingglass", help: "Zoom Out") { reader.perform(.zoomOut) }
            Button { reader.perform(.zoomToFit) } label: {
                Text("\(Int((reader.scale * 100).rounded()))%")
                    .monospacedDigit()
                    .frame(minWidth: 38, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Zoom to Fit")
            CapsuleButton(symbol: "plus.magnifyingglass", help: "Zoom In") { reader.perform(.zoomIn) }

            separator
            toolButton(.select, "character.cursor.ibeam", "Select Text")
            toolButton(.highlight, "highlighter", "Highlight")
            toolButton(.underline, "underline", "Underline")
            toolButton(.note, "note.text", "Note")
            toolButton(.shape, reader.shape.symbol, "Shapes")
            if reader.tool == .shape {
                ForEach(ShapeKind.allCases) { kind in
                    CapsuleButton(symbol: kind.symbol, help: kind.title, isOn: reader.shape == kind, compact: true) {
                        reader.perform(.shape(kind))
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
            if reader.tool.usesColor {
                separator
                ForEach(MarkupColor.allCases) { color in swatch(color) }
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }

            separator
            CapsuleButton(symbol: "snowflake", help: "Ask About This PDF") { reader.perform(.ask) }

            separator
            CapsuleButton(symbol: "square.and.arrow.up", help: "Export…") { reader.perform(.export) }
            if reader.isSplit {
                CapsuleButton(symbol: "xmark", help: "Close This PDF") { reader.perform(.close) }
            } else {
                CapsuleButton(symbol: "rectangle.split.2x1", help: "Open a PDF Beside This One…") { reader.perform(.openBeside) }
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(IceInk.primary)
        .padding(.horizontal, 9)
    }

    private var separator: some View {
        Rectangle()
            .fill(IceInk.primary.opacity(0.16))
            .frame(width: 1, height: 14)
            .padding(.horizontal, 5)
    }

    private func toolButton(_ tool: Tool, _ symbol: String, _ help: String) -> some View {
        CapsuleButton(symbol: symbol, help: help, isOn: reader.tool == tool) { reader.perform(.tool(tool)) }
    }

    private func swatch(_ color: MarkupColor) -> some View {
        let selected = reader.color == color
        return Button { reader.perform(.color(color)) } label: {
            Circle()
                .fill(Color(nsColor: color.color))
                .frame(width: 13, height: 13)
                .overlay { Circle().strokeBorder(.black.opacity(0.12), lineWidth: 0.5) }
                .padding(2.5)
                .overlay { Circle().strokeBorder(IceInk.primary.opacity(selected ? 0.55 : 0), lineWidth: 1.5) }
                .frame(width: 23, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(color.title)
    }
}

/// An icon button that sits on the ice: no shape of its own, a lighter patch when hovered or on.
private struct CapsuleButton: View {
    let symbol: String
    let help: String
    var isOn = false
    var compact = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: compact ? 11.5 : 13, weight: isOn ? .semibold : .medium))
                .frame(width: compact ? 25 : 29, height: 25)
                .background { Capsule().fill(.white.opacity(patch)) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .onHover { hovering = $0 }
    }

    private var patch: Double {
        let dark = Ice.shared.isDark
        if isOn { return dark ? 0.2 : 0.55 }
        return hovering ? (dark ? 0.1 : 0.3) : 0
    }
}
