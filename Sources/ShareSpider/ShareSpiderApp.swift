import SwiftUI
import Foundation
import Darwin

@main
struct ShareSpiderApp: App {
    @StateObject private var licence = LicenseManager()
    init() {
        // The integration runner deliberately uses the same stored cards as
        // the app, but it must not be rejected just because the normal UI is
        // open and collecting positions in another process.
        let isSemanticTriplesTest = CommandLine.arguments.contains("--semantic-triples-test")
            || CommandLine.arguments.contains("--semantic-triples-ai-retry")
            || CommandLine.arguments.contains("--semantic-triples-restore-fallback")
        if isSemanticTriplesTest {
            // A raw SwiftPM executable has no restored scene state, so a
            // scene-attached `.task` can be skipped before its first window is
            // activated. Schedule the runner directly on the application run
            // loop instead. This keeps the test fully non-interactive.
            DispatchQueue.main.async {
                Task { @MainActor in
                    await SEOTextSemanticTriplesIntegrationTest.run(
                        reuseGoogleArtifacts: CommandLine.arguments.contains("--semantic-triples-ai-retry")
                            || CommandLine.arguments.contains("--semantic-triples-restore-fallback"),
                        rawOnly: CommandLine.arguments.contains("--semantic-triples-restore-fallback")
                    )
                    exit(EXIT_SUCCESS)
                }
            }
            return
        }
        if !isSemanticTriplesTest && !SingleInstance.shared.acquire() {
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }
    // This is intentionally a `Window`, not a `WindowGroup`: ShareSpider is a
    // single-workspace app.  `WindowGroup` lets macOS create another crawler
    // window whenever the app is opened again or receives a URL command.
    var body: some Scene {
        Window("SEOSpiderAgent", id: "main") {
            Group {
                if licence.state == .licensed || licence.state == .offlineGrace {
                    ContentView().environmentObject(licence).frame(minWidth: 1100, minHeight: 700)
                } else {
                    LicenseGateView(licence: licence).frame(minWidth: 560, minHeight: 520)
                }
            }
        }
        .windowStyle(.automatic)
    }
}
