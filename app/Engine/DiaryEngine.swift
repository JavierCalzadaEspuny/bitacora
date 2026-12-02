import Foundation
import Darwin

enum DiaryEngineError: LocalizedError {
    case existing
    case configuration(String)
    case message(String)
    var errorDescription: String? {
        switch self {
        case .existing: "Entry already exists."
        case .configuration(let text): text
        case .message(let text): text
        }
    }
}

enum DiaryPublisher {
    static func publish(note: URL, response: String, original: Data?) throws {
        let directory = note.deletingLastPathComponent()
        let pending = directory.appendingPathComponent(".\(note.lastPathComponent).\(UUID().uuidString)")
        let fd = open(pending.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else { throw DiaryEngineError.message("Could not prepare the diary entry.") }
        var preserve = false
        defer { if !preserve { try? FileManager.default.removeItem(at: pending) } }
        // Flush to disk before renaming so a crash or power loss never leaves an empty entry.
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: Data((response.trimmingCharacters(in: .whitespacesAndNewlines) + "\n").utf8))
        try handle.synchronize()
        try handle.close()
        if let original {
            let values = try note.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  try Data(contentsOf: note) == original else {
                throw DiaryEngineError.message("The existing entry changed during generation; it was not replaced.")
            }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let timestamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "").replacingOccurrences(of: "-", with: "").replacingOccurrences(of: ".", with: "")
            let backup = directory.appendingPathComponent("\(note.deletingPathExtension().lastPathComponent).backup-\(timestamp)-\(UUID().uuidString).md")
            guard renamex_np(pending.path, note.path, UInt32(RENAME_SWAP)) == 0 else {
                throw DiaryEngineError.message("Could not replace the entry.")
            }
            preserve = true
            guard link(pending.path, backup.path) == 0 else {
                throw DiaryEngineError.message("Entry replaced, but its previous version remains at \(pending.path); move it to a safe location.")
            }
            preserve = false
        } else {
            guard renamex_np(pending.path, note.path, UInt32(RENAME_EXCL)) == 0 else {
                if errno == EEXIST { throw DiaryEngineError.existing }
                throw DiaryEngineError.message("Could not publish the entry.")
            }
        }
    }
}

enum DiaryEngine {
    struct Configuration: Sendable {
        let archive: URL
        let output: URL
        let dayStart: String
        let timezone: String
        let model: String
        let instructions: String
        let dataHome: URL
        var preflightError: String? = nil
    }

    struct Options: Sendable {
        var date: String? = nil
        var scheduled = false
        var replace = false
        var now = Date()
    }

    struct Result: Sendable {
        let code: Int32
        let state: String
        let detail: String
        let date: String?
    }

    private struct Status: Encodable {
        let state: String
        let detail: String
        let updatedAt: String
        let pid: String
        let date: String?
        let scheduled: Bool
        enum CodingKeys: String, CodingKey {
            case state, detail, pid, date, scheduled
            case updatedAt = "updated_at"
        }
    }

