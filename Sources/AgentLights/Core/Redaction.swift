import Foundation

private let patterns: [NSRegularExpression] = [
    #"(?i)-----BEGIN [^-]*PRIVATE KEY-----.*"#,
    #"(?i)\b(?:sk-[a-z0-9_-]{8,}|AIza[a-z0-9_-]{12,}|gh[pousr]_[a-z0-9_-]{8,}|github_pat_[a-z0-9_-]{8,}|xox[baprs]-[a-z0-9-]{8,}|AKIA[A-Z0-9]{12,}|eyJ[\w-]+\.[\w-]+(?:\.[\w-]*)?)"#,
    #"(?i)(?:bearer\s+|(?:password|passwd|authorization|token|api[ _-]?key|secret)["']?\s*(?:=|:|\bis\b)\s*["']?)(?:bearer\s+)?[^,\s"']+"#,
    #"(?i)https?://[^\s/]+:[^\s/]+@[^\s]+"#,
    #"\b[A-Za-z0-9_+/=-]{48,}\b"#,
].compactMap { try? NSRegularExpression(pattern: $0) }

func safeText(_ value: String, _ limit: Int) -> String {
    var text = String(value.prefix(1024)).unicodeScalars.filter {
        !CharacterSet.controlCharacters.contains($0) || CharacterSet.whitespacesAndNewlines.contains($0)
    }.split(whereSeparator: { CharacterSet.whitespacesAndNewlines.contains($0) })
        .map(String.init).joined(separator: " ")
    for pattern in patterns {
        text = pattern.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text),
            withTemplate: "[hidden]")
    }
    return String(text.prefix(limit))
}

/// Preserve the layout and length of recorded messages. Task labels use safeText separately.
func chatText(_ value: String) -> String {
    var text = String(
        value.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) || $0 == "\n" || $0 == "\t"
        })
    if text.contains("PRIVATE KEY-----") { return "[private key hidden]" }
    for pattern in patterns {
        text = pattern.stringByReplacingMatches(
            in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "[hidden]")
    }
    return text
}
