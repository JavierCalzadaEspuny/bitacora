import AppKit
import Foundation
import Observation

@Observable
@MainActor
final class DiaryStore {
    struct Snapshot: Equatable {
        var model = ""
        var hour = 0
        var minute = 0
        var timezone = TimeZone.current.identifier
        var output = DiaryEnvironment.defaultOutputPath
        var archive = DiaryEnvironment.defaultArchivePath
        var instructions = ""
        var useDefaultInstructions = true
        var scheduled = false
    }

    var model = ""
    var hour = 0
    var minute = 0
    var timezone = TimeZone.current.identifier
    var output = DiaryEnvironment.defaultOutputPath
    var archive = DiaryEnvironment.defaultArchivePath
    var instructions = ""
    var useDefaultInstructions = true
    var scheduled = false

    var apiKeyInput = ""
    private(set) var hasSavedAPIKey = false
    private(set) var keyStorageError: String?
    private(set) var availableModels: [OpenRouterModel] = []
    private(set) var loadingModels = false
    private(set) var modelsLoaded = false
    private(set) var modelLoadError: String?
    private(set) var entries: [DiaryEntry] = []
    private(set) var entriesLoaded = false
    private(set) var entriesError: String?
    private(set) var loadingEntries = false
    private(set) var lastRun: LastRunRecord?
    private(set) var working = false
    private(set) var saving = false
    var settingsSaving = false
    private(set) var workingMessage = ""
    var notice: StatusNotice?
    var settingsNotice: StatusNotice?

    private var savedSnapshot = Snapshot()
    private var entriesTask: Task<([DiaryEntry], String?)?, Never>?
    private var modelsTask: Task<Void, Never>?

    /// `loadSaved: false` creates a cheap, empty draft (used by Settings) that is filled with `applySaved`.
    init(loadSaved: Bool = true) {
        guard loadSaved else { return }
        let userInstructions = try? String(contentsOf: DiaryEnvironment.userInstructionsURL, encoding: .utf8)
        instructions = userInstructions ?? DiaryEnvironment.defaultInstructionsText()
        useDefaultInstructions = userInstructions == nil
        scheduled = LaunchAgentManager.isScheduled()

        if let config = try? DiaryEnvironment.loadSavedConfiguration() {
            model = config.isOpenRouter ? config.model.trimmingCharacters(in: .whitespacesAndNewlines) : ""
            output = config.output
            archive = config.archive
            timezone = config.timezone
            let parts = config.dayStart.split(separator: ":")
            if parts.count == 2 {
                hour = Int(parts[0]) ?? 0
                minute = Int(parts[1]) ?? 0
            }
            useDefaultInstructions = config.instructionsFile.isEmpty
            if !config.instructionsFile.isEmpty,
               let custom = try? String(contentsOfFile: (config.instructionsFile as NSString).expandingTildeInPath, encoding: .utf8) {
                instructions = custom
            }
        }

        savedSnapshot = currentSnapshot
        refreshKeyStatus()

        if DiaryEnvironment.isRunningFromTemporaryLocation {
            notice = StatusNotice(
                kind: .info,
                title: "Move Bitácora to Applications",
                detail: "Drag Bitácora into Applications and reopen it from there so macOS remembers your permissions and daily schedule."
            )
        }
    }

    // MARK: - Settings state

    var currentSnapshot: Snapshot {
        Snapshot(
            model: model, hour: hour, minute: minute, timezone: timezone,
            output: output, archive: archive, instructions: instructions,
            useDefaultInstructions: useDefaultInstructions, scheduled: scheduled
        )
    }

