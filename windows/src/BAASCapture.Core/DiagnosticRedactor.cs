using System.Text.RegularExpressions;

namespace BAASCapture.Core;

/// <summary>
/// Redacts local user paths and sensitive tokens before copying diagnostic summaries.
/// </summary>
public static partial class DiagnosticRedactor
{
    [GeneratedRegex(@"/Users/[^/\s""']+")]
    private static partial Regex MacUserPathRegex();

    [GeneratedRegex(@"[A-Za-z]:\\Users\\[^\\\s""']+")]
    private static partial Regex WinUserPathRegex();

    [GeneratedRegex(@"(?i)(Bearer\s+)[A-Za-z0-9._\-]+")]
    private static partial Regex BearerTokenRegex();

    [GeneratedRegex(@"(?i)(token|secret|cookie|password)=[^&\s""']+")]
    private static partial Regex KeyValueSecretRegex();

    public static string Redact(string text)
    {
        if (string.IsNullOrEmpty(text)) return text;
        var outText = MacUserPathRegex().Replace(text, "/Users/<redacted>");
        outText = WinUserPathRegex().Replace(outText, @"C:\Users\<redacted>");
        outText = BearerTokenRegex().Replace(outText, "$1<redacted>");
        outText = KeyValueSecretRegex().Replace(outText, "$1=<redacted>");
        return outText;
    }
}
