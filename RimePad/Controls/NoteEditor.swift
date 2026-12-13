import SwiftUI

/// The card for writing a note on the page. It sits in a popover, which iPadOS draws as glass.
struct NoteEditor: View {
    @State private var text: String
    @FocusState private var focused: Bool
    let onChange: (String) -> Void
    let onDelete: () -> Void
    let onDone: () -> Void

    init(text: String, onChange: @escaping (String) -> Void, onDelete: @escaping () -> Void, onDone: @escaping () -> Void) {
        _text = State(initialValue: text)
        self.onChange = onChange
        self.onDelete = onDelete
        self.onDone = onDone
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text("Write a note…")
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $text)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
            }
            .font(.system(size: 17))
            .frame(width: 300, height: 140)

            HStack {
                Button("Delete Note", role: .destructive, action: onDelete)
                    .foregroundStyle(.red)
                Spacer()
                Button("Done", action: onDone)
                    .fontWeight(.semibold)
            }
            .font(.system(size: 15))
            .buttonStyle(.borderless)
        }
        .padding(16)
        .onAppear { focused = true }
        .onChange(of: text) { _, newValue in onChange(newValue) }
    }
}
