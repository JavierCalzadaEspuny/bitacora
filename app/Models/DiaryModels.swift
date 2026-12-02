import Foundation
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var systemImage: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum AppSection: String, CaseIterable, Identifiable {
    case entries
    case explore

    var id: String { rawValue }

    var title: String {
        switch self {
        case .entries: "Entries"
        case .explore: "Days"
        }
    }
}

struct DiaryConfiguration: Codable, Equatable, Sendable {
    var provider: String
    var model: String
    var dayStart: String
    var timezone: String
    var output: String
    var archive: String
    var instructionsFile: String

    var isOpenRouter: Bool { provider == "openrouter" }

    enum CodingKeys: String, CodingKey {
        case provider
        case model
        case dayStart = "day_start"
        case timezone
        case output
        case archive
        case instructionsFile = "instructions_file"
    }
}

enum SourceDisplayNames {
    private static let names: [String: String] = [
        "codex": "Codex",
        "claude": "Claude Code",
        "claude-code": "Claude Code",
        "claude-ai": "Claude.ai",
        "antigravity": "Antigravity",
        "antigravity-cli": "Antigravity CLI",
        "gemini": "Gemini",
        "gemini-cli": "Gemini CLI",
        "gemini-apps": "Gemini Apps",
        "deepseek-harness": "DeepSeek Harness",
        "deepseek-tui": "DeepSeek TUI",
    ]

    static func title(for sourceID: String) -> String {
        names[sourceID] ?? sourceID
    }
}

struct DiaryDayPreview: Equatable, Sendable {
    struct Source: Equatable, Sendable {
        let conversations: Int
        let messages: Int
    }

    struct Session: Identifiable, Equatable, Sendable {
        let id: String
        let source: String
        let snippet: String
        let messages: Int
        let partial: Bool
    }

    let sources: [String: Source]
    let sessions: [Session]
    let messages: Int
    let partial: Int

    var conversations: Int {
        sources.values.reduce(0) { $0 + $1.conversations }
    }
}

struct LastRunRecord: Decodable, Equatable, Sendable {
    let state: String
    let detail: String
    let updatedAt: String?
    let pid: String?
    let date: String?
    let scheduled: Bool?

    enum CodingKeys: String, CodingKey {
        case state
        case detail
        case updatedAt = "updated_at"
        case pid
        case date
        case scheduled
    }

    var effectiveState: String {
        if state == "running",
           let pid,
           let numericPID = Int32(pid),
           kill(numericPID, 0) != 0,
           errno == ESRCH {
            return "interrupted"
        }
        return state
    }

    var isFailed: Bool {
        effectiveState == "failed" || effectiveState == "interrupted"
    }

    var configurationFailed: Bool {
        isFailed && detail.hasPrefix("Invalid Diary configuration:")
    }

    /// Scheduled runs can be retried for their day; configuration problems need Settings instead.
    var retryDate: String? {
        scheduled == true && !configurationFailed ? date : nil
    }

    var label: String {
        switch effectiveState {
        case "failed": "Failed"
        case "running": "Running"
        case "interrupted": "Interrupted"
        case "empty": "No conversations"
        case "waiting": "Waiting for the day to close"
        case "existing": "Entry already exists"
        case "finished": "Finished"
        default: "Unknown status"
        }
    }

    var systemImage: String {
        switch effectiveState {
        case "finished", "existing": "checkmark.circle.fill"
        case "running": "clock.arrow.circlepath"
        case "waiting", "empty": "info.circle.fill"
        default: "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch effectiveState {
        case "finished", "existing": .green
        case "running": .accentColor
        case "waiting", "empty": .secondary
        default: .red
        }
    }

    var formattedTimestamp: String {
        guard let updatedAt else { return "" }
        let date = (try? Date(updatedAt, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true).timeZone(separator: .colon)))
            ?? (try? Date(updatedAt, strategy: .iso8601))
        return date?.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(Locale(identifier: "en_US"))) ?? ""
    }
}

struct DiaryEntry: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let url: URL
    let date: Date
    let sizeBytes: Int
    let modifiedAt: Date?

    var displayTitle: String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Locale(identifier: "en_US")))
    }

    var weekdaySubtitle: String {
        date.formatted(.dateTime.weekday(.wide).locale(Locale(identifier: "en_US")))
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
    }
}

struct StatusNotice: Equatable {
    enum Kind: Equatable {
        case info
        case success
        case error
    }

    let kind: Kind
    let title: String
    let detail: String

    var systemImage: String {
        switch kind {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    var tint: Color {
        switch kind {
        case .info: .accentColor
        case .success: .green
        case .error: .red
        }
    }
}

enum SettingsError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): message
        }
    }
}
