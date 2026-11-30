import AppKit
import SwiftUI

let sourceProjectPath = Bundle.main.object(forInfoDictionaryKey: "DiaryProjectPath") as? String ?? FileManager.default.currentDirectoryPath
let bundledRuntimePath = Bundle.main.resourceURL?.appendingPathComponent("DiaryRuntime").path
let runtimePath = bundledRuntimePath.flatMap { FileManager.default.fileExists(atPath: $0) ? $0 : nil } ?? sourceProjectPath
let bundledEnginePath = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/diary-engine").path
let bundledAgentsViewPath = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/agentsview").path
let diaryHome = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Diary")
let agentURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents/com.diary.daily.plist")
let configURL = diaryHome.appendingPathComponent("settings.json")
let userInstructionsURL = diaryHome.appendingPathComponent("INSTRUCTIONS.md")
let binaryPaths = [
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/pnpm/bin").path,
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin").path,
    "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"
]
let searchPaths = NSOrderedSet(array: binaryPaths +
    (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init))
    .array.compactMap { $0 as? String }

struct AgentOption: Identifiable {
    let id: String
    let title: String
}

@MainActor
final class DiarySettings: ObservableObject {
    @Published var provider = ""
    @Published var model = ""
    @Published var effort = ""
    @Published var hour = 0
    @Published var minute = 0
    @Published var timezone = ""
    @Published var output = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Diaries").path
    @Published var archive = diaryHome.appendingPathComponent("agentsview").path
    @Published var instructions: String
    @Published var useDefaultInstructions = true
    @Published var scheduled = false
    @Published var status = "Ready"
    @Published var detail = "Choose how your diary is created."
    @Published var working = false
    @Published var models: [String] = []
    @Published var loadingModels = false
    @Published var lastRun: String = "No recorded runs yet."
    @Published var lastRunFailed = false

    let providers = [
        AgentOption(id: "codex", title: "Codex"),
        AgentOption(id: "claude", title: "Claude Code"),
        AgentOption(id: "agy", title: "Antigravity"),
        AgentOption(id: "dsh", title: "DeepSeek Harness"),
    ]
    var providerSelected: Bool { providers.contains { $0.id == provider } }
    var providerAvailable: Bool { providerSelected && executable(provider) != nil }
    var agentsViewAvailable: Bool {
        FileManager.default.isExecutableFile(atPath: bundledAgentsViewPath) || executable("agentsview") != nil || FileManager.default.isExecutableFile(atPath: sourceProjectPath + "/data/bin/agentsview")
    }
    var engineCommand: (binary: String, prefix: [String])? {
        if FileManager.default.isExecutableFile(atPath: bundledEnginePath) {
            return (bundledEnginePath, [])
        }
        guard let python = executable("python3") else { return nil }
        return (python, [runtimePath + "/tools/run_diary.py"])
    }
    var isVerified: Bool {
        let file = diaryHome.appendingPathComponent("verified-providers")
        let text = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        return text.split(whereSeparator: \.isWhitespace).contains(Substring(provider))
    }

    init() {
        let initialInstructionsURL = userInstructionsURL
        let bundledInstructionsURL = URL(fileURLWithPath: runtimePath).appendingPathComponent("INSTRUCTIONS.md")
        let projectInstructionsURL = URL(fileURLWithPath: sourceProjectPath).appendingPathComponent("INSTRUCTIONS.md")
        instructions = (try? String(contentsOf: initialInstructionsURL, encoding: .utf8))
            ?? (try? String(contentsOf: bundledInstructionsURL, encoding: .utf8))
            ?? (try? String(contentsOf: projectInstructionsURL, encoding: .utf8))
            ?? ""
        useDefaultInstructions = !FileManager.default.fileExists(atPath: userInstructionsURL.path)
        if let data = try? Data(contentsOf: configURL),
           let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            provider = config["provider"] as? String ?? ""
            model = config["model"] as? String ?? ""
            effort = config["effort"] as? String ?? ""
            output = config["output"] as? String ?? output
            archive = config["archive"] as? String ?? archive
            timezone = config["timezone"] as? String ?? timezone
            let parts = (config["day_start"] as? String ?? "00:00").split(separator: ":")
            if parts.count == 2 { hour = Int(parts[0]) ?? 0; minute = Int(parts[1]) ?? 0 }
            useDefaultInstructions = (config["instructions_file"] as? String ?? "").isEmpty
            scheduled = Self.execute("/bin/launchctl", ["print", "gui/\(getuid())/com.diary.daily"]).code == 0
            return
        }
        guard let data = try? Data(contentsOf: agentURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let args = plist["ProgramArguments"] as? [String] else { return }
        func value(_ name: String) -> String? {
            guard let index = args.firstIndex(of: name), args.indices.contains(index + 1) else { return nil }
            return args[index + 1]
        }
        provider = value("--provider") ?? ""
        model = value("--model") ?? ""
        effort = value("--effort") ?? ""
        output = value("--output-dir") ?? output
        let environment = plist["EnvironmentVariables"] as? [String: String]
        archive = value("--agentsview-dir") ?? environment?["AGENTSVIEW_DATA_DIR"] ?? archive
        timezone = value("--timezone") ?? "Europe/Madrid"
        let interval = plist["StartCalendarInterval"] as? [String: Int]
        hour = interval?["Hour"] ?? 0
        minute = interval?["Minute"] ?? 0
        let result = Self.execute("/bin/launchctl", ["print", "gui/\(getuid())/com.diary.daily"])
        scheduled = result.code == 0
        status = scheduled ? "Daily schedule is on" : "Daily schedule is off"
        detail = scheduled ? "Diary is scheduled to run each day." : "Turn on the daily schedule to run automatically."
    }

