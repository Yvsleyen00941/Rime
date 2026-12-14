import SwiftUI

/// The room an answer has: beside the page, or over its foot.
@MainActor
@Observable
final class AnswerSpace {
    var width: CGFloat = 318
    var maxHeight: CGFloat = 600
    @ObservationIgnored var heightChanged: (CGFloat) -> Void = { _ in }
}

/// An answer, written straight on the ice. Earlier questions in the same thread fold up to one line each.
struct AnswerCard: View {
    let asker: Asker
    let thread: AskThread
    let space: AnswerSpace
    @State private var textHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Only scrolls when it has to, so that otherwise the pages scroll under the pointer as usual.
            if textHeight > space.maxHeight {
                ScrollView { turns.padding(.bottom, 16) }
                    .frame(height: space.maxHeight)
                    .mask {
                        VStack(spacing: 0) {
                            Rectangle()
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 22)
                        }
                    }
            } else {
                turns
            }
            AnswerActions(asker: asker, thread: thread)
        }
        .frame(width: space.width, alignment: .leading)
        .background { haze }
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { space.heightChanged($0) }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var turns: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(thread.turns) { turn in
                if turn === thread.unfolded {
                    UnfoldedTurn(asker: asker, turn: turn)
                } else {
                    Button { asker.unfold(turn, in: thread) } label: {
                        Text(turn.title)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: AskSize.folded))
                    .foregroundStyle(IceInk.secondary)
                    .help("Show this answer")
                }
            }
        }
        .frame(width: space.width, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { textHeight = $0 }
    }

    /// On a busy wallpaper, a breath of extra frost behind the words.
    private var haze: some View {
        Rectangle()
            .fill(Color(cgColor: IceCut.shade(dark: Ice.shared.isDark, alpha: 1)))
            .opacity(hazeBehindWords)
            .padding(-14)
            .blur(radius: 18)
            .allowsHitTesting(false)
    }

    private var hazeBehindWords: Double {
        #if os(macOS)
        Ice.shared.haze
        #else
        asker.isAtFoot ? 0 : Ice.shared.haze   // the ice over the foot of the page already has it
        #endif
    }
}

private struct UnfoldedTurn: View {
    let asker: Asker
    let turn: Turn

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(turn.title)
                .font(.system(size: AskSize.answer, weight: .semibold))
                .lineSpacing(3)
                .accessibilityAddTraits(.isHeader)
            if !turn.text.isEmpty {
                AnswerText(text: turn.text)
            }
            switch turn.state {
            case .waiting:
                PulsingFlake()
                    .frame(height: 22)
                    .accessibilityLabel("Thinking")
            case .failed(let message):
                Text(message)
                    .font(.system(size: AskSize.folded))
                    .foregroundStyle(IceInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .writing, .done:
                EmptyView()
            }
        }
        .foregroundStyle(IceInk.primary)
        .textSelection(.enabled)
    }
}

/// What you can do with an answer.
private struct AnswerActions: View {
    let asker: Asker
    let thread: AskThread
    @State private var justKept = false

    var body: some View {
        let turn = thread.unfolded
        // Beside a wide page there isn't always room for every word.
        ViewThatFits(in: .horizontal) {
            row(turn, spacing: 18, isShort: false)
            row(turn, spacing: 14, isShort: true)
        }
        .task(id: justKept) {
            guard justKept else { return }
            try? await Task.sleep(for: .seconds(2))
            justKept = false
        }
        .onChange(of: turn.id) { justKept = false }
    }

    private func row(_ turn: Turn, spacing: CGFloat, isShort: Bool) -> some View {
        HStack(spacing: spacing) {
            if case .failed = turn.state {
                QuietButton("Try again", symbol: "arrow.clockwise") { asker.retry() }
            }
            if turn.state == .done {
                QuietButton(isShort ? nil : justKept ? "Kept" : "Keep as note", symbol: justKept ? "checkmark" : "note.text") {
                    _ = asker.keepAsNote(turn)
                    justKept = true
                }
                .help("Write this into the PDF as a note")
                .accessibilityLabel(justKept ? "Kept" : "Keep as note")
                QuietButton("Ask more", symbol: "text.append") { asker.askMore(in: thread) }
            }
            if let place = turn.elsewhere {
                QuietButton("Page \(place.page + 1)", symbol: "arrow.turn.down.right") { asker.goToSource(of: turn) }
                    .help("Go to where this answer comes from")
            }
            QuietButton(nil, symbol: "xmark") { asker.closeAnswer() }
                .help("Close this answer")
                .accessibilityLabel("Close this answer")
        }
    }
}

