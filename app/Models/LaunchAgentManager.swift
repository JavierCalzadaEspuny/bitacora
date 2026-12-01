import Foundation

enum LaunchAgentManager {
    private static var domain: String { "gui/\(getuid())" }
    private static var service: String { "\(domain)/com.diary.daily" }
    private static let legacyBinURL = DiaryEnvironment.diaryHome.appendingPathComponent("bin", isDirectory: true)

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
        if scheduled {
            let appPath = Bundle.main.bundleURL.resolvingSymlinksInPath().path
            let temporaryPaths = ["/private/tmp", "/tmp", fm.temporaryDirectory.resolvingSymlinksInPath().path]
            guard !temporaryPaths.contains(where: { appPath == $0 || appPath.hasPrefix($0 + "/") }) else {
                throw SettingsError.message("Open Bitácora from Applications to enable the daily schedule.")
            }
        }
        let oldConfig = try? Data(contentsOf: DiaryEnvironment.configURL)
        let oldInstructions = try? Data(contentsOf: DiaryEnvironment.userInstructionsURL)
        let oldAgent = try? Data(contentsOf: DiaryEnvironment.agentURL)
        let wasLoaded = isScheduled()
        var stopped = false
        var loadedNew = false

        do {
            let plistData = scheduled
                ? try makeSchedulePlist(engineCommand: engineCommand)
                : nil

            try fm.createDirectory(at: DiaryEnvironment.logsURL, withIntermediateDirectories: true)

            if let plistData, wasLoaded, oldAgent == plistData {
                try persistConfiguration(configuration, customInstructions: customInstructions)
                try? fm.removeItem(at: legacyBinURL)
                return "Bitácora will check for the completed day after \(String(format: "%02d:%02d", hour, minute)) in \(configuration.timezone)."
            }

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
                try? fm.removeItem(at: legacyBinURL)
                return "Bitácora will check for the completed day after \(String(format: "%02d:%02d", hour, minute)) in \(configuration.timezone)."
            } else {
                if fm.fileExists(atPath: DiaryEnvironment.agentURL.path) {
                    try fm.removeItem(at: DiaryEnvironment.agentURL)
                }
                try? fm.removeItem(at: legacyBinURL)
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
        engineCommand: EngineCommand?
    ) throws -> Data {
        guard let command = engineCommand else {
            throw SettingsError.message("Bitácora's bundled engine or Python 3 was not found.")
        }
        var environment = ["PATH": DiaryEnvironment.searchPaths.joined(separator: ":")]
        let programArguments: [String]

        if Bundle.main.bundleURL.pathExtension == "app",
           let appExecutable = Bundle.main.executableURL,
           FileManager.default.isExecutableFile(atPath: appExecutable.path) {
            programArguments = [appExecutable.path, "--run-scheduled"]
        } else {
            if FileManager.default.isExecutableFile(atPath: DiaryEnvironment.bundledAgentsViewPath) {
                environment["DIARY_AGENTSVIEW_BINARY"] = DiaryEnvironment.bundledAgentsViewPath
            }
            programArguments = [command.binary] + command.prefix + [
                "--config", DiaryEnvironment.configURL.path, "--scheduled",
            ]
        }

        let bundleID = Bundle.main.bundleIdentifier ?? "com.diary.app"
        let plist: [String: Any] = [
            "Label": "com.diary.daily",
            "AssociatedBundleIdentifiers": [bundleID],
            "ProcessType": "Background",
            "ProgramArguments": programArguments,
            "EnvironmentVariables": environment,
            "StartCalendarInterval": [0, 15, 30, 45].map { ["Minute": $0] },
            "RunAtLoad": true,
            "StandardOutPath": DiaryEnvironment.logsURL.appendingPathComponent("daily.log").path,
            "StandardErrorPath": DiaryEnvironment.logsURL.appendingPathComponent("daily-error.log").path,
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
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
