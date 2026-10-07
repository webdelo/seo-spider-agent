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
            defer { try? FileManager.default.removeItem(at: resultURL) }

            process.executableURL = executable
            process.arguments = [
                "exec", "--sandbox", "danger-full-access",
                "--skip-git-repo-check", "--ephemeral",
                "--output-last-message", resultURL.path,
                prompt
            ]
            // Codex can emit a sizeable diagnostic stream. A Pipe that nobody
            // drains eventually fills and blocks the child process forever.
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice

            do { try process.run() } catch { return nil }
            let deadline = Date().addingTimeInterval(timeout)
            while process.isRunning && Date() < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !process.isRunning, process.terminationStatus == 0 else {
                if process.isRunning { process.terminate() }
                return nil
            }
            return try? String(contentsOf: resultURL, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }
}
