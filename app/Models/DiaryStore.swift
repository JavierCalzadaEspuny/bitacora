import AppKit
import Foundation
import Observation

@Observable
@MainActor
final class DiaryStore {
    struct Snapshot: Equatable {
        var provider: String
        var model: String
        var effort: String
        var hour: Int
        var minute: Int
        var timezone: String
        var output: String
        var archive: String
        var instructions: String
        var useDefaultInstructions: Bool
        var scheduled: Bool
    }

    var provider = ""
    var model = ""
    var effort = ""
    var hour = 0
    var minute = 0
    var timezone = TimeZone.current.identifier
    var output = DiaryEnvironment.defaultOutputPath
    var archive = DiaryEnvironment.defaultArchivePath
    var instructions = ""
    var useDefaultInstructions = true
    var scheduled = false

    private(set) var providers: [ProviderInfo] = ProviderInfo.fallback
    private(set) var agentsViewAvailable = true
    private(set) var loadingProviders = false
    private(set) var providersLoaded = false
    private(set) var providerDetectionError: String?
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

    private var savedSnapshot = Snapshot(
        provider: "", model: "", effort: "", hour: 0, minute: 0,
        timezone: "", output: "", archive: "", instructions: "",
        useDefaultInstructions: true, scheduled: false
    )
    private var entriesTask: Task<([DiaryEntry], String?)?, Never>?
    private var providersTask: Task<Void, Never>?

    init() {
        let userInstructions = try? String(contentsOf: DiaryEnvironment.userInstructionsURL, encoding: .utf8)
        instructions = userInstructions ?? DiaryEnvironment.defaultInstructionsText()
        useDefaultInstructions = userInstructions == nil
        scheduled = LaunchAgentManager.isScheduled()

        if let data = try? Data(contentsOf: DiaryEnvironment.configURL),
           let config = try? JSONDecoder().decode(DiaryConfiguration.self, from: data) {
            provider = config.provider
            model = config.model
            effort = config.effort
            output = config.output
            archive = config.archive
            timezone = config.timezone
            let parts = config.dayStart.split(separator: ":")
            if parts.count == 2 {
                hour = Int(parts[0]) ?? 0
                minute = Int(parts[1]) ?? 0
            }
            useDefaultInstructions = config.instructionsFile.isEmpty
            if !config.instructionsFile.isEmpty {
                let customURL = URL(fileURLWithPath: (config.instructionsFile as NSString).expandingTildeInPath)
                if let customText = try? String(contentsOf: customURL, encoding: .utf8) {
                    instructions = customText
                }
            }
        } else if let data = try? Data(contentsOf: DiaryEnvironment.agentURL),
                  let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let args = plist["ProgramArguments"] as? [String] {
            func argValue(_ flag: String) -> String? {
                guard let idx = args.firstIndex(of: flag), args.indices.contains(idx + 1) else { return nil }
                return args[idx + 1]
            }
            provider = argValue("--provider") ?? ""
            model = argValue("--model") ?? ""
            effort = argValue("--effort") ?? ""
            output = argValue("--output-dir") ?? output
            let env = plist["EnvironmentVariables"] as? [String: String]
            archive = argValue("--agentsview-dir") ?? env?["AGENTSVIEW_DATA_DIR"] ?? archive
            timezone = argValue("--timezone") ?? "Europe/Madrid"
            let interval = plist["StartCalendarInterval"] as? [String: Int]
            hour = interval?["Hour"] ?? 0
            minute = interval?["Minute"] ?? 0
        }

        savedSnapshot = currentSnapshot

        if DiaryEnvironment.isTranslocatedOrDiskImage {
            notice = StatusNotice(
                kind: .info,
                title: "Move Bitácora to Applications",
                detail: "Drag Bitácora into Applications and reopen it from there so macOS remembers your permissions and daily schedule."
            )
        }
    }

    var currentSnapshot: Snapshot {
        Snapshot(
            provider: provider,
            model: model,
            effort: effort,
            hour: hour,
            minute: minute,
            timezone: timezone,
            output: output,
            archive: archive,
            instructions: instructions,
            useDefaultInstructions: useDefaultInstructions,
            scheduled: scheduled
        )
    }

    var hasUnsavedChanges: Bool {
        currentSnapshot != savedSnapshot
    }

    func applySaved(_ snapshot: Snapshot) {
        provider = snapshot.provider
        model = snapshot.model
        effort = snapshot.effort
        hour = snapshot.hour
        minute = snapshot.minute
        timezone = snapshot.timezone
        output = snapshot.output
        archive = snapshot.archive
        instructions = snapshot.instructions
        useDefaultInstructions = snapshot.useDefaultInstructions
        scheduled = snapshot.scheduled
        savedSnapshot = snapshot
    }

