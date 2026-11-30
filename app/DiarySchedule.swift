import Foundation

@MainActor
extension DiarySettings {
    func save() {
        let fm = FileManager.default
        let oldConfiguration = try? Data(contentsOf: configURL)
        let oldInstructions = try? Data(contentsOf: userInstructionsURL)
        let previous = try? Data(contentsOf: agentURL)
        let domain = "gui/\(getuid())"
        let service = domain + "/com.diary.daily"
        let wasLoaded = Self.execute("/bin/launchctl", ["print", service]).code == 0
        var stopped = false
        var loadedNew = false
        do {
            try validate(forSchedule: scheduled)
            let data = scheduled ? try scheduleData() : nil
            try fm.createDirectory(at: diaryHome.appendingPathComponent("logs"), withIntermediateDirectories: true)
            try fm.createDirectory(at: agentURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if wasLoaded {
                let stop = Self.execute("/bin/launchctl", ["bootout", service])
                guard stop.code == 0 else { throw SettingsError.message("Could not update the schedule: \(stop.output)") }
                stopped = true
            }
            try writeConfiguration()
            if let data {
                guard var plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                    throw SettingsError.message("Could not prepare the schedule.")
                }
                // Avoid creating a diary while merely saving settings. The on-disk
                // job keeps RunAtLoad for the next login after bootstrap succeeds.
                plist["RunAtLoad"] = false
                let initial = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
                try initial.write(to: agentURL, options: .atomic)
                let start = Self.execute("/bin/launchctl", ["bootstrap", domain, agentURL.path])
                guard start.code == 0 else { throw SettingsError.message("Could not activate the schedule: \(start.output)") }
                loadedNew = true
                try data.write(to: agentURL, options: .atomic)
                detail = "Diary will run at \(String(format: "%02d:%02d", hour, minute)) in \(timezone)."
            } else {
                if fm.fileExists(atPath: agentURL.path) { try fm.removeItem(at: agentURL) }
                detail = "The daily schedule is off."
            }
            status = "Settings saved"
        } catch {
            if loadedNew { _ = Self.execute("/bin/launchctl", ["bootout", service]) }
            if let oldConfiguration { try? oldConfiguration.write(to: configURL, options: .atomic) }
            else { try? fm.removeItem(at: configURL) }
            if let oldInstructions { try? oldInstructions.write(to: userInstructionsURL, options: .atomic) }
            else { try? fm.removeItem(at: userInstructionsURL) }
            if let previous {
                if stopped, var oldPlist = (try? PropertyListSerialization.propertyList(from: previous, format: nil)) as? [String: Any] {
                    oldPlist["RunAtLoad"] = false
                    if let temporary = try? PropertyListSerialization.data(fromPropertyList: oldPlist, format: .xml, options: 0) {
                        try? temporary.write(to: agentURL, options: .atomic)
                        _ = Self.execute("/bin/launchctl", ["bootstrap", domain, agentURL.path])
                    }
                }
                try? previous.write(to: agentURL, options: .atomic)
            } else { try? fm.removeItem(at: agentURL) }
            show(error)
        }
    }

    func scheduleData() throws -> Data {
        guard let command = engineCommand else { throw SettingsError.message("Bitácora's bundled engine or Python 3 was not found.") }
        var executable = command.binary
        var environment = ["PATH": searchPaths.joined(separator: ":")]
        if command.prefix.isEmpty {
            let directory = diaryHome.appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent("diary-engine")
            let staging = directory.appendingPathComponent(".diary-engine-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: URL(fileURLWithPath: command.binary), to: staging)
            guard rename(staging.path, destination.path) == 0 else {
                throw SettingsError.message("Could not install the scheduled diary engine.")
            }
            executable = destination.path
        }
        if FileManager.default.isExecutableFile(atPath: bundledAgentsViewPath) {
            let directory = diaryHome.appendingPathComponent("bin")
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent("agentsview")
            let staging = directory.appendingPathComponent(".agentsview-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: staging) }
            try FileManager.default.copyItem(at: URL(fileURLWithPath: bundledAgentsViewPath), to: staging)
            guard rename(staging.path, destination.path) == 0 else {
                throw SettingsError.message("Could not install Bitácora's AgentsView.")
            }
            environment["DIARY_AGENTSVIEW_BINARY"] = destination.path
        }
        let plist: [String: Any] = [
            "Label": "com.diary.daily",
            "ProgramArguments": [executable] + command.prefix + ["--config", configURL.path, "--scheduled"],
            "EnvironmentVariables": environment,
            "StartCalendarInterval": ["Hour": hour, "Minute": minute],
            "RunAtLoad": true,
            "StandardOutPath": diaryHome.appendingPathComponent("logs/daily.log").path,
            "StandardErrorPath": diaryHome.appendingPathComponent("logs/daily-error.log").path
        ]
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }

}
