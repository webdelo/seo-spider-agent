import Foundation
import Combine

/// AI Mode is deliberately independent from technical crawls.  It stores a
/// monitored brand, queries and search-specific options, rather than URLs
/// discovered during a crawl.
struct AISearchModeSettings {
    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "ai-search-mode-enabled") }
        set { UserDefaults.standard.set(newValue, forKey: "ai-search-mode-enabled") }
    }
}

enum AISearchEngine: String, Codable, CaseIterable, Identifiable, Hashable {
    case google = "Google Search"
    case googleAI = "Google AI Mode"
    case yandex = "Yandex Search"
    case alice = "Yandex Alice"
    case chatGPT = "ChatGPT"
    case perplexity = "Perplexity"
    case aliceGPT = "Alice AI (GPT)"
    case deepSeek = "DeepSeek"
    case claude = "Claude"
    case grok = "Grok"
    case gigaChat = "GigaChat"
    case qwen = "Qwen"
    case gemini = "Gemini"

    var id: String { rawValue }
    var shortTitle: String {
        switch self {
        case .google: "Google"
        case .googleAI: "Google AI Overview"
        case .yandex: "Yandex"
        case .alice: "Поиск с Алисой"
        case .chatGPT: "ChatGPT"
        case .perplexity: "Perplexity"
        case .aliceGPT: "Алиса AI (GPT)"
        case .deepSeek: "DeepSeek"
        case .claude: "Claude"
        case .grok: "Grok"
        case .gigaChat: "GigaChat"
        case .qwen: "Qwen"
        case .gemini: "Gemini"
        }
    }
    var group: Group {
        switch self {
        case .googleAI, .alice: .neuroAnswers
        case .chatGPT, .perplexity, .aliceGPT, .deepSeek, .claude, .grok, .gigaChat, .qwen, .gemini: .chatBots
        case .google, .yandex: .legacySearch
        }
    }
    /// Name of the provider mark bundled with the app.  We intentionally keep
    /// this local, so settings are usable offline and never request an image
    /// from a third-party service at runtime.
    var bundledIconName: String? {
        switch self {
        case .google: return "google"
        case .googleAI: return "google-ai-overview"
        case .yandex: return "yandex"
        case .alice, .aliceGPT: return "alise"
        case .chatGPT: return "openai"
        case .perplexity: return "perplexity"
        case .deepSeek: return "deepseek"
        case .claude: return "claude"
        case .grok: return "grok"
        case .qwen: return "qwen"
        case .gemini: return "gemini"
        case .gigaChat: return nil
        }
    }
    enum Group { case neuroAnswers, chatBots, legacySearch }
    static let neuroAnswerSystems: [AISearchEngine] = [.alice, .googleAI]
    static let chatBotSystems: [AISearchEngine] = [.chatGPT, .perplexity, .aliceGPT, .deepSeek, .claude, .grok, .gigaChat, .qwen, .gemini]
}

enum AISearchDevice: String, Codable, CaseIterable, Identifiable {
    case desktop = "Desktop"
    case mobile = "Mobile"
    var id: String { rawValue }
}

enum AISearchAuthorizationStatus: String, Codable, Hashable {
    case ready = "Ready"
    case signedIn = "Signed in"
    case signInRequired = "Sign-in required"
    case captcha = "CAPTCHA"
    case unknown = "Unknown"

    var displayName: String {
        switch self {
        case .ready: "Готово"
        case .signedIn: "Вошли"
        case .signInRequired: "Нужно войти"
        case .captcha: "CAPTCHA"
        case .unknown: "Не определено"
        }
    }
}

struct AISearchQuery: Identifiable, Codable, Hashable {
    var id = UUID()
    var phrase = ""
    /// Imported rank, a priority number, or any other short note supplied by
    /// the analyst.  It is intentionally not interpreted by the parser.
    var comment = ""
    /// Optional Topvisor-like cluster within a monitoring project.
    var folderID: UUID?
}

