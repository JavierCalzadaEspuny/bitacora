import Foundation

enum DiaryEnvironment {
    static let diaryHome: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".bitacora", isDirectory: true)
    }()

    static let agentURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.bitacora.daily.plist")
    }()

    static let configURL = diaryHome.appendingPathComponent("settings.json")
    static let userInstructionsURL = diaryHome.appendingPathComponent("INSTRUCTIONS.md")
    static let lastRunURL = diaryHome.appendingPathComponent("last-run.json")
    static let logsURL = diaryHome.appendingPathComponent("logs", isDirectory: true)
    static let defaultOutputPath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Documents/Bitácora").path
    static let defaultArchivePath = diaryHome.appendingPathComponent("agentsview").path

    /// macOS forgets permissions and schedules for apps run from a disk image, translocation, or a temporary folder.
    static let isRunningFromTemporaryLocation: Bool = {
        let path = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let temporary = ["/private/tmp", "/tmp", FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path]
        return path.hasPrefix("/Volumes/") || path.contains("/AppTranslocation/")
            || temporary.contains { path == $0 || path.hasPrefix($0 + "/") }
    }()

    /// GUI apps and launchd jobs get a minimal PATH; include the usual install locations.
    static let searchPaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let standard = [
            home.appendingPathComponent("Library/pnpm/bin").path,
            home.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        ]
        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        return (standard + envPaths).filter { seen.insert($0).inserted }
    }()

    static func defaultInstructionsText() -> String {
        guard let url = Bundle.main.url(forResource: "INSTRUCTIONS", withExtension: "md", subdirectory: "BitacoraRuntime") else {
            return ""
        }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    static func loadSavedConfiguration() throws -> DiaryConfiguration {
        try JSONDecoder().decode(DiaryConfiguration.self, from: Data(contentsOf: configURL))
    }

    /// The single generation path shared by manual runs, retries, and the schedule.
    @Sendable static func generate(day: ArchiveDay, instructions: String, model: String) async throws -> String {
        guard let key = try OpenRouterKeyStore.load() else {
            throw DiaryEngineError.configuration("Add an OpenRouter API key in Settings.")
        }
        return try await OpenRouterClient.generate(day: day, instructions: instructions, model: model, key: key)
    }

    static func runScheduled() -> Int32 {
        let semaphore = DispatchSemaphore(value: 0)
        final class ResultBox: @unchecked Sendable { var code: Int32 = 1 }
        let box = ResultBox()
        Task.detached {
            defer { semaphore.signal() }
            guard let saved = try? loadSavedConfiguration() else {
                let detail = "Invalid Diary configuration: Open Settings and save your OpenRouter configuration."
                let record: [String: Any] = [
                    "state": "failed", "detail": detail, "scheduled": true,
                    "updated_at": ISO8601DateFormatter().string(from: Date()), "pid": String(getpid()),
                ]
                try? FileManager.default.createDirectory(at: diaryHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                if let data = try? JSONSerialization.data(withJSONObject: record) {
                    try? data.write(to: lastRunURL, options: .atomic)
                }
                FileHandle.standardError.write(Data((detail + "\n").utf8))
                return
            }
            let result = await DiaryEngine.run(
                config: DiaryEngine.Configuration(saved: saved),
                options: .init(scheduled: true),
                generate: generate
            )
            if !result.detail.isEmpty {
                let line = Data((result.detail + "\n").utf8)
                (result.code == 0 ? FileHandle.standardOutput : FileHandle.standardError).write(line)
            }
            box.code = result.code
        }
        semaphore.wait()
        return box.code
    }
}

extension DiaryEngine.Configuration {
    /// Builds the engine configuration from saved settings. Missing pieces become a preflight error,
    /// reported only after the waiting/existing checks so a finished day never shows a false alarm.
    init(saved config: DiaryConfiguration) {
        var preflight: String?
        let instructions: String
        if config.instructionsFile.isEmpty {
            instructions = DiaryEnvironment.defaultInstructionsText()
        } else {
            let url = URL(fileURLWithPath: (config.instructionsFile as NSString).expandingTildeInPath)
            instructions = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        }
        if instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            preflight = "Diary instructions could not be read. Check Bitácora Content in Settings."
        }
        do {
            if try OpenRouterKeyStore.load() == nil || !config.isOpenRouter
                || config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                preflight = preflight ?? "Open Settings to add your OpenRouter API key and choose a model."
            }
        } catch {
            preflight = preflight ?? error.localizedDescription
        }
        self.init(
            archive: URL(fileURLWithPath: (config.archive as NSString).expandingTildeInPath),
            output: URL(fileURLWithPath: (config.output as NSString).expandingTildeInPath),
            dayStart: config.dayStart,
            timezone: config.timezone,
            model: config.model,
            instructions: instructions,
            dataHome: DiaryEnvironment.diaryHome,
            preflightError: preflight
        )
    }
}
