import SwiftUI

struct ConfigurationView: View {
    @Bindable var store: DiaryStore
    @Binding var appearance: AppAppearance
    let savedAppearance: AppAppearance
    let lastRun: LastRunRecord?
    let isBusy: Bool
    let onRefreshLastRun: () -> Void
    let onSaved: (DiaryStore.Snapshot) -> Void
    let onSaving: (Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var showInstructionsEditor = false

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
            }
            writingSection
            instructionsSection
            storageSection
            scheduleSection
            lastRunSection
        }
        .formStyle(.grouped)
        .disabled(store.saving || isBusy)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            footerBar
        }
        .sheet(isPresented: $showInstructionsEditor) {
            InstructionsEditorView(instructions: $store.instructions)
        }
        .task {
            onRefreshLastRun()
            if !store.modelsLoaded {
                await store.refreshModels()
            }
        }
    }

    private var writingSection: some View {
        Section {
            LabeledContent {
                SecureField(
                    "OpenRouter API key",
                    text: $store.apiKeyInput,
                    prompt: Text(store.hasSavedAPIKey ? "Enter a new key to replace it" : "sk-or-v1-…")
                )
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .textContentType(.password)
                .frame(width: 260)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("OpenRouter API key")
                    if store.hasSavedAPIKey && store.keychainError == nil {
                        Label("Saved in Keychain", systemImage: "checkmark.seal.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let keychainError = store.keychainError {
                Label(keychainError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            LabeledContent {
                HStack(spacing: 8) {
                    ModelPicker(selection: $store.model, models: store.availableModels)
                    if store.loadingModels {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Button("Refresh Models", systemImage: "arrow.clockwise") {
                        Task { await store.refreshModels() }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(store.loadingModels)
                    .help("Load available text models from OpenRouter")
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Model")
                    if let selected = store.availableModels.first(where: { $0.id == store.model }),
                       let context = selected.resolvedContextLength {
                        Text("Context: \(context.formatted()) tokens")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if let error = store.modelLoadError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        } header: {
            Text("Writing")
        } footer: {
            Text("Selected conversations are sent to OpenRouter and the chosen model provider (including BYOK keys such as DeepSeek configured in OpenRouter).")
        }
    }

    private var instructionsSection: some View {
        Section {
            Picker("Instructions", selection: $store.useDefaultInstructions) {
                Text("Default").tag(true)
                Text("Custom").tag(false)
            }
            if !store.useDefaultInstructions {
                LabeledContent("Custom instructions") {
                    Button("Edit…") {
                        showInstructionsEditor = true
                    }
                }
            }
        } header: {
            Text("Bitácora Content")
        } footer: {
            Text(
                store.useDefaultInstructions
                    ? "Uses Bitácora's built-in diary instructions. Switch to Custom to tailor tone or structure."
                    : "Your custom instructions guide every generated diary."
            )
        }
    }

    private var storageSection: some View {
        Section("Storage") {
            LabeledContent("Diary destination") {
                folderRow(path: store.output) {
                    store.chooseFolder(forArchive: false)
                }
            }

            LabeledContent("AgentsView archive") {
                folderRow(path: store.archive) {
                    store.chooseFolder(forArchive: true)
                }
            }
        }
    }

    private var scheduleSection: some View {
        Section {
            Toggle("Generate daily", isOn: $store.scheduled)

            LabeledContent("Day starts at") {
                DatePicker(
                    "Day starts at",
                    selection: $store.dayStartDate,
                    displayedComponents: .hourAndMinute
                )
                .labelsHidden()
                .datePickerStyle(.stepperField)
                .fixedSize()
            }

            LabeledContent("Time zone") {
                TimeZonePicker(selection: $store.timezone)
            }
        } header: {
            Text("Schedule")
        } footer: {
            Text("Each entry covers one day, ending at \(store.formattedDayStart) in \(store.timezone.isEmpty ? "your chosen time zone" : store.timezone).")
        }
    }

    private var lastRunSection: some View {
        Section("Activity") {
            if let record = lastRun {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: record.systemImage)
                            .foregroundStyle(record.tint)
                        Text(record.label)
                            .fontWeight(.medium)
                        if !record.formattedTimestamp.isEmpty {
                            Text("· \(record.formattedTimestamp)")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(record.detail)
                        .font(.callout)
                        .foregroundStyle(record.isFailed ? .primary : .secondary)
                        .textSelection(.enabled)
                }
                .padding(.vertical, 2)
            } else {
                Text("No recorded runs yet.")
                    .foregroundStyle(.secondary)
            }

            HStack {
                Button("Refresh Status", systemImage: "arrow.clockwise") {
                    onRefreshLastRun()
                }
                Spacer()
                Button("Open Logs", systemImage: "doc.text.magnifyingglass") {
                    store.openLogsFolder()
                }
            }
        }
    }

    private var footerBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                if store.hasUnsavedChanges || appearance != savedAppearance {
                    Label("Unsaved changes", systemImage: "circle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Label("All changes saved", systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Reset") {
                    appearance = .system
                    store.resetFields()
                }
                .disabled(isBusy || store.saving)

                Button("Save") {
                    onSaving(true)
                    store.save(onSuccess: { snapshot in
                        onSaved(snapshot)
                        dismiss()
                    }, onFinish: { onSaving(false) })
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(isBusy || store.saving)
                .help("Save settings (⌘S)")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(.bar)
        }
    }

    private func folderRow(path: String, action: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text((path as NSString).abbreviatingWithTildeInPath)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
                .help(path)
            Button("Choose…", action: action)
        }
    }
}
