import Foundation
import AppKit

/// AI Search uses one visible, persistent ShareSpider-only browser profile per
/// macOS account. It never borrows the user's everyday Chrome session.
enum AIChromeProfile {
    static let profileDirectory = "Default"
    static let debuggingPort = 9235

    static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/ShareSpider/AIChromeProfile", isDirectory: true)
    }

    static var profile: URL { root.appendingPathComponent(profileDirectory, isDirectory: true) }

    static var locationDescription: String {
        "\(root.path) · separate from your personal Chrome profile"
    }

    static var isCreated: Bool {
        FileManager.default.fileExists(atPath: profile.path)
    }

    /// Opens Chrome with the exact profile and CDP port used by AI Search.
    /// The user signs in to AI services here once; sessions remain local.
    static func open() throws {
        let chrome = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        guard FileManager.default.fileExists(atPath: chrome.path) else {
            throw ProfileError.chromeNotInstalled
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = chrome
        process.arguments = [
            "--remote-debugging-port=\(debuggingPort)",
            "--user-data-dir=\(root.path)",
            "--profile-directory=\(profileDirectory)",
            "--new-window",
            "--no-first-run",
            "--no-default-browser-check"
        ]
        try process.run()
    }

    static func revealInFinder() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([root])
    }

    enum ProfileError: LocalizedError {
        case chromeNotInstalled

        var errorDescription: String? {
            switch self {
            case .chromeNotInstalled: "Google Chrome was not found in /Applications. Install Google Chrome, then open AI Chrome Profile again."
            }
        }
    }
}
