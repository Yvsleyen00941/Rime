import SwiftUI
import PhotosUI

struct SettingsView: View {
    @AppStorage(Preferences.barsKey) private var bars: BarsWhileReading = .hide
    @AppStorage(Preferences.backdropKey) private var backdrop: Backdrop = .dawn
    @AppStorage(Preferences.photoVersionKey) private var photoVersion: Double = 0
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var photoFailed = false
    @Environment(\.dismiss) private var dismiss

    private var hasPhoto: Bool { photoVersion > 0 && Preferences.hasPhoto }
    private var skies: [Backdrop] { Backdrop.allCases.filter { $0 != .photo } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(skies) { sky in
                            Button { backdrop = sky } label: {
                                IceTile(backdrop: sky, title: sky.title, selected: backdrop == sky, version: 0)
                            }
                            .buttonStyle(.plain)
                        }
                        if hasPhoto {
                            Button { backdrop = .photo } label: {
                                IceTile(backdrop: .photo, title: "Photo", selected: backdrop == .photo, version: photoVersion)
                            }
                            .buttonStyle(.plain)
                        } else {
                            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                                PhotoPlaceholder()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                    if hasPhoto {
                        PhotosPicker("Choose Another Photo…", selection: $pickedPhoto, matching: .images)
                    }
                } header: {
                    Text("Ice")
                } footer: {
                    Text(photoFailed
                         ? "Rime couldn’t use that photo. Try another one."
                         : "iPadOS keeps your Home Screen wallpaper to itself, so Rime freezes one of these skies instead. Choose Photo to freeze your own wallpaper, or any picture.")
                }

                Section {
                    Picker("Status Bar and Home Indicator", selection: $bars) {
                        ForEach(BarsWhileReading.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } header: {
                    Text("Status Bar and Home Indicator")
                } footer: {
                    Text(bars.explanation)
                }

                GeminiKeySection()

                // A small, optional way to say thanks. The link goes through yorben.me so it can change without an update.
                Section {
                    Link(destination: URL(string: "https://yorben.me/coffee/")!) {
                        Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill")
                    }
                } footer: {
                    Text("Rime is free and made by one person. If it helps you study, you can buy me a coffee.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onChange(of: pickedPhoto) { _, item in load(item) }
    }

    private func load(_ item: PhotosPickerItem?) {
        guard let item else { return }
        photoFailed = false
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadUnknown) }
                try Preferences.savePhoto(data)
            } catch {
                photoFailed = true
            }
            pickedPhoto = nil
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
                LabeledContent("Gemini key", value: "Saved in your Keychain")
                Button("Remove Key", role: .destructive) { GeminiKey.remove() }
            } else {
                HStack {
                    SecureField("Gemini key", text: $key, prompt: Text("Paste your Gemini key"))
                        .submitLabel(.done)
                        .onSubmit(save)
                    if saver.isChecking {
                        ProgressView()
                    } else if !key.isEmpty {
                        Button("Save", action: save)
                    }
                }
                if let problem = saver.problem { Text(problem).foregroundStyle(.red) }
                Link("Get a Free Key", destination: GeminiKey.page)
            }
        } header: {
            Text("Asking Questions")
        } footer: {
            Text("Tap the snowflake to ask about a PDF, or select text and choose Explain. Rime asks Google’s Gemini with your own key, so your question, the PDF’s text and a picture of the page go to Google. Nothing is sent until you ask.")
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

/// A small window of frost with a page on it, the way the reader will look.
private struct IceTile: View {
    let backdrop: Backdrop
    let title: String
    let selected: Bool
    let version: Double
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Rectangle().fill(.quaternary)
                }
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(.white)
                    .frame(width: 20, height: 26)
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            }
            .frame(height: 64)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(selected ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.12)), lineWidth: selected ? 2.5 : 0.5)
            }
            Text(title)
                .font(.footnote)
                .foregroundStyle(selected ? .primary : .secondary)
        }
        .contentShape(Rectangle())
        .task(id: "\(scheme)-\(version)") {
            image = await FrostRenderer.shared.preview(of: backdrop, size: CGSize(width: 96, height: 64), scale: scale, dark: scheme == .dark)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

private struct PhotoPlaceholder: View {
    var body: some View {
        VStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .frame(height: 64)
                .frame(maxWidth: .infinity)
                .overlay {
                    Image(systemName: "photo.badge.plus")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                }
            Text("Photo")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Choose a Photo")
        .accessibilityAddTraits(.isButton)
    }
}
