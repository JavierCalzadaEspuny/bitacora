import AppKit
import SwiftUI

private final class SystemAppearance: ObservableObject {
    @Published private(set) var colorScheme: ColorScheme
    private var observer: NSObjectProtocol?

    init() {
        colorScheme = Self.resolveSystemAppearance()
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh()
        }
    }

    deinit {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }

    private func refresh() {
        colorScheme = Self.resolveSystemAppearance()
    }

    private static func resolveSystemAppearance() -> ColorScheme {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" ? .dark : .light
    }
}

struct TimeZonePicker: View {
    @Binding var selection: String
    @State private var isPresented = false
    @State private var query = ""

    private var matches: [String] {
        let zones = TimeZone.knownTimeZoneIdentifiers
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return zones }
        return zones.filter { $0.localizedStandardContains(search) }
    }

    var body: some View {
        Button {
            query = ""
            isPresented = true
        } label: {
            HStack(spacing: 6) {
                Text(selection.isEmpty ? "Select…" : selection)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.borderless)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 8) {
                TextField("Search time zones", text: $query)
                    .textFieldStyle(.roundedBorder)
                if matches.isEmpty {
                    Text("No time zones found")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        List(matches, id: \.self) { zone in
                            Button {
                                selection = zone
                                isPresented = false
                            } label: {
                                HStack {
                                    Text(zone)
                                    Spacer()
                                    if zone == selection {
                                        Image(systemName: "checkmark")
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(zone)
                        }
                        .listStyle(.plain)
                        .onAppear { proxy.scrollTo(selection, anchor: .center) }
                    }
                }
            }
            .padding(12)
            .frame(width: 280, height: 270)
        }
    }
}

struct ContentView: View {
    @StateObject private var settings = DiarySettings()
    @StateObject private var systemAppearance = SystemAppearance()
    @State private var showInstructionsEditor = false
    @State private var showAdvancedSettings = false
    @AppStorage("appearance") private var appearance = "system"

    private var preferredScheme: ColorScheme {
        switch appearance {
        case "light": return .light
        case "dark": return .dark
        default: return systemAppearance.colorScheme
        }
    }

    private var time: Binding<Date> {
        Binding {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            return calendar.date(from: DateComponents(year: 2000, month: 1, day: 1,
                                                       hour: settings.hour, minute: settings.minute)) ?? Date()
        } set: { value in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            let components = calendar.dateComponents([.hour, .minute], from: value)
            settings.hour = components.hour ?? settings.hour
            settings.minute = components.minute ?? settings.minute
        }
    }

    var body: some View {
        mainContent.preferredColorScheme(preferredScheme)
    }

