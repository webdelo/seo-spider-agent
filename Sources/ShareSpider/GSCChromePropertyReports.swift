import Foundation

/// Property-level reports that are visible only in the authenticated Search
/// Console UI.  They intentionally remain outside URL and Issues: their scope
/// is Google's whole property, rather than the URLs in one local crawl.
struct GSCChromePropertyReports: Codable, Hashable {
    struct Metric: Codable, Hashable, Identifiable {
        var id: String { "\(group)|\(label)" }
        var group: String
        var label: String
        var value: String
    }
    var target: String
    var fetchedAt = Date()
    var metrics: [Metric] = []

    static func load(target: String) -> GSCChromePropertyReports? {
        try? JSONDecoder().decode(Self.self, from: Data(contentsOf: file(target)))
    }
    static func save(_ value: GSCChromePropertyReports) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: file(value.target), options: .atomic)
    }
    private static func file(_ target: String) -> URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShareSpider/gsc-property-reports", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let host = (URL(string: target.contains("://") ? target : "https://\(target)")?.host ?? target)
            .replacingOccurrences(of: "[^A-Za-z0-9.-]", with: "_", options: .regularExpression)
        return directory.appendingPathComponent("\(host).json")
    }
}

@MainActor
final class ChromeGSCPropertyReportsSync {
    static let shared = ChromeGSCPropertyReportsSync()
    private init() {}
    private var process: Process?
    private var statusTask: Task<Void, Never>?

    private var root: URL {
        let value = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShareSpider/gsc-chrome", isDirectory: true)
        try? FileManager.default.createDirectory(at: value, withIntermediateDirectories: true)
        return value
    }
    private var outputURL: URL { root.appendingPathComponent("gsc-property-reports.json") }
    private var statusURL: URL { root.appendingPathComponent("gsc-property-reports-status.json") }

    func start(target: String, progress: @escaping @MainActor (String, Int, Int) -> Void, completion: @escaping @MainActor (Result<GSCChromePropertyReports, Error>) -> Void) {
        guard process == nil else { return }
        guard let helper = installedHelper(named: "gsc-chrome-property-reports.mjs")
                ?? AppResources.url(forResource: "gsc-chrome-property-reports", withExtension: "mjs") else {
            completion(.failure(SyncError.helperUnavailable)); return
        }
        try? FileManager.default.removeItem(at: outputURL)
        try? FileManager.default.removeItem(at: statusURL)
        let task = Process()
        let node = ChromeGSCPageIndexingSync.nodeLaunch()
        task.executableURL = node.executableURL
        task.arguments = node.argumentsPrefix + [helper.path, "--target", target, "--output", outputURL.path, "--status", statusURL.path]
        task.environment = ChromeGSCPageIndexingSync.playwrightEnvironment()
        let stderr = Pipe(); task.standardError = stderr
        do { try task.run(); process = task } catch { completion(.failure(error)); return }
        progress("Reading Crawl stats, Search performance and AI search in the existing ShareSpider Chrome session", 1, 4)
        statusTask?.cancel()
        statusTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if let message = self?.readStatus() { progress(message, 2, 4) }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
        task.terminationHandler = { [weak self] ended in
            let message = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                guard let self else { return }
                if self.process === ended { self.process = nil }
                self.statusTask?.cancel(); self.statusTask = nil
                guard ended.terminationStatus == 0,
                      let data = try? Data(contentsOf: self.outputURL),
                      let report = try? JSONDecoder().decode(GSCChromePropertyReports.self, from: data) else {
                    completion(.failure(SyncError.failed(message.isEmpty ? "Chrome did not return the property reports." : message))); return
                }
                GSCChromePropertyReports.save(report)
                progress("Search Console property reports imported", 4, 4)
                completion(.success(report))
            }
        }
    }

    private func installedHelper(named name: String) -> URL? {
        guard let resources = Bundle.main.resourceURL else { return nil }
        let value = resources.appendingPathComponent("SEOSpiderAgent_ShareSpider.bundle", isDirectory: true).appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: value.path) ? value : nil
    }
    private func readStatus() -> String? {
        guard let data = try? Data(contentsOf: statusURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return json["message"] as? String
    }
    enum SyncError: LocalizedError {
        case helperUnavailable, failed(String)
        var errorDescription: String? { switch self { case .helperUnavailable: "The local Chrome Search Console reports helper is unavailable."; case .failed(let value): value } }
    }
}
