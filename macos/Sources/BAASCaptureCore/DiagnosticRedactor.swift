import Foundation

/// Redacts local user paths and sensitive tokens before copying diagnostic summaries.
public enum DiagnosticRedactor {
    public static func redact(_ text: String) -> String {
        var out = text
        let patterns: [(String, String)] = [
            (#"/Users/[^/\s\"']+"#, "/Users/<redacted>"),
            (#"C:\\Users\\[^\\\s\"']+"#, "C:\\Users\\<redacted>"),
            (#"(?i)(Bearer\s+)[A-Za-z0-9._\-]+"#, "$1<redacted>"),
            (#"(?i)(token|secret|cookie|password)=[^&\s\"']+"#, "$1=<redacted>")
        ]
        for (pattern, replacement) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let range = NSRange(out.startIndex..., in: out)
                out = regex.stringByReplacingMatches(in: out, range: range, withTemplate: replacement)
            }
        }
        return out
    }
}
