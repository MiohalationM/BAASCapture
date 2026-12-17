import Foundation

public enum AppBrand {
    public static let displayName = "BAAS Capture"
    public static let asciiSlug = "baascapture"
    public static let bundleIdentifier = "io.github.miohalationm.baascapture"
    public static let defaultVersion = "0.4.0"
    public static let defaultBuild = "4"
    public static let copyright = "Copyright © 2026 MiohalationM"

    public static var marketingVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? defaultVersion
    }

    public static var buildNumber: String {
        (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? defaultBuild
    }

    public static var versionDisplay: String {
        "v\(marketingVersion) (\(buildNumber))"
    }

    public static func defaultsKey(_ suffix: String) -> String {
        "\(bundleIdentifier).\(suffix)"
    }
}