struct AISearchQueryFolder: Identifiable, Codable, Hashable {
    var id = UUID()
    var name = ""
    /// Analyst note for a whole cluster.  It is not sent to any AI system.
    var comment = ""

    enum CodingKeys: String, CodingKey { case id, name, comment }
    init(id: UUID = UUID(), name: String = "", comment: String = "") {
        self.id = id; self.name = name; self.comment = comment
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        comment = try c.decodeIfPresent(String.self, forKey: .comment) ?? ""
    }
}

struct AISearchProject: Identifiable, Codable, Hashable {
    var id = UUID()
    var name = ""
    var siteURL = "https://"
    var brandAliases: [String] = []
    var folders: [AISearchQueryFolder] = []
    var queries: [AISearchQuery] = []
    var engines: Set<AISearchEngine> = [.alice, .googleAI]
    var language = "ru"
    var country = "RU"
    var uule = ""
    var device: AISearchDevice = .desktop
    var proxyCountryCode = "DIRECT"
    /// Extra URL parameters are deliberately project-scoped.  Example:
    /// `safe=active&num=10`.  The parser whitelists neither names nor values,
    /// so these remain transparent and visible to the user.
    var extraGETParameters = ""
    var createdAt = Date()
    var updatedAt = Date()

    enum CodingKeys: String, CodingKey {
        case id, name, siteURL, brandAliases, folders, queries, engines, language, country, uule, device, proxyCountryCode, extraGETParameters, createdAt, updatedAt
    }
    init(id: UUID = UUID(), name: String = "", siteURL: String = "https://", brandAliases: [String] = [], folders: [AISearchQueryFolder] = [], queries: [AISearchQuery] = [], engines: Set<AISearchEngine> = [.alice, .googleAI], language: String = "ru", country: String = "RU", uule: String = "", device: AISearchDevice = .desktop, proxyCountryCode: String = "DIRECT", extraGETParameters: String = "", createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id; self.name = name; self.siteURL = siteURL; self.brandAliases = brandAliases; self.folders = folders; self.queries = queries; self.engines = engines; self.language = language; self.country = country; self.uule = uule; self.device = device; self.proxyCountryCode = proxyCountryCode; self.extraGETParameters = extraGETParameters; self.createdAt = createdAt; self.updatedAt = updatedAt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        siteURL = try c.decodeIfPresent(String.self, forKey: .siteURL) ?? "https://"
        brandAliases = try c.decodeIfPresent([String].self, forKey: .brandAliases) ?? []
        folders = try c.decodeIfPresent([AISearchQueryFolder].self, forKey: .folders) ?? []
        queries = try c.decodeIfPresent([AISearchQuery].self, forKey: .queries) ?? []
        engines = try c.decodeIfPresent(Set<AISearchEngine>.self, forKey: .engines) ?? [.alice, .googleAI]
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "ru"
        country = try c.decodeIfPresent(String.self, forKey: .country) ?? "RU"
        uule = try c.decodeIfPresent(String.self, forKey: .uule) ?? ""
        device = try c.decodeIfPresent(AISearchDevice.self, forKey: .device) ?? .desktop
        proxyCountryCode = try c.decodeIfPresent(String.self, forKey: .proxyCountryCode) ?? "DIRECT"
        extraGETParameters = try c.decodeIfPresent(String.self, forKey: .extraGETParameters) ?? ""
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? createdAt
    }
}

/// A lightweight task reference accepted from the local MCP server.  The
/// project itself is always loaded from local application storage, so browser
/// profiles, proxy credentials and query comments never travel via URL.
struct AISearchAutomationTask: Codable, Sendable {
    var projectID: UUID? = nil
    var siteURL: String = ""
}