struct QuietButton: View {
    private let title: String?
    private let symbol: String
    private let action: () -> Void
    @State private var hovering = false

    init(_ title: String?, symbol: String, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: AskSize.detail - 1, weight: .medium))
                if let title { Text(title).lineLimit(1) }
            }
            .font(.system(size: AskSize.detail, weight: .medium))
            .foregroundStyle(hovering ? IceInk.primary : IceInk.secondary)
            #if !os(macOS)
            .frame(minWidth: 26)
            #endif
            .frame(height: AskSize.button)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

/// Breathes slowly while Gemini thinks.
struct PulsingFlake: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "snowflake")
            .font(.system(size: AskSize.icon, weight: .medium))
            .foregroundStyle(IceInk.primary)
            .phaseAnimator([1, 0.35]) { $0.opacity(reduceMotion ? 1 : $1) } animation: { _ in .easeInOut(duration: 0.8) }
    }
}

/// The little Markdown that answers come in: paragraphs, lists and bold words.
struct AnswerText: View {
    let text: String

    private struct Block: Identifiable {
        let id: Int
        var bullet: String?
        var text: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Self.blocks(text)) { block in
                if let bullet = block.bullet {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(bullet).monospacedDigit().foregroundStyle(IceInk.secondary)
                        Text(Self.styled(block.text)).lineSpacing(4.5)
                    }
                } else {
                    Text(Self.styled(block.text)).lineSpacing(4.5)
                }
            }
        }
        .font(.system(size: AskSize.answer))
        .fixedSize(horizontal: false, vertical: true)
    }

    private static func blocks(_ text: String) -> [Block] {
        var blocks: [Block] = []
        var continues = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            var line = line.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                continues = false
                continue
            }
            if let mark = line.firstMatch(of: /^([-*•]|\d{1,2}[.)])\s+/) {
                let bullet = String(mark.1)
                blocks.append(Block(id: blocks.count, bullet: bullet.first?.isNumber == true ? bullet : "–", text: String(line[mark.range.upperBound...])))
                continues = false
                continue
            }
            if let heading = line.firstMatch(of: /^#{1,6}\s+/) {
                line = "**\(line[heading.range.upperBound...].replacingOccurrences(of: "**", with: ""))**"
                continues = false
            }
            if continues, !blocks.isEmpty {
                blocks[blocks.count - 1].text += " " + line
            } else {
                blocks.append(Block(id: blocks.count, bullet: nil, text: line))
                continues = true
            }
        }
        return blocks
    }

    private static func styled(_ text: String) -> AttributedString {
        // A number and its unit stay on one line.
        let text = text.replacing(/(\d) (?=(?:°[CF]?|%|€|[kcmµ]?[gmJWL]|km\/h|Hz|Pa|kPa|ml|V|K|s|min|h)(?![\p{L}\d]))/) { "\($0.1)\u{00A0}" }
        // While an answer is being written, its last bold word may not be closed yet.
        let isOpen = text.components(separatedBy: "**").count % 2 == 0
        let source = isOpen ? text + "**" : text
        guard var styled = try? AttributedString(markdown: source, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) else {
            return AttributedString(text)
        }
        // Answers can't send you out of the PDF.
        for run in styled.runs where run.link != nil { styled[run.range].link = nil }
        return styled
    }

    /// The same text for a note, which can't show bold.
    static func plain(_ text: String) -> String {
        blocks(text).map { ($0.bullet.map { $0 + " " } ?? "") + String(styled($0.text).characters) }.joined(separator: "\n")
    }
}
