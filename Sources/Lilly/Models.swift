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

public struct ModelPricing: Sendable {
    public let modelName: String
    public let inputPricePerM: Double
    public let cachedInputPricePerM: Double
    public let outputPricePerM: Double

    public static func forModel(_ rawModel: String?) -> ModelPricing {
        let model = rawModel?.lowercased() ?? ""
        if model.contains("5.6-sol") {
            return ModelPricing(modelName: "GPT-5.6 Sol", inputPricePerM: 5.00, cachedInputPricePerM: 0.50, outputPricePerM: 30.00)
        } else if model.contains("5.6-terra") {
            return ModelPricing(modelName: "GPT-5.6 Terra", inputPricePerM: 2.50, cachedInputPricePerM: 0.25, outputPricePerM: 15.00)
        } else if model.contains("5.6-luna") {
            return ModelPricing(modelName: "GPT-5.6 Luna", inputPricePerM: 1.00, cachedInputPricePerM: 0.10, outputPricePerM: 6.00)
        } else if model.contains("5.5-pro") {
            return ModelPricing(modelName: "GPT-5.5 Pro", inputPricePerM: 30.00, cachedInputPricePerM: 3.00, outputPricePerM: 180.00)
        } else if model.contains("5.5") {
            return ModelPricing(modelName: "GPT-5.5", inputPricePerM: 5.00, cachedInputPricePerM: 0.50, outputPricePerM: 30.00)
        } else if model.contains("5.4-pro") {
            return ModelPricing(modelName: "GPT-5.4 Pro", inputPricePerM: 30.00, cachedInputPricePerM: 3.00, outputPricePerM: 180.00)
        } else if model.contains("5.4-mini") {
            return ModelPricing(modelName: "GPT-5.4 Mini", inputPricePerM: 0.75, cachedInputPricePerM: 0.075, outputPricePerM: 4.50)
        } else if model.contains("5.4-nano") {
            return ModelPricing(modelName: "GPT-5.4 Nano", inputPricePerM: 0.20, cachedInputPricePerM: 0.02, outputPricePerM: 1.25)
        } else if model.contains("5.4") {
            return ModelPricing(modelName: "GPT-5.4", inputPricePerM: 2.50, cachedInputPricePerM: 0.25, outputPricePerM: 15.00)
        } else if model.contains("4o-mini") {
            return ModelPricing(modelName: "GPT-4o Mini", inputPricePerM: 0.15, cachedInputPricePerM: 0.075, outputPricePerM: 0.60)
        } else if model.contains("o3-mini") {
            return ModelPricing(modelName: "o3-mini", inputPricePerM: 1.10, cachedInputPricePerM: 0.55, outputPricePerM: 4.40)
        } else if model.contains("4o") {
            return ModelPricing(modelName: "GPT-4o", inputPricePerM: 2.50, cachedInputPricePerM: 1.25, outputPricePerM: 10.00)
        } else if model.contains("claude") {
            return ModelPricing(modelName: "Claude 3.5 Sonnet", inputPricePerM: 3.00, cachedInputPricePerM: 0.30, outputPricePerM: 15.00)
        } else {
            return ModelPricing(modelName: rawModel?.isEmpty == false ? rawModel! : "GPT-5.4 / Standard", inputPricePerM: 2.50, cachedInputPricePerM: 0.25, outputPricePerM: 15.00)
        }
    }
}

public enum HandoffLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case english = "en"
    case russian = "ru"
    case chinese = "zh"
    case spanish = "es"
    case german = "de"
    case french = "fr"
    case japanese = "ja"
    case portuguese = "pt"
    case italian = "it"
    case korean = "ko"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .english: "English"
        case .russian: "Русский (Russian)"
        case .chinese: "中文 (Chinese)"
        case .spanish: "Español (Spanish)"
        case .german: "Deutsch (German)"
        case .french: "Français (French)"
        case .japanese: "日本語 (Japanese)"
        case .portuguese: "Português (Portuguese)"
        case .italian: "Italiano (Italian)"
        case .korean: "한국어 (Korean)"
        }
    }

    public var promptInstruction: String {
        switch self {
        case .english:
            "CRITICAL LANGUAGE INSTRUCTION: Generate the entire context handoff document, all section headers, summaries, and next task instructions strictly in ENGLISH, regardless of the language used in the source chat."
        case .russian:
            "КРИТИЧЕСКАЯ ИНСТРУКЦИЯ ПО ЯЗЫКУ: Сгенерируй весь документ передачи контекста, все заголовки разделов, сводки и инструкции к следующей задаче строго на РУССКОМ языке, независимо от языка исходного чата."
        case .chinese:
            "重要语言指令：无论原始对话使用何种语言，请务必使用中文生成完整的上下文交接文档、所有章节标题、摘要和下一个任务说明。"
        case .spanish:
            "INSTRUCCIÓN DE IDIOMA CRÍTICA: Genera todo el documento de transferencia de contexto, encabezados de sección, resúmenes y descripciones de la siguiente tarea estrictamente en ESPAÑOL, independientemente del idioma del chat original."
        case .german:
            "WICHTIGE SPRACHANWEISUNG: Generiere das gesamte Kontext-Übergabedokument, alle Abschnittsüberschriften, Zusammenfassungen und Anweisungen für den nächsten Schritt strikt auf DEUTSCH, unabhängig von der Sprache des ursprünglichen Chats."
        case .french:
            "INSTRUCTION LINGUISTIQUE CRITIQUE : Générez l'ensemble du document de transfert de contexte, tous les en-têtes de section, résumés et instructions pour la prochaine étape strictement en FRANÇAIS, quelle que soit la langue du chat d'origine."
        case .japanese:
            "重要な言語指示：元のチャットの言語に関係なく、コンテキスト引き継ぎドキュメント全体のすべてのセクション見出し、要約、次のタスク指示を厳密に日本語で生成してください。"
        case .portuguese:
            "INSTRUÇÃO DE IDIOMA CRÍTICA: Gere todo o documento de transferência de contexto, todos os cabeçalhos de seção, resumos e instruções de tarefas estritamente em PORTUGUÊS, independentemente do idioma do chat original."
        case .italian:
            "ISTRUZIONE DI LINGUA CRITICA: Genera l'intero documento di trasferimento del contesto, tutte le intestazioni delle sezioni, i riepiloghi e le istruzioni sui compiti successivi strettamente in ITALIANO, indipendentemente dalla lingua della chat di origine."
        case .korean:
            "중요 언어 지침: 원본 대화 언어에 관계없이 전체 컨텍스트 인계 문서, 모든 섹션 제목, 요약 및 다음 작업 지침을 엄격하게 한국어로 작성하십시오."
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