struct AISearchResult: Identifiable, Codable, Hashable {
    var id = UUID()
    var queryID: UUID
    var query = ""
    var engine: AISearchEngine
    var requestURL = ""
    var brandMention = false
    var brandLink = false
    /// One-based position of the first project link in the answer/result list.
    /// `nil` means the answer did not expose a rankable project link.
    var positionInAnswer: Int?
    /// Google keeps a separate source panel/knowledge panel at the right.
    /// It must not be mixed into the answer text.
    var rightSideSources: [String] = []
    var answerText = ""
    var resultURLs: [String] = []
    var captchaDetected = false
    var authorizationStatus: AISearchAuthorizationStatus = .unknown
    /// Country used for this exact captured result. `DIRECT` means no proxy.
    var proxyCountryCode = "DIRECT"
    /// Local evidence image captured by the dedicated AI Search Chrome profile.
    var screenshotPath = ""
    var capturedAt = Date()
    var error = ""
    /// Additional retrieval data surfaced by ChatGPT/Alice transport events.
    /// It is opt-in in the visibility table and stored only locally.
    var hiddenMetrics = AISearchHiddenMetrics()

    enum CodingKeys: String, CodingKey {
        case id, queryID, query, engine, requestURL, brandMention, brandLink, positionInAnswer, rightSideSources, answerText, resultURLs, captchaDetected, authorizationStatus, proxyCountryCode, screenshotPath, capturedAt, error, hiddenMetrics
    }

    init(id: UUID = UUID(), queryID: UUID, query: String = "", engine: AISearchEngine, requestURL: String = "", brandMention: Bool = false, brandLink: Bool = false, positionInAnswer: Int? = nil, rightSideSources: [String] = [], answerText: String = "", resultURLs: [String] = [], captchaDetected: Bool = false, authorizationStatus: AISearchAuthorizationStatus = .unknown, proxyCountryCode: String = "DIRECT", screenshotPath: String = "", capturedAt: Date = Date(), error: String = "", hiddenMetrics: AISearchHiddenMetrics = .init()) {
        self.id = id; self.queryID = queryID; self.query = query; self.engine = engine; self.requestURL = requestURL; self.brandMention = brandMention; self.brandLink = brandLink; self.positionInAnswer = positionInAnswer; self.rightSideSources = rightSideSources; self.answerText = answerText; self.resultURLs = resultURLs; self.captchaDetected = captchaDetected; self.authorizationStatus = authorizationStatus; self.proxyCountryCode = proxyCountryCode; self.screenshotPath = screenshotPath; self.capturedAt = capturedAt; self.error = error; self.hiddenMetrics = hiddenMetrics
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        queryID = try c.decode(UUID.self, forKey: .queryID)
        query = try c.decodeIfPresent(String.self, forKey: .query) ?? ""
        engine = try c.decode(AISearchEngine.self, forKey: .engine)
        requestURL = try c.decodeIfPresent(String.self, forKey: .requestURL) ?? ""
        brandMention = try c.decodeIfPresent(Bool.self, forKey: .brandMention) ?? false
        brandLink = try c.decodeIfPresent(Bool.self, forKey: .brandLink) ?? false
        positionInAnswer = try c.decodeIfPresent(Int.self, forKey: .positionInAnswer)
        rightSideSources = try c.decodeIfPresent([String].self, forKey: .rightSideSources) ?? []
        answerText = try c.decodeIfPresent(String.self, forKey: .answerText) ?? ""
        resultURLs = try c.decodeIfPresent([String].self, forKey: .resultURLs) ?? []
        captchaDetected = try c.decodeIfPresent(Bool.self, forKey: .captchaDetected) ?? false
        authorizationStatus = try c.decodeIfPresent(AISearchAuthorizationStatus.self, forKey: .authorizationStatus) ?? (captchaDetected ? .captcha : .unknown)
        proxyCountryCode = try c.decodeIfPresent(String.self, forKey: .proxyCountryCode) ?? "DIRECT"
        screenshotPath = try c.decodeIfPresent(String.self, forKey: .screenshotPath) ?? ""
        capturedAt = try c.decodeIfPresent(Date.self, forKey: .capturedAt) ?? Date()
        error = try c.decodeIfPresent(String.self, forKey: .error) ?? ""
        hiddenMetrics = try c.decodeIfPresent(AISearchHiddenMetrics.self, forKey: .hiddenMetrics) ?? .init()
    }
}

