import SwiftUI
import Foundation

@main
struct ShareSpiderApp: App {
    @StateObject private var licence = LicenseManager()
    init() {
        // The integration runner deliberately uses the same stored cards as
        // the app, but it must not be rejected just because the normal UI is
        // open and collecting positions in another process.
        let isSemanticTriplesTest = CommandLine.arguments.contains("--semantic-triples-test")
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
            .task {
                // A repeatable integration test: it deliberately goes through
                // the same extractor and persistent store as the UI button.
                guard CommandLine.arguments.contains("--semantic-triples-test") else { return }
                await SEOTextSemanticTriplesIntegrationTest.run()
                NSApp.terminate(nil)
            }
        }
        .windowStyle(.automatic)
    }
}
