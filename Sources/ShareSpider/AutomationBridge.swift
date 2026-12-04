import Foundation

/// File bridge between the native app and the local ShareSpider MCP server.
/// It deliberately stores only launch commands and progress, never credentials
/// or crawl content.
enum AutomationBridge {
    private static var directory: URL {
        let path = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ShareSpider", isDirectory: true)
        try? FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        return path
    }
    static var pendingProjectImportURL: URL { directory.appendingPathComponent("pending-project-import.txt") }
    static var batchStatusURL: URL { directory.appendingPathComponent("batch-status.json") }
    static var auditStatusURL: URL { directory.appendingPathComponent("audit-status.json") }
    static var pendingCommandURL: URL { directory.appendingPathComponent("pending-command.txt") }
    static var pendingBacklinkRulesURL: URL { directory.appendingPathComponent("pending-backlink-classification-rules.json") }
    static var pendingGSCBacklinkExportURL: URL { directory.appendingPathComponent("pending-gsc-backlinks.csv") }
    static var pendingGSCSiteReportURL: URL { directory.appendingPathComponent("pending-gsc-site-report.csv") }
    static var performanceLogURL: URL { directory.appendingPathComponent("performance-log.jsonl") }
    static var pendingAIAuditContextURL: URL { directory.appendingPathComponent("pending-ai-audit-context.json") }
    static var aiAuditResultURL: URL { directory.appendingPathComponent("ai-audit-result.json") }
    static var pendingSEOTextTaskURL: URL { directory.appendingPathComponent("pending-seo-text-task.json") }
    static var seoTextTaskStatusURL: URL { directory.appendingPathComponent("seo-text-task-status.json") }
    static var pendingAISearchTaskURL: URL { directory.appendingPathComponent("pending-ai-search-task.json") }
    static var aiSearchTaskStatusURL: URL { directory.appendingPathComponent("ai-search-task-status.json") }

    /// Minimal, credential-free status shared with the local MCP bridge.  The
    /// full report remains in the app's normal local storage.
    struct TaskStatus: Codable {
        var state: String
        var message: String
        var itemID: String = ""
        var updatedAt = Date()
    }

    static func writeAIAuditContext(_ data: Data) { try? data.write(to: pendingAIAuditContextURL, options: .atomic) }
    static func consumeAIAuditResult() -> Data? {
        guard let data = try? Data(contentsOf: aiAuditResultURL) else { return nil }
        try? FileManager.default.removeItem(at: aiAuditResultURL)
        return data
    }

    static func writeSEOTextTask(_ task: SEOTextAutomationTask) {
        guard let data = try? JSONEncoder().encode(task) else { return }
        try? data.write(to: pendingSEOTextTaskURL, options: .atomic)
    }
    static func consumeSEOTextTask() -> SEOTextAutomationTask? {
        guard let data = try? Data(contentsOf: pendingSEOTextTaskURL),
              let task = try? JSONDecoder().decode(SEOTextAutomationTask.self, from: data) else { return nil }
        try? FileManager.default.removeItem(at: pendingSEOTextTaskURL)
        return task
    }
    static func writeSEOTextTaskStatus(_ status: TaskStatus) {
        guard let data = try? JSONEncoder().encode(status) else { return }
        try? data.write(to: seoTextTaskStatusURL, options: .atomic)
    }

    static func writeAISearchTask(_ task: AISearchAutomationTask) {
        guard let data = try? JSONEncoder().encode(task) else { return }
        try? data.write(to: pendingAISearchTaskURL, options: .atomic)
    }
    static func consumeAISearchTask() -> AISearchAutomationTask? {
        guard let data = try? Data(contentsOf: pendingAISearchTaskURL),
              let task = try? JSONDecoder().decode(AISearchAutomationTask.self, from: data) else { return nil }
        try? FileManager.default.removeItem(at: pendingAISearchTaskURL)
        return task
    }
    static func writeAISearchTaskStatus(_ status: TaskStatus) {
        guard let data = try? JSONEncoder().encode(status) else { return }
        try? data.write(to: aiSearchTaskStatusURL, options: .atomic)
    }

    static func consumePendingProjectImport() -> String? {
        guard let value = try? String(contentsOf: pendingProjectImportURL), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        try? FileManager.default.removeItem(at: pendingProjectImportURL)
        return value
    }
    static func writeBatchStatus(_ status: BatchScenarioProgress) {
        guard let data = try? JSONEncoder().encode(status) else { return }
        try? data.write(to: batchStatusURL, options: .atomic)
    }
    struct AuditStatus: Codable {
        var site: String
        var state: String
        var checked: Int
        var problems: Int
        var missingReturnLinks: Int
        var examples: [String]
        var updatedAt: Date
    }
    static func writeAuditStatus(_ status: AuditStatus) {
        guard let data = try? JSONEncoder().encode(status) else { return }
        try? data.write(to: auditStatusURL, options: .atomic)
    }
    static func consumePendingCommand() -> URL? {
        guard let value = try? String(contentsOf: pendingCommandURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: value) else { return nil }
        try? FileManager.default.removeItem(at: pendingCommandURL)
        return url
    }
    static func consumePendingBacklinkRules() -> String? {
        guard let value = try? String(contentsOf: pendingBacklinkRulesURL, encoding: .utf8),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        try? FileManager.default.removeItem(at: pendingBacklinkRulesURL)
        return value
    }
    static func consumePendingGSCBacklinkExport() -> String? {
        guard let value = try? String(contentsOf: pendingGSCBacklinkExportURL, encoding: .utf8),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        try? FileManager.default.removeItem(at: pendingGSCBacklinkExportURL)
        return value
    }
    static func consumePendingGSCSiteReport() -> String? {
        guard let value = try? String(contentsOf: pendingGSCSiteReportURL, encoding: .utf8), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        try? FileManager.default.removeItem(at: pendingGSCSiteReportURL)
        return value
    }
    static func logPerformance(site: String, stage: String, duration: TimeInterval, urlCount: Int = 0) {
        struct Entry: Codable { var timestamp: Date; var site: String; var stage: String; var durationSeconds: Double; var urlCount: Int }
        guard let payload = try? JSONEncoder().encode(Entry(timestamp: Date(), site: site, stage: stage, durationSeconds: duration, urlCount: urlCount)) else { return }
        let line = payload + Data([10])
        if FileManager.default.fileExists(atPath: performanceLogURL.path), let handle = try? FileHandle(forWritingTo: performanceLogURL) {
            defer { try? handle.close() }; try? handle.seekToEnd(); try? handle.write(contentsOf: line)
        } else { try? line.write(to: performanceLogURL, options: .atomic) }
    }
}