struct AISearchHiddenMetrics: Codable, Hashable {
    var retrievedURLs: [String] = []
    var retrievedDomains: [String] = []
    var linkedDomains: [String] = []
    var citedDomains: [String] = []
    var rewrittenQuery = ""
    var queryFanOut: [String] = []
    var modelSlugs: [String] = []
    var mapSearchQueries: [String] = []
    /// Sanitised request bodies sent to ChatGPT's prepare endpoint.
    var prepareRequests: [String] = []
}

struct AISearchRun: Identifiable, Codable, Hashable {
    var id = UUID()
    var date = Date()
    var results: [AISearchResult] = []
    var error = ""
    /// Short, user-facing sequence of events from the browser run. Stored with
    /// the result so a completed run remains explainable after relaunch.
    var eventLog: [String] = []
    /// Local plain-text evidence log for this exact run.  The file remains
    /// available after app relaunch and may be shared independently.
    var logFilePath = ""
    /// Systems selected at the beginning of a run, preserved even if a run
    /// ends early.
    var engines: [AISearchEngine] = []

    enum CodingKeys: String, CodingKey { case id, date, results, error, eventLog, logFilePath, engines }
    init(id: UUID = UUID(), date: Date = Date(), results: [AISearchResult] = [], error: String = "", eventLog: [String] = [], logFilePath: String = "", engines: [AISearchEngine] = []) {
        self.id = id; self.date = date; self.results = results; self.error = error; self.eventLog = eventLog; self.logFilePath = logFilePath; self.engines = engines
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        date = try c.decodeIfPresent(Date.self, forKey: .date) ?? Date()
        results = try c.decodeIfPresent([AISearchResult].self, forKey: .results) ?? []
        error = try c.decodeIfPresent(String.self, forKey: .error) ?? ""
        eventLog = try c.decodeIfPresent([String].self, forKey: .eventLog) ?? []
        logFilePath = try c.decodeIfPresent(String.self, forKey: .logFilePath) ?? ""
        engines = try c.decodeIfPresent([AISearchEngine].self, forKey: .engines) ?? []
    }
}

/// A deliberately simple UTF-8 log so a run can be inspected outside the app.
/// It never contains credentials, cookies, full proxy authorization or CAPTCHA
/// tokens.
enum AISearchRunLogFile {
    static func create(project: AISearchProject, runID: UUID, startedAt: Date) -> URL? {
        let directory = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ShareSpider AI logs", isDirectory: true)
        guard let directory else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let stamp = startedAt.formatted(.dateTime.year().month(.twoDigits).day(.twoDigits).hour().minute().second())
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").replacingOccurrences(of: ", ", with: "_")
        let url = directory.appendingPathComponent("AI-run-\(stamp)-\(runID.uuidString.prefix(8)).log")
        let systems = project.engines.sorted { $0.shortTitle < $1.shortTitle }.map(\.shortTitle).joined(separator: ", ")
        let header = "ShareSpider AI monitoring log\nStarted: \(startedAt.formatted(date: .abbreviated, time: .standard))\nProject: \(project.name)\nSite: \(project.siteURL)\nSystems: \(systems)\nProxy country: \(project.proxyCountryCode)\n\n"
        do {
            try header.write(to: url, atomically: true, encoding: .utf8)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return url
        } catch { return nil }
    }

