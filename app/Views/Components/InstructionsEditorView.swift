import SwiftUI

struct InstructionsEditorView: View {
    @Binding var instructions: String
    @State private var draft: String
    @Environment(\.dismiss) private var dismiss

    init(instructions: Binding<String>) {
        self._instructions = instructions
        self._draft = State(initialValue: instructions.wrappedValue)
    }

    private var lineCount: Int {
        draft.isEmpty ? 0 : draft.components(separatedBy: .newlines).count
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Custom Instructions")
                        .font(.title2.bold())
                    Text("Guide how Bitácora structures and writes your daily diary. Save settings to apply.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(lineCount) lines")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)

            Divider()

            TextEditor(text: $draft)
                .font(.system(.body, design: .monospaced))
                .scrollContentBackground(.hidden)
                .padding(12)

            Divider()

            HStack {
                Button("Restore Default") {
                    draft = DiaryEnvironment.defaultInstructionsText()
                }
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button("Done") {
                    instructions = draft
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
        }
        .frame(minWidth: 560, idealWidth: 700, minHeight: 420, idealHeight: 540)
    }
}
