import SwiftUI

/// The floating glass controls: page, zoom, tools, colours and export, as on the Mac, plus Close, Undo and the pen
/// for touch.
/// They fade while you read and come back with a tap. In a narrow window, groups fold into menus.
struct ControlCapsule: View {
    let reader: ReaderModel
    private static let space = "controls"

    /// How much is folded away, from nothing to almost everything.
    private enum Density: Int, Comparable {
        case full, colorMenu, noZoomButtons, shapeMenu, toolMenu

        static func < (a: Density, b: Density) -> Bool { a.rawValue < b.rawValue }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            ViewThatFits(in: .horizontal) {
                capsule(.full)
                capsule(.colorMenu)
                capsule(.noZoomButtons)
                capsule(.shapeMenu)
                capsule(.toolMenu)
            }
            .glassEffect(.regular.interactive(), in: .capsule)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { reader.capsuleFrame = $0 }
            .padding(.bottom, 12)
        }
        .coordinateSpace(.named(Self.space))
        .onHover { reader.hoveringControls = $0 }
        .animation(.snappy(duration: 0.3), value: reader.tool)
    }

    private func capsule(_ density: Density) -> some View {
        HStack(spacing: 2) {
            CapsuleButton(symbol: "chevron.backward", label: "Close") { reader.perform(.close) }
            separator

            Text("\(reader.pageIndex + 1) / \(max(reader.pageCount, 1))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .accessibilityLabel("Page \(reader.pageIndex + 1) of \(max(reader.pageCount, 1))")

            separator
            if density < .noZoomButtons {
                CapsuleButton(symbol: "minus.magnifyingglass", label: "Zoom Out") { reader.perform(.zoomOut) }
            }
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
            if density < .noZoomButtons {
                CapsuleButton(symbol: "plus.magnifyingglass", label: "Zoom In") { reader.perform(.zoomIn) }
            }

            separator
            tools(density)
            if reader.tool.usesColor {
                CapsuleButton(symbol: "arrow.uturn.backward", label: "Undo", enabled: reader.canUndo) { reader.perform(.undo) }
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                separator
                colors(density)
            }

            separator
            exportMenu
        }
        .font(.system(size: 15, weight: .medium))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .fixedSize()
    }

    private var separator: some View {
        Divider()
            .frame(height: 22)
            .padding(.horizontal, 5)
    }

    // MARK: Tools

    @ViewBuilder
    private func tools(_ density: Density) -> some View {
        if density >= .toolMenu {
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
            if density >= .shapeMenu {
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
    private func colors(_ density: Density) -> some View {
        if reader.tool.inks {
            inkColors(density)
        } else if density >= .colorMenu {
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
    private func inkColors(_ density: Density) -> some View {
        let selected = reader.tool == .pen ? reader.ink : nil
        if density >= .colorMenu {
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
            // Dark ink needs a light edge to stand out on dark glass.
            .overlay { Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.5) }
            .padding(3)
            .overlay { Circle().strokeBorder(Color.primary.opacity(selected ? 0.55 : 0), lineWidth: 1.5) }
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
        .tint(.primary)
        .accessibilityLabel("Export")
    }
}

/// An icon button that sits inside the glass capsule: no glass of its own, a soft fill when pressed or on.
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
            .font(.system(size: compact ? 15 : 17, weight: .medium))
            .frame(width: compact ? 34 : 40, height: 40)
            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
            .opacity(isEnabled ? 1 : 0.3)
            .background {
                Capsule().fill(isOn ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear))
            }
            .contentShape(Capsule())
            .hoverEffect(.highlight)
    }
}

/// A light press: a soft fill and a small give.
private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Capsule().fill(.primary.opacity(configuration.isPressed ? 0.1 : 0))
            }
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}