    static func append(_ text: String, to path: String) {
        guard !path.isEmpty, let handle = FileHandle(forWritingAtPath: path) else { return }
        defer { try? handle.close() }
        let timestamp = Date().formatted(date: .omitted, time: .standard)
        guard let data = "[\(timestamp)] \(text)\n".data(using: .utf8) else { return }
        try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    static func resultSummary(_ result: AISearchResult) -> String {
        let position = result.positionInAnswer.map(String.init) ?? "not found"
        let pageState: String
        if result.captchaDetected { pageState = "CAPTCHA" }
        else if !result.error.isEmpty { pageState = "error: \(result.error)" }
        else if result.answerText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { pageState = "empty response" }
        else { pageState = "response parsed" }
        let prepare = result.hiddenMetrics.prepareRequests.isEmpty ? "" : " · ChatGPT prepare POST: \(result.hiddenMetrics.prepareRequests.count)"
        return "\(result.engine.shortTitle) · prompt: \(result.query) · \(pageState) · position: \(position) · mention: \(result.brandMention ? "yes" : "no") · link: \(result.brandLink ? "yes" : "no")\(prepare)"
    }
}

@MainActor
final class AISearchProjectStore: ObservableObject {
    static let shared = AISearchProjectStore()
    @Published private(set) var projects: [AISearchProject] = []
    @Published private(set) var runs: [UUID: [AISearchRun]] = [:]
    private let projectsFile: URL
    private let runsFile: URL

    init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ShareSpider", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        projectsFile = directory.appendingPathComponent("ai-search-projects.json")
        runsFile = directory.appendingPathComponent("ai-search-runs.json")
        projects = (try? Data(contentsOf: projectsFile)).flatMap { try? JSONDecoder().decode([AISearchProject].self, from: $0) } ?? []
        runs = (try? Data(contentsOf: runsFile)).flatMap { try? JSONDecoder().decode([UUID: [AISearchRun]].self, from: $0) } ?? [:]
    }

    func add(_ project: AISearchProject) { projects.append(project); saveProjects() }
    func update(_ project: AISearchProject) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        var updated = project; updated.updatedAt = Date(); projects[index] = updated; saveProjects()
    }
    func remove(_ project: AISearchProject) {
        projects.removeAll { $0.id == project.id }; runs.removeValue(forKey: project.id)
        saveProjects(); saveRuns()
    }
    func append(run: AISearchRun, projectID: UUID) {
        runs[projectID, default: []].insert(run, at: 0); saveRuns()
    }
    /// Replaces an in-flight run in place. The runner calls this only after a
    /// small result batch, so the UI remains responsive while progress is
    /// still recoverable if a long multi-system run is interrupted.
    func upsert(run: AISearchRun, projectID: UUID) {
        if let index = runs[projectID]?.firstIndex(where: { $0.id == run.id }) {
            runs[projectID]?[index] = run
        } else {
            runs[projectID, default: []].insert(run, at: 0)
        }
        saveRuns()
    }
    func latestRun(for projectID: UUID) -> AISearchRun? { runs[projectID]?.first }
    func project(forSiteURL siteURL: String) -> AISearchProject? {
        let key = Self.siteKey(siteURL)
        return projects.first { Self.siteKey($0.siteURL) == key }
    }
    @discardableResult
    func enableForSEOProject(name: String, siteURL: String) -> AISearchProject {
        if let existing = project(forSiteURL: siteURL) { return existing }
        let folders = ["Новая группа 1", "Новая группа 2", "Новая группа 3", "Новая группа 4"].map { AISearchQueryFolder(name: $0) }
        let project = AISearchProject(name: name, siteURL: siteURL, brandAliases: [name].filter { !$0.isEmpty }, folders: folders)
        add(project)
        return project
    }
    private static func siteKey(_ raw: String) -> String {
        let normalized = raw.hasPrefix("http") ? raw : "https://\(raw)"
        return (URL(string: normalized)?.host ?? raw).lowercased().replacingOccurrences(of: "www.", with: "")
    }

    private func saveProjects() {
        guard let data = try? JSONEncoder().encode(projects) else { return }
        try? data.write(to: projectsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: projectsFile.path)
    }
    private func saveRuns() {
        guard let data = try? JSONEncoder().encode(runs) else { return }
        try? data.write(to: runsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: runsFile.path)
    }
}

