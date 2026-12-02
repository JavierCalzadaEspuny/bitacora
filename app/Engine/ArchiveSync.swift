import Foundation

enum ArchiveSync {
    private static let activeSources = Set(["claude", "codex", "gemini", "antigravity", "antigravity-cli",
                                            "deepseek-harness", "deepseek-tui", "claude-ai", "gemini-apps"])

    private struct SourceList: Decodable {
        struct Source: Decodable { let type: String; let env_var: String? }
        let agents: [Source]
    }

    private struct Result { let status: Int32; let output: String }

    private static func execute(_ binary: String, _ arguments: [String], environment: [String: String],
                                timeout: TimeInterval, capture: Bool = false) throws -> Result {
        let process = Process()
        let pipe = capture ? Pipe() : nil
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe ?? FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }
        do { try process.run() } catch { throw ArchiveError(message: "Could not start AgentsView sync.") }
        final class DataBox: @unchecked Sendable {
            private let lock = NSLock()
            private var value = Data()
            func set(_ data: Data) { lock.lock(); value = data; lock.unlock() }
            func get() -> Data { lock.lock(); defer { lock.unlock() }; return value }
        }
        let box = DataBox()
        let readFinished = DispatchGroup()
        if let pipe {
            readFinished.enter()
            DispatchQueue.global(qos: .utility).async {
                box.set(pipe.fileHandleForReading.readDataToEndOfFile())
                readFinished.leave()
            }
        }
        if finished.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            if finished.wait(timeout: .now() + 2) == .timedOut { kill(process.processIdentifier, SIGKILL); _ = finished.wait(timeout: .now() + 2) }
            throw ArchiveError(message: "AgentsView sync timed out; no diary was created. Please retry.")
        }
        if pipe != nil { _ = readFinished.wait(timeout: .now() + 5) }
        return Result(status: process.terminationStatus, output: String(decoding: box.get(), as: UTF8.self))
    }

    private static func executable() -> (String, Bool)? {
        let env = ProcessInfo.processInfo.environment
        if let configured = env["DIARY_AGENTSVIEW_BINARY"], !configured.isEmpty {
            return FileManager.default.isExecutableFile(atPath: configured) ? (configured, true) : nil
        }
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/agentsview").path
        if FileManager.default.isExecutableFile(atPath: bundled) { return (bundled, true) }
        for directory in DiaryEnvironment.searchPaths {
            let candidate = URL(fileURLWithPath: directory).appendingPathComponent("agentsview").path
            if FileManager.default.isExecutableFile(atPath: candidate) { return (candidate, false) }
        }
        return nil
    }

    static func sync(archive: URL, ownArchive: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Diary/agentsview")) throws {
        guard let (binary, bundled) = executable() else {
            throw ArchiveError(message: "AgentsView is required to sync the archive.")
        }
        var env = ProcessInfo.processInfo.environment
        env["AGENTSVIEW_DATA_DIR"] = archive.path
        let ownArchive = ownArchive.standardizedFileURL.resolvingSymlinksInPath()
        if archive.path == ownArchive.path {
            env["AGENTSVIEW_NO_DAEMON"] = "1"
            let empty = archive.appendingPathComponent(".empty-sources", isDirectory: true)
            try FileManager.default.createDirectory(at: empty.appendingPathComponent("data/sessions", isDirectory: true), withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let listing = try execute(binary, ["source", "list", "--json"], environment: env, timeout: 5, capture: true)
            guard listing.status == 0, let data = listing.output.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode(SourceList.self, from: data), !decoded.agents.isEmpty else {
                throw ArchiveError(message: "Cannot discover AgentsView sources safely; sync was not started.")
            }
            for source in decoded.agents where !activeSources.contains(source.type) {
                if let name = source.env_var, !name.isEmpty { env[name] = empty.path }
            }
        } else if bundled {
            let status = try execute(binary, ["daemon", "status"], environment: env, timeout: 15, capture: true)
            guard status.status == 0 else { throw ArchiveError(message: "Could not inspect the AgentsView daemon.") }
            if let range = status.output.range(of: #"(?m)^\s*version:\s*(\S+)"#, options: .regularExpression) {
                let line = status.output[range]
                let running = line.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let version = try execute(binary, ["--version"], environment: env, timeout: 15, capture: true)
                guard version.status == 0, let match = version.output.range(of: #"\bv[0-9]+\.[0-9]+\.[0-9]+(?:[-+][^\s]+)?"#, options: .regularExpression),
                      running == version.output[match] else {
                    throw ArchiveError(message: "The selected archive is in use by a different AgentsView version. Use Bitácora's own archive or close the other AgentsView daemon.")
                }
            }
        }
        let result = try execute(binary, ["source", "sync", "--rescan"], environment: env, timeout: 600)
        guard result.status == 0 else {
            throw ArchiveError(message: "AgentsView sync failed with exit code \(result.status). No diary was created because conversations may be missing. Check \(archive.appendingPathComponent("debug.log").path).")
        }
    }
}
