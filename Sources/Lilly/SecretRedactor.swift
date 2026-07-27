import Foundation

struct SecretRedactor: Sendable {
    struct Result: Sendable {
        let text: String
        let replacements: Int
    }

    private let patterns: [(NSRegularExpression, String)]

    init() {
        let definitions = [
            (#"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----"#, "[REDACTED:private-key]"),
            (#"\b(sk-[A-Za-z0-9_-]{20,}|gh[pousr]_[A-Za-z0-9_]{20,})\b"#, "[REDACTED:token]"),
            (#"(?i)\b(Bearer\s+)[A-Za-z0-9._~+/=-]{16,}"#, "$1[REDACTED:bearer-token]"),
            (#"(?i)\b(api[_-]?key|access[_-]?token|refresh[_-]?token|password|secret)\b\s*[:=]\s*['\"]?[^\s'\",}]{8,}"#, "$1=[REDACTED:credential]"),
            (#"(?i)\b(postgres(?:ql)?|mysql|mongodb(?:\+srv)?|redis)://[^\s]+"#, "[REDACTED:connection-string]")
        ]
        patterns = definitions.compactMap { pattern, replacement in
            guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
            return (regex, replacement)
        }
    }

    func redact(_ value: String) -> Result {
        var text = value
        var replacements = 0
        for (regex, replacement) in patterns {
            let range = NSRange(text.startIndex..., in: text)
            replacements += regex.numberOfMatches(in: text, range: range)
            text = regex.stringByReplacingMatches(in: text, range: range, withTemplate: replacement)
        }
        return Result(text: text, replacements: replacements)
    }
}