/// Headless-in-the-app runner for a saved AI Visibility project.  It shares
/// exactly the same Playwright runner and persisted run history as the Start
/// AI button, while allowing Codex/MCP to queue a run without UI automation.
@MainActor
enum AISearchAutomation {
    static func runPendingTask() async {
        guard let task = AutomationBridge.consumeAISearchTask() else {
            AutomationBridge.writeAISearchTaskStatus(.init(state: "error", message: "No AI monitoring task payload was found."))
            return
        }
        let store = AISearchProjectStore.shared
        let project = task.projectID.flatMap { id in store.projects.first { $0.id == id } }
            ?? store.project(forSiteURL: task.siteURL)
        guard let project else {
            AutomationBridge.writeAISearchTaskStatus(.init(state: "error", message: "The requested AI Visibility project was not found."))
            return
        }

        let runID = UUID()
        let startedAt = Date()
        let logFilePath = AISearchRunLogFile.create(project: project, runID: runID, startedAt: startedAt)?.path ?? ""
        var partialResults: [AISearchResult] = []
        var eventLog: [String] = ["[\(startedAt.formatted(date: .omitted, time: .standard))] Automation task started."]
        AISearchRunLogFile.append(eventLog[0], to: logFilePath)
        AutomationBridge.writeAISearchTaskStatus(.init(state: "running", message: "Opening Chrome and starting \(project.name).", itemID: runID.uuidString))

        var report = await AISearchPlaywrightRunner.run(project: project, onProgress: { message in
            let event = "[\(Date().formatted(date: .omitted, time: .standard))] \(message)"
            await MainActor.run {
                eventLog.append(event)
                AISearchRunLogFile.append(event, to: logFilePath)
                AutomationBridge.writeAISearchTaskStatus(.init(state: "running", message: message, itemID: runID.uuidString))
            }
        }, onResult: { result in
            await MainActor.run {
                partialResults.append(result)
                let event = "[\(Date().formatted(date: .omitted, time: .standard))] \(AISearchRunLogFile.resultSummary(result))"
                eventLog.append(event)
                AISearchRunLogFile.append(event, to: logFilePath)
                store.upsert(run: AISearchRun(id: runID, date: startedAt, results: partialResults, eventLog: eventLog, logFilePath: logFilePath, engines: project.engines.sorted { $0.shortTitle < $1.shortTitle }), projectID: project.id)
            }
        })
        report.id = runID
        report.date = startedAt
        report.eventLog = eventLog
        report.logFilePath = logFilePath
        report.engines = project.engines.sorted { $0.shortTitle < $1.shortTitle }
        store.upsert(run: report, projectID: project.id)
        AutomationBridge.writeAISearchTaskStatus(.init(
            state: report.error.isEmpty ? "completed" : "error",
            message: report.error.isEmpty ? "AI monitoring completed: \(report.results.count) result(s)." : report.error,
            itemID: runID.uuidString
        ))
    }
}