    func refreshLastRun() {
        let url = diaryHome.appendingPathComponent("last-run.json")
        guard let data = try? Data(contentsOf: url),
              let result = try? JSONSerialization.jsonObject(with: data) as? [String: String],
              let state = result["state"], let detail = result["detail"] else {
            lastRun = "No recorded runs yet."
            lastRunFailed = false
            return
        }
        var effectiveState = state
        if state == "running", let pidString = result["pid"], let pid = Int32(pidString), kill(pid, 0) != 0, errno == ESRCH {
            effectiveState = "interrupted"
        }
        lastRunFailed = effectiveState == "failed" || effectiveState == "interrupted"
        let labels = ["failed": "Failed", "running": "Running", "interrupted": "Interrupted",
                      "empty": "No conversations", "waiting": "Waiting for the day to close",
                      "existing": "Diary already exists", "finished": "Finished"]
        let label = labels[effectiveState] ?? "Unknown status"
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = result["updated_at"].flatMap { formatter.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        let when = date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
        lastRun = "\(label) · \(when)\n\(detail)"
    }

    func loadModels() {
        let selectedProvider = provider
        guard !selectedProvider.isEmpty else {
            models = []
            loadingModels = false
            return
        }
        loadingModels = true
        let agyPath = executable("agy")
        Task.detached {
            var available: [String] = []
            switch selectedProvider {
            case "codex":
                let cache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/models_cache.json")
                if let data = try? Data(contentsOf: cache),
                   let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                   let entries = json["models"] as? [[String: Any]] {
                    available = entries.compactMap { entry in
                        guard entry["visibility"] as? String == "list" else { return nil }
                        return entry["slug"] as? String
                    }
                }
            case "claude":
                available = ["sonnet", "opus", "haiku"]
            case "agy":
                if let agyPath {
                    let result = Self.execute(agyPath, ["models"])
                    if result.code == 0 {
                        available = result.output.split(separator: "\n").compactMap { line in
                            let fields = line.split(separator: "\t", maxSplits: 1)
                            return fields.count == 2 ? String(fields[0]) : nil
                        }
                    }
                }
            case "dsh":
                available = ["deepseek-flash", "deepseek-v4-pro"]
            default:
                break
            }
            let results = available
            await MainActor.run {
                guard self.provider == selectedProvider else { return }
                self.models = results
                self.loadingModels = false
            }
        }
    }

    func executable(_ name: String) -> String? {
        searchPaths.map { ($0 as NSString).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func chooseFolder(forArchive: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = URL(fileURLWithPath: forArchive ? archive : output)
        if panel.runModal() == .OK, let url = panel.url {
            if forArchive { archive = url.path } else { output = url.path }
        }
    }

    func openFolder() {
        NSWorkspace.shared.open(URL(fileURLWithPath: output))
    }

    func resetFields() {
        provider = ""
        model = ""
        effort = ""
        hour = 0
        minute = 0
        timezone = ""
        output = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Diaries").path
        archive = diaryHome.appendingPathComponent("agentsview").path
        instructions = (try? String(contentsOf: URL(fileURLWithPath: runtimePath).appendingPathComponent("INSTRUCTIONS.md"), encoding: .utf8)) ?? instructions
        useDefaultInstructions = true
        scheduled = false
        models = []
        loadingModels = false
        status = "Defaults restored"
        detail = "Save settings to apply the reset. The daily schedule will be turned off."
    }

    var efforts: [String] {
        switch provider {
        case "claude": return ["low", "medium", "high", "max"]
        case "agy": return ["low", "medium", "high", "xhigh", "max"]
        case "dsh": return ["off", "low", "high", "max"]
        default: return ["low", "medium", "high", "xhigh", "max"]
        }
    }

    func validate(forSchedule: Bool, forGeneration: Bool = false) throws {
        if forSchedule || forGeneration {
            guard providerSelected else { throw SettingsError.message("Choose an agent before generating or scheduling a diary.") }
            guard engineCommand != nil else { throw SettingsError.message("Bitácora's bundled engine or Python 3 was not found.") }
            guard agentsViewAvailable else { throw SettingsError.message("Install AgentsView and add it to your PATH before using Bitácora.") }
            guard providerAvailable else { throw SettingsError.message("The selected agent CLI is not installed in a standard location.") }
        }
        guard TimeZone(identifier: timezone) != nil else { throw SettingsError.message("Choose a time zone.") }
        guard !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SettingsError.message("Choose a destination folder.") }
        guard !archive.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SettingsError.message("Choose an AgentsView archive folder.") }
        guard !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SettingsError.message("Bitácora instructions cannot be empty.")
        }
        if forSchedule && !isVerified {
            throw SettingsError.message("Verify this provider's session exclusion before scheduling it. See the README.")
        }
    }

