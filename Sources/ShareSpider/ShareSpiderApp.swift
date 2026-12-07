import SwiftUI
import Foundation
import Darwin

#if SEMANTIC_TRIPLES_TEST_RUNNER
@main
struct SemanticTriplesTestRunner {
    static func main() async {
        await SEOTextSemanticTriplesIntegrationTest.runFreshOriginalCards()
    }
}
#else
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
            || CommandLine.arguments.contains("--semantic-triples-clean-graph-test")
        if isSemanticTriplesTest {
            // Do not attach the runner to a SwiftUI scene: a raw executable
            // may have no activated window, in which case scene tasks never
            // begin. A detached task enters the MainActor only for store I/O.
            DispatchQueue.global(qos: .utility).async {
                Task { @MainActor in
                    await SEOTextSemanticTriplesIntegrationTest.run(
                        reuseGoogleArtifacts: CommandLine.arguments.contains("--semantic-triples-ai-retry")
                            || CommandLine.arguments.contains("--semantic-triples-restore-fallback")
                            || CommandLine.arguments.contains("--semantic-triples-clean-graph-test"),
                        rawOnly: CommandLine.arguments.contains("--semantic-triples-restore-fallback"),
                        optimizationOnly: CommandLine.arguments.contains("--semantic-triples-clean-graph-test")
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
#endif
