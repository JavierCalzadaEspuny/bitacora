import Foundation

enum LaunchAgentManager {
    private static var domain: String { "gui/\(getuid())" }
    private static var service: String { "\(domain)/com.bitacora.daily" }

    static func isScheduled() -> Bool {
        launchctl(["print", service]).code == 0
    }

    /// Persists settings and (re)loads the LaunchAgent, rolling everything back if any step fails.
    static func save(
        configuration: DiaryConfiguration,
        scheduled: Bool,
        customInstructions: String?
    ) throws {
        let fm = FileManager.default
        let oldConfig = try? Data(contentsOf: DiaryEnvironment.configURL)
        let oldInstructions = try? Data(contentsOf: DiaryEnvironment.userInstructionsURL)
        let oldAgent = try? Data(contentsOf: DiaryEnvironment.agentURL)
        let wasLoaded = isScheduled()
        var stopped = false
        var loadedNew = false

        do {
            let plistData = scheduled ? try makeSchedulePlist() : nil
            try fm.createDirectory(at: DiaryEnvironment.diaryHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try fm.createDirectory(at: DiaryEnvironment.logsURL, withIntermediateDirectories: true)

            if let plistData, wasLoaded, oldAgent == plistData {
                try persistConfiguration(configuration, customInstructions: customInstructions)
                return
            }

            try fm.createDirectory(at: DiaryEnvironment.agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)

            if wasLoaded {
                let stop = launchctl(["bootout", service])
                guard stop.code == 0 else {
                    throw SettingsError.message("Could not update the schedule: \(stop.output)")
                }
                stopped = true
            }

            try persistConfiguration(configuration, customInstructions: customInstructions)

            if let plistData {
                guard var plist = try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any] else {
                    throw SettingsError.message("Could not prepare the schedule.")
                }
                // Avoid triggering generation while merely saving settings; keep RunAtLoad on disk for next login.
                plist["RunAtLoad"] = false
                let initial = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try initial.write(to: DiaryEnvironment.agentURL, options: .atomic)
                let start = launchctl(["bootstrap", domain, DiaryEnvironment.agentURL.path])
                guard start.code == 0 else {
                    throw SettingsError.message("Could not activate the schedule: \(start.output)")
                }
                loadedNew = true
                try plistData.write(to: DiaryEnvironment.agentURL, options: .atomic)
            } else if fm.fileExists(atPath: DiaryEnvironment.agentURL.path) {
                try fm.removeItem(at: DiaryEnvironment.agentURL)
            }
        } catch {
            rollback(loadedNew: loadedNew, stopped: stopped, oldConfig: oldConfig,
                     oldInstructions: oldInstructions, oldAgent: oldAgent)
            throw error
        }
    }

    private static func persistConfiguration(_ configuration: DiaryConfiguration, customInstructions: String?) throws {
        try FileManager.default.createDirectory(at: DiaryEnvironment.diaryHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        if let customInstructions {
            guard !customInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw SettingsError.message("Bitácora instructions cannot be empty.")
            }
            try customInstructions.write(to: DiaryEnvironment.userInstructionsURL, atomically: true, encoding: .utf8)
        } else if FileManager.default.fileExists(atPath: DiaryEnvironment.userInstructionsURL.path) {
            try FileManager.default.removeItem(at: DiaryEnvironment.userInstructionsURL)
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(configuration).write(to: DiaryEnvironment.configURL, options: .atomic)
    }

    private static func makeSchedulePlist() throws -> Data {
        guard Bundle.main.bundleURL.pathExtension == "app",
              let appExecutable = Bundle.main.executableURL,
              FileManager.default.isExecutableFile(atPath: appExecutable.path) else {
            throw SettingsError.message("Open Bitácora as a macOS app to enable the daily schedule.")
        }
        let plist: [String: Any] = [
            "Label": "com.bitacora.daily",
            "AssociatedBundleIdentifiers": [Bundle.main.bundleIdentifier ?? "com.bitacora.app"],
            "ProcessType": "Background",
            "ProgramArguments": [appExecutable.path, "--run-scheduled"],
            "EnvironmentVariables": ["PATH": DiaryEnvironment.searchPaths.joined(separator: ":")],
            "StartCalendarInterval": [0, 15, 30, 45].map { ["Minute": $0] },
            "RunAtLoad": true,
            "StandardOutPath": DiaryEnvironment.logsURL.appendingPathComponent("daily.log").path,
            "StandardErrorPath": DiaryEnvironment.logsURL.appendingPathComponent("daily-error.log").path,
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

    private static func rollback(loadedNew: Bool, stopped: Bool, oldConfig: Data?, oldInstructions: Data?, oldAgent: Data?) {
        let fm = FileManager.default
        if loadedNew { _ = launchctl(["bootout", service]) }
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
            if stopped, var oldPlist = (try? PropertyListSerialization.propertyList(from: oldAgent, format: nil)) as? [String: Any] {
                oldPlist["RunAtLoad"] = false
                if let temporary = try? PropertyListSerialization.data(fromPropertyList: oldPlist, format: .xml, options: 0) {
                    try? temporary.write(to: DiaryEnvironment.agentURL, options: .atomic)
                    _ = launchctl(["bootstrap", domain, DiaryEnvironment.agentURL.path])
                }
            }
            try? oldAgent.write(to: DiaryEnvironment.agentURL, options: .atomic)
        } else {
            try? fm.removeItem(at: DiaryEnvironment.agentURL)
        }
    }

    private static func launchctl(_ arguments: [String]) -> (code: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let output = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (process.terminationStatus, output)
        } catch {
            return (1, error.localizedDescription)
        }
    }
}
