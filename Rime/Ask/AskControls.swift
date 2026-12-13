import AppKit
import SwiftUI

/// The capsule as a question field.
struct QuestionField: View {
    @Bindable var asker: Asker
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "snowflake")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(IceInk.secondary)
            TextField("Question", text: $asker.draft, prompt: Text(asker.prompt).foregroundStyle(IceInk.secondary))
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(IceInk.primary)
                .tint(IceInk.primary)
                .focused($focused)
                .onSubmit { asker.submit() }
            Button { asker.toggleScope() } label: {
                Text(asker.scopeLabel)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(IceInk.secondary)
                    .fixedSize()
                    .frame(height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(asker.wholePDF ? "Ask about this page only" : "Ask about the whole PDF")
        }
        .padding(.horizontal, 14)
        .frame(width: 400)
        .modifier(TakesKeyboard(asker: asker, focused: $focused))
    }
}

/// The capsule when there's no Gemini key yet: paste it once and it stays in the Keychain.
struct KeyField: View {
    let asker: Asker
    @State private var key = ""
    @State private var saver = KeySaver()
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "key")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(IceInk.secondary)
            SecureField("Gemini key", text: $key, prompt: Text("Paste your Gemini key").foregroundStyle(IceInk.secondary))
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(IceInk.primary)
                .tint(IceInk.primary)
                .focused($focused)
                .onSubmit(save)
                .disabled(saver.isChecking)
            if saver.isChecking {
                PulsingFlake()
            } else if let problem = saver.problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(IceInk.primary).fixedSize()
            } else if key.isEmpty {
                QuietButton("Get a free key", symbol: "arrow.up.right") { NSWorkspace.shared.open(GeminiKey.page) }
            } else {
                QuietButton("Save", symbol: "return", action: save)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 400)
        .help("Rime asks Google’s Gemini with your own key. When you ask something, your question and the PDF’s text go to Google.")
        .modifier(TakesKeyboard(asker: asker, focused: $focused))
        .onChange(of: key) { saver.problem = nil }
    }

    private func save() {
        Task {
            if await saver.save(key) { asker.keyIsReady() } else { focused = true }
        }
    }
}

/// Keeps the capsule's text field and the keyboard in step with the asker.
private struct TakesKeyboard: ViewModifier {
    let asker: Asker
    @FocusState.Binding var focused: Bool

    func body(content: Content) -> some View {
        content
            .onAppear { if asker.wantsKeyboard { takeKeyboard() } }
            .onChange(of: asker.focusRequests) { takeKeyboard() }
            .onChange(of: focused) { asker.typingChanged(focused) }
    }

    /// A field that appears in the middle of a click on the snowflake is refused the keyboard, so it asks again after.
    private func takeKeyboard() {
        focused = true
        Task {
            for _ in 0..<6 {
                try? await Task.sleep(for: .milliseconds(50))
                guard asker.wantsKeyboard, !focused else { return }
                focused = true
            }
        }
    }
}

/// Checks a key with Google before saving it.
@MainActor
@Observable
final class KeySaver {
    private(set) var isChecking = false
    var problem: String?

    func save(_ text: String) async -> Bool {
        let key = text.components(separatedBy: .whitespacesAndNewlines).joined()
        guard !key.isEmpty, !isChecking else { return false }
        isChecking = true
        defer { isChecking = false }
        do {
            try await Gemini.check(key)
            try GeminiKey.save(key)
            return true
        } catch {
            problem = error.localizedDescription
            return false
        }
    }
}

/// The capsule while Gemini looks for the answer.
struct ThinkingRow: View {
    let question: String
    let asker: Asker

    var body: some View {
        HStack(spacing: 10) {
            PulsingFlake()
            Text(question)
                .font(.system(size: 13.5))
                .foregroundStyle(IceInk.primary)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            QuietButton(nil, symbol: "xmark") { asker.putAway() }
                .help("Stop")
                .accessibilityLabel("Stop")
        }
        .padding(.horizontal, 14)
        .frame(width: 400)
    }
}

/// The capsule when a question got no answer.
struct TroubleRow: View {
    let message: String
    let isAboutKey: Bool
    let asker: Asker

    var body: some View {
        HStack(spacing: 14) {
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(IceInk.primary)
            if isAboutKey {
                QuietButton("Change key", symbol: "key") { asker.changeKey() }
            } else {
                QuietButton("Try again", symbol: "arrow.clockwise") { asker.retry() }
            }
            QuietButton(nil, symbol: "xmark") { asker.putAway() }
                .help("Close")
                .accessibilityLabel("Close")
        }
        .fixedSize()
        .padding(.horizontal, 16)
    }
}

/// The small ice menu under selected text.
struct SelectionMenu: View {
    let asker: Asker

    var body: some View {
        HStack(spacing: 1) {
            ForEach(Asker.Quick.allCases) { quick in
                Chip(label: quick.label, showsFlake: quick == .explain) { asker.ask(quick) }
            }
            Chip(label: "Ask…") {
                if let selection = asker.selection { asker.ask(about: selection) }
            }
        }
        .padding(.horizontal, 5)
        .frame(height: 34)
        .background { IceSlab() }
        .fixedSize()
        .padding(8)
    }

    private struct Chip: View {
        let label: String
        var showsFlake = false
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 6) {
                    if showsFlake { Image(systemName: "snowflake").font(.system(size: 11.5, weight: .medium)) }
                    Text(label).font(.system(size: 12.5, weight: .medium))
                }
                .foregroundStyle(IceInk.primary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background { Capsule().fill(.white.opacity(hovering ? (Ice.shared.isDark ? 0.16 : 0.5) : 0)) }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        }
    }
}