/// Stored locally and never passed to a crawl request.  The AI search runner
/// only reports a challenge at present; it never sends a CAPTCHA to a third
/// party without an explicit future, user-confirmed action.
enum RuCaptchaKeyStore {
    private static var file: URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ShareSpider", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("rucaptcha-api-key.txt")
    }
    static func load() -> String { (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    static func save(_ value: String) {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { try? FileManager.default.removeItem(at: file); return }
        try? key.write(to: file, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    /// The key supplied for this local installation can be imported without
    /// putting it into source control or exposing it in logs.
    static func importDownloadsFileIfPresent() {
        guard load().isEmpty else { return }
        let source = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/rucaptcha.txt")
        guard let value = try? String(contentsOf: source, encoding: .utf8), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        save(value)
    }
}

enum AISearchPlaywrightRunner {
    private struct Payload: Codable {
        var project: AISearchProject
        var queries: [AISearchQuery]
        var proxy: DecodoRuntimeProxy?
        var progressPath: String
    }
    private struct Output: Codable { var results: [AISearchResult] = []; var error = "" }

    static func run(project: AISearchProject, onProgress: @escaping @Sendable (String) async -> Void = { _ in }, onResult: @escaping @Sendable (AISearchResult) async -> Void = { _ in }) async -> AISearchRun {
        guard let helper = helperURL() else { return AISearchRun(error: "The AI Search Playwright helper is unavailable.") }
        let queries = project.queries.filter { !$0.phrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !queries.isEmpty else { return AISearchRun(error: "Add or import at least one search query.") }
        guard !project.engines.isEmpty else { return AISearchRun(error: "Select at least one search engine.") }
        let input = FileManager.default.temporaryDirectory.appendingPathComponent("sharespider-ai-search-input-\(UUID().uuidString).json")
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("sharespider-ai-search-output-\(UUID().uuidString).json")
        let progress = FileManager.default.temporaryDirectory.appendingPathComponent("sharespider-ai-search-progress-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: input); try? FileManager.default.removeItem(at: output); try? FileManager.default.removeItem(at: progress) }
        let proxy: DecodoRuntimeProxy?
        switch DecodoProxy.runtime(countryCode: project.proxyCountryCode) {
        case .success(let value): proxy = value
        case .failure(let error): return AISearchRun(error: error.message)
        }
        guard let payload = try? JSONEncoder().encode(Payload(project: project, queries: queries, proxy: proxy, progressPath: progress.path)) else { return AISearchRun(error: "Could not prepare AI Search request.") }
        do { try payload.write(to: input, options: .atomic) } catch { return AISearchRun(error: error.localizedDescription) }

        let process = Process(); let errors = Pipe()
        let node = ChromeGSCPageIndexingSync.nodeLaunch()
        process.executableURL = node.executableURL
        // Node 26 can fail before the helper starts on memory-constrained Macs:
        // V8 reserves a large executable CodeRange for JIT compilation even
        // though AI Search spends its work in Chrome.  Disabling JIT for this
        // short-lived orchestration process avoids that reservation without
        // affecting the visible Chrome browser or captured results.
        process.arguments = node.argumentsPrefix + ["--jitless", helper.path, input.path, output.path]
        process.environment = ChromeGSCPageIndexingSync.playwrightEnvironment()
        process.standardError = errors
        do { try process.run() } catch { return AISearchRun(error: error.localizedDescription) }
        await onProgress("Chrome opened; preparing the selected systems.")
        var eventLog: [String] = ["Chrome opened; preparing the selected systems."]
        var progressOffset = 0
        func readProgress() async {
            guard let data = try? Data(contentsOf: progress), data.count > progressOffset else { return }
            let fresh = data.subdata(in: progressOffset..<data.count); progressOffset = data.count
            guard let text = String(data: fresh, encoding: .utf8) else { return }
            for line in text.split(separator: "\n") {
                guard let value = line.data(using: .utf8), let event = try? JSONDecoder().decode(AISearchProgressEvent.self, from: value), !event.message.isEmpty else { continue }
                eventLog.append(event.message); await onProgress(event.message)
                if let result = event.result { await onResult(result) }
            }
        }
        while process.isRunning {
            await readProgress()
            try? await Task.sleep(for: .milliseconds(350))
        }
        await readProgress()
        guard process.terminationStatus == 0 else {
            let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Playwright stopped unexpectedly."
            return AISearchRun(error: message, eventLog: eventLog)
        }
        guard let data = try? Data(contentsOf: output), let result = try? JSONDecoder().decode(Output.self, from: data) else {
            return AISearchRun(error: "Playwright did not return an AI Search report.", eventLog: eventLog)
        }
        let completed = result.results.filter { $0.error.isEmpty }.count
        let failed = result.results.count - completed
        eventLog.append("Run completed: \(completed) result(s) captured, \(failed) error(s).")
        await onProgress(eventLog.last!)
        return AISearchRun(results: result.results, error: result.error, eventLog: eventLog)
    }

    private static func helperURL() -> URL? {
        if let resources = Bundle.main.resourceURL {
            let installed = resources.appendingPathComponent("SEOSpiderAgent_ShareSpider.bundle/ai-search-monitor.mjs")
            if FileManager.default.fileExists(atPath: installed.path) { return installed }
        }
        return AppResources.url(forResource: "ai-search-monitor", withExtension: "mjs")
    }
}

private struct AISearchProgressEvent: Codable { var message: String; var result: AISearchResult? = nil }
