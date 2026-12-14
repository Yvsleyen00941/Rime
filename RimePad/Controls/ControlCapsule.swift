import SwiftUI

/// The floating controls: a piece of ice with page, zoom, tools, colours and export, as on the Mac, plus Close, Undo
/// and the pen for touch. The snowflake turns it into a field to ask about the PDF.
/// They fade while you read and come back with a tap. In a narrow window, groups fold into menus.
struct ControlCapsule: View {
    let reader: ReaderModel
    let asker: Asker
    private static let space = "controls"

    /// What's folded into a menu or left out to fit a narrow window.
    private struct Folds: OptionSet {
        let rawValue: Int
        static let colors = Folds(rawValue: 1), zoomButtons = Folds(rawValue: 2), shapes = Folds(rawValue: 4)
        static let zoom = Folds(rawValue: 8), page = Folds(rawValue: 16), tools = Folds(rawValue: 32)

        /// From nothing to almost everything. You can also zoom with two fingers, so the numbers go before the tools do.
        static let steps: [Folds] = [
            [], [.colors], [.colors, .zoomButtons], [.colors, .zoomButtons, .shapes],
            [.colors, .zoomButtons, .shapes, .zoom], [.colors, .zoomButtons, .shapes, .zoom, .page],
            [.colors, .zoomButtons, .tools], [.colors, .zoomButtons, .tools, .zoom], [.colors, .zoomButtons, .tools, .zoom, .page]
        ]
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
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
            .background { IceSlab(outline: RoundedRectangle(cornerRadius: ControlsStrip.capsuleHeight / 2, style: .continuous)) }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { reader.capsuleFrame = $0 }
            .padding(.bottom, ControlsStrip.gap)
        }
        .coordinateSpace(.named(Self.space))
        .onHover { reader.hoveringControls = $0 }
        .animation(.snappy(duration: 0.3), value: reader.tool)
        .animation(.snappy(duration: 0.3), value: asker.face)
    }

    private var tools: some View {
        ViewThatFits(in: .horizontal) {
            ForEach(Folds.steps, id: \.rawValue) { capsule($0) }
        }
    }

    private func capsule(_ folded: Folds) -> some View {
        HStack(spacing: 2) {
            if reader.isSplit {
                CapsuleButton(symbol: "xmark", label: "Close This PDF") { reader.perform(.close) }
            } else {
                CapsuleButton(symbol: "chevron.backward", label: "Close") { reader.perform(.close) }
            }
            separator

            if !folded.contains(.page) {
                Text("\(reader.pageIndex + 1) / \(max(reader.pageCount, 1))")
                    .monospacedDigit()
                    .foregroundStyle(IceInk.secondary)
                    .padding(.horizontal, 8)
                    .accessibilityLabel("Page \(reader.pageIndex + 1) of \(max(reader.pageCount, 1))")
                separator
            }
            if !folded.contains(.zoomButtons) {
                CapsuleButton(symbol: "minus.magnifyingglass", label: "Zoom Out") { reader.perform(.zoomOut) }
            }
            if !folded.contains(.zoom) {
                Button { reader.perform(.zoomToFit) } label: {
                    Text("\(Int((reader.scale * 100).rounded()))%")
                        .monospacedDigit()
                        .frame(minWidth: 52, minHeight: 40)
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle())
                .hoverEffect(.highlight)
                .accessibilityLabel("Zoom to Fit")
                .help("Zoom to Fit")
            }
            if !folded.contains(.zoomButtons) {
                CapsuleButton(symbol: "plus.magnifyingglass", label: "Zoom In") { reader.perform(.zoomIn) }
            }

            if !folded.contains(.zoom) { separator }
            tools(folded)
            if reader.tool.usesColor {
                CapsuleButton(symbol: "arrow.uturn.backward", label: "Undo", enabled: reader.canUndo) { reader.perform(.undo) }
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                separator
                colors(folded)
            }

            separator
            CapsuleButton(symbol: "snowflake", label: "Ask About This PDF") { reader.perform(.ask) }
            exportMenu
            if !reader.isSplit {
                CapsuleButton(symbol: "rectangle.split.2x1", label: "Open a PDF Beside This One") { reader.perform(.openBeside) }
            }
        }
        .font(.system(size: 15, weight: .medium))
        .foregroundStyle(IceInk.primary)
        .tint(IceInk.primary)
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize()
    }

    private var separator: some View {
        Rectangle()
            .fill(IceInk.primary.opacity(0.16))
            .frame(width: 1, height: 22)
            .padding(.horizontal, 5)
    }

    // MARK: Tools

    @ViewBuilder
    private func tools(_ folded: Folds) -> some View {
        if folded.contains(.tools) {
            Menu {
                toolToggle(.select, "Select Text", "character.cursor.ibeam")
                toolToggle(.highlight, "Highlight", "highlighter")
                toolToggle(.underline, "Underline", "underline")
                toolToggle(.note, "Note", "note.text")
                Section {
                    toolToggle(.pen, "Pen", "pencil.tip")
                    toolToggle(.eraser, "Eraser", "eraser")
                }
                Section { shapeToggles }
            } label: {
                CapsuleIcon(symbol: symbol(for: reader.tool), isOn: reader.tool != .select)
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Tools")
        } else {
            toolButton(.select, "character.cursor.ibeam", "Select Text")
            toolButton(.highlight, "highlighter", "Highlight")
            toolButton(.underline, "underline", "Underline")
            toolButton(.note, "note.text", "Note")
            toolButton(.pen, "pencil.tip", "Pen")
            if reader.tool.inks {
                CapsuleButton(symbol: "eraser", label: "Eraser", isOn: reader.tool == .eraser, compact: true) {
                    reader.perform(.tool(.eraser))
                }
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
            if folded.contains(.shapes) {
                Menu { shapeToggles } label: {
                    CapsuleIcon(symbol: reader.shape.symbol, isOn: reader.tool == .shape)
                }
                .menuOrder(.fixed)
                .accessibilityLabel("Shapes")
            } else {
                toolButton(.shape, reader.shape.symbol, "Shapes")
                if reader.tool == .shape {
                    ForEach(ShapeKind.allCases) { kind in
                        CapsuleButton(symbol: kind.symbol, label: kind.title, isOn: reader.shape == kind, compact: true) {
                            reader.perform(.shape(kind))
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                }
            }
        }
    }

    private var shapeToggles: some View {
        ForEach(ShapeKind.allCases) { kind in
            Toggle(isOn: Binding(get: { reader.tool == .shape && reader.shape == kind }, set: { _ in reader.perform(.shape(kind)) })) {
                Label(kind.title, systemImage: kind.symbol)
            }
        }
    }

    private func toolToggle(_ tool: Tool, _ title: String, _ symbol: String) -> some View {
        Toggle(isOn: Binding(get: { reader.tool == tool }, set: { _ in reader.perform(.tool(tool)) })) {
            Label(title, systemImage: symbol)
        }
    }

    private func toolButton(_ tool: Tool, _ symbol: String, _ label: String) -> some View {
        CapsuleButton(symbol: symbol, label: label, isOn: reader.tool == tool) { reader.perform(.tool(tool)) }
    }

    private func symbol(for tool: Tool) -> String {
        switch tool {
        case .select: "character.cursor.ibeam"
        case .highlight: "highlighter"
        case .underline: "underline"
        case .note: "note.text"
        case .shape: reader.shape.symbol
        case .pen: "pencil.tip"
        case .eraser: "eraser"
        }
    }

    // MARK: Colours

    @ViewBuilder
    private func colors(_ folded: Folds) -> some View {
        if reader.tool.inks {
            inkColors(folded)
        } else if folded.contains(.colors) {
            Menu {
                ForEach(MarkupColor.allCases) { color in
                    Toggle(isOn: Binding(get: { reader.color == color }, set: { _ in reader.perform(.color(color)) })) {
                        Label { Text(color.title) } icon: { Image(uiImage: color.swatchImage) }
                    }
                }
            } label: {
                dot(reader.color.color, selected: false)
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Color, \(reader.color.title)")
        } else {
            ForEach(MarkupColor.allCases) { color in
                Button { reader.perform(.color(color)) } label: {
                    dot(color.color, selected: reader.color == color)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(color.title)
                .accessibilityAddTraits(reader.color == color ? .isSelected : [])
                .help(color.title)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.85)))
        }
    }

    /// The pen's four colours. With the eraser out, picking one goes back to the pen.
    @ViewBuilder
    private func inkColors(_ folded: Folds) -> some View {
        let selected = reader.tool == .pen ? reader.ink : nil
        if folded.contains(.colors) {
            Menu {
                ForEach(InkColor.allCases) { color in
                    Toggle(isOn: Binding(get: { selected == color }, set: { _ in reader.perform(.ink(color)) })) {
                        Label { Text(color.title) } icon: { Image(uiImage: color.swatchImage) }
                    }
                }
            } label: {
                dot(reader.ink.color, selected: false)
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Pen Color, \(reader.ink.title)")
        } else {
            ForEach(InkColor.allCases) { color in
                Button { reader.perform(.ink(color)) } label: {
                    dot(color.color, selected: selected == color)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(color.title)
                .accessibilityAddTraits(selected == color ? .isSelected : [])
                .help(color.title)
            }
            .transition(.opacity.combined(with: .scale(scale: 0.85)))
        }
    }

    private func dot(_ color: UIColor, selected: Bool) -> some View {
        Circle()
            .fill(Color(uiColor: color))
            .frame(width: 20, height: 20)
            // Dark ink needs a light edge to stand out on dark ice.
            .overlay { Circle().strokeBorder(IceInk.primary.opacity(0.18), lineWidth: 0.5) }
            .padding(3)
            .overlay { Circle().strokeBorder(IceInk.primary.opacity(selected ? 0.55 : 0), lineWidth: 1.5) }
            .frame(width: 32, height: 40)
            .contentShape(Capsule())
            .hoverEffect(.highlight)
    }

    // MARK: Export

    private var exportMenu: some View {
        Menu {
            Section("Export") {
                ForEach(ExportFormat.allCases) { format in
                    Button(format.title, systemImage: format.symbol) { reader.perform(.export(format)) }
                }
            }
        } label: {
            CapsuleIcon(symbol: "square.and.arrow.up")
        }
        .menuOrder(.fixed)
        .accessibilityLabel("Export")
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { reader.exportFrame = $0 }
    }
}

/// An icon button that sits on the ice: no shape of its own, a lighter patch when pressed or on.
private struct CapsuleButton: View {
    let symbol: String
    let label: String
    var isOn = false
    var compact = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            CapsuleIcon(symbol: symbol, isOn: isOn, compact: compact)
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .help(label)
    }
}

private struct CapsuleIcon: View {
    let symbol: String
    var isOn = false
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: compact ? 15 : 17, weight: isOn ? .semibold : .medium))
            .frame(width: compact ? 34 : 40, height: 40)
            .foregroundStyle(IceInk.primary)
            .opacity(isEnabled ? 1 : 0.3)
            .background { Capsule().fill(.white.opacity(!isOn ? 0 : Ice.shared.isDark ? 0.2 : 0.55)) }
            .contentShape(Capsule())
            .hoverEffect(.highlight)
    }
}

/// A light press: a soft fill and a small give.
private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Capsule().fill(.white.opacity(!configuration.isPressed ? 0 : Ice.shared.isDark ? 0.14 : 0.4))
            }
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}
