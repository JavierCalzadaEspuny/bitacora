import Foundation
import SQLite3

struct ArchiveMessage: Codable, Sendable {
    let role: String
    let text: String
}

struct ArchiveConversation: Codable, Sendable {
    let id: String
    let source: String
    let coverage: String
    var messages: [ArchiveMessage]
}

struct ArchiveDay: Codable, Sendable {
    let date: String
    let dayStart: String
    let timezone: String
    let coverage: [String: Int]
    let conversations: [ArchiveConversation]
    enum CodingKeys: String, CodingKey {
        case date, timezone, coverage, conversations
        case dayStart = "day_start"
    }
}

struct ArchiveError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum ArchiveReader {
    static let sources = ["codex", "claude", "claude-code", "claude-ai", "antigravity",
                          "antigravity-cli", "gemini", "gemini-cli", "gemini-apps",
                          "deepseek-harness", "deepseek-tui"]

    private static func calendar(_ timezone: String) throws -> Calendar {
        guard let zone = TimeZone(identifier: timezone) else { throw ArchiveError(message: "Choose a valid time zone.") }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        return cal
    }

    private static func components(day: String, dayStart: String) throws -> DateComponents {
        let dayParts = day.split(separator: "-", omittingEmptySubsequences: false)
        let timeParts = dayStart.split(separator: ":", omittingEmptySubsequences: false)
        guard dayParts.count == 3, dayParts[0].count == 4, dayParts[1].count == 2, dayParts[2].count == 2,
              timeParts.count == 2, timeParts[0].count == 2, timeParts[1].count == 2,
              let year = Int(dayParts[0]), let month = Int(dayParts[1]), let day = Int(dayParts[2]),
              let hour = Int(timeParts[0]), let minute = Int(timeParts[1]),
              (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              (0...23).contains(hour), (0...59).contains(minute),
              (dayParts.joined() + timeParts.joined()).allSatisfy(\.isASCII),
              (dayParts.joined() + timeParts.joined()).allSatisfy(\.isNumber) else {
            throw ArchiveError(message: "Choose a valid date and day start.")
        }
        var date = DateComponents()
        date.year = year; date.month = month; date.day = day; date.hour = hour; date.minute = minute
        // Validate the date in UTC before time-zone transitions are considered.
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let check = utc.date(from: date), utc.component(.year, from: check) == year,
              utc.component(.month, from: check) == month, utc.component(.day, from: check) == day else {
            throw ArchiveError(message: "Choose a valid date and day start.")
        }
        return date
    }

    static func bounds(day: String, dayStart: String, timezone: String) throws -> (start: Date, end: Date) {
        let cal = try calendar(timezone)
        let parts = try components(day: day, dayStart: dayStart)
        guard let start = cal.date(from: parts), let noon = cal.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day, hour: 12)),
              let next = cal.date(byAdding: .day, value: 1, to: noon) else {
            throw ArchiveError(message: "Could not calculate the diary interval.")
        }
        var nextParts = cal.dateComponents([.year, .month, .day], from: next)
        nextParts.hour = parts.hour; nextParts.minute = parts.minute
        guard let end = cal.date(from: nextParts), end > start else {
            throw ArchiveError(message: "Could not calculate the diary interval.")
        }
        return (start, end)
    }

    static func latestClosedDayDate(now: Date = Date(), dayStart: String, timezone: String) throws -> Date {
        let cal = try calendar(timezone)
        let todayParts = cal.dateComponents([.year, .month, .day], from: now)
        let today = String(format: "%04d-%02d-%02d", todayParts.year!, todayParts.month!, todayParts.day!)
        let boundary = try bounds(day: today, dayStart: dayStart, timezone: timezone).start
        let start = cal.startOfDay(for: now)
        guard let selected = cal.date(byAdding: .day, value: now < boundary ? -2 : -1, to: start) else {
            throw ArchiveError(message: "Could not calculate the diary interval.")
        }
        return selected
    }

    static func latestClosedDay(now: Date = Date(), dayStart: String, timezone: String) throws -> String {
        let cal = try calendar(timezone)
        let selected = try latestClosedDayDate(now: now, dayStart: dayStart, timezone: timezone)
        let p = cal.dateComponents([.year, .month, .day], from: selected)
        return String(format: "%04d-%02d-%02d", p.year!, p.month!, p.day!)
    }

    private static func parseTimestamp(
        _ value: String,
        fractional: ISO8601DateFormatter,
        wholeSeconds: ISO8601DateFormatter
    ) -> Date? {
        let normalized: String
        if value.hasSuffix("Z") || value.range(of: #"[+-]\d\d:\d\d$"#, options: .regularExpression) != nil {
            normalized = value.replacingOccurrences(of: " ", with: "T")
        } else {
            normalized = value.replacingOccurrences(of: " ", with: "T") + "Z"
        }
        return fractional.date(from: normalized) ?? wholeSeconds.date(from: normalized)
    }

    static func export(archive: URL, day: String, dayStart: String, timezone: String,
                       sync: Bool = true, now: Date = Date()) throws -> ArchiveDay {
        let interval = try bounds(day: day, dayStart: dayStart, timezone: timezone)
        let archive = URL(fileURLWithPath: (archive.path as NSString).expandingTildeInPath, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        if sync { try ArchiveSync.sync(archive: archive) }
        let database = archive.appendingPathComponent("sessions.db")
        guard FileManager.default.fileExists(atPath: database.path) else {
            throw ArchiveError(message: "AgentsView archive missing. Synchronize it first.")
        }
        var db: OpaquePointer?
        // WAL databases without an existing -shm file fail with SQLITE_CANTOPEN under SQLITE_OPEN_READONLY;
        // open read-write (without CREATE) and immediately lock the connection to read-only via query_only.
        if sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let opened = db {
            sqlite3_busy_timeout(opened, 5000)
            if sqlite3_exec(opened, "PRAGMA query_only = ON;", nil, nil, nil) != SQLITE_OK {
                sqlite3_close(opened)
                throw ArchiveError(message: "Cannot read AgentsView archive.")
            }
        } else {
            if db != nil { sqlite3_close(db); db = nil }
            guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let opened = db else {
                if db != nil { sqlite3_close(db) }
                throw ArchiveError(message: "Cannot read AgentsView archive.")
            }
            sqlite3_busy_timeout(opened, 5000)
        }
        guard let db else { throw ArchiveError(message: "Cannot read AgentsView archive.") }
        defer { sqlite3_close(db) }
        let placeholders = Array(repeating: "?", count: sources.count).joined(separator: ",")
        let sql = """
        SELECT s.id,s.agent,s.transcript_fidelity,m.role,m.timestamp,
               COALESCE(m.dialogue_text, CASE WHEN NOT m.has_tool_use THEN m.content END),s.cwd
        FROM sessions s JOIN messages m ON s.id=m.session_id
        WHERE s.agent IN (\(placeholders)) AND s.deleted_at IS NULL
          AND COALESCE(m.is_system,0)=0 AND m.role IN ('user','assistant')
          AND julianday(m.timestamp)>=julianday(?)-1.0/86400.0 AND julianday(m.timestamp)<=julianday(?)+1.0/86400.0
        ORDER BY s.agent,s.id,m.ordinal
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw ArchiveError(message: "Cannot read AgentsView archive.")
        }
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let wholeSecondsFormatter = ISO8601DateFormatter()
        wholeSecondsFormatter.formatOptions = [.withInternetDateTime]
        let values = sources + [fractionalFormatter.string(from: interval.start), fractionalFormatter.string(from: min(interval.end, now))]
        for (index, value) in values.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, transient)
        }
        // Older versions generated diaries through agent CLIs working in this folder; keep those sessions out of past days.
        let runs = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Diary/runs").standardizedFileURL
        let excluded = Set([runs.path, runs.resolvingSymlinksInPath().path])
        func column(_ index: Int32) -> String? {
            guard let raw = sqlite3_column_text(statement, index) else { return nil }
            return String(cString: raw)
        }
        var threads: [ArchiveConversation] = []
        var indices: [String: Int] = [:]
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            guard let id = column(0), let source = column(1), let role = column(3), let timestamp = column(4),
                  let text = column(5) else {
                result = sqlite3_step(statement); continue
            }
            guard let time = parseTimestamp(timestamp, fractional: fractionalFormatter, wholeSeconds: wholeSecondsFormatter) else {
                throw ArchiveError(message: "Cannot read AgentsView archive: a message has an invalid timestamp.")
            }
            let cwd = column(6) ?? ""
            if excluded.contains(where: { cwd == $0 || cwd.hasPrefix($0 + "/") }) || time < interval.start || time >= interval.end || time > now || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result = sqlite3_step(statement); continue
            }
            if indices[id] == nil {
                indices[id] = threads.count
                let fidelity = column(2) ?? ""
                threads.append(ArchiveConversation(id: id, source: source, coverage: ["partial", "summary"].contains(fidelity) ? "partial" : "indexed", messages: []))
            }
            threads[indices[id]!].messages.append(ArchiveMessage(role: role, text: text))
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw ArchiveError(message: "Cannot read AgentsView archive.") }
        var counts = Dictionary(uniqueKeysWithValues: sources.map { ($0, 0) })
        for thread in threads { counts[thread.source, default: 0] += 1 }
        return ArchiveDay(date: day, dayStart: dayStart, timezone: timezone, coverage: counts, conversations: threads)
    }
}