    private var mainContent: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            VStack(spacing: 0) {
                HStack(spacing: 13) {
                    if let iconURL = Bundle.main.url(forResource: "Diary", withExtension: "icns"),
                       let icon = NSImage(contentsOf: iconURL) {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 46, height: 46)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Bitácora")
                            .font(.system(size: 22, weight: .semibold))
                        Text("Your conversations, remembered.")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Appearance", selection: $appearance) {
                        Label("System", systemImage: "circle.lefthalf.filled").tag("system")
                        Label("Light", systemImage: "sun.max").tag("light")
                        Label("Dark", systemImage: "moon").tag("dark")
                    }
                    .pickerStyle(.menu)
                    .foregroundStyle(.secondary)
                    .help("Choose System, Light, or Dark appearance")
                }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 14)

            Form {
                if !["Ready", "Daily schedule is on", "Daily schedule is off"].contains(settings.status) {
                    Section {
                        HStack(alignment: .top, spacing: 10) {
                            if settings.working {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: settings.status == "Needs attention" || settings.status == "Generation failed" ? "exclamationmark.circle" : "checkmark.circle")
                                    .foregroundStyle(.secondary)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(settings.status).fontWeight(.medium)
                                Text(settings.detail)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }

                Section("Writing") {
                    Picker("Agent", selection: $settings.provider) {
                        Text("Select…").tag("").disabled(true)
                        ForEach(settings.providers) { option in
                            Text(option.title).tag(option.id)
                        }
                    }
                    .onChange(of: settings.provider) {
                        if !settings.efforts.contains(settings.effort) { settings.effort = "" }
                        settings.model = ""
                        settings.models = []
                        settings.loadModels()
                    }

                    Picker("Model", selection: $settings.model) {
                        Text("Default").tag("")
                        if !settings.model.isEmpty && !settings.models.contains(settings.model) {
                            Text(settings.model).tag(settings.model)
                        }
                        ForEach(settings.models, id: \.self) { model in
                            Text(model).tag(model)
                        }
                    }
                    .disabled(!settings.providerSelected)
                    if settings.providerSelected && settings.loadingModels {
                        Text("Loading models…").foregroundStyle(.secondary)
                    } else if settings.providerSelected && settings.models.isEmpty {
                        Text("Model list unavailable. The default is still available.")
                            .foregroundStyle(.secondary)
                    }

                    Picker("Reasoning effort", selection: $settings.effort) {
                        Text("Default").tag("")
                        ForEach(settings.efforts, id: \.self) { level in
                            Text(level == "xhigh" ? "Extra high" : level.capitalized).tag(level)
                        }
                    }
                    .disabled(!settings.providerSelected)
                }

                Section("Bitácora content") {
                    Picker("Instructions", selection: $settings.useDefaultInstructions) {
                        Text("Default").tag(true)
                        Text("Custom").tag(false)
                    }
                    if !settings.useDefaultInstructions {
                        LabeledContent("Custom instructions") {
                            Button("Edit…") { showInstructionsEditor = true }
                        }
                    }
                    Text(settings.useDefaultInstructions ? "Use Bitácora's default instructions, or choose Custom to edit your own." : "Your custom instructions guide each diary.")
                        .foregroundStyle(.secondary)
                }

                Section("Storage") {
                    LabeledContent("Destination") {
                        folderControl(path: settings.output) { settings.chooseFolder() }
                    }
                }

                Section("Schedule") {
                    Toggle("Run daily", isOn: $settings.scheduled)
                    DatePicker("Bitácora period ends at", selection: time, displayedComponents: .hourAndMinute)
                        .datePickerStyle(.field)
                    LabeledContent("Time zone") {
                        TimeZonePicker(selection: $settings.timezone)
                    }
                }

                Section("Last run") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(settings.lastRun)
                            .foregroundStyle(settings.lastRunFailed ? .primary : .secondary)
                            .textSelection(.enabled)
                        Button("Refresh status") { settings.refreshLastRun() }
                    }
                }

                if !settings.agentsViewAvailable {
                    Text("Install AgentsView to connect your conversation archive.")
                        .foregroundStyle(.secondary)
                }

                if settings.providerSelected && !settings.providerAvailable {
                    Text("The selected agent CLI was not found.")
                        .foregroundStyle(.secondary)
                } else if settings.provider == "dsh" {
                    Text("DeepSeek can read outside the diary workspace. Verify the provider before scheduling.")
                        .foregroundStyle(.secondary)
                } else if settings.scheduled && !settings.isVerified {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Verify this agent before enabling the schedule.")
                            .foregroundStyle(.secondary)
                        Button("Open verification guide") {
                            NSWorkspace.shared.open(URL(fileURLWithPath: runtimePath).appendingPathComponent("README.md"))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .frame(maxHeight: 590)

            Divider()
            HStack {
                Button("Open diaries") { settings.openFolder() }
                Button("Generate now") { settings.generate() }.disabled(settings.working)
                Button("Advanced…") { showAdvancedSettings = true }
                Spacer()
                Button("Reset") { settings.resetFields() }
                    .disabled(settings.working)
                Button { settings.save() } label: {
                    Text("Save")
                        .fontWeight(.semibold)
                        .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 7)
                        .background(Color.primary, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(settings.working)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            }
            .frame(maxWidth: 720)
            Spacer(minLength: 20)
        }
        .frame(minWidth: 720, idealWidth: 820, minHeight: 700, idealHeight: 800)
        .tint(.primary)
        .onAppear { settings.loadModels(); settings.refreshLastRun() }
        .sheet(isPresented: $showAdvancedSettings) {
            AdvancedSettingsView(settings: settings)
        }
        .sheet(isPresented: $showInstructionsEditor) {
            InstructionsEditor(instructions: $settings.instructions)
        }
    }

    private func folderControl(path: String, action: @escaping () -> Void) -> some View {
        HStack {
            Text((path as NSString).abbreviatingWithTildeInPath)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
                .help(path)
            Spacer(minLength: 8)
            Button("Choose…", action: action)
        }
        .frame(minWidth: 240)
    }
}

struct AdvancedSettingsView: View {
    @ObservedObject var settings: DiarySettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Advanced settings")
                    .font(.title2.weight(.semibold))
                Text("Choose where Bitácora looks for conversations.")
                    .foregroundStyle(.secondary)
            }
            .padding(24)

            Form {
                Section("Conversation archive") {
                    LabeledContent("AgentsView folder") {
                        HStack(spacing: 12) {
                            Text((settings.archive as NSString).abbreviatingWithTildeInPath)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(settings.archive)
                            Button("Choose…") { settings.chooseFolder(forArchive: true) }
                        }
                    }
                    Text("Bitácora uses its own archive by default. You can also select an existing AgentsView archive.")
                        .foregroundStyle(.secondary)
                }
                Section("Troubleshooting") {
                    LabeledContent("Logs") {
                        Button("Open logs") {
                            NSWorkspace.shared.open(diaryHome.appendingPathComponent("logs"))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            Divider()
            HStack {
                Text("Save settings in the main window to apply changes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 620, height: 440)
    }
}

struct InstructionsEditor: View {
    @Binding var instructions: String
    @State private var draft: String
    @Environment(\.dismiss) private var dismiss

    init(instructions: Binding<String>) {
        self._instructions = instructions
        self._draft = State(initialValue: instructions.wrappedValue)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Bitácora instructions").font(.title2.weight(.semibold))
                    Text("Save settings in the main window to apply these instructions.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(20)
            TextEditor(text: $draft)
                .font(.system(.body, design: .monospaced))
                .padding(.horizontal, 14)
            Divider()
            HStack {
                Button("Cancel") { dismiss() }
                Spacer()
                Button("Done") {
                    instructions = draft
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(16)
        }
        .frame(minWidth: 680, minHeight: 520)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let iconURL = Bundle.main.url(forResource: "Diary", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApplication.shared.applicationIconImage = icon
        }
    }
}

@main
struct DiaryApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Bitácora") { ContentView() }
            .defaultSize(width: 820, height: 800)
            .windowResizability(.contentMinSize)
    }
}
