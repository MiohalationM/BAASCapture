namespace BAASCapture.Core;

public static class AppBrand
{
    public const string DisplayName = "BAAS Capture";
    public const string AsciiSlug = "baascapture";
    public const string BundleIdentifier = "io.github.miohalationm.baascapture";
    public const string DefaultVersion = "0.6.0";
    public const string DefaultBuild = "6";
    public const string Copyright = "Copyright © 2026 MiohalationM";

    public static string VersionDisplay => $"v{DefaultVersion} ({DefaultBuild})";
}
