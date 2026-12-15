import SwiftUI

struct SettingsView: View {
    @AppStorage(Preferences.barsKey) private var bars: BarsWhileReading = .hide

    var body: some View {
        Form {
            Section {
                Picker("Menu bar and Dock", selection: $bars) {
                    ForEach(BarsWhileReading.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .pickerStyle(.radioGroup)
            } footer: {
                Text(bars.explanation)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            GeminiKeySection()
            CoffeeSection()
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// A small, optional way to say thanks. The link goes through yorben.me so it can change without an update.
private struct CoffeeSection: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Section {
            HStack(spacing: 12) {
                Image(systemName: "cup.and.saucer.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.orange)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rime is free")
                    Text("Made by one person. If it helps you study, you can buy me a coffee.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Buy me a coffee") { openURL(URL(string: "https://yorben.me/coffee/")!) }
            }
        }
    }
}

/// The key for asking questions: paste it once, and it stays in the Keychain.
private struct GeminiKeySection: View {
    @State private var hasKey = GeminiKey.exists
    @State private var key = ""
    @State private var saver = KeySaver()

    var body: some View {
        Section {
            if hasKey {
                LabeledContent("Gemini key") {
                    HStack(spacing: 12) {
                        Text("Saved in your Keychain")
                        Button("Remove") { GeminiKey.remove() }
                    }
                }
            } else {
                SecureField("Gemini key", text: $key, prompt: Text("Paste your key"))
                    .onSubmit(save)
                HStack {
                    Link("Get a free key", destination: GeminiKey.page)
                    Spacer()
                    if let problem = saver.problem { Text(problem).foregroundStyle(.red) }
                    if saver.isChecking { ProgressView().controlSize(.small) }
                    Button("Save", action: save).disabled(key.isEmpty || saver.isChecking)
                }
            }
        } header: {
            Text("Asking questions")
        } footer: {
            Text("Press ⌘K or the snowflake to ask about a PDF. Rime asks Google’s Gemini with your own key, so your question, the PDF’s text and a picture of the page go to Google. Nothing is sent until you ask.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: key) { saver.problem = nil }
        .onReceive(NotificationCenter.default.publisher(for: GeminiKey.didChange)) { _ in hasKey = GeminiKey.exists }
    }

    private func save() {
        Task {
            if await saver.save(key) { key = "" }
        }
    }
}
