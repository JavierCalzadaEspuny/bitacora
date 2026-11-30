import Foundation

struct EngineCommand: Sendable {
    let binary: String
    let prefix: [String]
}

struct ProcessResult: Sendable {
    let code: Int32
    let stdout: String
    let stderr: String

    var output: String {
        let out = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let err = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if out.isEmpty { return err }
        if err.isEmpty { return out }
        return "\(out)\n\(err)"
    }
}

enum DiaryEnvironment {
    static let sourceProjectPath: String = {
        Bundle.main.object(forInfoDictionaryKey: "DiaryProjectPath") as? String
            ?? FileManager.default.currentDirectoryPath
    }()

    static let bundledRuntimePath: String? = {
        Bundle.main.resourceURL?.appendingPathComponent("DiaryRuntime").path
    }()

    static let runtimePath: String = {
        if let bundled = bundledRuntimePath, FileManager.default.fileExists(atPath: bundled) {
            return bundled
        }
        return sourceProjectPath
    }()

    static let bundledEnginePath: String = {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/diary-engine").path
    }()

    static let bundledAgentsViewPath: String = {
        Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/agentsview").path
    }()

    static let diaryHome: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Diary", isDirectory: true)
    }()

    static let agentURL: URL = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/com.diary.daily.plist")
    }()

    static let configURL: URL = diaryHome.appendingPathComponent("settings.json")
    static let userInstructionsURL: URL = diaryHome.appendingPathComponent("INSTRUCTIONS.md")
    static let lastRunURL: URL = diaryHome.appendingPathComponent("last-run.json")
    static let logsURL: URL = diaryHome.appendingPathComponent("logs", isDirectory: true)

    static let defaultOutputPath: String = {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Diaries").path
    }()

    static let defaultArchivePath: String = {
        diaryHome.appendingPathComponent("agentsview").path
    }()

    static let searchPaths: [String] = {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let standard = [
            home.appendingPathComponent("Library/pnpm/bin").path,
            home.appendingPathComponent(".local/bin").path,
            "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        ]
        let envPaths = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        var seen = Set<String>()
        return (standard + envPaths).filter { seen.insert($0).inserted }
    }()

    static func executable(_ name: String) -> String? {
        searchPaths
            .map { ($0 as NSString).appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func engineCommand() -> EngineCommand? {
        if FileManager.default.isExecutableFile(atPath: bundledEnginePath) {
            return EngineCommand(binary: bundledEnginePath, prefix: [])
        }
        guard let python = executable("python3") else { return nil }
        return EngineCommand(binary: python, prefix: [runtimePath + "/tools/run_diary.py"])
    }

    static func defaultInstructionsText() -> String {
        let bundled = URL(fileURLWithPath: runtimePath).appendingPathComponent("INSTRUCTIONS.md")
        let project = URL(fileURLWithPath: sourceProjectPath).appendingPathComponent("INSTRUCTIONS.md")
        return (try? String(contentsOf: bundled, encoding: .utf8))
            ?? (try? String(contentsOf: project, encoding: .utf8))
            ?? ""
    }

    static func execute(_ binary: String, _ arguments: [String]) -> ProcessResult {
        let process = Process()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: runtimePath)
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = searchPaths.joined(separator: ":")
        if FileManager.default.isExecutableFile(atPath: bundledAgentsViewPath) {
            environment["DIARY_AGENTSVIEW_BINARY"] = bundledAgentsViewPath
        }
        process.environment = environment
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        do {
            try process.run()
            let group = DispatchGroup()
            var stdoutData = Data()
            var stderrData = Data()

            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }

            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                group.leave()
            }

            group.wait()
            process.waitUntilExit()
            return ProcessResult(
                code: process.terminationStatus,
                stdout: String(decoding: stdoutData, as: UTF8.self),
                stderr: String(decoding: stderrData, as: UTF8.self)
            )
        } catch {
            return ProcessResult(code: 1, stdout: "", stderr: error.localizedDescription)
        }
    }
}