    static func validate(response: String, ids: [String]) throws {
        guard !response.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DiaryEngineError.message("The model returned an empty response.")
        }
        guard !response.components(separatedBy: .newlines).contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("<!-- bitacora: provisional ") }) else {
            throw DiaryEngineError.message("The model returned reserved diary metadata; no entry was published.")
        }
        let missing = ids.filter { id in
            let escaped = NSRegularExpression.escapedPattern(for: id)
            let pattern = "(?<![\\w-])" + escaped + "(?![\\w-])"
            return response.range(of: pattern, options: .regularExpression) == nil
        }.count
        if missing > 0 { throw DiaryEngineError.message("Model response is missing \(missing) of \(ids.count) session references.") }
    }

    static func run(config: Configuration, options: Options,
                    generate: @escaping (ArchiveDay, String, String) async throws -> String) async -> Result {
        let automatic = options.scheduled && options.date == nil
        var day = options.date
        var lockFD: Int32 = -1
        var directoryFD: Int32 = -1
        func result(_ code: Int32, _ state: String, _ detail: String) -> Result {
            Result(code: code, state: state, detail: detail, date: day)
        }
        func record(_ state: String, _ detail: String) {
            let record = Status(state: state, detail: String(detail.suffix(4000)),
                                updatedAt: ISO8601DateFormatter().string(from: Date()),
                                pid: String(getpid()), date: day, scheduled: options.scheduled)
            if let data = try? JSONEncoder().encode(record) {
                try? data.write(to: config.dataHome.appendingPathComponent("last-run.json"), options: .atomic)
            }
        }
        do {
            try FileManager.default.createDirectory(at: config.dataHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            lockFD = open(config.dataHome.appendingPathComponent(".generation.lock").path, O_CREAT | O_RDWR, 0o600)
            guard lockFD >= 0 else { return result(1, "failed", "Could not acquire the diary generation lock.") }
            guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
                close(lockFD)
                return result(automatic ? 0 : 1, automatic ? "skipped" : "failed", automatic ? "" : "Another diary generation is already running.")
            }
            defer { if directoryFD >= 0 { close(directoryFD) }; close(lockFD) }
            if !automatic { record("running", "Creating diary") }
            do {
                if automatic, let timezone = TimeZone(identifier: config.timezone) {
                    let formatter = DateFormatter()
                    formatter.calendar = Calendar(identifier: .gregorian)
                    formatter.locale = Locale(identifier: "en_US_POSIX")
                    formatter.timeZone = timezone
                    formatter.dateFormat = "yyyy-MM-dd"
                    let today = formatter.string(from: options.now)
                    let boundary = try ArchiveReader.bounds(day: today, dayStart: config.dayStart, timezone: config.timezone).start
                    if options.now < boundary { return result(0, "waiting", "Waiting for the scheduled day boundary.") }
                }
                let selected = try options.date ?? ArchiveReader.latestClosedDay(now: options.now, dayStart: config.dayStart, timezone: config.timezone)
                day = selected
                let bounds = try ArchiveReader.bounds(day: selected, dayStart: config.dayStart, timezone: config.timezone)
                if options.scheduled && options.now < bounds.end {
                    throw DiaryEngineError.message("\(selected) has not ended; no entry was generated.")
                }
                let provisional = !options.scheduled && options.now >= bounds.start && options.now < bounds.end
                let marker = "<!-- bitacora: provisional v1 \(selected) \(config.dayStart) \(config.timezone) -->\n"
                try FileManager.default.createDirectory(at: config.output, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                directoryFD = open(config.output.path, O_RDONLY | O_DIRECTORY)
                guard directoryFD >= 0, flock(directoryFD, LOCK_EX) == 0 else {
                    throw DiaryEngineError.message("Could not lock the diary destination.")
                }
                let note = config.output.appendingPathComponent("\(selected).md")
                var original: Data?
                let attrs = try? FileManager.default.attributesOfItem(atPath: note.path)
                if let attrs {
                    if (attrs[.type] as? FileAttributeType) != .typeRegular {
                        if options.replace && !options.scheduled { throw DiaryEngineError.message("The existing entry is not a regular file and cannot be replaced.") }
                        let r = result(0, "existing", "\(selected) already published at \(note.path)")
                        if !automatic { record(r.state, r.detail) }; return r
                    }
                    let existing = try Data(contentsOf: note)
                    if (options.scheduled && existing.starts(with: Data(marker.utf8))) || (options.replace && !options.scheduled) {
                        original = existing
                    } else {
                        let r = result(0, "existing", "\(selected) already published at \(note.path)")
                        if !automatic { record(r.state, r.detail) }; return r
                    }
                }
                if let preflightError = config.preflightError {
                    throw DiaryEngineError.configuration(preflightError)
                }
                guard !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw DiaryEngineError.configuration("Choose an OpenRouter model in Settings.")
                }
                guard !config.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw DiaryEngineError.configuration("Diary instructions are empty.")
                }
                if automatic {
                    let state = config.dataHome.appendingPathComponent("scheduled-attempts.json")
                    let attempts: [String]
                    if FileManager.default.fileExists(atPath: state.path) {
                        guard let decoded = try? JSONDecoder().decode([String].self, from: Data(contentsOf: state)) else {
                            throw DiaryEngineError.message("Could not read the scheduled attempt record.")
                        }
                        attempts = decoded
                    } else { attempts = [] }
                    let key = "\(selected) \(config.dayStart) \(config.timezone)"
                    if attempts.contains(key) { return result(0, "skipped", "") }
                    try JSONEncoder().encode(Array((attempts + [key]).suffix(64))).write(to: state, options: .atomic)
                }
                record("running", "Creating diary")
                let archive = try ArchiveReader.export(archive: config.archive, day: selected, dayStart: config.dayStart, timezone: config.timezone, now: options.now)
                let threads = archive.conversations
                let summary = "\(selected) \(threads.count) conversations, \(threads.reduce(0) { $0 + $1.messages.count }) messages (\(threads.filter { $0.coverage == "partial" }.count) partial conversations)"
                guard !threads.isEmpty else {
                    let r = result(0, "empty", summary + "\nNo conversations found for this day.")
                    record(r.state, r.detail); return r
                }
                let response = try await generate(archive, config.instructions, config.model)
                try validate(response: response, ids: threads.map(\.id))
                do { try DiaryPublisher.publish(note: note, response: (provisional ? marker : "") + response, original: original) }
                catch DiaryEngineError.existing {
                    let r = result(0, "existing", "\(selected) already published at \(note.path)")
                    record(r.state, r.detail); return r
                }
                let r = result(0, "finished", summary + "\n\(selected) published at \(note.path)")
                record(r.state, r.detail); return r
            } catch {
                let detail = (error as? LocalizedError)?.errorDescription ?? "Could not prepare inputs or publish the diary."
                let formattedDetail: String
                if case DiaryEngineError.configuration(let message) = error {
                    formattedDetail = "Invalid Diary configuration: \(message)"
                } else {
                    formattedDetail = day.map { "\($0) failed. \(detail)" } ?? detail
                }
                let r = result(1, "failed", formattedDetail)
                record(r.state, r.detail)
                return r
            }
        } catch {
            return result(1, "failed", "Could not prepare the diary generation lock.")
        }
    }
}
