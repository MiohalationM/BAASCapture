import Foundation

/// Portable, zero-personal-path environment helpers for BAAS contributors across diverse setups.
public enum EnvironmentSupport {
    /// Returns true if `path` looks like a valid `blue_archive_auto_script` checkout
    /// containing `src/images/<locale>/x_y_range/`.
    public static func isValidBAASRepo(at path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let expanded = (trimmed as NSString).expandingTildeInPath
        let imagesRoot = (expanded as NSString).appendingPathComponent("src/images")
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: imagesRoot) else {
            return false
        }
        for entry in entries {
            let xyPath = ((imagesRoot as NSString).appendingPathComponent(entry) as NSString)
                .appendingPathComponent("x_y_range")
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: xyPath, isDirectory: &isDir), isDir.boolValue {
                return true
            }
        }
        return false
    }

    /// Normalize a directory path (expand tilde & standardize symlinks/trailing slashes).
    public static func normalizePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath).standardizedFileURL.path
    }

    /// Lexically remove dot segments without resolving a venv's python symlink to its base interpreter.
    public static func pythonExecutablePath(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath).standardized.path
    }

    /// Deduplicate and prepend a repository path to the recent-repos history list.
    public static func updateRecentRepos(_ current: [String], adding path: String, limit: Int = 8) -> [String] {
        let norm = normalizePath(path)
        guard !norm.isEmpty else { return Array(current.prefix(limit)) }
        var result: [String] = [norm]
        for item in current {
            let n = normalizePath(item)
            if !n.isEmpty && !result.contains(n) {
                result.append(n)
            }
            if result.count >= limit { break }
        }
        return result
    }

    /// Auto-discover valid `blue_archive_auto_script` checkouts across standard developer locations.
    /// Bounded shallow scan only — no hardcoded usernames or personal folder names.
    public static func discoverBAASRepos(
        saved: String?,
        recent: [String] = [],
        envRepo: String? = ProcessInfo.processInfo.environment["BAAS_REPO_ROOT"],
        homeDir: String = NSHomeDirectory()
    ) -> [String] {
        var candidates: [String] = []
        if let saved, !saved.isEmpty { candidates.append(saved) }
        if let envRepo, !envRepo.isEmpty { candidates.append(envRepo) }
        candidates.append(contentsOf: recent)

        let directRoots = [
            "\(homeDir)/blue_archive_auto_script",
            "\(homeDir)/Projects/blue_archive_auto_script",
            "\(homeDir)/Developer/blue_archive_auto_script",
            "\(homeDir)/Code/blue_archive_auto_script",
            "\(homeDir)/Workspace/blue_archive_auto_script",
            "\(homeDir)/workspace/blue_archive_auto_script",
            "\(homeDir)/src/blue_archive_auto_script",
            "\(homeDir)/Desktop/blue_archive_auto_script",
            "/Applications/BAAS/blue_archive_auto_script"
        ]
        candidates.append(contentsOf: directRoots)

        // One-level bounded check inside common workspace parent folders (e.g. ~/Projects/<group>/blue_archive_auto_script)
        let fm = FileManager.default
        let workspaceParents = [
            "\(homeDir)/Projects",
            "\(homeDir)/Developer",
            "\(homeDir)/Code",
            "\(homeDir)/Workspace"
        ]
        for parent in workspaceParents {
            guard let children = try? fm.contentsOfDirectory(atPath: parent) else { continue }
            for child in children.sorted() where !child.hasPrefix(".") {
                let nested = ((parent as NSString).appendingPathComponent(child) as NSString)
                    .appendingPathComponent("blue_archive_auto_script")
                candidates.append(nested)
            }
        }

        var found: [String] = []
        for raw in candidates {
            let norm = normalizePath(raw)
            if !norm.isEmpty && !found.contains(norm) && isValidBAASRepo(at: norm) {
                found.append(norm)
            }
        }
        return found
    }

    /// Build a portable MCP JSON config snippet without hardcoding `--repo`.
    /// Every MCP tool dynamically accepts `repo` from the AI workspace or falls back to the live HUD repo.
    public static func buildPortableMCPJSON(pythonPath: String, mcpScriptPath: String) -> String {
        let py = escapeJSON(pythonPath)
        let script = escapeJSON(mcpScriptPath)
        return """
        {
          "mcpServers": {
            "baas-capture": {
              "command": "\(py)",
              "args": ["\(script)"]
            }
          }
        }
        """
    }

    /// Build a one-line CLI registration command for Claude Code (`claude mcp add`).
    public static func buildClaudeMCPCommand(pythonPath: String, mcpScriptPath: String) -> String {
        "claude mcp add baas-capture -- \(shellQuote(pythonPath)) \(shellQuote(mcpScriptPath))"
    }

    /// Build a one-line command that creates a dedicated lightweight venv with OpenCV + NumPy
    /// inside Application Support, which BAAS Capture automatically discovers on retry.
    public static func buildPythonSetupCommand() -> String {
        """
        VENV="$HOME/Library/Application Support/BAASCapture/.venv" && (command -v uv >/dev/null && uv venv "$VENV" && uv pip install --python "$VENV/bin/python" opencv-python-headless numpy || (python3 -m venv "$VENV" && "$VENV/bin/pip" install -U opencv-python-headless numpy))
        """
    }

    private static func escapeJSON(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private static func shellQuote(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }
}
