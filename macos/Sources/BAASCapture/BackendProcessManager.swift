import Foundation
import BAASCaptureCore

enum BackendLaunchError: Error, LocalizedError {
    case backendScriptNotFound
    case pythonNotFound
    case launchTimedOut(String)
    case exitedEarly(Int32, String)

    var errorDescription: String? {
        switch self {
        case .backendScriptNotFound:
            return "未找到共享后端脚本 backend/server.py。"
        case .pythonNotFound:
            return "未找到带 OpenCV (cv2) 与 NumPy 的 Python 环境，可复制命令一键建环境或手动指定路径。"
        case .launchTimedOut(let log):
            return "本地后端启动超时。\(log.isEmpty ? "" : "\n\(log)")"
        case .exitedEarly(let code, let log):
            return "本地后端异常退出 (code \(code))。\(log.isEmpty ? "" : "\n\(log)")"
        }
    }
}

/// Manages the lifecycle of the shared cross-platform Python backend subprocess.
/// Guarantees clean termination when the macOS shell exits.
final class BackendProcessManager: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private(set) var baseURL: URL?

    deinit {
        stop()
    }

    static func resolveBackendScript() -> URL? {
        let fm = FileManager.default
        if let resURL = Bundle.main.resourceURL {
            let bundled = resURL.appendingPathComponent("backend/server.py")
            if fm.fileExists(atPath: bundled.path) {
                return bundled
            }
        }
        // Development / SwiftPM run lookup relative to executable or ~/Projects
        let home = NSHomeDirectory()
        let candidates = [
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("../backend/server.py").standardized,
            URL(fileURLWithPath: fm.currentDirectoryPath).appendingPathComponent("backend/server.py").standardized,
            URL(fileURLWithPath: "\(home)/Projects/BAASCapture/backend/server.py")
        ]
        for url in candidates where fm.fileExists(atPath: url.path) {
            return url
        }
        return nil
    }

    static func resolvePythonBinary(preferred: String?, repoRoot: String? = nil) -> String? {
        let fm = FileManager.default
        let env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        var rawCandidates: [String] = []

        if let preferred, !preferred.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            rawCandidates.append((preferred as NSString).expandingTildeInPath)
        }
        if let envPy = env["BAAS_CAPTURE_PYTHON"], !envPy.isEmpty {
            rawCandidates.append((envPy as NSString).expandingTildeInPath)
        }
        if let repoRoot, !repoRoot.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let normRepo = (repoRoot as NSString).expandingTildeInPath
            rawCandidates.append(contentsOf: [
                "\(normRepo)/.venv/bin/python",
                "\(normRepo)/.venv/bin/python3",
                "\(normRepo)/venv/bin/python",
                "\(normRepo)/venv/bin/python3"
            ])
        }
        // Dedicated app venv (created by the 1-click setup snippet)
        rawCandidates.append(contentsOf: [
            "\(home)/Library/Application Support/BAASCapture/.venv/bin/python",
            "\(home)/Library/Application Support/BAASCapture/.venv/bin/python3"
        ])
        // Common BAAS runtime & standard Python environment managers
        if let venv = env["VIRTUAL_ENV"], !venv.isEmpty {
            rawCandidates.append("\(venv)/bin/python")
        }
        if let conda = env["CONDA_PREFIX"], !conda.isEmpty {
            rawCandidates.append("\(conda)/bin/python")
        }
        rawCandidates.append(contentsOf: [
            "\(home)/BAAS-Runtime/.venv/bin/python",
            "\(home)/BAAS-Runtime/.venv/bin/python3",
            "/Applications/BAAS/.venv/bin/python",
            "\(home)/.pyenv/shims/python3",
            "\(home)/miniforge3/bin/python3",
            "\(home)/miniconda3/bin/python3",
            "\(home)/anaconda3/bin/python3",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ])

        var seen = Set<String>()
        for path in rawCandidates {
            let norm = URL(fileURLWithPath: path).standardizedFileURL.path
            guard seen.insert(norm).inserted else { continue }
            guard fm.isExecutableFile(atPath: norm) else { continue }
            if pythonHasCV2(norm) {
                return norm
            }
        }
        return nil
    }

    private static func pythonHasCV2(_ pythonPath: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: pythonPath)
        // Use find_spec (~20ms) instead of loading full cv2 C++ shared library (~220ms)
        p.arguments = [
            "-c",
            "import importlib.util, sys; sys.exit(0 if importlib.util.find_spec('cv2') and importlib.util.find_spec('numpy') else 1)"
        ]
        p.standardOutput = Pipe()
        p.standardError = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus == 0
        } catch {
            return false
        }
    }

    func start(repoRoot: String, preferredPython: String?, cachedPython: String? = nil) async throws -> (url: URL, pythonPath: String) {
        stop()

        guard let scriptURL = Self.resolveBackendScript() else {
            throw BackendLaunchError.backendScriptNotFound
        }

        // Fast warm-start path: launch preferred or last-known-good Python directly without spawning a probe subprocess.
        // server.py validates cv2/numpy via ~1ms find_spec and exits with code 42 if missing.
        let fm = FileManager.default
        let fastCandidate: String? = {
            if let pref = preferredPython?.trimmingCharacters(in: .whitespacesAndNewlines), !pref.isEmpty {
                let norm = URL(fileURLWithPath: (pref as NSString).expandingTildeInPath).standardizedFileURL.path
                return fm.isExecutableFile(atPath: norm) ? norm : nil
            }
            if let cached = cachedPython?.trimmingCharacters(in: .whitespacesAndNewlines), !cached.isEmpty {
                let norm = URL(fileURLWithPath: (cached as NSString).expandingTildeInPath).standardizedFileURL.path
                return fm.isExecutableFile(atPath: norm) ? norm : nil
            }
            return nil
        }()

        if let fastCandidate {
            do {
                let url = try await launchServer(scriptURL: scriptURL, pythonPath: fastCandidate, repoRoot: repoRoot)
                return (url, fastCandidate)
            } catch BackendLaunchError.exitedEarly(42, _) {
                // Cached/preferred interpreter no longer has cv2/numpy — fall back to full discovery.
            }
        }

        guard let pythonPath = Self.resolvePythonBinary(preferred: preferredPython, repoRoot: repoRoot) else {
            throw BackendLaunchError.pythonNotFound
        }

        let url = try await launchServer(scriptURL: scriptURL, pythonPath: pythonPath, repoRoot: repoRoot)
        return (url, pythonPath)
    }

    private func launchServer(scriptURL: URL, pythonPath: String, repoRoot: String) async throws -> URL {
        stop()

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = [
            "-u",
            scriptURL.path,
            "--host", "127.0.0.1",
            "--port", "0",
            "--repo", repoRoot,
            "--parent-pid", String(ProcessInfo.processInfo.processIdentifier)
        ]
        var env = ProcessInfo.processInfo.environment
        let existingPath = env["PATH"] ?? "/usr/bin:/bin"
        if !existingPath.contains("/opt/homebrew/bin") {
            env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:\(existingPath)"
        }
        proc.environment = env

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        proc.standardOutput = stdoutPipe
        proc.standardError = stderrPipe

        try proc.run()

        lock.withLock {
            self.process = proc
        }

        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let deadline = Date().addingTimeInterval(10.0)
                var stdoutBuffer = Data()
                let readHandle = stdoutPipe.fileHandleForReading
                var finished = false

                while Date() < deadline {
                    if !proc.isRunning {
                        let errData = stderrPipe.fileHandleForReading.availableData
                        let errText = String(data: errData, encoding: .utf8) ?? ""
                        finished = true
                        continuation.resume(throwing: BackendLaunchError.exitedEarly(proc.terminationStatus, errText))
                        return
                    }
                    let chunk = readHandle.availableData
                    if !chunk.isEmpty {
                        stdoutBuffer.append(chunk)
                        if let text = String(data: stdoutBuffer, encoding: .utf8) {
                            for line in text.components(separatedBy: .newlines) {
                                if line.hasPrefix("READY ") {
                                    let urlStr = line.replacingOccurrences(of: "READY ", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
                                    if let url = URL(string: urlStr) {
                                        self.lock.lock()
                                        self.baseURL = url
                                        self.lock.unlock()
                                        finished = true
                                        // Drain pipes asynchronously to prevent buffer deadlock
                                        readHandle.readabilityHandler = { handle in
                                            _ = handle.availableData
                                        }
                                        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
                                            _ = handle.availableData
                                        }
                                        continuation.resume(returning: url)
                                        return
                                    }
                                }
                            }
                        }
                    }
                    Thread.sleep(forTimeInterval: 0.01)
                }

                if !finished {
                    self.stop()
                    let errData = stderrPipe.fileHandleForReading.availableData
                    let errText = String(data: errData, encoding: .utf8) ?? ""
                    continuation.resume(throwing: BackendLaunchError.launchTimedOut(errText))
                }
            }
        }
    }

    func stop() {
        lock.lock()
        let proc = self.process
        self.process = nil
        self.baseURL = nil
        lock.unlock()

        guard let proc, proc.isRunning else { return }
        proc.terminate()
        let deadline = Date().addingTimeInterval(1.5)
        while proc.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if proc.isRunning {
            kill(proc.processIdentifier, SIGKILL)
        }
    }
}
