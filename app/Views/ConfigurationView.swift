import SwiftUI

struct ConfigurationView: View {
    @Bindable var store: DiaryStore
    @Binding var appearance: AppAppearance
    let savedAppearance: AppAppearance
    let isBusy: Bool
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
            store.refreshLastRun()
            if !store.providersLoaded {
                await store.refreshProviders()
            }
        }
    }

    private var writingSection: some View {
        Section {
            HStack {
                Picker("Agent", selection: Binding(
                    get: { store.provider },
                    set: { provider in
                        guard provider != store.provider else { return }
                        store.provider = provider
                        if !store.availableEfforts.contains(store.effort) {
                            store.effort = ""
                        }
                        store.model = ""
                    }
                )) {
                    Text("Select…").tag("")
                    ForEach(store.providers) { option in
                        Text(option.available ? option.title : "\(option.title) (Not installed)")
                            .tag(option.id)
                    }
                }
                Button("Refresh Agents", systemImage: "arrow.clockwise") {
                    Task { await store.refreshProviders() }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .disabled(store.loadingProviders)
                .help("Re-detect installed agent CLIs and available models")
            }

            if let detectionError = store.providerDetectionError {
                HStack(spacing: 8) {
                    Label(detectionError, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                    Spacer()
                    Button("Retry") {
                        Task { await store.refreshProviders() }
                    }
                    .buttonStyle(.link)
                    .font(.caption)
                }
            }

            if let selected = store.selectedProvider {
                HStack(spacing: 12) {
                    Label(
                        selected.available ? "Agent installed" : "Agent not installed",
                        systemImage: selected.available ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(selected.available ? .green : .orange)

                    Label(
                        selected.verified ? "Verified for schedule" : "Not verified for schedule",
                        systemImage: selected.verified ? "checkmark.shield.fill" : "shield"
                    )
                    .foregroundStyle(selected.verified ? Color.green : Color.secondary)

                    Spacer()

                    if !selected.verified {
                        Button("Learn More") {
                            store.openVerificationGuide()
                        }
                        .buttonStyle(.link)
                        .help("Open the schedule verification guide")
                    }
                }
                .font(.caption)

                if let caveat = selected.caveat {
                    Label(caveat, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

            Picker("Model", selection: $store.model) {
                Text("Default").tag("")
                if !store.model.isEmpty && !store.availableModels.contains(store.model) {
                    Text(store.model).tag(store.model)
                }
                ForEach(store.availableModels, id: \.self) { model in
                    Text(model).tag(model)
                }
            }
            .disabled(store.selectedProvider == nil)

            if store.loadingProviders {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Detecting agents and models…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if let selected = store.selectedProvider, selected.models.isEmpty {
                Text("Model list unavailable. The provider's default model will be used.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Picker("Reasoning effort", selection: $store.effort) {
                Text("Default").tag("")
                ForEach(store.availableEfforts, id: \.self) { level in
                    Text(level == "xhigh" ? "Extra high" : level.capitalized).tag(level)
                }
            }
            .disabled(store.selectedProvider == nil)
        } header: {
            Text("Writing")
        } footer: {
            if !store.agentsViewAvailable {
                Label("AgentsView was not detected. Install AgentsView to connect your conversation archive.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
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
            if let record = store.lastRun {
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
                    store.refreshLastRun()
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
