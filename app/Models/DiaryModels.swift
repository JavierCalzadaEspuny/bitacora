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
    var effort: String
    var dayStart: String
    var timezone: String
    var output: String
    var archive: String
    var instructionsFile: String

    enum CodingKeys: String, CodingKey {
        case provider
        case model
        case effort
        case dayStart = "day_start"
        case timezone
        case output
        case archive
        case instructionsFile = "instructions_file"
    }
}

struct ProviderCapabilities: Decodable, Equatable, Sendable {
    let agentsviewAvailable: Bool
    let providers: [ProviderInfo]

    enum CodingKeys: String, CodingKey {
        case agentsviewAvailable = "agentsview_available"
        case providers
    }
}

struct ProviderInfo: Decodable, Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let available: Bool
    let verified: Bool
    let efforts: [String]
    let models: [String]
    let caveat: String?

    static let fallback: [ProviderInfo] = [
        ProviderInfo(id: "codex", title: "Codex", available: false, verified: false,
                     efforts: ["low", "medium", "high", "xhigh", "max"], models: [], caveat: nil),
        ProviderInfo(id: "claude", title: "Claude Code", available: false, verified: false,
                     efforts: ["low", "medium", "high", "max"], models: ["sonnet", "opus", "haiku"], caveat: nil),
        ProviderInfo(id: "agy", title: "Antigravity", available: false, verified: false,
                     efforts: ["low", "medium", "high", "xhigh", "max"], models: [], caveat: nil),
        ProviderInfo(id: "dsh", title: "DeepSeek Harness", available: false, verified: false,
                     efforts: ["off", "low", "high", "max"], models: ["deepseek-flash", "deepseek-v4-pro"],
                     caveat: "DeepSeek can read outside the diary workspace. Verify the provider before scheduling."),
    ]
}

enum SourceDisplayNames {
    private static let names: [String: String] = [
        "codex": "Codex",
        "claude": "Claude Code",
        "claude-code": "Claude Code",
        "claude-ai": "Claude.ai",
        "agy": "Antigravity",
        "antigravity": "Antigravity",
        "antigravity-cli": "Antigravity CLI",
        "gemini": "Gemini",
        "gemini-cli": "Gemini CLI",
        "gemini-apps": "Gemini Apps",
        "dsh": "DeepSeek Harness",
        "deepseek-harness": "DeepSeek Harness",
        "deepseek-tui": "DeepSeek TUI",
    ]

    static func title(for sourceID: String) -> String {
        names[sourceID] ?? sourceID
    }
}

struct DiaryDayPreview: Decodable, Equatable, Sendable {
    struct Source: Decodable, Equatable, Sendable {
        let conversations: Int
        let messages: Int
    }

    struct Session: Decodable, Identifiable, Equatable, Sendable {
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

    var retryDate: String? {
        if configurationFailed { return nil }
        if scheduled == true { return date }
        guard scheduled == nil, isFailed else { return nil }
        return detail.split(separator: "\n").compactMap { line in
            guard line.count >= 18, line.dropFirst(10).hasPrefix(" failed.") else { return nil }
            let candidate = String(line.prefix(10))
            guard candidate.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil else { return nil }
            return candidate
        }.first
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