    func generate() {
        do { try validate(forSchedule: false, forGeneration: true) } catch { show(error); return }
        guard let command = engineCommand else { return }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("diary-settings-\(UUID().uuidString)")
        let temporaryConfig = temporary.appendingPathComponent("settings.json")
        do {
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let temporaryInstructions = temporary.appendingPathComponent("instructions.md")
            if !useDefaultInstructions {
                try instructions.write(to: temporaryInstructions, atomically: true, encoding: .utf8)
            }
            try configurationData(instructionsPath: useDefaultInstructions ? "" : temporaryInstructions.path)
                .write(to: temporaryConfig, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            show(error)
            return
        }
        let commandArguments = command.prefix + ["--config", temporaryConfig.path]
        working = true
        status = "Creating diary"
        detail = "The agent is reading the selected day's conversations."
        Task.detached {
            let result = Self.execute(command.binary, commandArguments)
            try? FileManager.default.removeItem(at: temporary)
            await MainActor.run {
                self.working = false
                self.refreshLastRun()
                self.status = result.code == 0 ? "Finished" : "Generation failed"
                self.detail = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                if self.detail.isEmpty { self.detail = "The process exited with code \(result.code)." }
            }
        }
    }

    func writeConfiguration() throws {
        try FileManager.default.createDirectory(at: diaryHome, withIntermediateDirectories: true)
        if !useDefaultInstructions { try persistInstructions() }
        try configurationData(instructionsPath: useDefaultInstructions ? "" : userInstructionsURL.path)
            .write(to: configURL, options: .atomic)
    }

    private func configurationData(instructionsPath: String) throws -> Data {
        let config: [String: Any] = [
            "provider": provider, "model": model, "effort": effort,
            "day_start": String(format: "%02d:%02d", hour, minute), "timezone": timezone,
            "output": output, "archive": archive,
            "instructions_file": instructionsPath
        ]
        return try JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys])
    }

    func persistInstructions() throws {
        guard !instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SettingsError.message("Bitácora instructions cannot be empty.")
        }
        let manager = FileManager.default
        try manager.createDirectory(at: diaryHome, withIntermediateDirectories: true)
        try instructions.write(to: userInstructionsURL, atomically: true, encoding: .utf8)
    }

    func show(_ error: Error) {
        status = "Needs attention"
        detail = error.localizedDescription
    }

    nonisolated static func execute(_ binary: String, _ arguments: [String]) -> (code: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: runtimePath)
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPaths.joined(separator: ":")
        if FileManager.default.isExecutableFile(atPath: bundledAgentsViewPath) {
            environment["DIARY_AGENTSVIEW_BINARY"] = bundledAgentsViewPath
        }
        process.environment = environment
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        } catch { return (1, error.localizedDescription) }
    }
}

enum SettingsError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let message): return message }
    }
}