    var hasUnsavedChanges: Bool {
        currentSnapshot != savedSnapshot || !apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isConfigured: Bool {
        !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasSavedAPIKey && keyStorageError == nil
    }

    /// Short, calm label for the window subtitle (e.g. "deepseek-v4.1-flash").
    var modelShortName: String {
        model.split(separator: "/").last.map(String.init) ?? model
    }

    func applySaved(_ snapshot: Snapshot, models: [OpenRouterModel] = []) {
        model = snapshot.model
        hour = snapshot.hour
        minute = snapshot.minute
        timezone = snapshot.timezone
        output = snapshot.output
        archive = snapshot.archive
        instructions = snapshot.instructions
        useDefaultInstructions = snapshot.useDefaultInstructions
        scheduled = snapshot.scheduled
        savedSnapshot = snapshot
        if !models.isEmpty {
            availableModels = models
            modelsLoaded = true
        }
        refreshKeyStatus()
    }

    var dayStartDate: Date {
        get {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .current
            return cal.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: hour, minute: minute)) ?? Date()
        }
        set {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = .current
            let parts = cal.dateComponents([.hour, .minute], from: newValue)
            hour = parts.hour ?? hour
            minute = parts.minute ?? minute
        }
    }

    var formattedDayStart: String {
        String(format: "%02d:%02d", hour, minute)
    }

    var diaryCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: timezone) ?? .current
        return cal
    }

    func latestClosedDay(now: Date = Date()) -> Date {
        (try? ArchiveReader.latestClosedDayDate(now: now, dayStart: formattedDayStart, timezone: timezone))
            ?? diaryCalendar.startOfDay(for: now)
    }

    func dateKey(for date: Date) -> String {
        let parts = diaryCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func entryExists(for dateKey: String) -> Bool {
        entries.contains { $0.id == dateKey }
    }

    func refreshKeyStatus() {
        do {
            hasSavedAPIKey = try OpenRouterKeyStore.load() != nil
            keyStorageError = nil
        } catch {
            hasSavedAPIKey = false
            keyStorageError = error.localizedDescription
        }
    }

    func refreshModels() async {
        if let existing = modelsTask {
            await existing.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            self.loadingModels = true
            self.modelLoadError = nil
            defer { self.loadingModels = false }
            // The catalog is public; a key is only sent when one is available.
            let typed = self.apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = typed.isEmpty ? (try? OpenRouterKeyStore.load()) ?? nil : typed
            do {
                self.availableModels = try await OpenRouterClient.fetchModels(key: key)
                if self.availableModels.isEmpty {
                    self.modelLoadError = "No text models were returned. Try again or type a model ID."
                } else {
                    self.modelsLoaded = true
                }
            } catch {
                self.modelLoadError = "Could not load models. \(error.localizedDescription)"
            }
        }
        modelsTask = task
        await task.value
        modelsTask = nil
    }

    func refreshLastRun() {
        guard let data = try? Data(contentsOf: DiaryEnvironment.lastRunURL),
              let record = try? JSONDecoder().decode(LastRunRecord.self, from: data) else {
            lastRun = nil
            return
        }
        lastRun = record
    }

    // MARK: - Generation

    func generate(date: String? = nil, replace: Bool = false) {
        guard !working, !settingsSaving else { return }
        do {
            try validate(forSchedule: false, forGeneration: true)
            let config = DiaryEngine.Configuration(
                archive: URL(fileURLWithPath: (archive as NSString).expandingTildeInPath),
                output: URL(fileURLWithPath: (output as NSString).expandingTildeInPath),
                dayStart: formattedDayStart,
                timezone: timezone,
                model: model,
                instructions: useDefaultInstructions ? DiaryEnvironment.defaultInstructionsText() : instructions,
                dataHome: DiaryEnvironment.diaryHome
            )
            startEngine(config: config, options: .init(date: date, replace: replace),
                        message: date.map { "Generating entry for \($0)…" } ?? "Generating latest entry…")
        } catch {
            notice = StatusNotice(kind: .error, title: "Needs attention", detail: error.localizedDescription)
        }
    }

    func retryScheduled(date: String) {
        guard !working, !settingsSaving, date <= dateKey(for: latestClosedDay()) else { return }
        guard let saved = try? DiaryEnvironment.loadSavedConfiguration() else {
            notice = StatusNotice(kind: .error, title: "Needs attention", detail: "Save your settings before retrying.")
            return
        }
        startEngine(config: DiaryEngine.Configuration(saved: saved), options: .init(date: date, scheduled: true),
                    message: "Retrying entry for \(date)…")
    }

    private func startEngine(config: DiaryEngine.Configuration, options: DiaryEngine.Options, message: String) {
        working = true
        workingMessage = message
        notice = nil
        Task.detached {
            let result = await DiaryEngine.run(config: config, options: options, generate: DiaryEnvironment.generate)
            await MainActor.run {
                self.working = false
                self.workingMessage = ""
                self.refreshLastRun()
                self.refreshEntries()
                self.refreshKeyStatus()
                let (kind, title): (StatusNotice.Kind, String) = switch result.state {
                case _ where result.code != 0: (.error, "Generation failed")
                case "empty": (.info, "No conversations")
                case "existing": (.info, "Entry already exists")
                case "waiting": (.info, "Waiting for the day to close")
                default: (.success, "Entry ready")
                }
                self.notice = StatusNotice(kind: kind, title: title, detail: result.detail)
            }
        }
    }

    func previewDay(dateKey: String) async -> Result<DiaryDayPreview, Error> {
        let archive = URL(fileURLWithPath: (archive as NSString).expandingTildeInPath)
        let dayStart = formattedDayStart
        let timezone = timezone
        return await Task.detached {
            do {
                let day = try ArchiveReader.export(archive: archive, day: dateKey, dayStart: dayStart, timezone: timezone)
                var counts: [String: (conversations: Int, messages: Int)] = [:]
                var sessions: [DiaryDayPreview.Session] = []
                for thread in day.conversations {
                    let previous = counts[thread.source] ?? (0, 0)
                    counts[thread.source] = (previous.conversations + 1, previous.messages + thread.messages.count)
                    let first = thread.messages.first(where: { $0.role == "user" }) ?? thread.messages.first
                    let snippet = (first?.text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                    sessions.append(.init(id: thread.id, source: thread.source,
                        snippet: String(snippet.prefix(120)) + (snippet.count > 120 ? "…" : ""),
                        messages: thread.messages.count, partial: thread.coverage == "partial"))
                }
                let sources = counts.mapValues { DiaryDayPreview.Source(conversations: $0.conversations, messages: $0.messages) }
                return .success(DiaryDayPreview(sources: sources, sessions: sessions,
                    messages: sessions.reduce(0) { $0 + $1.messages }, partial: sessions.filter(\.partial).count))
            } catch { return .failure(error) }
        }.value
    }

    // MARK: - Entries

    func refreshEntries() {
        Task { await loadEntries() }
    }

    func loadEntries() async {
        entriesTask?.cancel()
        let expanded = (output as NSString).expandingTildeInPath
        guard !expanded.isEmpty else {
            entries = []
            entriesError = nil
            entriesLoaded = true
            loadingEntries = false
            return
        }
        loadingEntries = true
        let folderURL = URL(fileURLWithPath: expanded, isDirectory: true)
        let task = Task.detached(priority: .userInitiated) { () -> ([DiaryEntry], String?)? in
            let urls: [URL]
            do {
                urls = try FileManager.default.contentsOfDirectory(
                    at: folderURL,
                    includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                )
            } catch {
                guard !Task.isCancelled else { return nil }
                let nsError = error as NSError
                if nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileReadNoSuchFileError {
                    return ([], nil)
                }
                return ([], error.localizedDescription)
            }

            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"

            let parsed: [DiaryEntry] = urls.compactMap { url in
                guard url.pathExtension.lowercased() == "md" else { return nil }
                let stem = url.deletingPathExtension().lastPathComponent
                guard let parsedDate = formatter.date(from: stem), formatter.string(from: parsedDate) == stem else { return nil }
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                return DiaryEntry(id: stem, url: url, date: parsedDate,
                                  sizeBytes: values?.fileSize ?? 0, modifiedAt: values?.contentModificationDate)
            }
            .sorted { $0.id > $1.id }

            return Task.isCancelled ? nil : (parsed, nil)
        }
        entriesTask = task
        if let (parsed, error) = await task.value, entriesTask == task {
            entries = parsed
            entriesError = error
            entriesLoaded = true
            loadingEntries = false
        }
    }

    // MARK: - Saving

    func validate(forSchedule: Bool, forGeneration: Bool = false) throws {
        if forSchedule && DiaryEnvironment.isRunningFromTemporaryLocation {
            throw SettingsError.message("Move Bitácora to Applications and reopen it before enabling the daily schedule.")
        }
        if forSchedule || forGeneration {
            guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SettingsError.message("Choose an OpenRouter model before generating or scheduling a diary.")
            }
            if apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard try OpenRouterKeyStore.load() != nil else {
                    throw SettingsError.message("Add an OpenRouter API key before generating or scheduling a diary.")
                }
            }
        }
        guard TimeZone(identifier: timezone) != nil else {
            throw SettingsError.message("Choose a valid time zone.")
        }
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SettingsError.message("Choose a destination folder.")
        }
        guard !archive.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SettingsError.message("Choose an AgentsView archive folder.")
        }
        if !useDefaultInstructions && instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw SettingsError.message("Bitácora instructions cannot be empty.")
        }
    }

    func save(onSuccess: @escaping @MainActor (Snapshot) -> Void, onFinish: @escaping @MainActor () -> Void) {
        guard !saving else {
            onFinish()
            return
        }
        do {
            try validate(forSchedule: scheduled)
        } catch {
            settingsNotice = StatusNotice(kind: .error, title: "Needs attention", detail: error.localizedDescription)
            onFinish()
            return
        }

        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        var snapshot = currentSnapshot
        snapshot.model = trimmedModel
        let config = DiaryConfiguration(
            provider: "openrouter",
            model: trimmedModel,
            dayStart: formattedDayStart,
            timezone: timezone,
            output: output,
            archive: archive,
            instructionsFile: useDefaultInstructions ? "" : DiaryEnvironment.userInstructionsURL.path
        )
        let customInstructions = useDefaultInstructions ? nil : instructions
        let scheduled = scheduled
        let keyToSave = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)

        saving = true
        Task.detached {
            let result = Result {
                // Preserve the previous key if saving settings fails; do not treat read errors as a missing key.
                let previousKey = keyToSave.isEmpty ? nil : try OpenRouterKeyStore.snapshot()
                if !keyToSave.isEmpty { try OpenRouterKeyStore.save(keyToSave) }
                do {
                    try LaunchAgentManager.save(configuration: config, scheduled: scheduled, customInstructions: customInstructions)
                } catch {
                    if !keyToSave.isEmpty {
                        do {
                            if let previousKey { try OpenRouterKeyStore.restore(previousKey) } else { try OpenRouterKeyStore.delete() }
                        } catch {
                            throw SettingsError.message("Settings could not be saved, and the previous API key could not be restored. Save the correct key again.")
                        }
                    }
                    throw error
                }
            }
            await MainActor.run {
                self.saving = false
                onFinish()
                switch result {
                case .success:
                    self.model = trimmedModel
                    self.apiKeyInput = ""
                    self.savedSnapshot = snapshot
                    self.settingsNotice = nil
                    self.refreshKeyStatus()
                    onSuccess(snapshot)
                case .failure(let error):
                    self.refreshKeyStatus()
                    self.settingsNotice = StatusNotice(kind: .error, title: "Needs attention", detail: error.localizedDescription)
                }
            }
        }
    }

    func resetFields() {
        let defaults = Snapshot(instructions: DiaryEnvironment.defaultInstructionsText())
        model = defaults.model
        hour = defaults.hour
        minute = defaults.minute
        timezone = defaults.timezone
        output = defaults.output
        archive = defaults.archive
        instructions = defaults.instructions
        useDefaultInstructions = defaults.useDefaultInstructions
        scheduled = defaults.scheduled
        apiKeyInput = ""
        settingsNotice = StatusNotice(
            kind: .info,
            title: "Defaults restored",
            detail: "Save settings to apply the reset. The daily schedule will be turned off."
        )
    }

    // MARK: - Finder

    func chooseFolder(forArchive: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = forArchive
            ? "Select an AgentsView archive folder."
            : "Select the folder where Bitácora saves Markdown diaries."
        panel.directoryURL = URL(fileURLWithPath: ((forArchive ? archive : output) as NSString).expandingTildeInPath)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if forArchive {
                    self.archive = url.path
                } else {
                    self.output = url.path
                }
            }
        }
    }

    func openDiariesFolder() {
        let url = URL(fileURLWithPath: (output as NSString).expandingTildeInPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    func openLogsFolder() {
        try? FileManager.default.createDirectory(at: DiaryEnvironment.diaryHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? FileManager.default.createDirectory(at: DiaryEnvironment.logsURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(DiaryEnvironment.logsURL)
    }
}