    var selectedProvider: ProviderInfo? {
        providers.first { $0.id == provider }
    }

    var availableModels: [String] {
        selectedProvider?.models ?? []
    }

    var availableEfforts: [String] {
        selectedProvider?.efforts ?? ["low", "medium", "high", "xhigh", "max"]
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
        let cal = diaryCalendar
        let today = cal.startOfDay(for: now)
        var boundaryComponents = cal.dateComponents([.year, .month, .day], from: now)
        boundaryComponents.hour = hour
        boundaryComponents.minute = minute
        let boundary = cal.date(from: boundaryComponents) ?? today
        let offset = now < boundary ? -2 : -1
        return cal.date(byAdding: .day, value: offset, to: today) ?? today
    }

    func dateKey(for date: Date) -> String {
        let parts = diaryCalendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    func entryURL(for dateKey: String) -> URL {
        URL(fileURLWithPath: (output as NSString).expandingTildeInPath, isDirectory: true)
            .appendingPathComponent("\(dateKey).md")
    }

    func entryExists(for dateKey: String) -> Bool {
        entries.contains { $0.id == dateKey }
    }

    func providerTitle(for id: String) -> String {
        providers.first { $0.id == id }?.title ?? SourceDisplayNames.title(for: id)
    }

    func refreshProviders() async {
        if let existing = providersTask {
            await existing.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            guard let command = DiaryEnvironment.engineCommand() else {
                self.agentsViewAvailable = false
                self.providerDetectionError = "Bitácora's bundled engine or Python 3 was not found."
                self.providersLoaded = true
                return
            }
            self.loadingProviders = true
            self.providerDetectionError = nil
            defer { self.loadingProviders = false }
            let args = command.prefix + ["--providers"]
            let result = await Task.detached {
                DiaryEnvironment.execute(command.binary, args)
            }.value
            guard result.code == 0 else {
                self.providerDetectionError = result.output.isEmpty
                    ? "Could not detect installed agents (exit code \(result.code))."
                    : result.output
                self.providersLoaded = true
                return
            }
            guard let decoded = try? JSONDecoder().decode(
                ProviderCapabilities.self,
                from: Data(result.stdout.utf8)
            ) else {
                self.providerDetectionError = "Could not read agent capabilities from the Bitácora engine."
                self.providersLoaded = true
                return
            }
            self.agentsViewAvailable = decoded.agentsviewAvailable
            self.providers = decoded.providers
            self.providersLoaded = true
            if !self.effort.isEmpty && !self.availableEfforts.contains(self.effort) {
                self.effort = ""
            }
        }
        providersTask = task
        await task.value
        providersTask = nil
    }

    func refreshLastRun() {
        guard let data = try? Data(contentsOf: DiaryEnvironment.lastRunURL),
              let record = try? JSONDecoder().decode(LastRunRecord.self, from: data) else {
            lastRun = nil
            return
        }
        lastRun = record
    }

    func retryScheduled(date: String) {
        guard !working, !settingsSaving, date <= dateKey(for: latestClosedDay()),
              let command = DiaryEnvironment.engineCommand() else { return }
        working = true
        workingMessage = "Retrying entry for \(date)…"
        notice = nil
        let args = command.prefix + ["--config", DiaryEnvironment.configURL.path, "--scheduled", "--date", date]
        Task.detached {
            let result = DiaryEnvironment.execute(command.binary, args)
            await MainActor.run {
                self.working = false
                self.workingMessage = ""
                self.refreshLastRun()
                self.refreshEntries()
                let detail = result.output.isEmpty ? "The process exited with code \(result.code)." : result.output
                if result.code == 0 {
                    let state = self.lastRun?.state
                    let title = state == "existing" ? "Entry already exists" : state == "empty" ? "No conversations" : "Entry ready"
                    self.notice = StatusNotice(kind: state == "finished" ? .success : .info, title: title, detail: detail)
                } else {
                    self.notice = StatusNotice(kind: .error, title: "Generation failed", detail: detail)
                }
            }
        }
    }

    func refreshEntries() {
        Task {
            await loadEntries()
        }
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
            let fm = FileManager.default
            let urls: [URL]
            do {
                urls = try fm.contentsOfDirectory(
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
                guard let parsedDate = formatter.date(from: stem),
                      formatter.string(from: parsedDate) == stem else { return nil }
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                return DiaryEntry(
                    id: stem,
                    url: url,
                    date: parsedDate,
                    sizeBytes: values?.fileSize ?? 0,
                    modifiedAt: values?.contentModificationDate
                )
            }
            .sorted { $0.id > $1.id }

            return Task.isCancelled ? nil : (parsed, nil)
        }
        entriesTask = task
        if let (parsed, error) = await task.value {
            entries = parsed
            entriesError = error
            entriesLoaded = true
            loadingEntries = false
        }
    }

    func validate(forSchedule: Bool, forGeneration: Bool = false) throws {
        if forSchedule && DiaryEnvironment.isTranslocatedOrDiskImage {
            throw SettingsError.message("Move Bitácora to Applications and reopen it before enabling the daily schedule.")
        }
        if forSchedule || forGeneration {
            guard let selected = selectedProvider else {
                throw SettingsError.message("Choose an agent before generating or scheduling a diary.")
            }
            guard DiaryEnvironment.engineCommand() != nil else {
                throw SettingsError.message("Bitácora's bundled engine or Python 3 was not found.")
            }
            guard agentsViewAvailable else {
                throw SettingsError.message("Install AgentsView and add it to your PATH before using Bitácora.")
            }
            guard selected.available else {
                throw SettingsError.message("\(selected.title) CLI was not found in your PATH.")
            }
            if forSchedule && !selected.verified {
                throw SettingsError.message("Verify \(selected.title)'s session exclusion before scheduling it. See the verification guide.")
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
        if !useDefaultInstructions {
            guard !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SettingsError.message("Bitácora instructions cannot be empty.")
            }
        }
    }

    func save(onSuccess: @escaping @MainActor (Snapshot) -> Void, onFinish: @escaping @MainActor () -> Void) {
        guard !saving else { return }
        if scheduled && !providersLoaded {
            saving = true
            Task {
                await refreshProviders()
                saving = false
                performSave(onSuccess: onSuccess, onFinish: onFinish)
            }
            return
        }
        performSave(onSuccess: onSuccess, onFinish: onFinish)
    }

    private func performSave(onSuccess: @escaping @MainActor (Snapshot) -> Void, onFinish: @escaping @MainActor () -> Void) {
        guard !saving else { return }
        do {
            try validate(forSchedule: scheduled)
        } catch {
            settingsNotice = StatusNotice(kind: .error, title: "Needs attention", detail: error.localizedDescription)
            onFinish()
            return
        }

        let snapshot = currentSnapshot
        let config = makeConfiguration(
            instructionsPath: useDefaultInstructions ? "" : DiaryEnvironment.userInstructionsURL.path
        )
        let customInstructions = useDefaultInstructions ? nil : instructions
        let hour = hour
        let minute = minute
        let scheduled = scheduled
        let engineCommand = DiaryEnvironment.engineCommand()

        saving = true
        Task.detached {
            let result = Result {
                try LaunchAgentManager.save(
                    configuration: config,
                    hour: hour,
                    minute: minute,
                    scheduled: scheduled,
                    customInstructions: customInstructions,
                    engineCommand: engineCommand
                )
            }
            await MainActor.run {
                self.saving = false
                onFinish()
                switch result {
                case .success:
                    self.savedSnapshot = snapshot
                    self.settingsNotice = nil
                    self.refreshEntries()
                    onSuccess(snapshot)
                case .failure(let error):
                    self.settingsNotice = StatusNotice(kind: .error, title: "Needs attention", detail: error.localizedDescription)
                }
            }
        }
    }

    func resetFields() {
        provider = ""
        model = ""
        effort = ""
        hour = 0
        minute = 0
        timezone = TimeZone.current.identifier
        output = DiaryEnvironment.defaultOutputPath
        archive = DiaryEnvironment.defaultArchivePath
        instructions = DiaryEnvironment.defaultInstructionsText()
        useDefaultInstructions = true
        scheduled = false
        settingsNotice = StatusNotice(
            kind: .info,
            title: "Defaults restored",
            detail: "Save settings to apply the reset. The daily schedule will be turned off."
        )
    }

    func generate(date: String? = nil, replace: Bool = false) {
        guard !working, !settingsSaving else { return }
        if !providersLoaded {
            working = true
            workingMessage = "Checking installed agents…"
            Task {
                await refreshProviders()
                working = false
                workingMessage = ""
                performGenerate(date: date, replace: replace)
            }
            return
        }
        performGenerate(date: date, replace: replace)
    }

    private func performGenerate(date: String? = nil, replace: Bool = false) {
        guard !working, !settingsSaving else { return }
        do {
            try validate(forSchedule: false, forGeneration: true)
        } catch {
            notice = StatusNotice(kind: .error, title: "Needs attention", detail: error.localizedDescription)
            return
        }
        guard let command = DiaryEnvironment.engineCommand() else { return }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("diary-settings-\(UUID().uuidString)")
        let tempConfigURL = tempDir.appendingPathComponent("settings.json")
        do {
            try FileManager.default.createDirectory(
                at: tempDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let tempInstructionsURL = tempDir.appendingPathComponent("instructions.md")
            if !useDefaultInstructions {
                try instructions.write(to: tempInstructionsURL, atomically: true, encoding: .utf8)
            }
            let config = makeConfiguration(
                instructionsPath: useDefaultInstructions ? "" : tempInstructionsURL.path
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(config).write(to: tempConfigURL, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: tempDir)
            notice = StatusNotice(kind: .error, title: "Needs attention", detail: error.localizedDescription)
            return
        }

        var args = command.prefix + ["--config", tempConfigURL.path]
        if let date {
            args += ["--date", date]
        }
        if replace {
            args.append("--replace")
        }

        working = true
        workingMessage = date.map { "Generating entry for \($0)…" } ?? "Generating latest entry…"
        notice = nil

        let finalArgs = args
        Task.detached {
            let result = DiaryEnvironment.execute(command.binary, finalArgs)
            try? FileManager.default.removeItem(at: tempDir)
            await MainActor.run {
                self.working = false
                self.workingMessage = ""
                self.refreshLastRun()
                self.refreshEntries()
                let detail = result.output.isEmpty ? "The process exited with code \(result.code)." : result.output
                if result.code == 0 {
                    switch self.lastRun?.state {
                    case "empty":
                        self.notice = StatusNotice(kind: .info, title: "No conversations", detail: detail)
                    case "existing":
                        self.notice = StatusNotice(kind: .info, title: "Entry already exists", detail: detail)
                    case "waiting":
                        self.notice = StatusNotice(kind: .info, title: "Waiting for the day to close", detail: detail)
                    default:
                        self.notice = StatusNotice(kind: .success, title: "Entry ready", detail: detail)
                    }
                } else {
                    self.notice = StatusNotice(kind: .error, title: "Generation failed", detail: detail)
                }
            }
        }
    }

    func previewDay(dateKey: String) async -> Result<DiaryDayPreview, Error> {
        guard let command = DiaryEnvironment.engineCommand() else {
            return .failure(SettingsError.message("The Bitácora engine could not be found."))
        }
        let args = command.prefix + [
            "--preview",
            "--date", dateKey,
            "--day-start", formattedDayStart,
            "--timezone", timezone,
            "--agentsview-dir", archive,
            "--output-dir", output,
        ]
        let result = await Task.detached {
            DiaryEnvironment.execute(command.binary, args)
        }.value
        if result.code != 0 {
            let message = result.output
            return .failure(SettingsError.message(message.isEmpty ? "Preview failed with code \(result.code)." : message))
        }
        guard let decoded = try? JSONDecoder().decode(DiaryDayPreview.self, from: Data(result.stdout.utf8)) else {
            return .failure(SettingsError.message("The engine returned an unreadable preview."))
        }
        return .success(decoded)
    }

    func chooseFolder(forArchive: Bool) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = forArchive
            ? "Select an AgentsView archive folder."
            : "Select the folder where Bitácora saves Markdown diaries."
        let currentPath = ((forArchive ? archive : output) as NSString).expandingTildeInPath
        panel.directoryURL = URL(fileURLWithPath: currentPath)
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                if forArchive {
                    self.archive = url.path
                } else {
                    self.output = url.path
                    self.refreshEntries()
                }
            }
        }
    }

    func openDiariesFolder() {
        let expanded = (output as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    func openLogsFolder() {
        try? FileManager.default.createDirectory(at: DiaryEnvironment.logsURL, withIntermediateDirectories: true)
        NSWorkspace.shared.open(DiaryEnvironment.logsURL)
    }

    func openVerificationGuide() {
        let bundled = URL(fileURLWithPath: DiaryEnvironment.runtimePath).appendingPathComponent("cli.md")
        let source = URL(fileURLWithPath: DiaryEnvironment.sourceProjectPath).appendingPathComponent("docs/cli.md")
        let guide = FileManager.default.fileExists(atPath: bundled.path) ? bundled : source
        NSWorkspace.shared.open(guide)
    }

    private func makeConfiguration(instructionsPath: String) -> DiaryConfiguration {
        DiaryConfiguration(
            provider: provider,
            model: model,
            effort: effort,
            dayStart: formattedDayStart,
            timezone: timezone,
            output: output,
            archive: archive,
            instructionsFile: instructionsPath
        )
    }
}
