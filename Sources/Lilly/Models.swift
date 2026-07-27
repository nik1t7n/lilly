import Foundation
import SwiftUI

enum AppAppearance: String, CaseIterable, Identifiable, Sendable {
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

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

enum SessionSeverity: Int, Codable, Comparable, Sendable {
    case missing = 0
    case normal = 1
    case warning = 2
    case action = 3

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    var title: String {
        switch self {
        case .normal: "Healthy"
        case .warning: "Growing"
        case .action: "Handoff recommended"
        case .missing: "File missing"
        }
    }

    var symbol: String {
        switch self {
        case .normal: "checkmark.circle"
        case .warning: "exclamationmark.triangle"
        case .action: "flame"
        case .missing: "questionmark.folder"
        }
    }
}

enum SessionScope: String, CaseIterable, Identifiable, Sendable {
    case active
    case attention
    case archive

    var id: String { rawValue }
    var title: String {
        switch self {
        case .active: "Active"
        case .attention: "Attention"
        case .archive: "Archive"
        }
    }

    var symbol: String {
        switch self {
        case .active: "list.bullet.rectangle"
        case .attention: "exclamationmark.triangle"
        case .archive: "archivebox"
        }
    }
}

enum SessionSort: String, CaseIterable, Identifiable, Sendable {
    case priority
    case size
    case activity

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct CodexSession: Identifiable, Hashable, Sendable {
    let id: String
    let rolloutPath: String
    let createdAt: Date
    let updatedAt: Date
    let cwd: String
    let title: String
    let preview: String
    let tokensUsed: Int64
    let archived: Bool
    let model: String?
    let reasoningEffort: String?
    let fileSize: Int64?
    let fileModifiedAt: Date?

    var projectName: String {
        URL(fileURLWithPath: cwd).lastPathComponent
    }

    func severity(warningBytes: Int64, actionBytes: Int64) -> SessionSeverity {
        guard let fileSize else { return .missing }
        if fileSize >= actionBytes { return .action }
        if fileSize >= warningBytes { return .warning }
        return .normal
    }
}

struct SizeSnapshot: Identifiable, Hashable, Sendable {
    let id: Int64
    let threadID: String
    let recordedAt: Date
    let bytes: Int64
}

struct AccountSummary: Sendable {
    var label = "Codex"
    var detail = "Connection not checked"
    var connected = false
    var rateLimitUsedPercent: Int?
}

struct CodexModelOption: Identifiable, Hashable, Sendable {
    struct Effort: Identifiable, Hashable, Sendable {
        let id: String
        let description: String
    }

    let id: String
    let displayName: String
    let description: String
    let isDefault: Bool
    let defaultEffort: String
    let efforts: [Effort]
}

enum AppConnectionState: Equatable, Sendable {
    case starting
    case connected
    case unavailable(String)

    var label: String {
        switch self {
        case .starting: "Connecting to Codex"
        case .connected: "Codex connected"
        case .unavailable(let reason): reason
        }
    }
}

enum LillyError: LocalizedError, Sendable {
    case codexNotFound
    case codexStopped
    case rpc(String)
    case invalidResponse(String)
    case database(String)
    case fileChanged
    case activeTurn
    case verification(String)

    var errorDescription: String? {
        switch self {
        case .codexNotFound: "Codex was not found. Select the Codex executable."
        case .codexStopped: "Codex App Server stopped."
        case .rpc(let message): "Codex: \(message)"
        case .invalidResponse(let message): "Invalid Codex response: \(message)"
        case .database(let message): "Could not read local sessions: \(message)"
        case .fileChanged: "The session changed during analysis. Scan it again."
        case .activeTurn: "Codex is still working in this session."
        case .verification(let message): "Handoff verification failed: \(message)"
        }
    }
}

extension Int64 {
    var lillyFileSize: String {
        formatted(.byteCount(style: .file).locale(Locale(identifier: "en")))
    }
}

extension Date {
    var lillyRelative: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "en")
        return formatter.localizedString(for: self, relativeTo: .now)
    }
}
