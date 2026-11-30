import Foundation

enum LaunchAgentManager {
    private static var domain: String { "gui/\(getuid())" }
    private static var service: String { "\(domain)/com.diary.daily" }

    static func isScheduled() -> Bool {
        DiaryEnvironment.execute("/bin/launchctl", ["print", service]).code == 0
    }

    static func save(
        configuration: DiaryConfiguration,
        hour: Int,
        minute: Int,
        scheduled: Bool,
        customInstructions: String?,
        engineCommand: EngineCommand?
    ) throws -> String {
        let fm = FileManager.default
        let oldConfig = try? Data(contentsOf: DiaryEnvironment.configURL)
        let oldInstructions = try? Data(contentsOf: DiaryEnvironment.userInstructionsURL)
        let oldAgent = try? Data(contentsOf: DiaryEnvironment.agentURL)
        let wasLoaded = isScheduled()
        var stopped = false
        var loadedNew = false

        do {
            let plistData = scheduled
                ? try makeSchedulePlist(hour: hour, minute: minute, engineCommand: engineCommand)
                : nil

            try fm.createDirectory(at: DiaryEnvironment.logsURL, withIntermediateDirectories: true)
            try fm.createDirectory(
                at: DiaryEnvironment.agentURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )

            if wasLoaded {
                let stop = DiaryEnvironment.execute("/bin/launchctl", ["bootout", service])
                guard stop.code == 0 else {
                    throw SettingsError.message("Could not update the schedule: \(stop.output)")
                }
                stopped = true
            }

            try persistConfiguration(configuration, customInstructions: customInstructions)

            if let plistData {
                guard var plist = try PropertyListSerialization.propertyList(
                    from: plistData, format: nil
                ) as? [String: Any] else {
                    throw SettingsError.message("Could not prepare the schedule.")
                }
                // Avoid triggering generation while merely saving settings; keep RunAtLoad on disk for next login.
                plist["RunAtLoad"] = false
                let initial = try PropertyListSerialization.data(
                    fromPropertyList: plist, format: .xml, options: 0
                )
                try initial.write(to: DiaryEnvironment.agentURL, options: .atomic)
                let start = DiaryEnvironment.execute(
                    "/bin/launchctl", ["bootstrap", domain, DiaryEnvironment.agentURL.path]
                )
                guard start.code == 0 else {
                    throw SettingsError.message("Could not activate the schedule: \(start.output)")
                }
                loadedNew = true
                try plistData.write(to: DiaryEnvironment.agentURL, options: .atomic)
                return "Bitácora will run daily at \(String(format: "%02d:%02d", hour, minute)) in \(configuration.timezone)."
            } else {
                if fm.fileExists(atPath: DiaryEnvironment.agentURL.path) {
                    try fm.removeItem(at: DiaryEnvironment.agentURL)
                }
                return "The daily schedule is off."
            }
        } catch {
            rollback(
                loadedNew: loadedNew,
                stopped: stopped,
                oldConfig: oldConfig,
                oldInstructions: oldInstructions,
                oldAgent: oldAgent
            )
            throw error
        }
    }

    private static func persistConfiguration(
        _ configuration: DiaryConfiguration,
        customInstructions: String?
    ) throws {
        try FileManager.default.createDirectory(
            at: DiaryEnvironment.diaryHome,
            withIntermediateDirectories: true
        )
        if let customInstructions {
            guard !customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SettingsError.message("Bitácora instructions cannot be empty.")
            }
            try customInstructions.write(
                to: DiaryEnvironment.userInstructionsURL,
                atomically: true,
                encoding: .utf8
            )
        } else if FileManager.default.fileExists(atPath: DiaryEnvironment.userInstructionsURL.path) {
            try FileManager.default.removeItem(at: DiaryEnvironment.userInstructionsURL)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(configuration)
        try data.write(to: DiaryEnvironment.configURL, options: .atomic)
    }

    private static func makeSchedulePlist(
        hour: Int,
        minute: Int,
        engineCommand: EngineCommand?
    ) throws -> Data {
        guard let command = engineCommand else {
            throw SettingsError.message("Bitácora's bundled engine or Python 3 was not found.")
        }
        var executable = command.binary
        var environment = ["PATH": DiaryEnvironment.searchPaths.joined(separator: ":")]

        if command.prefix.isEmpty {
            executable = try installBinary(
                from: command.binary,
                named: "diary-engine",
                failureMessage: "Could not install the scheduled diary engine."
            )
        }
        if FileManager.default.isExecutableFile(atPath: DiaryEnvironment.bundledAgentsViewPath) {
            environment["DIARY_AGENTSVIEW_BINARY"] = try installBinary(
                from: DiaryEnvironment.bundledAgentsViewPath,
                named: "agentsview",
                failureMessage: "Could not install Bitácora's AgentsView."
            )
        }

        let plist: [String: Any] = [
            "Label": "com.diary.daily",
            "ProgramArguments": [executable] + command.prefix + [
                "--config", DiaryEnvironment.configURL.path, "--scheduled",
            ],
            "EnvironmentVariables": environment,
            "StartCalendarInterval": ["Hour": hour, "Minute": minute],
            "RunAtLoad": true,
            "StandardOutPath": DiaryEnvironment.logsURL.appendingPathComponent("daily.log").path,
            "StandardErrorPath": DiaryEnvironment.logsURL.appendingPathComponent("daily-error.log").path,
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    private static func installBinary(
        from sourcePath: String,
        named name: String,
        failureMessage: String
    ) throws -> String {
        let directory = DiaryEnvironment.diaryHome.appendingPathComponent("bin", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(name)
        let staging = directory.appendingPathComponent(".\(name)-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: staging) }
        try FileManager.default.copyItem(at: URL(fileURLWithPath: sourcePath), to: staging)
        guard rename(staging.path, destination.path) == 0 else {
            throw SettingsError.message(failureMessage)
        }
        return destination.path
    }

    private static func rollback(
        loadedNew: Bool,
        stopped: Bool,
        oldConfig: Data?,
        oldInstructions: Data?,
        oldAgent: Data?
    ) {
        let fm = FileManager.default
        if loadedNew {
            _ = DiaryEnvironment.execute("/bin/launchctl", ["bootout", service])
        }
        if let oldConfig {
            try? oldConfig.write(to: DiaryEnvironment.configURL, options: .atomic)
        } else {
            try? fm.removeItem(at: DiaryEnvironment.configURL)
        }
        if let oldInstructions {
            try? oldInstructions.write(to: DiaryEnvironment.userInstructionsURL, options: .atomic)
        } else {
            try? fm.removeItem(at: DiaryEnvironment.userInstructionsURL)
        }
        if let oldAgent {
            if stopped,
               var oldPlist = (try? PropertyListSerialization.propertyList(from: oldAgent, format: nil)) as? [String: Any] {
                oldPlist["RunAtLoad"] = false
                if let temporary = try? PropertyListSerialization.data(
                    fromPropertyList: oldPlist, format: .xml, options: 0
                ) {
                    try? temporary.write(to: DiaryEnvironment.agentURL, options: .atomic)
                    _ = DiaryEnvironment.execute("/bin/launchctl", ["bootstrap", domain, DiaryEnvironment.agentURL.path])
                }
            }
            try? oldAgent.write(to: DiaryEnvironment.agentURL, options: .atomic)
        } else {
            try? fm.removeItem(at: DiaryEnvironment.agentURL)
        }
    }
}
