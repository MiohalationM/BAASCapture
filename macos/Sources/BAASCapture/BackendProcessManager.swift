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
            return "未找到带 OpenCV (cv2) 的 Python 环境，请在设置中指定 Python 路径。"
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

    static func resolvePythonBinary(preferred: String?) -> String? {
        let fm = FileManager.default
        var candidates: [String] = []
        if let preferred, !preferred.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            candidates.append((preferred as NSString).expandingTildeInPath)
        }
        if let envPy = ProcessInfo.processInfo.environment["BAAS_CAPTURE_PYTHON"], !envPy.isEmpty {
            candidates.append((envPy as NSString).expandingTildeInPath)
        }
        let home = NSHomeDirectory()
        candidates.append(contentsOf: [
            "\(home)/BAAS-Runtime/.venv/bin/python",
            "\(home)/BAAS-Runtime/.venv/bin/python3",
            "/Applications/BAAS/.venv/bin/python",
            "/opt/homebrew/bin/python3",
            "/usr/local/bin/python3",
            "/usr/bin/python3"
        ])

        for path in candidates {
            guard fm.isExecutableFile(atPath: path) else { continue }
            if pythonHasCV2(path) {
                return path
            }
        }
        return nil
    }

    private static func pythonHasCV2(_ pythonPath: String) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: pythonPath)
        p.arguments = ["-c", "import cv2, numpy"]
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

    func start(repoRoot: String, preferredPython: String?) async throws -> URL {
        stop()

        guard let scriptURL = Self.resolveBackendScript() else {
            throw BackendLaunchError.backendScriptNotFound
        }
        guard let pythonPath = Self.resolvePythonBinary(preferred: preferredPython) else {
            throw BackendLaunchError.pythonNotFound
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: pythonPath)
        proc.arguments = [
            "-u",
            scriptURL.path,
            "--host", "127.0.0.1",
            "--port", "0",
            "--repo", repoRoot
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
                    Thread.sleep(forTimeInterval: 0.04)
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
