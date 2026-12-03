import Foundation

/// Shared launcher for the Codex CLI bundled with ChatGPT/Codex or installed
/// separately. Keeping discovery in one place prevents AI Audit stages from
/// silently using different, outdated executable paths.
enum CodexCLI {
    private static let executablePaths = [
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/Applications/ChatGPT.app/Contents/Resources/codex",
        "/Applications/Codex.app/Contents/Resources/codex",
        "/opt/homebrew/bin/codex",
        "/usr/local/bin/codex"
    ]

    nonisolated static func executableURL() -> URL? {
        executablePaths
            .first(where: { FileManager.default.isExecutableFile(atPath: $0) })
            .map(URL.init(fileURLWithPath:))
    }

    static func run(prompt: String, timeout: TimeInterval = 300) async -> String? {
        await Task.detached(priority: .utility) {
            guard let executable = executableURL() else { return nil as String? }
            let process = Process()
            let resultURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("sharespider-codex-\(UUID().uuidString).txt")
            let diagnosticsURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("sharespider-codex-error-\(UUID().uuidString).txt")
            defer { try? FileManager.default.removeItem(at: resultURL); try? FileManager.default.removeItem(at: diagnosticsURL) }

            process.executableURL = executable
            process.arguments = [
                "exec", "--sandbox", "danger-full-access",
                "--skip-git-repo-check", "--ephemeral",
                "--output-last-message", resultURL.path,
                prompt
            ]
            // Codex can emit a sizeable diagnostic stream. A Pipe that nobody
            // drains eventually fills and blocks the child process forever;
            // a temporary file both prevents that and preserves a useful
            // quota/authentication diagnostic for the UI.
            process.standardOutput = FileHandle.nullDevice
            FileManager.default.createFile(atPath: diagnosticsURL.path, contents: nil)
            let diagnosticsHandle = try? FileHandle(forWritingTo: diagnosticsURL)
            process.standardError = diagnosticsHandle ?? FileHandle.nullDevice
            defer { try? diagnosticsHandle?.close() }

            do { try process.run() } catch { return nil }
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning && Date() < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !process.isRunning, process.terminationStatus == 0 else {
                if process.isRunning { process.terminate() }
                let diagnostic = (try? String(contentsOf: diagnosticsURL, encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if diagnostic.isEmpty { return nil }
                return "AI-анализ не получен: Codex CLI: \(diagnostic.prefix(1_200))"
            }
            return try? String(contentsOf: resultURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }
}
