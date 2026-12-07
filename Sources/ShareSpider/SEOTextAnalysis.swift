import Foundation
import SwiftUI
import SwiftSoup
import AppKit

// MARK: - Persistent text-analysis data

struct SEOTextAnalysisHeading: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var level: Int
    var text: String
}

struct SEOTextAnalysisDocument: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var url = ""
    var isOwnPage = false
    var statusCode: Int? = nil
    var title = ""
    var metaDescription = ""
    var headings: [SEOTextAnalysisHeading] = []
    /// The original response is retained locally so a later interface can let
    /// the user re-select the meaningful DOM blocks without downloading again.
    var sourceHTML = ""
    /// Markdown entered by the user for a draft / own-page comparison.  It is
    /// kept separately from the cleaned text so the author can return to the
    /// original document and edit it without losing formatting.
    var markdownSource: String? = nil
    /// Body copy without H1–H6.  It is persisted separately so Text n-grams
    /// and their density never count headings a second time.  Optional values
    /// keep analyses saved by earlier app versions readable.
    var bodyText: String? = nil
    var normalizedBodyText: String? = nil
    var bodyWordCount: Int? = nil
    var cleanText = ""
    var normalizedText = ""
    var wordCount = 0
    var meaningfulWordCount = 0
    var receivedAt = Date()
    var error = ""

    var host: String { URL(string: url)?.host ?? url }
    var statusLabel: String {
        if let reason = SEOTextAnalysisEligibility.exclusionReason(for: self) { return reason }
        if let statusCode { return "HTTP \(statusCode)" }
        return "Получено"
    }
}

struct SEOTextAnalysis: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var createdAt = Date()
    var updatedAt = Date()
    var name = ""
    var mainQuery = ""
    var additionalQueries = ""
    var language = "Auto"
    var region = ""
    var competitorURLs: [String] = []
    var ownURL = ""
    var targetWordCount: Int? = nil
    var minimumIntersections = 3
    /// Separate threshold for AI entities; two independent competitor pages
    /// are enough to surface a useful semantic concept by default.
    var entityMinimumIntersections: Int? = nil
    /// `false` means density uses all words, as specified in the default
    /// calculation method. The option is persisted per analysis.
    var densityWithoutStopWords = false
    var medianIncludesZero = false
    /// `nil` keeps compatibility with analyses saved before the calculation
    /// selector existed and means the competitor-median volume mode.
    var recommendationUsesOwnTextVolume: Bool? = nil
    var bm25K1 = 2.0
    var bm25B = 0.75
    var documents: [SEOTextAnalysisDocument] = []
    var processingLog: [String] = []
    var error = ""
    var isComplete = false

    var competitorDocuments: [SEOTextAnalysisDocument] { documents.filter { !$0.isOwnPage } }
    var includedCompetitorDocuments: [SEOTextAnalysisDocument] {
        competitorDocuments.filter { SEOTextAnalysisEligibility.exclusionReason(for: $0) == nil }
    }
    var ownDocument: SEOTextAnalysisDocument? { documents.first { $0.isOwnPage } }
    var successfulDocuments: [SEOTextAnalysisDocument] {
        documents.filter { SEOTextAnalysisEligibility.exclusionReason(for: $0) == nil }
    }
}

/// Payload accepted from the local ShareSpider MCP bridge.  URLs and analysis
/// settings are the same inputs shown in the SEO TXT “New analysis” sheet;
/// no page text, cookies or browser credentials are passed through the bridge.
struct SEOTextAutomationTask: Codable, Sendable {
    var name: String = ""
    var ownURL: String = ""
    var competitorURLs: [String] = []
    var mainQuery: String = ""
    var additionalQueries: [String] = []
    var language: String = "Auto"
    var region: String = ""
    var targetWordCount: Int? = nil
    var minimumIntersections: Int = 3
}

struct SEOTextEntity: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    /// Google Knowledge Graph MID when Cloud NLP supplied one. Ordinary
    /// common-noun entities intentionally have no synthetic external ID.
    var googleKnowledgeGraphID: String? = nil
    var type = "Other"
    var relevance = "Review Required"
    var status = "Review Required"
    var competitorDocumentIDs: [UUID] = []
    var presentOnMyWebsite = false
    var evidence: [String] = []
    var recommendation = ""
}

/// A source is deliberately retained after normalization: it lets an editor
/// audit the original assertion instead of trusting an opaque AI grouping.
struct SEOTextSemanticTripleSource: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var documentID: UUID
    var url: String
    var sentence: String
}

struct SEOTextSemanticTriple: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var subject = ""
    var predicate = ""
    var object = ""
    var competitorDocumentIDs: [UUID] = []
    /// Present / Absent / Partial / Contradicts / Not checked.
    var ownStatus = "Not checked"
    var sources: [SEOTextSemanticTripleSource] = []
    var recommendation = ""
    /// Optional so saved analyses created before priority scoring decode safely.
    var priority: String? = nil
}

/// A source-backed relation selected by the configured AI provider. The model
/// returns an existing triple ID, so it cannot invent a new fact.
struct SEOTextAITripleRecommendation: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var sourceDocumentID: UUID
    var sourceURL: String
    var subject: String
    var predicate: String
    var object: String
    var reason = ""
    /// P0 is most important; P3 is contextual.  Kept as a String for
    /// backwards-compatible decoding of already saved recommendation rows.
    var priority = "P2"
}

struct SEOTextAIOpinionOptions: Codable, Hashable, Sendable {
    var includeNGrams = true
    var includeTextMetrics = true
    var includeHeadings = true
    var includeTitle = true
    var includeMissingEntities = true
    var includeSemanticTriples = true
    var question = "Проанализируй страницу относительно конкурентов. Назови приоритетные смысловые и текстовые доработки, которые действительно следуют из данных."
}

struct SEOTextHistoricalMetric: Codable, Hashable, Sendable {
    var count: Int
    var recommended: Int
}

struct SEOTextAnalysisSnapshot: Codable, Hashable, Identifiable, Sendable {
    var id = UUID()
    var capturedAt = Date()
    var label = "Съём"
    var note = ""
    var wordCount = 0
    var unigrams: [String: SEOTextHistoricalMetric] = [:]
    var bigrams: [String: SEOTextHistoricalMetric] = [:]
    var trigrams: [String: SEOTextHistoricalMetric] = [:]

    func metrics(for mode: SEOTextNGramMode) -> [String: SEOTextHistoricalMetric] {
        switch mode { case .uni: return unigrams; case .bi: return bigrams; case .tri: return trigrams }
    }
}

enum SEOTextAnalysisStoreError: LocalizedError {
    case noURLs
    case tooManyURLs
    case invalidURLs([String])

    var errorDescription: String? {
        switch self {
        case .noURLs: return "Добавьте хотя бы один URL конкурента."
        case .tooManyURLs: return "За один анализ можно добавить не более 20 URL конкурентов."
        case .invalidURLs(let values): return "Некорректные URL: \(values.joined(separator: ", "))"
        }
    }
}

/// Entry point for `sharespider://seo-text`.  Keeping this outside a SwiftUI
/// view lets a task start even when the SEO TXT tab is not currently visible.
@MainActor
enum SEOTextAutomation {
    static func runPendingTask() async {
        guard let task = AutomationBridge.consumeSEOTextTask() else {
            AutomationBridge.writeSEOTextTaskStatus(.init(state: "error", message: "No SEO TXT task payload was found."))
            return
        }
        AutomationBridge.writeSEOTextTaskStatus(.init(state: "running", message: "Creating SEO TXT analysis."))
        let result = await SEOTextAnalysisStore.shared.runAutomationTask(task)
        switch result {
        case .success(let analysis):
            let failures = analysis.documents.filter { !$0.error.isEmpty }.count
            AutomationBridge.writeSEOTextTaskStatus(.init(
                state: "completed",
                message: "SEO TXT analysis completed: \(analysis.documents.count - failures)/\(analysis.documents.count) pages parsed.",
                itemID: analysis.id.uuidString
            ))
        case .failure(let error):
            AutomationBridge.writeSEOTextTaskStatus(.init(state: "error", message: error.localizedDescription))
        }
    }
}

@MainActor
final class SEOTextAnalysisStore: ObservableObject {
    static let shared = SEOTextAnalysisStore()
    @Published private(set) var analyses: [SEOTextAnalysis] = []
    @Published private(set) var headingAIReports: [UUID: String] = [:]
    @Published private(set) var entities: [UUID: [SEOTextEntity]] = [:]
    @Published private(set) var semanticTriples: [UUID: [SEOTextSemanticTriple]] = [:]
    @Published private(set) var googleNLPArtifacts: [UUID: [GoogleNLPDocumentArtifact]] = [:]
    @Published private(set) var aiTripleRecommendations: [UUID: [SEOTextAITripleRecommendation]] = [:]
    @Published private(set) var trackedKeywords: [UUID: String] = [:]
    @Published private(set) var briefs: [UUID: String] = [:]
    @Published private(set) var aiOpinionReports: [UUID: String] = [:]
    @Published private(set) var aiOpinionOptions: [UUID: SEOTextAIOpinionOptions] = [:]
    @Published private(set) var historySnapshots: [UUID: [SEOTextAnalysisSnapshot]] = [:]
    @Published private(set) var ngramRowsCache: [String: [SEOTextNGramRow]] = [:]
    private let file: URL
    private let headingReportsFile: URL
    private let entitiesFile: URL
    private let semanticTriplesFile: URL
    private let googleNLPArtifactsFile: URL
    private let aiTripleRecommendationsFile: URL
    private let trackedKeywordsFile: URL
    private let briefsFile: URL
    private let aiOpinionReportsFile: URL
    private let aiOpinionOptionsFile: URL
    private let historySnapshotsFile: URL
    private let ngramRowsCacheFile: URL
    private let sourceHTMLDirectory: URL
    private var activeOwnRebuilds = Set<UUID>()
    private var activeCompetitorRebuilds = Set<UUID>()
    private var saveTask: Task<Void, Never>?

    init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShareSpider", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        file = directory.appendingPathComponent("seo-text-analyses.json")
        headingReportsFile = directory.appendingPathComponent("seo-text-heading-ai-reports.json")
        entitiesFile = directory.appendingPathComponent("seo-text-entities.json")
        semanticTriplesFile = directory.appendingPathComponent("seo-text-semantic-triples.json")
        googleNLPArtifactsFile = directory.appendingPathComponent("seo-text-google-nlp-artifacts.json")
        aiTripleRecommendationsFile = directory.appendingPathComponent("seo-text-ai-triple-recommendations.json")
        trackedKeywordsFile = directory.appendingPathComponent("seo-text-tracked-keywords.json")
        briefsFile = directory.appendingPathComponent("seo-text-content-briefs.json")
        aiOpinionReportsFile = directory.appendingPathComponent("seo-text-ai-opinions.json")
        aiOpinionOptionsFile = directory.appendingPathComponent("seo-text-ai-opinion-options.json")
        historySnapshotsFile = directory.appendingPathComponent("seo-text-history-snapshots.json")
        ngramRowsCacheFile = directory.appendingPathComponent("seo-text-ngram-cache.json")
        sourceHTMLDirectory = directory.appendingPathComponent("seo-text-source-html", isDirectory: true)
        try? FileManager.default.createDirectory(at: sourceHTMLDirectory, withIntermediateDirectories: true)
        analyses = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([SEOTextAnalysis].self, from: $0) } ?? []
        headingAIReports = (try? Data(contentsOf: headingReportsFile)).flatMap { try? JSONDecoder().decode([UUID: String].self, from: $0) } ?? [:]
        entities = (try? Data(contentsOf: entitiesFile)).flatMap { try? JSONDecoder().decode([UUID: [SEOTextEntity]].self, from: $0) } ?? [:]
        semanticTriples = (try? Data(contentsOf: semanticTriplesFile)).flatMap { try? JSONDecoder().decode([UUID: [SEOTextSemanticTriple]].self, from: $0) } ?? [:]
        googleNLPArtifacts = (try? Data(contentsOf: googleNLPArtifactsFile)).flatMap { try? JSONDecoder().decode([UUID: [GoogleNLPDocumentArtifact]].self, from: $0) } ?? [:]
        aiTripleRecommendations = (try? Data(contentsOf: aiTripleRecommendationsFile)).flatMap { try? JSONDecoder().decode([UUID: [SEOTextAITripleRecommendation]].self, from: $0) } ?? [:]
        trackedKeywords = (try? Data(contentsOf: trackedKeywordsFile)).flatMap { try? JSONDecoder().decode([UUID: String].self, from: $0) } ?? [:]
        briefs = (try? Data(contentsOf: briefsFile)).flatMap { try? JSONDecoder().decode([UUID: String].self, from: $0) } ?? [:]
        aiOpinionReports = (try? Data(contentsOf: aiOpinionReportsFile)).flatMap { try? JSONDecoder().decode([UUID: String].self, from: $0) } ?? [:]
        aiOpinionOptions = (try? Data(contentsOf: aiOpinionOptionsFile)).flatMap { try? JSONDecoder().decode([UUID: SEOTextAIOpinionOptions].self, from: $0) } ?? [:]
        historySnapshots = (try? Data(contentsOf: historySnapshotsFile)).flatMap { try? JSONDecoder().decode([UUID: [SEOTextAnalysisSnapshot]].self, from: $0) } ?? [:]
        ngramRowsCache = (try? Data(contentsOf: ngramRowsCacheFile)).flatMap { try? JSONDecoder().decode([String: [SEOTextNGramRow]].self, from: $0) } ?? [:]
        // One-time migration from the former monolithic archive.  The index
        // remains small; original HTML stays available on disk per page.
        if archiveSourceHTMLAndStripFromMemory() { saveImmediately() }
        refreshSavedBriefsIfNeeded()
    }

    func add(_ analysis: SEOTextAnalysis) { var value = analysis; archiveSourceHTMLAndStrip(&value); analyses.insert(value, at: 0); save() }
    func update(_ analysis: SEOTextAnalysis) {
        guard let index = analyses.firstIndex(where: { $0.id == analysis.id }) else { return }
        var value = analysis; archiveSourceHTMLAndStrip(&value)
        analyses[index] = value; invalidateNGramCache(for: analysis.id); save()
    }
    func remove(_ analysis: SEOTextAnalysis) { analyses.removeAll { $0.id == analysis.id }; headingAIReports.removeValue(forKey: analysis.id); entities.removeValue(forKey: analysis.id); semanticTriples.removeValue(forKey: analysis.id); googleNLPArtifacts.removeValue(forKey: analysis.id); aiTripleRecommendations.removeValue(forKey: analysis.id); trackedKeywords.removeValue(forKey: analysis.id); briefs.removeValue(forKey: analysis.id); aiOpinionReports.removeValue(forKey: analysis.id); aiOpinionOptions.removeValue(forKey: analysis.id); historySnapshots.removeValue(forKey: analysis.id); invalidateNGramCache(for: analysis.id); try? FileManager.default.removeItem(at: sourceHTMLDirectory.appendingPathComponent(analysis.id.uuidString, isDirectory: true)); save(); saveHeadingReports(); saveEntities(); saveSemanticTriples(); saveGoogleNLPArtifacts(); saveAITripleRecommendations(); saveTrackedKeywords(); saveBriefs(); saveAIOpinionReports(); saveAIOpinionOptions(); saveHistorySnapshots() }
    func setHeadingAIReport(_ report: String, for analysisID: UUID) {
        headingAIReports[analysisID] = report
        saveHeadingReports()
    }
    func setEntities(_ values: [SEOTextEntity], for analysisID: UUID) { entities[analysisID] = values; saveEntities() }
    func setSemanticTriples(_ values: [SEOTextSemanticTriple], for analysisID: UUID) { semanticTriples[analysisID] = values; saveSemanticTriples() }
    func setGoogleNLPArtifacts(_ values: [GoogleNLPDocumentArtifact], for analysisID: UUID) { googleNLPArtifacts[analysisID] = values; saveGoogleNLPArtifacts() }
    func setAITripleRecommendations(_ values: [SEOTextAITripleRecommendation], for analysisID: UUID) { aiTripleRecommendations[analysisID] = values; saveAITripleRecommendations() }
    func setTrackedKeywords(_ value: String, for analysisID: UUID) { trackedKeywords[analysisID] = value; invalidateNGramCache(for: analysisID); saveTrackedKeywords() }
    func setBrief(_ value: String, for analysisID: UUID) { briefs[analysisID] = value; saveBriefs() }

    /// Briefs are persisted snapshots. When their presentation/calculation
    /// rules change, rebuild existing snapshots from the saved analysis data
    /// so users do not need to reopen every card and press the button again.
    private func refreshSavedBriefsIfNeeded() {
        let versionKey = "seo-text-content-brief-format-version"
        let currentVersion = 7
        guard UserDefaults.standard.integer(forKey: versionKey) < currentVersion else { return }
        for analysis in analyses where briefs[analysis.id] != nil {
            briefs[analysis.id] = SEOTextContentBriefBuilder.make(
                analysis: analysis,
                trackedKeywords: trackedKeywords[analysis.id] ?? "",
                entities: entities[analysis.id] ?? [],
                semanticTriples: semanticTriples[analysis.id] ?? [],
                aiTripleRecommendations: aiTripleRecommendations[analysis.id] ?? [],
                googleArtifacts: googleNLPArtifacts[analysis.id] ?? [],
                headingsReport: headingAIReports[analysis.id]
            )
        }
        saveBriefs()
        UserDefaults.standard.set(currentVersion, forKey: versionKey)
    }
    func setAIOpinionReport(_ value: String, for analysisID: UUID) { aiOpinionReports[analysisID] = value; saveAIOpinionReports() }
    func setAIOpinionOptions(_ value: SEOTextAIOpinionOptions, for analysisID: UUID) { aiOpinionOptions[analysisID] = value; saveAIOpinionOptions() }
    func appendHistorySnapshot(_ snapshot: SEOTextAnalysisSnapshot, for analysisID: UUID) {
        var values = historySnapshots[analysisID] ?? []
        values.append(snapshot)
        historySnapshots[analysisID] = Array(values.sorted { $0.capturedAt > $1.capturedAt }.prefix(20))
        saveHistorySnapshots()
    }
    func setHistorySnapshotNote(_ note: String, snapshotID: UUID, for analysisID: UUID) {
        guard var snapshots = historySnapshots[analysisID], let index = snapshots.firstIndex(where: { $0.id == snapshotID }) else { return }
        snapshots[index].note = String(note.prefix(180))
        historySnapshots[analysisID] = snapshots
        saveHistorySnapshots()
    }
    func cachedNGramRows(for key: String) -> [SEOTextNGramRow]? { ngramRowsCache[key] }
    func setCachedNGramRows(_ rows: [SEOTextNGramRow], for key: String) {
        ngramRowsCache[key] = rows
        if ngramRowsCache.count > 36 {
            let retained = ngramRowsCache.sorted { $0.key > $1.key }.prefix(24)
            ngramRowsCache = Dictionary(uniqueKeysWithValues: retained.map { ($0.key, $0.value) })
        }
        saveNGramRowsCache()
    }
    func invalidateNGramCache(for analysisID: UUID) {
        let prefix = analysisID.uuidString + "|"
        // Cache formats are versioned; the analysis ID is no longer
        // necessarily the first component.
        let identifier = "|" + analysisID.uuidString + "|"
        let stale = ngramRowsCache.keys.filter { $0.hasPrefix(prefix) || $0.contains(identifier) }
        guard !stale.isEmpty else { return }
        for key in stale { ngramRowsCache.removeValue(forKey: key) }
        saveNGramRowsCache()
    }
    func recordHistorySnapshot(for analysis: SEOTextAnalysis, label: String) async {
        let tracked = trackedKeywords[analysis.id] ?? ""
        let snapshot = await Task.detached(priority: .utility) {
            SEOTextHistorySnapshotBuilder.make(analysis: analysis, trackedKeywords: tracked, label: label)
        }.value
        guard let snapshot else { return }
        appendHistorySnapshot(snapshot, for: analysis.id)
    }
    func updateDocument(_ document: SEOTextAnalysisDocument, in analysisID: UUID) async {
        var updatedDocument = document
        let words = SEOTextStatistics.tokens(in: updatedDocument.cleanText, language: "Auto", removeStopWords: false)
        let lemmas = await SEOTextLemmatizer.lemmas(in: updatedDocument.cleanText, language: "Auto")
        let body = SEOTextStatistics.textBody(for: updatedDocument)
        let bodyWords = SEOTextStatistics.tokens(in: body, language: "Auto", removeStopWords: false)
        let bodyLemmas = await SEOTextLemmatizer.lemmas(in: body, language: "Auto")
        updatedDocument.wordCount = words.count; updatedDocument.meaningfulWordCount = lemmas.count
        updatedDocument.normalizedText = lemmas.joined(separator: " "); updatedDocument.receivedAt = Date()
        updatedDocument.bodyText = body
        updatedDocument.normalizedBodyText = bodyLemmas.joined(separator: " ")
        updatedDocument.bodyWordCount = bodyWords.count
        updatedDocument.error = words.count < SEOTextAnalysisEligibility.minimumWordCount
            ? "Not included in analysis: fewer than \(SEOTextAnalysisEligibility.minimumWordCount) words (\(words.count))."
            : ""
        guard let index = analyses.firstIndex(where: { $0.id == analysisID }), let documentIndex = analyses[index].documents.firstIndex(where: { $0.id == updatedDocument.id }) else { return }
        analyses[index].documents[documentIndex] = updatedDocument
        analyses[index].updatedAt = Date()
        analyses[index].processingLog.append("[\(Self.logTime())] Данные страницы вручную отредактированы: \(updatedDocument.url)")
        save()
        if updatedDocument.isOwnPage { await recordHistorySnapshot(for: analyses[index], label: "Ручное обновление") }
    }
    func saveMarkdownText(_ markdown: String, title: String, in analysisID: UUID) async {
        guard let analysisIndex = analyses.firstIndex(where: { $0.id == analysisID }) else { return }
        let trimmed = markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanText = SEOTextMarkdown.plainText(from: trimmed)
        let words = SEOTextStatistics.tokens(in: cleanText, language: analyses[analysisIndex].language, removeStopWords: false)
        let lemmas = await SEOTextLemmatizer.lemmas(in: cleanText, language: analyses[analysisIndex].language)
        var document = analyses[analysisIndex].ownDocument ?? SEOTextAnalysisDocument(
            url: analyses[analysisIndex].ownURL.isEmpty ? "local://my-text/\(analysisID.uuidString)" : analyses[analysisIndex].ownURL,
            isOwnPage: true
        )
        document.isOwnPage = true
        document.markdownSource = trimmed
        document.cleanText = cleanText
        document.normalizedText = lemmas.joined(separator: " ")
        document.bodyText = cleanText
        document.normalizedBodyText = lemmas.joined(separator: " ")
        document.bodyWordCount = words.count
        document.wordCount = words.count
        document.meaningfulWordCount = lemmas.count
        document.receivedAt = Date()
        document.error = cleanText.isEmpty ? "Текст пустой" : (words.count < SEOTextAnalysisEligibility.minimumWordCount
            ? "Not included in analysis: fewer than \(SEOTextAnalysisEligibility.minimumWordCount) words (\(words.count))."
            : "")
        if !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            document.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if let heading = SEOTextMarkdown.firstHeading(in: trimmed) {
            document.title = heading
        }
        if let documentIndex = analyses[analysisIndex].documents.firstIndex(where: { $0.id == document.id }) {
            analyses[analysisIndex].documents[documentIndex] = document
        } else {
            analyses[analysisIndex].documents.append(document)
        }
        analyses[analysisIndex].updatedAt = Date()
        analyses[analysisIndex].processingLog.append("[\(Self.logTime())] Markdown-текст добавлен в My Website: \(document.wordCount) слов; таблицы пересчитаны.")
        save()
        await recordHistorySnapshot(for: analyses[analysisIndex], label: "Markdown-текст")
    }
    func reparseDocument(id: UUID, in analysisID: UUID) async {
        guard let analysisIndex = analyses.firstIndex(where: { $0.id == analysisID }), let existing = analyses[analysisIndex].documents.first(where: { $0.id == id }) else { return }
        analyses[analysisIndex].processingLog.append("[\(Self.logTime())] Повторный парсинг: \(existing.url)")
        save()
        let refreshed = await SEOTextPageParser.parse(url: existing.url, isOwnPage: existing.isOwnPage)
        guard let freshAnalysisIndex = analyses.firstIndex(where: { $0.id == analysisID }), let documentIndex = analyses[freshAnalysisIndex].documents.firstIndex(where: { $0.id == id }) else { return }
        var preservedID = refreshed; preservedID.id = id
        analyses[freshAnalysisIndex].documents[documentIndex] = preservedID
        analyses[freshAnalysisIndex].updatedAt = Date()
        analyses[freshAnalysisIndex].processingLog.append("[\(Self.logTime())] Повторный парсинг завершён: \(preservedID.error.isEmpty ? "получено \(preservedID.wordCount) слов" : preservedID.error)")
        save()
        if preservedID.isOwnPage && preservedID.error.isEmpty { await recordHistorySnapshot(for: analyses[freshAnalysisIndex], label: "Повторный парсинг") }
    }
    func rebuildOwnWebsite(in analysisID: UUID) async {
        guard activeOwnRebuilds.insert(analysisID).inserted else {
            if let index = analyses.firstIndex(where: { $0.id == analysisID }) {
                analyses[index].processingLog.append("[\(Self.logTime())] Повторный пересбор My Website пропущен: предыдущий ещё выполняется.")
                save()
            }
            return
        }
        defer { activeOwnRebuilds.remove(analysisID) }
        guard let analysisIndex = analyses.firstIndex(where: { $0.id == analysisID }) else { return }
        let existing = analyses[analysisIndex].ownDocument
        let url = existing?.url ?? analyses[analysisIndex].ownURL
        guard !url.isEmpty else {
            analyses[analysisIndex].processingLog.append("[\(Self.logTime())] Пересбор My Website невозможен: URL не указан.")
            save(); return
        }
        analyses[analysisIndex].processingLog.append("[\(Self.logTime())] Пересбор My Website: \(url)")
        save()
        var fresh = await SEOTextPageParser.parse(url: url, isOwnPage: true)
        if let existing { fresh.id = existing.id }
        guard let current = analyses.firstIndex(where: { $0.id == analysisID }) else { return }
        if let index = analyses[current].documents.firstIndex(where: { $0.isOwnPage }) { analyses[current].documents[index] = fresh }
        else { analyses[current].documents.append(fresh) }
        analyses[current].updatedAt = Date()
        analyses[current].processingLog.append("[\(Self.logTime())] Пересбор My Website завершён: \(fresh.error.isEmpty ? "\(fresh.wordCount) слов" : fresh.error)")
        save()
        if fresh.error.isEmpty { await recordHistorySnapshot(for: analyses[current], label: "Пересбор My Website") }
    }
    func rebuildCompetitors(in analysisID: UUID) async {
        guard activeCompetitorRebuilds.insert(analysisID).inserted else {
            if let index = analyses.firstIndex(where: { $0.id == analysisID }) {
                analyses[index].processingLog.append("[\(Self.logTime())] Повторный пересбор конкурентов пропущен: предыдущий ещё выполняется.")
                save()
            }
            return
        }
        defer { activeCompetitorRebuilds.remove(analysisID) }
        guard let analysisIndex = analyses.firstIndex(where: { $0.id == analysisID }) else { return }
        let urls = analyses[analysisIndex].competitorURLs
        guard !urls.isEmpty else { return }
        analyses[analysisIndex].processingLog.append("[\(Self.logTime())] Пересбор конкурентов: \(urls.count) URL.")
        save()
        for url in urls {
            let fresh = await SEOTextPageParser.parse(url: url, isOwnPage: false)
            guard let current = analyses.firstIndex(where: { $0.id == analysisID }) else { return }
            let existingIndex = analyses[current].documents.firstIndex { !$0.isOwnPage && $0.url == url }
            var preserved = fresh
            if let existingIndex { preserved.id = analyses[current].documents[existingIndex].id; analyses[current].documents[existingIndex] = preserved }
            else { analyses[current].documents.append(preserved) }
            analyses[current].updatedAt = Date()
            analyses[current].processingLog.append("[\(Self.logTime())] Конкурент \(preserved.host): \(preserved.error.isEmpty ? "\(preserved.wordCount) слов" : preserved.error)")
            save()
        }
        if let current = analyses.firstIndex(where: { $0.id == analysisID }) {
            analyses[current].processingLog.append("[\(Self.logTime())] Пересбор конкурентов завершён.")
            save()
        }
    }
    func analysis(id: UUID?) -> SEOTextAnalysis? { guard let id else { return nil }; return analyses.first { $0.id == id } }

    func create(name: String, mainQuery: String, additionalQueries: String, language: String, region: String, urlsText: String, ownURL: String, targetWords: String, intersections: Int) throws -> SEOTextAnalysis {
        let urls = Self.normalizedURLs(urlsText)
        guard !urls.isEmpty else { throw SEOTextAnalysisStoreError.noURLs }
        guard urls.count <= 20 else { throw SEOTextAnalysisStoreError.tooManyURLs }
        let invalid = urls.filter { Self.url(from: $0) == nil }
        guard invalid.isEmpty else { throw SEOTextAnalysisStoreError.invalidURLs(invalid) }
        let normalizedOwn = ownURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedOwn.isEmpty, Self.url(from: normalizedOwn) == nil { throw SEOTextAnalysisStoreError.invalidURLs([normalizedOwn]) }
        let analysis = SEOTextAnalysis(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Text analysis \(Date().formatted(date: .abbreviated, time: .shortened))" : name.trimmingCharacters(in: .whitespacesAndNewlines),
            mainQuery: mainQuery.trimmingCharacters(in: .whitespacesAndNewlines), additionalQueries: additionalQueries.trimmingCharacters(in: .whitespacesAndNewlines), language: language, region: region.trimmingCharacters(in: .whitespacesAndNewlines), competitorURLs: urls, ownURL: normalizedOwn, targetWordCount: Int(targetWords), minimumIntersections: max(1, intersections), processingLog: ["[\(Self.logTime())] Задание создано: \(urls.count) URL конкурентов."]
        )
        add(analysis)
        return analysis
    }

    func run(_ analysis: SEOTextAnalysis) async {
        var value = analysis
        value.updatedAt = Date(); value.error = ""; value.isComplete = false
        value.processingLog.append("[\(Self.logTime())] Запущено извлечение текста.")
        value.processingLog.append("[\(Self.logTime())] Лемматизация: \(SEOTextLemmatizer.engineDescription(language: value.language)).")
        update(value)
        let inputs = value.competitorURLs.map { ($0, false) } + (value.ownURL.isEmpty ? [] : [(value.ownURL, true)])
        var documents: [SEOTextAnalysisDocument] = []
        for (url, own) in inputs {
            value.processingLog.append("[\(Self.logTime())] Получение \(url)")
            update(value)
            let document = await SEOTextPageParser.parse(url: url, isOwnPage: own)
            documents.append(document)
            let outcome = document.error.isEmpty ? "получено \(document.wordCount) слов" : "ошибка: \(document.error)"
            value.processingLog.append("[\(Self.logTime())] \(document.host): \(outcome).")
            value.documents = documents
            value.updatedAt = Date()
            update(value)
        }
        value.documents = documents; value.updatedAt = Date(); value.isComplete = true
        value.processingLog.append("[\(Self.logTime())] Анализ завершён: \(documents.filter { $0.error.isEmpty }.count) из \(documents.count) страниц обработано.")
        update(value)
        await recordHistorySnapshot(for: value, label: "Съём")
    }

    /// Creates and starts an analysis requested by the local MCP integration.
    /// It deliberately delegates to `run` so UI- and MCP-created analyses have
    /// identical parsing, relevance filtering, snapshots and persistence.
    func runAutomationTask(_ task: SEOTextAutomationTask) async -> Result<SEOTextAnalysis, Error> {
        do {
            let urls = task.competitorURLs.joined(separator: "\n")
            let analysis = try create(
                name: task.name,
                mainQuery: task.mainQuery,
                additionalQueries: task.additionalQueries.joined(separator: "\n"),
                language: task.language,
                region: task.region,
                urlsText: urls,
                ownURL: task.ownURL,
                targetWords: task.targetWordCount.map(String.init) ?? "",
                intersections: task.minimumIntersections
            )
            await run(analysis)
            return .success(self.analysis(id: analysis.id) ?? analysis)
        } catch {
            return .failure(error)
        }
    }

    static func normalizedURLs(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(whereSeparator: { $0.isNewline }).compactMap { raw in
            let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { return nil }
            let value = clean.hasPrefix("http://") || clean.hasPrefix("https://") ? clean : "https://\(clean)"
            guard seen.insert(value.lowercased()).inserted else { return nil }
            return value
        }
    }
    nonisolated static func url(from raw: String) -> URL? {
        let prepared = raw.hasPrefix("http://") || raw.hasPrefix("https://") ? raw : "https://\(raw)"
        guard let url = URL(string: prepared), let host = url.host, !host.isEmpty else { return nil }
        return url
    }
    static func logTime() -> String { Date().formatted(date: .omitted, time: .standard) }

    private func save() {
        saveTask?.cancel()
        let snapshot = analyses
        let destination = file
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(snapshot) else { return }
                try? data.write(to: destination, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            }.value
        }
    }
    private func saveImmediately() {
        saveTask?.cancel()
        guard let data = try? JSONEncoder().encode(analyses) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    private func archiveSourceHTMLAndStripFromMemory() -> Bool {
        var changed = false
        for index in analyses.indices {
            var value = analyses[index]
            let didChange = archiveSourceHTMLAndStrip(&value)
            if didChange { analyses[index] = value; changed = true }
        }
        return changed
    }
    private func archiveSourceHTMLAndStrip(_ analysis: inout SEOTextAnalysis) -> Bool {
        var changed = false
        for index in analysis.documents.indices where !analysis.documents[index].sourceHTML.isEmpty {
            let document = analysis.documents[index]
            let directory = sourceHTMLDirectory.appendingPathComponent(analysis.id.uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let destination = directory.appendingPathComponent("\(document.id.uuidString).html")
            if !FileManager.default.fileExists(atPath: destination.path) {
                try? Data(document.sourceHTML.utf8).write(to: destination, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            }
            analysis.documents[index].sourceHTML = ""
            changed = true
        }
        return changed
    }
    private func saveHeadingReports() {
        guard let data = try? JSONEncoder().encode(headingAIReports) else { return }
        try? data.write(to: headingReportsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: headingReportsFile.path)
    }
    private func saveEntities() {
        guard let data = try? JSONEncoder().encode(entities) else { return }
        try? data.write(to: entitiesFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: entitiesFile.path)
    }
    private func saveSemanticTriples() {
        guard let data = try? JSONEncoder().encode(semanticTriples) else { return }
        try? data.write(to: semanticTriplesFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: semanticTriplesFile.path)
    }
    private func saveGoogleNLPArtifacts() {
        guard let data = try? JSONEncoder().encode(googleNLPArtifacts) else { return }
        try? data.write(to: googleNLPArtifactsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: googleNLPArtifactsFile.path)
    }
    private func saveAITripleRecommendations() {
        guard let data = try? JSONEncoder().encode(aiTripleRecommendations) else { return }
        try? data.write(to: aiTripleRecommendationsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: aiTripleRecommendationsFile.path)
    }
    private func saveTrackedKeywords() {
        guard let data = try? JSONEncoder().encode(trackedKeywords) else { return }
        try? data.write(to: trackedKeywordsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: trackedKeywordsFile.path)
    }
    private func saveBriefs() {
        guard let data = try? JSONEncoder().encode(briefs) else { return }
        try? data.write(to: briefsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: briefsFile.path)
    }
    private func saveAIOpinionReports() {
        guard let data = try? JSONEncoder().encode(aiOpinionReports) else { return }
        try? data.write(to: aiOpinionReportsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: aiOpinionReportsFile.path)
    }
    private func saveAIOpinionOptions() {
        guard let data = try? JSONEncoder().encode(aiOpinionOptions) else { return }
        try? data.write(to: aiOpinionOptionsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: aiOpinionOptionsFile.path)
    }
    private func saveHistorySnapshots() {
        guard let data = try? JSONEncoder().encode(historySnapshots) else { return }
        try? data.write(to: historySnapshotsFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: historySnapshotsFile.path)
    }
    private func saveNGramRowsCache() {
        guard let data = try? JSONEncoder().encode(ngramRowsCache) else { return }
        try? data.write(to: ngramRowsCacheFile, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: ngramRowsCacheFile.path)
    }
}

// MARK: - Parser and local statistics

enum SEOTextAnalysisEligibility {
    static let minimumWordCount = 100

    /// Review and directory domains are useful for SERP research, but their
    /// boilerplate, listings and reviews distort an on-page competitor corpus.
    private static let excludedReviewDomains: Set<String> = [
        "yelp.com", "tripadvisor.com", "trustpilot.com", "bbb.org",
        "yellowpages.com", "superpages.com", "angi.com", "angieslist.com",
        "homeadvisor.com", "thumbtack.com", "porch.com", "nextdoor.com",
        "foursquare.com", "manta.com", "chamberofcommerce.com", "birdeye.com",
        "sitejabber.com", "glassdoor.com", "local.yahoo.com"
    ]

    static func isReviewOrDirectoryHost(_ host: String) -> Bool {
        let value = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return excludedReviewDomains.contains { value == $0 || value.hasSuffix("." + $0) }
    }

    static func exclusionReason(for document: SEOTextAnalysisDocument) -> String? {
        if !document.error.isEmpty { return document.error }
        if isReviewOrDirectoryHost(document.host) {
            return "Not included in analysis: review or directory website."
        }
        if let status = document.statusCode, status >= 400 {
            return "Not included in analysis: HTTP \(status) response."
        }
        if document.wordCount < minimumWordCount {
            return "Not included in analysis: fewer than \(minimumWordCount) words (\(document.wordCount))."
        }
        return nil
    }
}

enum SEOTextPageParser {
    private static let stopSignals = ["related-articles", "related_articles", "related posts", "recommended", "you may also like", "comments", "comment-form", "article-footer", "read also", "похожие статьи", "материалы по теме", "рекомендуем", "читайте также", "комментарии", "оставить комментарий", "обсуждение"]

    static func parse(url raw: String, isOwnPage: Bool) async -> SEOTextAnalysisDocument {
        guard let url = SEOTextAnalysisStore.url(from: raw) else { return SEOTextAnalysisDocument(url: raw, isOwnPage: isOwnPage, error: "Некорректный URL") }
        if SEOTextAnalysisEligibility.isReviewOrDirectoryHost(url.host ?? "") {
            return SEOTextAnalysisDocument(url: url.absoluteString, isOwnPage: isOwnPage, error: "Not included in analysis: review or directory website.")
        }
        var request = URLRequest(url: url); request.timeoutInterval = 35
        request.setValue(CrawlSettings.shareSpiderUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            let cloudflareChallenge = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge"
            if cloudflareChallenge {
                return SEOTextAnalysisDocument(url: url.absoluteString, isOwnPage: isOwnPage, statusCode: status, error: "Not included in analysis: Cloudflare challenge.")
            }
            if let status, status >= 400 {
                return SEOTextAnalysisDocument(url: url.absoluteString, isOwnPage: isOwnPage, statusCode: status, error: "Not included in analysis: HTTP \(status) response.")
            }
            guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251) else {
                return SEOTextAnalysisDocument(url: url.absoluteString, isOwnPage: isOwnPage, statusCode: status, error: "Ответ страницы не удалось прочитать")
            }
            guard let doc = try? SwiftSoup.parse(html, url.absoluteString) else {
                return SEOTextAnalysisDocument(url: url.absoluteString, isOwnPage: isOwnPage, statusCode: status, sourceHTML: html, error: "HTML не удалось разобрать")
            }
            let title = (try? doc.title()) ?? ""
            let description = (try? doc.select("meta[name=description]").first()?.attr("content")) ?? ""
            let headings: [SEOTextAnalysisHeading] = (1...4).flatMap { level in
                (try? doc.select("h\(level)").array().compactMap { element -> SEOTextAnalysisHeading? in
                    let text = (try? element.text()).flatMap { cleanWhitespace($0) } ?? ""
                    return text.isEmpty ? nil : SEOTextAnalysisHeading(level: level, text: text)
                }) ?? []
            }
            let content: Element? = (try? doc.select("main, article, [role=main]").first()) ?? doc.body()
            try? content?.select("script, style, noscript, svg, nav, footer, header, aside, form, iframe, [role=navigation], [role=banner], [role=dialog], .cookie, .cookies, .cookie-banner, .popup, .modal, .newsletter, .advertisement, .ads, [hidden], [aria-hidden=true]").remove()
            let text = boundedText(in: content)
            let body = boundedText(in: content, includeHeadings: false)
            let words = SEOTextStatistics.tokens(in: text, language: "Auto", removeStopWords: false)
            let bodyWords = SEOTextStatistics.tokens(in: body, language: "Auto", removeStopWords: false)
            if bodyWords.count < SEOTextAnalysisEligibility.minimumWordCount {
                return SEOTextAnalysisDocument(url: url.absoluteString, isOwnPage: isOwnPage, statusCode: status, title: title, metaDescription: description, headings: headings, sourceHTML: html, bodyText: body, bodyWordCount: bodyWords.count, cleanText: text, wordCount: words.count, error: "Not included in analysis: fewer than \(SEOTextAnalysisEligibility.minimumWordCount) body words (\(bodyWords.count)).")
            }
            let meaningful = await SEOTextLemmatizer.lemmas(in: text, language: "Auto")
            let bodyMeaningful = await SEOTextLemmatizer.lemmas(in: body, language: "Auto")
            return SEOTextAnalysisDocument(url: url.absoluteString, isOwnPage: isOwnPage, statusCode: status, title: title, metaDescription: description, headings: headings, sourceHTML: html, bodyText: body, normalizedBodyText: bodyMeaningful.joined(separator: " "), bodyWordCount: bodyWords.count, cleanText: text, normalizedText: meaningful.joined(separator: " "), wordCount: words.count, meaningfulWordCount: meaningful.count)
        } catch {
            return SEOTextAnalysisDocument(url: url.absoluteString, isOwnPage: isOwnPage, error: error.localizedDescription)
        }
    }

    private static func cleanWhitespace(_ text: String) -> String {
        text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Mirrors the Hermes extractor's core principle: begin at H1 (or the
    /// first meaningful heading) and stop at related/comment/footer markers.
    /// We retain only semantic blocks and de-duplicate nested repetitions.
    private static func boundedText(in root: Element?, includeHeadings: Bool = true) -> String {
        guard let root else { return "" }
        let semantic = (try? root.select("h1, h2, h3, h4, h5, h6, p, li, dt, dd, blockquote, pre, figcaption, table").array()) ?? []
        guard !semantic.isEmpty else { return cleanWhitespace((try? root.text()) ?? "") }
        let start = semantic.first(where: { ((try? $0.tagName().lowercased()) ?? "") == "h1" }) ?? semantic.first
        var started = false; var seen = Set<String>(); var blocks: [String] = []
        for element in semantic {
            if let start, element === start { started = true }
            guard started else { continue }
            let tag = (try? element.tagName().lowercased()) ?? ""
            let attributes = [try? element.id(), try? element.className(), try? element.attr("role")].compactMap { $0 }.joined(separator: " ").lowercased()
            let elementText = cleanWhitespace((try? element.text()) ?? "")
            let signal = "\(attributes) \(tag.hasPrefix("h") ? elementText.lowercased() : "")"
            if stopSignals.contains(where: { signal.contains($0) }) { break }
            guard !elementText.isEmpty else { continue }
            if !includeHeadings, tag.hasPrefix("h"), tag.count == 2, tag.last?.isNumber == true { continue }
            let key = "\(tag)|\(elementText)"
            guard seen.insert(key).inserted else { continue }
            blocks.append(tag == "li" ? "- \(elementText)" : elementText)
        }
        let result = blocks.joined(separator: "\n\n")
        return result.split(whereSeparator: \.isNewline).count >= 4 ? result : cleanWhitespace((try? root.text()) ?? "")
    }
}

/// Uses a locally installed MyStem binary for Russian when it is available.
/// No page text is sent to a cloud service. English remains token-normalised
/// until an optional spaCy model is installed locally.
enum SEOTextLemmatizer {
    private static let mystemPaths = ["/Users/daniilspara/Documents/mystem/mystem", "/Users/daniilspara/.local/bin/mystem", "/opt/homebrew/bin/mystem", "/usr/local/bin/mystem"]

    /// MyStem's public dictionary treats the dental term "винир" as an
    /// unknown word (or a personal name/surname) in several declined forms.
    /// Canonicalise that small, unambiguous terminology family locally so it
    /// behaves as one lemma in SEO reports.  The same function is also used
    /// when opening analyses saved before this correction.
    static func canonicalLemma(_ value: String) -> String {
        let lemma = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if lemma == "винир" || lemma.hasPrefix("винир") { return "винир" }
        if lemma == "implant" || lemma == "implants" { return "implant" }
        return lemma
    }

    static func canonicalLemmas(_ values: [String]) -> [String] {
        values.map(canonicalLemma).filter { !$0.isEmpty && !SEOTextStatistics.isStopWord($0) }
    }

    static func engineDescription(language: String) -> String {
        let russian = language == "RU" || language == "Auto"
        let english = language == "EN" || language == "Auto"
        var parts: [String] = []
        if russian { parts.append(mystemPath == nil ? "MyStem не найден" : "MyStem (RU)") }
        if english { parts.append(spacyPackagesPath == nil ? "spaCy не найден" : "spaCy en_core_web_sm (EN)") }
        return parts.joined(separator: " + ")
    }

    static func lemmas(in text: String, language: String) async -> [String] {
        let raw = SEOTextStatistics.tokens(in: text, language: language, removeStopWords: false)
        guard !raw.isEmpty else { return [] }
        let hasCyrillic = raw.contains { $0.unicodeScalars.contains { (0x0400...0x052F).contains($0.value) } }
        if !hasCyrillic, (language == "EN" || language == "Auto"), let english = await spacyLemmas(in: text), !english.isEmpty {
            return canonicalLemmas(english)
        }
        guard (language == "RU" || language == "Auto"), hasCyrillic, let executable = mystemPath else { return canonicalLemmas(raw) }
        return await Task.detached(priority: .utility) {
            let input = raw.joined(separator: "\n") + "\n"
            // Pipes have a small bounded buffer.  Waiting for MyStem before
            // draining a large result deadlocks on real pages: MyStem waits
            // for space while the app waits for MyStem.  File handles make
            // both directions unbounded and keep the UI responsive.
            let directory = FileManager.default.temporaryDirectory
            let token = UUID().uuidString
            let inputURL = directory.appendingPathComponent("sharespider-mystem-\(token).in")
            let outputURL = directory.appendingPathComponent("sharespider-mystem-\(token).out")
            defer { try? FileManager.default.removeItem(at: inputURL); try? FileManager.default.removeItem(at: outputURL) }
            guard (try? Data(input.utf8).write(to: inputURL, options: .atomic)) != nil else {
                return canonicalLemmas(raw)
            }
            FileManager.default.createFile(atPath: outputURL.path, contents: nil)
            guard let standardIn = try? FileHandle(forReadingFrom: inputURL),
                  let standardOut = try? FileHandle(forWritingTo: outputURL) else {
                return canonicalLemmas(raw)
            }
            defer { try? standardIn.close(); try? standardOut.close() }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = ["-nli"]
            process.standardOutput = standardOut; process.standardInput = standardIn
            do {
                try process.run()
                process.waitUntilExit()
                try? standardOut.close()
                guard process.terminationStatus == 0, let response = try? String(contentsOf: outputURL, encoding: .utf8) else {
                    return canonicalLemmas(raw)
                }
                let values = response.split(whereSeparator: \.isNewline).compactMap { line -> String? in
                    let lemma = line.split(separator: "=", maxSplits: 1).first.map(String.init)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    return lemma.isEmpty || SEOTextStatistics.isStopWord(lemma) ? nil : lemma
                }
                return values.isEmpty ? canonicalLemmas(raw) : canonicalLemmas(values)
            } catch { return canonicalLemmas(raw) }
        }.value
    }

    private static var mystemPath: String? { mystemPaths.first { FileManager.default.isExecutableFile(atPath: $0) } }
    private static var spacyPackagesPath: String? {
        let candidates = [
            Bundle.module.resourceURL?.appendingPathComponent("python-packages", isDirectory: true).path,
            Bundle.main.resourceURL?.appendingPathComponent("SEOSpiderAgent_ShareSpider.bundle/python-packages", isDirectory: true).path,
            "/Users/daniilspara/Documents/App/ShareSpider/Sources/ShareSpider/Resources/python-packages"
        ].compactMap { $0 }
        return candidates.first { FileManager.default.fileExists(atPath: $0 + "/en_core_web_sm") }
    }
    private static func spacyLemmas(in text: String) async -> [String]? {
        guard let packages = spacyPackagesPath else { return nil }
        return await Task.detached(priority: .utility) {
            let process = Process(); let out = Pipe(); let standardIn = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-c", "import sys,spacy; nlp=spacy.load('en_core_web_sm', disable=['ner','parser']); print('\\n'.join(t.lemma_.lower() for t in nlp(sys.stdin.read()) if (t.is_alpha or t.like_num) and t.lemma_))"]
            var environment = ProcessInfo.processInfo.environment; environment["PYTHONPATH"] = packages
            process.environment = environment; process.standardOutput = out; process.standardInput = standardIn
            do {
                try process.run(); standardIn.fileHandleForWriting.write(Data(text.utf8)); try? standardIn.fileHandleForWriting.close(); process.waitUntilExit()
                guard process.terminationStatus == 0, let response = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) else { return nil }
                return response.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
            } catch { return nil }
        }.value
    }
}

enum SEOTextAnalysisScope: String, CaseIterable, Identifiable { case text = "Text", headings = "Headings", titles = "Titles", entities = "AI Entities", aiOpinion = "Ai мнение", brief = "Content Brief"; var id: String { rawValue } }
enum SEOTextNGramMode: Int, CaseIterable, Identifiable { case uni = 1, bi = 2, tri = 3; var id: Int { rawValue }; var title: String { [1: "Unigrams", 2: "Bigrams", 3: "Trigrams"][rawValue]! } }
enum SEOTextAnalysisSubtab: String, CaseIterable, Identifiable {
    case uni = "Unigrams", bi = "Bigrams", tri = "Trigrams", result = "Result"
    var id: String { rawValue }
    var ngramMode: SEOTextNGramMode? {
        switch self { case .uni: return .uni; case .bi: return .bi; case .tri: return .tri; case .result: return nil }
    }
}

struct SEOTextNGramRow: Codable, Identifiable, Hashable {
    var id: String { phrase }
    var phrase: String
    var totalCount: Int
    var documentFrequency: Int
    var coverage: Double
    var average: Double
    var median: Double
    var tfidf: Double
    var medianDensity: Double
    var recommendedCount: Int
    var myCount: Int
    var myDensity: Double
    var delta: Int
    var bm25: Double
    var myBM25: Double
    var medianBM25: Double
    var averageBM25: Double
    var isTracked = false
}

enum SEOTextStatistics {
    private final class TokenBox: NSObject { let value: [String]; init(_ value: [String]) { self.value = value } }
    private final class CountBox: NSObject { let value: [String: Int]; init(_ value: [String: Int]) { self.value = value } }
    // NSCache synchronizes its own access.  The wrapper makes that explicit
    // to Swift's strict-concurrency checker while keeping values immutable.
    private final class CacheStore: @unchecked Sendable {
        let tokenCache = NSCache<NSString, TokenBox>()
        let countCache = NSCache<NSString, CountBox>()
    }
    private static let caches = CacheStore()
    private static let englishStops: Set<String> = ["a","an","and","are","as","at","be","by","for","from","in","is","it","of","on","or","that","the","to","was","were","with","you","your","this","these","those","will","can"]
    private static let russianStops: Set<String> = ["и","в","во","не","что","он","на","я","с","со","как","а","то","все","она","так","его","но","да","ты","к","у","же","вы","за","бы","по","только","ее","мне","было","вот","от","меня","еще","нет","о","из","ему","теперь","когда","даже","ну","вдруг","ли","если","уже","или","ни","быть","был","него","до","вас","нибудь","опять","уж","вам","ведь","там","потом","себя","ничего","ей","может","они","тут","где","есть","надо","ней","для","мы","тебя","их","чем","была","сам","чтоб","без","будто","чего","раз","тоже","себе","под","будет","ж","тогда","кто","этот","того","потому","этого","какой","совсем","ним","здесь","этом","один","почти","мой","тем","чтобы","нее","сейчас","были","куда","зачем","сказать","всех","никогда","сегодня","можно","при","наконец","два","об","другой","хоть","после","над","больше","тот","через","эти","нас","про","всего","них","какая","много","разве","три","эту","моя","впрочем","хорошо","свою","этой","перед","иногда","лучше","чуть","том","нельзя","такой","им","более","всегда","конечно","всю","между"]

    static func tokens(in text: String, language: String, removeStopWords: Bool) -> [String] {
        let values = text.lowercased().split { character in
            !(character.isLetter || character.isNumber || character == "-" || character == "/")
        }.map(String.init).filter { $0.count > 1 || $0.allSatisfy { $0.isNumber } }
        guard removeStopWords else { return values }
        return values.filter { !isStopWord($0) }
    }

    static func isStopWord(_ word: String) -> Bool { englishStops.contains(word) || russianStops.contains(word) || SEOTextStopWords.additional.contains(word) }

    /// The Text corpus is body copy only. Headings have their own scope and
    /// must not inflate both the Text and Headings recommendations.
    static func textBody(for document: SEOTextAnalysisDocument) -> String {
        if let body = document.bodyText?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
            return body
        }
        var result = document.cleanText
        // Compatibility path for analyses saved before `bodyText` existed:
        // remove one semantic occurrence of every captured heading.
        for heading in document.headings where !heading.text.isEmpty {
            if let range = result.range(of: heading.text, options: [.caseInsensitive, .diacriticInsensitive]) {
                result.replaceSubrange(range, with: " ")
            }
        }
        return result.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func scopeSourceText(for document: SEOTextAnalysisDocument, scope: SEOTextAnalysisScope) -> String {
        switch scope {
        case .text: return textBody(for: document)
        case .headings: return document.headings.map(\.text).joined(separator: " ")
        case .titles: return document.title
        case .entities, .aiOpinion, .brief: return ""
        }
    }

    /// Recommendation must use the same corpus as the density.  In
    /// particular, a title is not a full page and H1–H4 are not an article:
    /// applying a page-sized denominator there makes their target occurrence
    /// count wildly inflated.
    static func recommendationTargetWords(for analysis: SEOTextAnalysis, scope: SEOTextAnalysisScope = .text) -> Int {
        func volume(_ document: SEOTextAnalysisDocument) -> Int {
            max(0, tokens(
                in: scopeSourceText(for: document, scope: scope),
                language: analysis.language,
                removeStopWords: analysis.densityWithoutStopWords
            ).count)
        }
        let competitorVolumes = analysis.includedCompetitorDocuments
            .map(volume)
            .filter { $0 > 0 }
            .sorted()
        let competitorMedian: Int
        if competitorVolumes.isEmpty {
            competitorMedian = 0
        } else {
            let midpoint = competitorVolumes.count / 2
            competitorMedian = competitorVolumes.count.isMultiple(of: 2)
                ? Int((Double(competitorVolumes[midpoint - 1] + competitorVolumes[midpoint]) / 2).rounded())
                : competitorVolumes[midpoint]
        }
        // A supplied page is the only honest denominator for its Delta.
        // Never shrink or expand that recommendation because a competitor
        // happened to have a much shorter or longer article.
        if let ownDocument = analysis.ownDocument {
            let ownWords = volume(ownDocument)
            if ownWords > 0 { return ownWords }
        }
        // Without My Website an explicit target remains an intentional
        // override for the Text analysis. Heading and Title targets must
        // always stay in the scope of their own fields.
        if scope == .text { return analysis.targetWordCount ?? competitorMedian }
        return competitorMedian
    }

    /// Text scope uses the lemmas captured during parsing.  Headings and
    /// titles do not yet have a separately persisted lemma stream, so those
    /// scopes still tokenize their displayed text.
    static func analysisTokens(for document: SEOTextAnalysisDocument, scope: SEOTextAnalysisScope, language: String) -> [String] {
        let sourceKey: String
        switch scope {
        case .text: sourceKey = document.normalizedBodyText?.isEmpty == false
            ? document.normalizedBodyText!
            : textBody(for: document)
        case .headings: sourceKey = document.headings.map(\.text).joined(separator: "\n")
        case .titles: sourceKey = document.title
        case .entities, .aiOpinion, .brief: sourceKey = ""
        }
        // Do not derive the cache key from String.hashValue here.  `hashValue`
        // walks the entire (often very large) page text every time SwiftUI
        // redraws a cell.  Opening an old analysis could therefore block the
        // main thread before the cached value was even found.  `receivedAt` is
        // refreshed whenever a page is fetched or manually replaced, so it is
        // a cheap and reliable content version for this cache.
        let contentVersion = Int64((document.receivedAt.timeIntervalSince1970 * 1_000).rounded())
        let cacheKey = "\(document.id.uuidString)|\(contentVersion)|\(scope.rawValue)|\(language)" as NSString
        if let cached = caches.tokenCache.object(forKey: cacheKey) { return cached.value }
        let result: [String]
        if scope == .text, document.normalizedBodyText?.isEmpty == false {
            // Reapply terminology canonicalisation here so saved analyses made
            // before a dictionary correction immediately render correctly.
            result = SEOTextLemmatizer.canonicalLemmas(tokens(in: document.normalizedText, language: language, removeStopWords: true))
        } else {
            result = SEOTextLemmatizer.canonicalLemmas(tokens(in: sourceKey, language: language, removeStopWords: true))
        }
        caches.tokenCache.setObject(TokenBox(result), forKey: cacheKey)
        return result
    }

    static func cachedNgramCounts(for document: SEOTextAnalysisDocument, scope: SEOTextAnalysisScope, language: String, n: Int) -> [String: Int] {
        let tokens = analysisTokens(for: document, scope: scope, language: language)
        let contentVersion = Int64((document.receivedAt.timeIntervalSince1970 * 1_000).rounded())
        // `tokens.hashValue` has the same O(page-size) cost as the text hash
        // above.  Keep the n-gram cache key O(1) as well.
        let key = "\(document.id.uuidString)|\(contentVersion)|\(scope.rawValue)|\(language)|\(n)" as NSString
        if let cached = caches.countCache.object(forKey: key) { return cached.value }
        let result = ngramCounts(tokens, n: n)
        caches.countCache.setObject(CountBox(result), forKey: key)
        return result
    }

    static func rows(for analysis: SEOTextAnalysis, scope: SEOTextAnalysisScope, mode: SEOTextNGramMode, trackedKeywords: String = "") -> [SEOTextNGramRow] {
        let competitors = analysis.includedCompetitorDocuments
        guard !competitors.isEmpty else { return [] }
        func source(_ document: SEOTextAnalysisDocument) -> String {
            scopeSourceText(for: document, scope: scope)
        }
        let perDocument: [[String: Int]] = competitors.map { document in
            cachedNgramCounts(for: document, scope: scope, language: analysis.language, n: mode.rawValue)
        }
        let ownCounts = analysis.ownDocument.map { cachedNgramCounts(for: $0, scope: scope, language: analysis.language, n: mode.rawValue) } ?? [:]
        let unique = Set(perDocument.flatMap { $0.keys })
        let n = Double(competitors.count)
        let allDocumentLengths = competitors.map { document -> Double in
            let sourceTokens = tokens(in: source(document), language: analysis.language, removeStopWords: analysis.densityWithoutStopWords)
            return Double(max(1, sourceTokens.count))
        }
        let averageDocumentLength = allDocumentLengths.reduce(0, +) / n
        // BM25 uses the same lemmatised token stream as the term frequency.
        // Density may optionally use another denominator, but must not alter
        // the relevance score.
        let bm25DocumentLengths = competitors.map { Double(max(1, analysisTokens(for: $0, scope: scope, language: analysis.language).count)) }
        let averageBM25DocumentLength = bm25DocumentLengths.reduce(0, +) / n
        let targetWords = max(1, recommendationTargetWords(for: analysis, scope: scope))
        let queryText = [analysis.mainQuery, analysis.additionalQueries, trackedKeywords].joined(separator: " ")
        // The query list must go through the same canonicalisation as parsed
        // text: a tracked "виниры" therefore highlights its shared lemma
        // "винир", rather than leaving the normalised row unmarked.
        let trackedTokens = SEOTextLemmatizer.canonicalLemmas(tokens(in: queryText, language: analysis.language, removeStopWords: true))
        let tracked = Set(ngramCounts(trackedTokens, n: mode.rawValue).keys)
        var rows: [SEOTextNGramRow] = []
        for phrase in unique {
            let values = perDocument.map { $0[phrase] ?? 0 }
            let df = values.filter { $0 > 0 }.count
            guard df >= min(max(1, analysis.minimumIntersections), competitors.count) else { continue }
            let total = values.reduce(0, +)
            let sorted = values.sorted(); let middle = sorted.count / 2
            let nonZero = values.filter { $0 > 0 }.sorted()
            let medianValues = analysis.medianIncludesZero ? sorted : nonZero
            let midpoint = medianValues.count / 2
            let median = medianValues.count % 2 == 0 ? Double(medianValues[midpoint - 1] + medianValues[midpoint]) / 2 : Double(medianValues[midpoint])
            let average = Double(total) / n
            let densities = values.enumerated().map { Double($0.element) / allDocumentLengths[$0.offset] * 100 }
            let densityValues = analysis.medianIncludesZero ? densities.sorted() : densities.filter { $0 > 0 }.sorted()
            let densityMiddle = densityValues.count / 2
            let medianDensity = densityValues.count % 2 == 0 ? (densityValues[densityMiddle - 1] + densityValues[densityMiddle]) / 2 : densityValues[densityMiddle]
            let tf = average / max(1, averageDocumentLength)
            let idf = log((n + 1) / (Double(df) + 1)) + 1
            let recommended = Int((medianDensity * Double(targetWords) / 100).rounded())
            let myCount = ownCounts[phrase] ?? 0
            let ownDensityLength = analysis.ownDocument.map { document in
                Double(max(1, tokens(in: source(document), language: analysis.language, removeStopWords: analysis.densityWithoutStopWords).count))
            } ?? 1
            let myDensity = analysis.ownDocument == nil ? 0 : Double(myCount) / ownDensityLength * 100
            // Standard BM25 is computed for every document independently:
            // its term frequency and document length must not be averaged
            // before the non-linear normalisation is applied.
            let bm25IDF = log(1 + (n - Double(df) + 0.5) / (Double(df) + 0.5))
            func bm25Score(termFrequency: Int, documentLength: Double) -> Double {
                guard termFrequency > 0 else { return 0 }
                let normalizer = analysis.bm25K1 * (1 - analysis.bm25B + analysis.bm25B * documentLength / max(1, averageBM25DocumentLength))
                return bm25IDF * (Double(termFrequency) * (analysis.bm25K1 + 1)) / max(0.0001, Double(termFrequency) + normalizer)
            }
            let competitorBM25 = values.enumerated().map { bm25Score(termFrequency: $0.element, documentLength: bm25DocumentLengths[$0.offset]) }
            let sortedBM25 = competitorBM25.sorted()
            let bm25Middle = sortedBM25.count / 2
            let medianBM25 = sortedBM25.count.isMultiple(of: 2) ? (sortedBM25[bm25Middle - 1] + sortedBM25[bm25Middle]) / 2 : sortedBM25[bm25Middle]
            let averageBM25 = competitorBM25.reduce(0, +) / Double(max(1, competitorBM25.count))
            let ownLength = analysis.ownDocument.map { document in
                Double(max(1, analysisTokens(for: document, scope: scope, language: analysis.language).count))
            } ?? averageBM25DocumentLength
            let myBM25 = analysis.ownDocument == nil ? 0 : bm25Score(termFrequency: myCount, documentLength: ownLength)
            rows.append(SEOTextNGramRow(phrase: phrase, totalCount: total, documentFrequency: df, coverage: Double(df) / n * 100, average: average, median: median, tfidf: tf * idf, medianDensity: medianDensity, recommendedCount: recommended, myCount: myCount, myDensity: myDensity, delta: recommended - myCount, bm25: medianBM25, myBM25: myBM25, medianBM25: medianBM25, averageBM25: averageBM25, isTracked: tracked.contains(phrase)))
        }
        return rows.sorted { lhs, rhs in lhs.totalCount == rhs.totalCount ? lhs.phrase < rhs.phrase : lhs.totalCount > rhs.totalCount }
    }

    static func ngramCounts(_ tokens: [String], n: Int) -> [String: Int] {
        guard tokens.count >= n else { return [:] }
        var output: [String: Int] = [:]
        for index in 0...(tokens.count - n) { output[tokens[index..<(index + n)].joined(separator: " "), default: 0] += 1 }
        return output
    }
}

enum SEOTextStopWords {
    private static let key = "seo-text-custom-stop-words"
    static var raw: String { UserDefaults.standard.string(forKey: key) ?? "" }
    static var additional: Set<String> { Set(raw.split { $0.isWhitespace || $0 == "," }.map { $0.lowercased() }) }
    static func save(_ value: String) { UserDefaults.standard.set(value, forKey: key) }
}

enum SEOTextHistorySnapshotBuilder {
    static func make(analysis: SEOTextAnalysis, trackedKeywords: String, label: String) -> SEOTextAnalysisSnapshot? {
        guard analysis.ownDocument != nil else { return nil }
        let bodyWordCount = SEOTextStatistics.recommendationTargetWords(for: analysis, scope: .text)
        guard bodyWordCount > 0 else { return nil }
        func values(_ mode: SEOTextNGramMode) -> [String: SEOTextHistoricalMetric] {
            Dictionary(uniqueKeysWithValues: SEOTextStatistics.rows(for: analysis, scope: .text, mode: mode, trackedKeywords: trackedKeywords).map {
                ($0.phrase, SEOTextHistoricalMetric(count: $0.myCount, recommended: $0.recommendedCount))
            })
        }
        return SEOTextAnalysisSnapshot(label: label, wordCount: bodyWordCount, unigrams: values(.uni), bigrams: values(.bi), trigrams: values(.tri))
    }
}

enum SEOTextOptimizationScore {
    static func values(
        for document: SEOTextAnalysisDocument,
        analysis: SEOTextAnalysis,
        mode: SEOTextNGramMode,
        rows: [SEOTextNGramRow]
    ) -> (bm25: Int?, lci: Int?) {
        let competitors = analysis.includedCompetitorDocuments
        guard !competitors.isEmpty else { return (nil, nil) }
        let documentTokens = SEOTextStatistics.analysisTokens(for: document, scope: .text, language: analysis.language)
        let counts = SEOTextStatistics.cachedNgramCounts(for: document, scope: .text, language: analysis.language, n: mode.rawValue)
        let competitorLengths = competitors.map { Double(max(1, SEOTextStatistics.analysisTokens(for: $0, scope: .text, language: analysis.language).count)) }
        let averageLength = competitorLengths.reduce(0, +) / Double(max(1, competitorLengths.count))
        let documentLength = Double(max(1, documentTokens.count))
        func actualBM25(_ row: SEOTextNGramRow) -> Double {
            let tf = counts[row.phrase] ?? 0
            guard tf > 0 else { return 0 }
            let n = Double(competitors.count)
            let idf = log(1 + (n - Double(row.documentFrequency) + 0.5) / (Double(row.documentFrequency) + 0.5))
            let normalizer = analysis.bm25K1 * (1 - analysis.bm25B + analysis.bm25B * documentLength / max(1, averageLength))
            return idf * (Double(tf) * (analysis.bm25K1 + 1)) / max(0.0001, Double(tf) + normalizer)
        }
        func score(_ source: [SEOTextNGramRow]) -> Int? {
            let usable = source.filter { $0.medianBM25 > 0 }
            guard !usable.isEmpty else { return nil }
            let sum = usable.reduce(0.0) { partial, row in partial + min(1, actualBM25(row) / row.medianBM25) }
            return Int((sum / Double(usable.count) * 100).rounded())
        }
        // LCI terms are those demonstrated by at least four competitors by
        // default; a larger DF setting deliberately raises that threshold.
        let lciThreshold = max(4, analysis.minimumIntersections)
        return (score(rows.filter(\.isTracked)), score(rows.filter { $0.documentFrequency >= lciThreshold }))
    }
}

enum SEOTextRelevanceCheck {
    static func warnings(for document: SEOTextAnalysisDocument, analysis: SEOTextAnalysis) -> [String] {
        var values: [String] = []
        if let code = document.statusCode, !(200..<300).contains(code) { values.append("HTTP \(code): страница может быть заглушкой или ограниченной версией") }
        if !document.error.isEmpty { values.append("Ошибка извлечения: \(document.error)") }
        if document.wordCount < 120 { values.append("Мало текста: \(document.wordCount) слов") }
        if document.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { values.append("Не найден Title") }
        let queryTokens = SEOTextStatistics.tokens(in: [analysis.mainQuery, analysis.additionalQueries].joined(separator: " "), language: analysis.language, removeStopWords: true)
        if !queryTokens.isEmpty {
            let haystack = "\(document.title) \(document.headings.map(\.text).joined(separator: " ")) \(document.cleanText.prefix(6_000))".lowercased()
            let matched = queryTokens.filter { haystack.localizedCaseInsensitiveContains($0) }.count
            if matched == 0 { values.append("Тема запроса не найдена в Title, заголовках и тексте") }
            else if matched * 2 < queryTokens.count { values.append("Тема запроса подтверждена частично: \(matched)/\(queryTokens.count) слов") }
        }
        let lower = document.cleanText.lowercased()
        if ["access denied", "captcha", "not available", "restricted access", "enable javascript"].contains(where: lower.contains) { values.append("Похоже на заглушку или защитную страницу") }
        return values
    }
}

struct SEOTextHeadingRule: Codable, Hashable {
    var name: String
    var keywords: [String]
}

/// Deterministic first pass for headings. Rules live in a standalone JSON
/// resource so vocabulary can later be expanded without changing the view or
/// calling an AI model.
enum SEOTextHeadingClassifier {
    private static let fallback = [
        SEOTextHeadingRule(name: "Pricing", keywords: ["цена", "стоимость", "price", "pricing"]),
        SEOTextHeadingRule(name: "FAQ", keywords: ["faq", "вопрос", "answer"]),
        SEOTextHeadingRule(name: "Benefits", keywords: ["преимуществ", "benefit"]),
        SEOTextHeadingRule(name: "Process", keywords: ["этап", "process"])
    ]
    static let rules: [SEOTextHeadingRule] = {
        guard let url = Bundle.module.url(forResource: "heading_rules", withExtension: "json"), let data = try? Data(contentsOf: url), let rules = try? JSONDecoder().decode([SEOTextHeadingRule].self, from: data) else { return fallback }
        return rules
    }()

    static func categories(for heading: String, mainQuery: String, region: String) -> [String] {
        let normalized = heading.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
        var values = rules.filter { rule in rule.keywords.contains { normalized.contains($0.lowercased()) } }.map(\.name)
        let queryWords = SEOTextStatistics.tokens(in: mainQuery, language: "Auto", removeStopWords: true)
        if !queryWords.isEmpty, queryWords.contains(where: { normalized.contains($0) }) { values.append("Main Keyword") }
        let city = region.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !city.isEmpty, normalized.contains(city) { values.append("Location") }
        return values.isEmpty ? ["Other"] : Array(Set(values)).sorted()
    }
}

/// A bounded, explicit prompt: statistics and raw headings are prepared by
/// scripts first; AI only groups meaning and proposes editorial priorities.
enum SEOTextHeadingAI {
    static func analyze(_ analysis: SEOTextAnalysis) async -> String {
        let pages = analysis.documents.map { document in
            [
                "url": document.url,
                "myWebsite": document.isOwnPage ? "yes" : "no",
                "headings": document.headings.map { heading in
                    let categories = SEOTextHeadingClassifier.categories(for: heading.text, mainQuery: analysis.mainQuery, region: analysis.region).joined(separator: ", ")
                    return "H\(heading.level): \(heading.text) [rules: \(categories)]"
                }.joined(separator: "\n")
            ]
        }
        let body = pages.map { "URL: \($0["url"] ?? "")\nMy Website: \($0["myWebsite"] ?? "no")\n\($0["headings"] ?? "")" }.joined(separator: "\n\n---\n\n")
        let system = """
        Ты SEO-редактор. Анализируй только переданные заголовки и результаты локальных правил. Ответь на русском компактным отчётом с разделами: 1) тематические группы и их пересечения между конкурентами; 2) Relevant/Recommended/Optional/Brand Specific/Off-topic/Parsing Noise/Review Required — только при наличии оснований; 3) отсутствующие на My Website смысловые разделы; 4) рекомендованная структура H1–H4. Не придумывай содержание страниц и не утверждай факты вне входных данных.
        """
        let user = "Основной запрос: \(analysis.mainQuery)\nДополнительные запросы: \(analysis.additionalQueries)\nРегион: \(analysis.region)\n\nЗаголовки:\n\(body.prefix(80_000))"
        return await request(system: system, user: user)
    }

    static func request(system: String, user: String, timeout: TimeInterval = 300) async -> String {
        switch AIProviderSettings.load().provider {
        case .codex:
            return await CodexCLI.run(prompt: "\(system)\n\n\(user)", timeout: timeout) ?? "AI-анализ не получен: Codex CLI не вернул ответ."
        case .openRouter:
            let key = OpenRouterKeychain.load()
            guard !key.isEmpty else { return "AI-анализ не запущен: добавьте ключ OpenRouter в Settings." }
            do {
                var request = URLRequest(url: URL(string: "https://openrouter.ai/api/v1/chat/completions")!)
                request.httpMethod = "POST"; request.timeoutInterval = 180
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization"); request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                let payload: [String: Any] = ["model": "z-ai/glm-4.5", "messages": [["role": "system", "content": system], ["role": "user", "content": user]]]
                request.httpBody = try JSONSerialization.data(withJSONObject: payload)
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, 200..<300 ~= http.statusCode,
                      let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let choices = json["choices"] as? [[String: Any]],
                      let message = choices.first?["message"] as? [String: Any],
                      let content = message["content"] as? String, !content.isEmpty else { return "AI-анализ не получен: OpenRouter вернул ошибочный ответ." }
                return content
            } catch { return "AI-анализ не получен: \(error.localizedDescription)" }
        case .ollama:
            let settings = LocalVisionSettings.load()
            guard let url = URL(string: settings.endpoint.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/api/generate") else { return "AI-анализ не получен: неверный адрес Ollama." }
            do {
                var request = URLRequest(url: url); request.httpMethod = "POST"; request.timeoutInterval = 180; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["model": settings.model, "prompt": "\(system)\n\n\(user)", "stream": false])
                let (data, _) = try await URLSession.shared.data(for: request)
                let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                return (json?["response"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "AI-анализ не получен: Ollama не вернул текст."
            } catch { return "AI-анализ не получен: \(error.localizedDescription)" }
        }
    }
}

/// Meaningful source-text units used by both entity and triple extraction.
/// The beginning is intentionally sent separately because it is the part most
/// readers see, while H2-delimited sections retain the page's own structure.
enum SEOTextSemanticBlocks {
    struct Block: Hashable, Sendable {
        var label: String
        var text: String
    }

    static func make(for document: SEOTextAnalysisDocument) -> [Block] {
        let text = document.cleanText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        var blocks = [Block(label: "Начало страницы", text: String(text.prefix(1_000)))]
        let h2s = document.headings.filter { $0.level == 2 }.map(\.text)
        var ranges: [(title: String, start: String.Index)] = []
        var searchFrom = text.startIndex
        for title in h2s {
            guard !title.isEmpty, let range = text.range(of: title, options: [.caseInsensitive, .diacriticInsensitive], range: searchFrom..<text.endIndex, locale: .current) else { continue }
            ranges.append((title, range.lowerBound))
            searchFrom = range.upperBound
        }
        for index in ranges.indices {
            let start = ranges[index].start
            let end = index + 1 < ranges.count ? ranges[index + 1].start : text.endIndex
            let section = String(text[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            blocks += chunk(section, label: "H2: \(ranges[index].title)")
        }
        // A page without usable H2 headings still receives bounded semantic
        // chunks after its intro, rather than one lossy page-wide request.
        if ranges.isEmpty {
            let remainder = String(text.dropFirst(min(1_000, text.count)))
            blocks += chunk(remainder, label: "Основной текст")
        }
        var seen = Set<String>()
        return blocks.filter { block in
            let key = block.text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            return block.text.count >= 100 && seen.insert(key).inserted
        }
    }

    private static func chunk(_ text: String, label: String) -> [Block] {
        let limit = 6_000
        guard text.count > limit else { return text.isEmpty ? [] : [Block(label: label, text: text)] }
        var result: [Block] = []
        var remaining = text
        var part = 1
        while remaining.count > limit {
            let boundary = remaining.index(remaining.startIndex, offsetBy: limit)
            let window = remaining[..<boundary]
            let split = window.lastIndex(where: { ".!?\n".contains($0) }) ?? boundary
            let end = split == boundary ? boundary : remaining.index(after: split)
            result.append(Block(label: "\(label) · \(part)", text: String(remaining[..<end])))
            remaining = String(remaining[end...]).trimmingCharacters(in: .whitespacesAndNewlines)
            part += 1
        }
        if !remaining.isEmpty { result.append(Block(label: "\(label) · \(part)", text: remaining)) }
        return result
    }
}

enum SEOTextEntitiesAI {
    private struct RequestDocument: Encodable {
        var id: String
        var url: String
        var myWebsite: Bool
        var title: String
        var headings: [String]
        var text: String
    }
    private struct Response: Decodable {
        struct Entity: Decodable {
            var name: String
            var type: String?
            var relevance: String?
            var status: String?
            var documentIDs: [String]?
            var myWebsite: Bool?
            var evidence: [String]?
            var recommendation: String?
        }
        var entities: [Entity]
    }

    static func analyze(
        _ analysis: SEOTextAnalysis,
        progress: @escaping @MainActor (_ processed: Int, _ total: Int, _ domain: String) -> Void
    ) async -> (entities: [SEOTextEntity], error: String) {
        let sourceDocuments = analysis.successfulDocuments
        let documentBlocks = sourceDocuments.flatMap { document in
            SEOTextSemanticBlocks.make(for: document).map { (document, $0) }
        }
        let documents = sourceDocuments.map {
            RequestDocument(id: $0.id.uuidString, url: $0.url, myWebsite: $0.isOwnPage, title: $0.title, headings: $0.headings.map { "H\($0.level): \($0.text)" }, text: "")
        }
        guard !documents.isEmpty else { return ([], "Нет страниц, допущенных к анализу.") }
        let system = """
        Ты извлекаешь SEO-сущности только из ОДНОГО смыслового блока страницы. Верни СТРОГО валидный JSON без markdown: {"entities":[...]}. Для каждой сущности: name (нормализованное название), type (Service/Product/Method/Organization/Brand/Location/Material/Characteristic/Procedure/Other), relevance (Core/Supporting/Optional/Brand Specific/Off-topic/Noise/Review Required), status (те же значения), evidence (до 3 коротких дословных фрагментов), recommendation (коротко). Объединяй только настоящие синонимы. Не добавляй сущности, отсутствующие в тексте. Отдельно не пропускай: услуги, состав работ, цены, гарантии, причины и следствия. Максимум 20 сущностей из блока.
        """
        var received: [(item: Response.Entity, documentID: UUID, isOwnPage: Bool)] = []
        for (offset, pair) in documentBlocks.enumerated() {
            let document = pair.0
            let block = pair.1
            let processed = offset + 1
            let host = URL(string: document.url)?.host ?? document.url
            await progress(processed, documentBlocks.count, "\(host) · \(block.label)")
            let user = "Основной запрос: \(analysis.mainQuery)\nДополнительные запросы: \(analysis.additionalQueries)\nРегион: \(analysis.region)\nURL: \(document.url)\nСмысловой блок: \(block.label)\nИсходный текст до лемматизации:\n\(block.text)"
            let response = await SEOTextHeadingAI.request(system: system, user: user)
            if response.hasPrefix("AI-анализ не") { return ([], "\(host): \(response)") }
            guard let json = extractJSON(from: response), let decoded = try? JSONDecoder().decode(Response.self, from: json) else {
                return ([], "\(host): AI returned a response that is not valid JSON. \(response.prefix(350))")
            }
            received += decoded.entities.prefix(20).map { ($0, document.id, document.isOwnPage) }
        }
        let documentsByID = Dictionary(uniqueKeysWithValues: sourceDocuments.map { ($0.id.uuidString, $0) })
        // Deduplicate within each page first, keeping at most 100 candidates
        // per document. It avoids one verbose H2 section dominating a site.
        var perDocument: [UUID: [Response.Entity]] = [:]
        for result in received {
            let key = result.item.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
            var existing = perDocument[result.documentID] ?? []
            if !existing.contains(where: { $0.name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased() == key }) {
                existing.append(result.item)
                perDocument[result.documentID] = existing
            }
        }
        received = perDocument.flatMap { documentID, items in
            let own = documentsByID[documentID.uuidString]?.isOwnPage == true
            return items.prefix(100).map { ($0, documentID, own) }
        }
        var unique: [String: SEOTextEntity] = [:]
        for result in received {
            let item = result.item
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            // The request contains exactly one site, so its entity evidence
            // belongs only to that site.  We do not rely on an LLM to return
            // a correct document ID from a long multi-domain payload.
            let ids = [result.documentID].filter { documentsByID[$0.uuidString] != nil }
            let competitorIDs = ids.filter { documentsByID[$0.uuidString]?.isOwnPage == false }
            let onOwnPage = result.isOwnPage || item.myWebsite == true || ids.contains { documentsByID[$0.uuidString]?.isOwnPage == true }
            let key = name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current).lowercased()
            let entity = SEOTextEntity(name: name, type: item.type ?? "Other", relevance: item.relevance ?? "Review Required", status: item.status ?? item.relevance ?? "Review Required", competitorDocumentIDs: Array(Set(competitorIDs)), presentOnMyWebsite: onOwnPage, evidence: item.evidence ?? [], recommendation: item.recommendation ?? "")
            if var current = unique[key] {
                current.competitorDocumentIDs = Array(Set(current.competitorDocumentIDs + entity.competitorDocumentIDs))
                current.presentOnMyWebsite = current.presentOnMyWebsite || entity.presentOnMyWebsite
                current.evidence = Array(Set(current.evidence + entity.evidence)).prefix(3).map { $0 }
                if current.recommendation.isEmpty { current.recommendation = entity.recommendation }
                unique[key] = current
            } else { unique[key] = entity }
        }
        return (unique.values.sorted { lhs, rhs in lhs.competitorDocumentIDs.count == rhs.competitorDocumentIDs.count ? lhs.name < rhs.name : lhs.competitorDocumentIDs.count > rhs.competitorDocumentIDs.count }, "")
    }

    private static func extractJSON(from text: String) -> Data? {
        let cleaned = text.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let first = cleaned.firstIndex(of: "{"), let last = cleaned.lastIndex(of: "}") else { return nil }
        return String(cleaned[first...last]).data(using: .utf8)
    }
}

/// Extracts assertions from the original cleaned prose, then asks the model to
/// merge only equivalent assertions. Lemmatized tokens are intentionally never
/// sent here: they are good for frequency data but erase grammatical meaning.
enum SEOTextSemanticTriplesAI {
    private struct Extracted: Codable {
        var sourceID: String
        var documentID: String
        var url: String
        var myWebsite: Bool
        var subject: String
        var predicate: String
        var object: String
        var sentence: String
    }
    private struct ExtractionResponse: Decodable {
        struct Item: Codable {
            var subject: String
            var predicate: String
            var object: String
            var sentence: String
        }
        var triples: [Item]
    }
    private struct NormalizationResponse: Decodable {
        struct Item: Codable {
            var subject: String
            var predicate: String
            var object: String
            var sourceIDs: [String]
            var myWebsiteStatus: String?
            var recommendation: String?
            var priority: String?
        }
        var triples: [Item]
    }

    /// Rules deliberately err on the conservative side: excluded rows remain
    /// available in the raw diagnostic graph, but cannot distort consensus or
    /// consume AI-normalisation capacity in the default knowledge graph.
    private static func cleanedCandidate(
        _ triple: GoogleNLPTripleArtifact,
        document: SEOTextAnalysisDocument,
        personNames: [String]
    ) -> Extracted? {
        let sentence = triple.sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        var subject = triple.subject.trimmingCharacters(in: .whitespacesAndNewlines)
        var predicate = triple.predicate.trimmingCharacters(in: .whitespacesAndNewlines)
        var object = triple.object.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !subject.isEmpty, !predicate.isEmpty, !object.isEmpty else { return nil }

        let lowered = "\(subject) \(predicate) \(object) \(sentence)".lowercased()
        let reviewOrPraise = [
            "recommend", "amazing", "best", "thank you", "patient story", "testimonial", "review", "great job",
            "отзыв", "рекоменд", "лучший", "прекрасн", "отличн", "спасибо", "великолепн"
        ]
        let callToAction = ["book", "call", "schedule", "contact", "get started", "запиш", "оставьте заявку", "позвоните", "свяжитесь"]
        let unsupportedPromo = ["leading", "award-winning", "number one", "#1", "unique", "leading provider", "самый", "№1", "уникальн", "ведущ"]
        let navigation = ["home", "menu", "office hours", "privacy policy", "cookie", "all rights reserved", "главная", "меню", "часы работы", "политика конфиденциальности"]
        guard !reviewOrPraise.contains(where: lowered.contains),
              !callToAction.contains(where: lowered.contains),
              !unsupportedPromo.contains(where: lowered.contains),
              !navigation.contains(where: lowered.contains) else { return nil }

        // A PERSON can be useful only as a role-independent factual actor.
        // Replace it before AI sees the triple so names cannot create false
        // cross-site intersections or leak into a content recommendation.
        for name in personNames.sorted(by: { $0.count > $1.count }) where name.count >= 3 {
            let escaped = NSRegularExpression.escapedPattern(for: name)
            guard let regex = try? NSRegularExpression(pattern: "(?i)\\b\(escaped)\\b") else { continue }
            func replacing(_ value: String) -> String {
                let range = NSRange(value.startIndex..., in: value)
                return regex.stringByReplacingMatches(in: value, range: range, withTemplate: "[Person]")
            }
            subject = replacing(subject); object = replacing(object)
        }
        // Pronoun-only relations carry no reusable knowledge after a personal
        // name has been abstracted (e.g. “she says…”).
        let meaninglessSubjects = ["i", "we", "you", "he", "she", "they", "it", "это", "я", "мы", "вы", "он", "она", "они"]
        guard !meaninglessSubjects.contains(subject.lowercased()) else { return nil }
        predicate = predicate.trimmingCharacters(in: .whitespacesAndNewlines)
        return Extracted(
            sourceID: triple.id.uuidString,
            documentID: document.id.uuidString,
            url: document.url,
            myWebsite: document.isOwnPage,
            subject: subject,
            predicate: predicate,
            object: object,
            sentence: String(sentence.prefix(600))
        )
    }

    static func analyze(
        _ analysis: SEOTextAnalysis,
        progress: @escaping @MainActor (_ processed: Int, _ total: Int, _ domain: String) -> Void
    ) async -> (triples: [SEOTextSemanticTriple], error: String) {
        let documents = analysis.successfulDocuments
        guard !documents.isEmpty else { return ([], "Нет страниц, допущенных к анализу.") }
        let blocks = documents.flatMap { document in SEOTextSemanticBlocks.make(for: document).map { (document, $0) } }
        let extractionSystem = """
        Ты извлекаешь смысловые триплеты только из ОДНОГО смыслового блока страницы. Верни СТРОГО валидный JSON без markdown: {"triples":[{"subject":"...","predicate":"...","object":"...","sentence":"..."}]}. Триплет описывает проверяемую смысловую связь Subject → Predicate → Object. Бери только явно выраженные факты, свойства, причинно-следственные связи, требования, противопоказания, условия и ограничения. Обязательно ищи: услуги, состав работ, цены, гарантии, причины и следствия. Не придумывай факты. sentence — короткое дословное предложение или фрагмент-источник. Сохраняй отрицание, числа и условия в predicate/object. Максимум 20 наиболее содержательных триплетов из блока.
        """
        var raw: [Extracted] = []
        // Four parallel Codex requests are enough to keep long cards usable
        // without opening an unbounded number of local CLI processes.
        for batchStart in stride(from: 0, to: blocks.count, by: 4) {
            let batch = Array(blocks[batchStart..<min(batchStart + 4, blocks.count)])
            let results = await withTaskGroup(of: (String, [Extracted], String).self, returning: [(String, [Extracted], String)].self) { group in
                for pair in batch {
                    group.addTask {
                        let document = pair.0
                        let block = pair.1
                        let host = URL(string: document.url)?.host ?? document.url
                        let user = "Основной запрос: \(analysis.mainQuery)\nURL: \(document.url)\nЭто My Website: \(document.isOwnPage)\nСмысловой блок: \(block.label)\nИсходный очищенный текст до лемматизации:\n\(block.text)"
                        let response = await SEOTextHeadingAI.request(system: extractionSystem, user: user)
                        if response.hasPrefix("AI-анализ не") { return (host, [], response) }
                        guard let data = extractJSON(from: response), let decoded = try? JSONDecoder().decode(ExtractionResponse.self, from: data) else {
                            return (host, [], "AI returned invalid Semantic Triples JSON. \(response.prefix(350))")
                        }
                        let items = decoded.triples.prefix(20).compactMap { item -> Extracted? in
                            let subject = item.subject.trimmingCharacters(in: .whitespacesAndNewlines)
                            let predicate = item.predicate.trimmingCharacters(in: .whitespacesAndNewlines)
                            let object = item.object.trimmingCharacters(in: .whitespacesAndNewlines)
                            let sentence = item.sentence.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !subject.isEmpty, !predicate.isEmpty, !object.isEmpty, !sentence.isEmpty else { return nil }
                            return Extracted(sourceID: UUID().uuidString, documentID: document.id.uuidString, url: document.url, myWebsite: document.isOwnPage, subject: subject, predicate: predicate, object: object, sentence: String(sentence.prefix(600)))
                        }
                        return (host, items, "")
                    }
                }
                var collected: [(String, [Extracted], String)] = []
                for await result in group { collected.append(result) }
                return collected
            }
            for (host, items, error) in results {
                if !error.isEmpty { return ([], "\(host): \(error)") }
                raw += items
            }
            let done = min(batchStart + batch.count, blocks.count)
            await progress(done, blocks.count, "Извлечено блоков: \(done)/\(blocks.count)")
        }
        guard !raw.isEmpty else { return ([], "AI не нашёл явных смысловых связей в допущенных текстах.") }
        // Local exact de-duplication keeps each document within the requested
        // 60–100 candidate band before any cross-site normalization.
        var locallyUnique: [String: Extracted] = [:]
        for item in raw {
            let key = "\(item.documentID)|\(item.subject)|\(item.predicate)|\(item.object)"
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            if locallyUnique[key] == nil { locallyUnique[key] = item }
        }
        let groupedByDocument = Dictionary(grouping: locallyUnique.values, by: \.documentID)
        var cappedRaw: [Extracted] = []
        for values in groupedByDocument.values {
            cappedRaw.append(contentsOf: values.sorted { $0.sentence.count > $1.sentence.count }.prefix(100))
        }
        raw = cappedRaw
        let normalizerSystem = """
        Нормализуй семантические триплеты из разных сайтов. Верни СТРОГО валидный JSON без markdown: {"triples":[{"subject":"...","predicate":"...","object":"...","sourceIDs":["..."],"myWebsiteStatus":"Present|Absent|Partial|Contradicts|Not checked","recommendation":"..."}]}. Объединяй только семантически эквивалентные утверждения. Учитывай синонимы и перефразировки, но НЕ объединяй разные отрицания, числа, условия, ограничения или факты. sourceIDs должны включать только идентификаторы подтверждающих утверждений. myWebsiteStatus: Present — связь раскрыта по смыслу на My Website; Partial — раскрыта лишь часть; Contradicts — противоречит; Absent — своего подтверждения нет; Not checked — My Website отсутствует. recommendation — коротко, как корректно раскрыть отсутствующую связь без выдумывания фактов.
        """
        let batches = stride(from: 0, to: raw.count, by: 80).map { Array(raw[$0..<min($0 + 80, raw.count)]) }
        let normalizationResults = await withTaskGroup(of: (Int, [NormalizationResponse.Item], String).self, returning: [(Int, [NormalizationResponse.Item], String)].self) { group in
            for (index, batch) in batches.enumerated() {
                group.addTask {
                    guard let data = try? JSONEncoder().encode(batch), let json = String(data: data, encoding: .utf8) else { return (index, [], "Не удалось подготовить пакет нормализации.") }
                    let response = await SEOTextHeadingAI.request(system: normalizerSystem, user: "Основной запрос: \(analysis.mainQuery)\nКандидаты JSON:\n\(json)")
                    if response.hasPrefix("AI-анализ не") { return (index, [], response) }
                    guard let responseData = extractJSON(from: response), let decoded = try? JSONDecoder().decode(NormalizationResponse.self, from: responseData) else {
                        return (index, [], "AI returned invalid Semantic Triples batch JSON. \(response.prefix(350))")
                    }
                    return (index, decoded.triples, "")
                }
            }
            var values: [(Int, [NormalizationResponse.Item], String)] = []
            for await value in group { values.append(value) }
            return values
        }
        var intermediate: [NormalizationResponse.Item] = []
        for (index, items, error) in normalizationResults.sorted(by: { $0.0 < $1.0 }) {
            if !error.isEmpty { return ([], error) }
            intermediate += items
            await progress(blocks.count + index + 1, blocks.count + batches.count + 1, "Нормализация пакета \(index + 1)/\(batches.count)")
        }
        guard !intermediate.isEmpty, let intermediateData = try? JSONEncoder().encode(intermediate), let intermediateJSON = String(data: intermediateData, encoding: .utf8) else {
            return ([], "AI не вернул нормализованные Semantic Triples.")
        }
        await progress(blocks.count + batches.count + 1, blocks.count + batches.count + 1, "Финальное объединение Semantic Triples")
        let finalResponse = await SEOTextHeadingAI.request(system: normalizerSystem, user: "Основной запрос: \(analysis.mainQuery)\nУже нормализованные кандидаты JSON. Выполни финальное объединение без потери sourceIDs:\n\(intermediateJSON.prefix(90_000))")
        if finalResponse.hasPrefix("AI-анализ не") { return ([], finalResponse) }
        guard let data = extractJSON(from: finalResponse), let decoded = try? JSONDecoder().decode(NormalizationResponse.self, from: data) else {
            return ([], "AI returned invalid final Semantic Triples JSON. \(finalResponse.prefix(350))")
        }
        let rawByID = Dictionary(uniqueKeysWithValues: raw.map { ($0.sourceID, $0) })
        let documentsByID = Dictionary(uniqueKeysWithValues: documents.map { ($0.id.uuidString, $0) })
        let triples = decoded.triples.compactMap { item -> SEOTextSemanticTriple? in
            let subject = item.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            let predicate = item.predicate.trimmingCharacters(in: .whitespacesAndNewlines)
            let object = item.object.trimmingCharacters(in: .whitespacesAndNewlines)
            let sources = Array(Set(item.sourceIDs)).compactMap { rawByID[$0] }
            guard !subject.isEmpty, !predicate.isEmpty, !object.isEmpty, !sources.isEmpty else { return nil }
            // A site may contribute several URLs.  Consensus means different
            // competitors, not multiple pages from one host, therefore retain
            // one representative document ID per canonical host.
            var competitorIDsByHost: [String: UUID] = [:]
            for source in sources where !source.myWebsite {
                guard let documentID = UUID(uuidString: source.documentID) else { continue }
                let host = URL(string: source.url)?.host?.lowercased() ?? source.url.lowercased()
                if competitorIDsByHost[host] == nil { competitorIDsByHost[host] = documentID }
            }
            let competitorIDs = Set(competitorIDsByHost.values)
            let hasOwn = sources.contains { $0.myWebsite }
            let requestedStatus = item.myWebsiteStatus ?? (analysis.ownDocument == nil ? "Not checked" : (hasOwn ? "Present" : "Absent"))
            let validStatus = ["Present", "Absent", "Partial", "Contradicts", "Not checked"].contains(requestedStatus) ? requestedStatus : (analysis.ownDocument == nil ? "Not checked" : (hasOwn ? "Present" : "Absent"))
            return SEOTextSemanticTriple(
                subject: subject,
                predicate: predicate,
                object: object,
                competitorDocumentIDs: Array(competitorIDs),
                ownStatus: validStatus,
                sources: sources.compactMap { value in
                    guard let documentID = UUID(uuidString: value.documentID), documentsByID[value.documentID] != nil else { return nil }
                    return SEOTextSemanticTripleSource(documentID: documentID, url: value.url, sentence: value.sentence)
                },
                recommendation: item.recommendation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                priority: item.priority
            )
        }
        let sortedTriples = triples.sorted { lhs, rhs in
            let lhsCount = lhs.competitorDocumentIDs.count
            let rhsCount = rhs.competitorDocumentIDs.count
            if lhsCount != rhsCount { return lhsCount > rhsCount }
            let lhsKey = lhs.subject + " " + lhs.predicate + " " + lhs.object
            let rhsKey = rhs.subject + " " + rhs.predicate + " " + rhs.object
            return lhsKey < rhsKey
        }
        return (sortedTriples, "")
    }

    /// Google Cloud NLP supplies dependable syntax-level candidates but does
    /// not make semantic equivalence decisions.  This second stage retains
    /// every original URL and sentence while asking the configured AI only to
    /// group genuinely equivalent statements.  It deliberately runs in small
    /// packets first, then makes one cross-packet merge.
    static func normalizeGoogleArtifacts(
        analysis: SEOTextAnalysis,
        artifacts: [GoogleNLPDocumentArtifact],
        progress: @escaping @MainActor (_ processed: Int, _ total: Int, _ stage: String) -> Void
    ) async -> (triples: [SEOTextSemanticTriple], error: String) {
        let documents = Dictionary(uniqueKeysWithValues: analysis.documents.map { ($0.id, $0) })
        var rawByDocument: [UUID: [Extracted]] = [:]
        for artifact in artifacts {
            guard let document = documents[artifact.documentID] else { continue }
            let personNames = artifact.entities
                .filter { $0.type.uppercased() == "PERSON" }
                .map(\.name)
            let values = artifact.triples.compactMap { cleanedCandidate($0, document: document, personNames: personNames) }
            // Google candidates were locally de-duplicated beforehand.  The
            // cap protects the prompt while retaining the requested 60–100
            // useful candidates per document.
            rawByDocument[artifact.documentID] = Array(values.prefix(100))
        }
        // Keep lexical neighbours in one packet. The AI can then reconcile
        // paraphrases such as "replace missing teeth" / "restore absent
        // teeth" without a giant all-documents request afterwards.
        func sortKey(_ value: String) -> String {
            value.lowercased().folding(options: [.diacriticInsensitive], locale: .current)
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }.joined(separator: " ")
        }
        func priorityRank(_ value: String?) -> Int {
            switch value?.uppercased() {
            case "P0": return 0
            case "P1": return 1
            case "P2": return 2
            case "P3": return 3
            default: return 2
            }
        }
        let raw = rawByDocument.values.flatMap { $0 }.sorted {
            let lhs = sortKey($0.subject) + "|" + sortKey($0.predicate)
            let rhs = sortKey($1.subject) + "|" + sortKey($1.predicate)
            return lhs == rhs ? $0.sourceID < $1.sourceID : lhs < rhs
        }
        guard !raw.isEmpty else { return ([], "Google NLP не вернул кандидатов для нормализации.") }

        let normalizerSystem = """
        Ты нормализуешь семантические триплеты, предварительно очищенные от отзывов, CTA, навигации и рекламных оценок. Верни СТРОГО валидный JSON без markdown: {"triples":[{"subject":"...","predicate":"...","object":"...","sourceIDs":["..."],"myWebsiteStatus":"Present|Absent|Partial|Contradicts|Not checked","recommendation":"...","priority":"P0|P1|P2|P3"}]}. Объединяй утверждения только при одинаковом фактическом смысле: учитывай синонимы, формы слов и перефразировки отношений. НЕ объединяй разные отрицания, числа, диапазоны, условия, ограничения, причинность или факты. [Person] — допустимый абстрактный участник только в проверяемой фактической связи; не возвращай похвалу, отзывы, записи на приём, брендовые заявления или оценочные суждения. Не создавай новых sourceIDs: каждый sourceID должен быть из входа, и все подтверждающие sourceIDs нужно сохранить. myWebsiteStatus отражает смысловое наличие связи на странице My Website. recommendation кратко объясняет, как раскрыть отсутствующую связь без выдумывания фактов. priority: P0 — критично для основного интента, P1 — важно, P2 — полезно, P3 — второстепенно. ВАЖНО ДЛЯ СКОРОСТИ: возвращай только (1) группы с sourceIDs минимум из двух разных страниц или (2) одиночные связи с приоритетом P0 либо P1. Обычные одиночные P2/P3 не возвращай: они сохранятся локально как исходные кандидаты.
        """
        // Responses now contain only merges and P0/P1 rows, so 80 inputs fit
        // comfortably while avoiding dozens of tiny local CLI launches.
        let batches = stride(from: 0, to: raw.count, by: 80).map { Array(raw[$0..<min($0 + 80, raw.count)]) }
        var intermediate: [NormalizationResponse.Item] = []
        for (index, batch) in batches.enumerated() {
            await progress(index + 1, batches.count + 1, "AI-нормализация пакета \(index + 1)/\(batches.count)")
            guard let data = try? JSONEncoder().encode(batch), let json = String(data: data, encoding: .utf8) else {
                return ([], "Не удалось подготовить пакет нормализации триплетов.")
            }
            let response = await SEOTextHeadingAI.request(
                system: normalizerSystem,
                user: "Основной запрос: \(analysis.mainQuery)\nДополнительные запросы: \(analysis.additionalQueries)\nРегион: \(analysis.region)\nКандидаты JSON:\n\(json)",
                timeout: 120
            )
            if response.hasPrefix("AI-анализ не") { return ([], response) }
            guard let data = extractJSON(from: response), let decoded = try? JSONDecoder().decode(NormalizationResponse.self, from: data) else {
                return ([], "AI вернул некорректный JSON при нормализации пакета \(index + 1).")
            }
            intermediate += decoded.triples
        }
        guard !intermediate.isEmpty else {
            return ([], "AI не вернул нормализованные триплеты.")
        }
        await progress(batches.count + 1, batches.count + 1, "Локальное объединение нормализованных групп")
        // The packet model has already rewritten semantically equivalent
        // candidates into common wording. A local canonical merge retains all
        // provenance instantly and avoids a second, very large AI request.
        var grouped: [String: NormalizationResponse.Item] = [:]
        for item in intermediate {
            let key = GoogleCloudNaturalLanguage.tripleKey(subject: item.subject, predicate: item.predicate, object: item.object)
            guard !key.isEmpty else { continue }
            if var existing = grouped[key] {
                existing.sourceIDs = Array(Set(existing.sourceIDs + item.sourceIDs))
                if priorityRank(item.priority) < priorityRank(existing.priority) { existing.priority = item.priority }
                if existing.recommendation?.isEmpty != false { existing.recommendation = item.recommendation }
                grouped[key] = existing
            } else {
                grouped[key] = item
            }
        }
        let decoded = NormalizationResponse(triples: Array(grouped.values))

        let rawByID = Dictionary(uniqueKeysWithValues: raw.map { ($0.sourceID, $0) })
        var normalized = decoded.triples.compactMap { item -> SEOTextSemanticTriple? in
            let sources = Array(Set(item.sourceIDs)).compactMap { rawByID[$0] }
            let subject = item.subject.trimmingCharacters(in: .whitespacesAndNewlines)
            let predicate = item.predicate.trimmingCharacters(in: .whitespacesAndNewlines)
            let object = item.object.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !subject.isEmpty, !predicate.isEmpty, !object.isEmpty, !sources.isEmpty else { return nil }
            let competitorIDs = Set(sources.filter { !$0.myWebsite }.compactMap { UUID(uuidString: $0.documentID) })
            let ownSourceExists = sources.contains { $0.myWebsite }
            let fallbackStatus = analysis.ownDocument == nil ? "Not checked" : (ownSourceExists ? "Present" : "Absent")
            let requestedStatus = item.myWebsiteStatus ?? fallbackStatus
            let validStatus = ["Present", "Absent", "Partial", "Contradicts", "Not checked"].contains(requestedStatus) ? requestedStatus : fallbackStatus
            return SEOTextSemanticTriple(
                subject: subject,
                predicate: predicate,
                object: object,
                competitorDocumentIDs: Array(competitorIDs),
                ownStatus: validStatus,
                sources: sources.compactMap { source in
                    guard let documentID = UUID(uuidString: source.documentID) else { return nil }
                    return SEOTextSemanticTripleSource(documentID: documentID, url: source.url, sentence: source.sentence)
                },
                recommendation: item.recommendation?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                priority: item.priority
            )
        }
        // The model is instructed to retain every sourceID, but do not let a
        // malformed/truncated response silently erase an auditable candidate.
        // Unclaimed originals remain as one-source rows and simply will not
        // satisfy the normal intersection threshold unless corroborated.
        let claimedIDs = Set(normalized.flatMap(\.sources).map { source in
            raw.first { $0.url == source.url && $0.sentence == source.sentence }?.sourceID ?? ""
        }).subtracting([""])
        for source in raw where !claimedIDs.contains(source.sourceID) {
            guard let documentID = UUID(uuidString: source.documentID) else { continue }
            normalized.append(SEOTextSemanticTriple(
                subject: source.subject,
                predicate: source.predicate,
                object: source.object,
                competitorDocumentIDs: source.myWebsite ? [] : [documentID],
                ownStatus: analysis.ownDocument == nil ? "Not checked" : (source.myWebsite ? "Present" : "Absent"),
                sources: [SEOTextSemanticTripleSource(documentID: documentID, url: source.url, sentence: source.sentence)],
                recommendation: "",
                priority: "P2"
            ))
        }
        return (normalized.sorted {
            $0.competitorDocumentIDs.count == $1.competitorDocumentIDs.count
                ? "\($0.subject) \($0.predicate) \($0.object)" < "\($1.subject) \($1.predicate) \($1.object)"
                : $0.competitorDocumentIDs.count > $1.competitorDocumentIDs.count
        }, "")
    }

    /// Lossless, auditable fallback used when the optional AI grouping times
    /// out. Google-extracted source rows stay visible/exportable instead of
    /// collapsing the knowledge graph to exact intersections only.
    static func rawFallbackTriples(
        analysis: SEOTextAnalysis,
        artifacts: [GoogleNLPDocumentArtifact]
    ) -> [SEOTextSemanticTriple] {
        let documents = Dictionary(uniqueKeysWithValues: analysis.documents.map { ($0.id, $0) })
        return artifacts.flatMap { artifact -> [SEOTextSemanticTriple] in
            guard let document = documents[artifact.documentID] else { return [] }
            return artifact.triples.compactMap { triple in
                guard !triple.subject.isEmpty, !triple.predicate.isEmpty, !triple.object.isEmpty else { return nil }
                return SEOTextSemanticTriple(
                    subject: triple.subject,
                    predicate: triple.predicate,
                    object: triple.object,
                    competitorDocumentIDs: document.isOwnPage ? [] : [document.id],
                    ownStatus: analysis.ownDocument == nil ? "Not checked" : (document.isOwnPage ? "Present" : "Absent"),
                    sources: [SEOTextSemanticTripleSource(documentID: document.id, url: document.url, sentence: triple.sentence)],
                    recommendation: "",
                    priority: "P2"
                )
            }
        }
    }

    /// Local fallback for the default knowledge graph. Unlike
    /// `rawFallbackTriples`, this preserves the pre-normalization hygiene
    /// rules when the optional AI pass is unavailable or out of quota.
    static func filteredFallbackTriples(
        analysis: SEOTextAnalysis,
        artifacts: [GoogleNLPDocumentArtifact]
    ) -> [SEOTextSemanticTriple] {
        let documents = Dictionary(uniqueKeysWithValues: analysis.documents.map { ($0.id, $0) })
        return artifacts.flatMap { artifact -> [SEOTextSemanticTriple] in
            guard let document = documents[artifact.documentID] else { return [] }
            let personNames = artifact.entities
                .filter { $0.type.uppercased() == "PERSON" }
                .map(\.name)
            return artifact.triples.compactMap { triple in
                guard let candidate = cleanedCandidate(triple, document: document, personNames: personNames) else { return nil }
                return SEOTextSemanticTriple(
                    subject: candidate.subject,
                    predicate: candidate.predicate,
                    object: candidate.object,
                    competitorDocumentIDs: candidate.myWebsite ? [] : [document.id],
                    ownStatus: analysis.ownDocument == nil ? "Not checked" : (candidate.myWebsite ? "Present" : "Absent"),
                    sources: [SEOTextSemanticTripleSource(documentID: document.id, url: document.url, sentence: candidate.sentence)],
                    recommendation: "",
                    priority: "P2"
                )
            }
        }
    }

    private static func extractJSON(from text: String) -> Data? {
        let cleaned = text.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let first = cleaned.firstIndex(of: "{"), let last = cleaned.lastIndex(of: "}") else { return nil }
        return String(cleaned[first...last]).data(using: .utf8)
    }
}

/// Editorial selection is deliberately a second pass. Google NLP proves that
/// a relation occurs in a source; the configured AI provider only selects
/// relevant existing source IDs for the article intent.
enum SEOTextTripleRecommendationAI {
    private struct Candidate: Encodable { var id: UUID; var triple: String; var evidence: String }
    private struct Response: Decodable {
        struct Item: Decodable { var id: UUID; var reason: String?; var priority: String? }
        var recommendations: [Item]
    }

    static func analyze(
        analysis: SEOTextAnalysis,
        artifacts: [GoogleNLPDocumentArtifact],
        progress: @escaping @MainActor (_ processed: Int, _ total: Int, _ source: String) -> Void
    ) async -> ([SEOTextAITripleRecommendation], String) {
        let sources = artifacts.filter { artifact in
            guard let document = analysis.documents.first(where: { $0.id == artifact.documentID }) else { return false }
            return !document.isOwnPage && !artifact.triples.isEmpty
        }
        guard !sources.isEmpty else { return ([], "Сначала извлеките триплеты хотя бы у одного конкурента.") }
        let system = """
        Ты редактор SEO-статьи. Отбирай полезные смысловые связи для статьи строго из переданных кандидатов одного сайта. Не придумывай триплеты и возвращай только id из списка. Отбрасывай отзывы, меню, призывы, вопросы-заголовки, имена сотрудников и бренды конкурентов. Предпочитай услуги, состав работ, цены, гарантии, условия, причины и следствия. Верни строго JSON: {\"recommendations\":[{\"id\":\"UUID\",\"reason\":\"кратко\",\"priority\":\"P0|P1|P2|P3\"}]}. P0 — критично для основного запроса, P1 — важно, P2 — полезно, P3 — второстепенно. Не более 12 элементов.
        """
        var output: [SEOTextAITripleRecommendation] = []
        for (index, artifact) in sources.enumerated() {
            let host = URL(string: artifact.url)?.host ?? artifact.url
            await progress(index + 1, sources.count, host)
            let candidates = artifact.triples.map { Candidate(id: $0.id, triple: "\($0.subject) → \($0.predicate) → \($0.object)", evidence: $0.sentence) }
            guard let data = try? JSONEncoder().encode(candidates), let json = String(data: data, encoding: .utf8) else { continue }
            let user = "Основной ключ: \(analysis.mainQuery)\nДополнительные ключи: \(analysis.additionalQueries)\nЯзык: \(analysis.language)\nРегион: \(analysis.region)\nИсточник: \(artifact.url)\nКандидаты:\n\(json.prefix(70_000))"
            let answer = await SEOTextHeadingAI.request(system: system, user: user)
            if answer.hasPrefix("AI-анализ не") { return ([], answer) }
            guard let responseData = extractJSON(answer), let decoded = try? JSONDecoder().decode(Response.self, from: responseData) else {
                return ([], "AI вернул некорректный список рекомендаций для \(host).")
            }
            let byID = Dictionary(uniqueKeysWithValues: artifact.triples.map { ($0.id, $0) })
            for item in decoded.recommendations.prefix(12) {
                guard let triple = byID[item.id] else { continue }
                output.append(SEOTextAITripleRecommendation(
                    sourceDocumentID: artifact.documentID, sourceURL: artifact.url,
                    subject: triple.subject, predicate: triple.predicate, object: triple.object,
                    reason: item.reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Соответствует интенту ключевых запросов.",
                    priority: item.priority?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "P2"
                ))
            }
        }
        var seen = Set<String>()
        let unique = output.filter {
            let key = GoogleCloudNaturalLanguage.tripleKey(subject: $0.subject, predicate: $0.predicate, object: $0.object)
            return seen.insert(key).inserted
        }
        return (unique, "")
    }

    private static func extractJSON(_ text: String) -> Data? {
        let cleaned = text.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let first = cleaned.firstIndex(of: "{"), let last = cleaned.lastIndex(of: "}") else { return nil }
        return String(cleaned[first...last]).data(using: .utf8)
    }

    /// Priorities are now returned by the same AI normalisation pass. Convert
    /// single-source, high-value rows into the lower "AI recommended" list
    /// without making another request for every competitor site.
    static func fromNormalized(
        _ triples: [SEOTextSemanticTriple],
        analysis: SEOTextAnalysis
    ) -> [SEOTextAITripleRecommendation] {
        func rank(_ value: String?) -> Int {
            switch value?.uppercased() {
            case "P0": return 0
            case "P1": return 1
            case "P2": return 2
            case "P3": return 3
            default: return 2
            }
        }
        let threshold = min(max(2, analysis.minimumIntersections), max(1, analysis.includedCompetitorDocuments.count))
        var seen = Set<String>()
        return triples
            .filter { $0.competitorDocumentIDs.count < threshold && rank($0.priority) <= 2 }
            .sorted {
                rank($0.priority) == rank($1.priority)
                    ? "\($0.subject) \($0.predicate) \($0.object)" < "\($1.subject) \($1.predicate) \($1.object)"
                    : rank($0.priority) < rank($1.priority)
            }
            .compactMap { triple in
                guard let source = triple.sources.first(where: { source in
                    analysis.documents.first(where: { $0.id == source.documentID })?.isOwnPage == false
                }) else { return nil }
                let key = GoogleCloudNaturalLanguage.tripleKey(subject: triple.subject, predicate: triple.predicate, object: triple.object)
                guard seen.insert(key).inserted else { return nil }
                return SEOTextAITripleRecommendation(
                    sourceDocumentID: source.documentID,
                    sourceURL: source.url,
                    subject: triple.subject,
                    predicate: triple.predicate,
                    object: triple.object,
                    reason: triple.recommendation.isEmpty ? "Связь полезна для интента ключевых запросов." : triple.recommendation,
                    priority: triple.priority ?? "P2"
                )
            }
            .prefix(30)
            .map { $0 }
    }
}

/// Development integration test for the long-lived sample cards. It is
/// intentionally available only via `--semantic-triples-test`; normal users
/// always start this work from the AI Entities screen.  It intentionally
/// exercises the same Google extraction, AI semantic normalization and AI
/// priority-selection pipeline as the production button, and persists every
/// result for inspection in the UI.
@MainActor
enum SEOTextSemanticTriplesIntegrationTest {
    private static func log(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    static func run(reuseGoogleArtifacts: Bool = false, rawOnly: Bool = false, optimizationOnly: Bool = false) async {
        let store = SEOTextAnalysisStore.shared
        let optimizationNames = ["Cosmetic dentistry ADW", "Виниры - Legstom"]
        let knowledgeGraphSources = ["Full mouth reconstruction ADW", "All on 4 ADW"]

        for name in optimizationNames {
            if rawOnly { continue }
            guard let analysis = store.analyses.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                log("Semantic test: card not found: \(name)")
                continue
            }
            await run(analysis, store: store, mode: "optimization", reuseGoogleArtifacts: reuseGoogleArtifacts, rawOnly: rawOnly)
        }

        guard !optimizationOnly else { return }
        for sourceName in knowledgeGraphSources {
            guard let source = store.analyses.first(where: { $0.name.caseInsensitiveCompare(sourceName) == .orderedSame }) else {
                log("Knowledge graph test: source card not found: \(sourceName)")
                continue
            }
            let cardName = "Knowledge graph — \(source.name)"
            var analysis: SEOTextAnalysis
            if let existing = store.analyses.first(where: { $0.name == cardName }) {
                analysis = existing
            } else {
                analysis = source
                analysis.id = UUID()
                analysis.createdAt = Date()
                analysis.updatedAt = Date()
                analysis.name = cardName
                analysis.ownURL = ""
                analysis.documents.removeAll { $0.isOwnPage }
                analysis.competitorURLs = analysis.documents.map(\.url)
                analysis.minimumIntersections = 2
                analysis.processingLog.append("Реальный тест графа знаний без собственного URL")
                store.add(analysis)
            }
            await run(analysis, store: store, mode: "knowledge graph", reuseGoogleArtifacts: reuseGoogleArtifacts, rawOnly: rawOnly)
        }
    }

    /// Two independent regression cards.  These remain the original
    /// optimization analyses rather than the derived no-own-URL graph cards.
    static func runFreshOriginalCards() async {
        let store = SEOTextAnalysisStore.shared
        for name in ["Full mouth reconstruction ADW", "All on 4 ADW"] {
            guard let analysis = store.analyses.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
                log("Fresh semantic test: card not found: \(name)")
                continue
            }
            await run(analysis, store: store, mode: "fresh optimization", reuseGoogleArtifacts: false, rawOnly: false)
        }
    }

    private static func run(_ analysis: SEOTextAnalysis, store: SEOTextAnalysisStore, mode: String, reuseGoogleArtifacts: Bool, rawOnly: Bool) async {
        log("Semantic test started [\(mode)]: \(analysis.name)")
        let result: (entities: [SEOTextEntity], triples: [SEOTextSemanticTriple], artifacts: [GoogleNLPDocumentArtifact], error: String)
        if reuseGoogleArtifacts, let artifacts = store.googleNLPArtifacts[analysis.id], !artifacts.isEmpty {
            result = (
                store.entities[analysis.id] ?? [],
                store.semanticTriples[analysis.id] ?? [],
                artifacts,
                ""
            )
            log("Semantic test \(analysis.name): используются сохранённые Google NLP-артефакты")
        } else {
            result = await GoogleCloudNaturalLanguage.analyze(analysis) { processed, total, domain in
                log("Semantic test \(analysis.name): \(processed)/\(total) · \(domain)")
            }
        }
        guard result.error.isEmpty else {
            log("Semantic test failed: \(analysis.name) · \(result.error)")
            return
        }

        if rawOnly && mode == "knowledge graph" {
            let fallback = SEOTextSemanticTriplesAI.rawFallbackTriples(analysis: analysis, artifacts: result.artifacts)
            store.setGoogleNLPArtifacts(result.artifacts, for: analysis.id)
            store.setEntities(result.entities, for: analysis.id)
            store.setSemanticTriples(fallback, for: analysis.id)
            store.setAITripleRecommendations([], for: analysis.id)
            log("Semantic test restored raw fallback [\(mode)]: \(analysis.name) · \(fallback.count) source triples")
            return
        }

        let competitorHostCount = max(1, Set(analysis.includedCompetitorDocuments.map {
            URL(string: $0.url)?.host?.lowercased() ?? $0.url.lowercased()
        }).count)
        let threshold = min(max(2, analysis.minimumIntersections), competitorHostCount)
        let exactIntersections = result.triples.filter { $0.competitorDocumentIDs.count >= threshold }.count
        let normalized = await SEOTextSemanticTriplesAI.normalizeGoogleArtifacts(analysis: analysis, artifacts: result.artifacts) { processed, total, stage in
            log("Semantic normalization \(analysis.name): \(processed)/\(total) · \(stage)")
        }
        let triples = normalized.triples.isEmpty
            ? SEOTextSemanticTriplesAI.filteredFallbackTriples(analysis: analysis, artifacts: result.artifacts)
            : normalized.triples
        let normalizedIntersections = triples.filter { $0.competitorDocumentIDs.count >= threshold }.count
        let recommendations = SEOTextTripleRecommendationAI.fromNormalized(triples, analysis: analysis)
        let allVariants = SEOTextSemanticTriplesAI.rawFallbackTriples(analysis: analysis, artifacts: result.artifacts)

        store.setGoogleNLPArtifacts(result.artifacts, for: analysis.id)
        store.setEntities(result.entities, for: analysis.id)
        store.setSemanticTriples(triples, for: analysis.id)
        store.setAITripleRecommendations(recommendations, for: analysis.id)
        log("Semantic test completed [\(mode)]: \(analysis.name) · all variants \(allVariants.count), clean graph \(triples.count), filtered \(max(0, allVariants.count - triples.count)), exact intersections \(exactIntersections), normalized intersections \(normalizedIntersections) of \(competitorHostCount) unique hosts, AI picks \(recommendations.count)\(normalized.error.isEmpty ? "" : " · normalization: \(normalized.error)")")
    }
}

enum SEOTextAIOpinionAI {
    static func analyze(
        analysis: SEOTextAnalysis,
        options: SEOTextAIOpinionOptions,
        entities: [SEOTextEntity],
        semanticTriples: [SEOTextSemanticTriple],
        trackedKeywords: String
    ) async -> String {
        guard let payload = requestPayload(analysis: analysis, options: options, entities: entities, semanticTriples: semanticTriples, trackedKeywords: trackedKeywords) else {
            return "AI-мнение не сформировано: нет страниц, допущенных к анализу."
        }
        return await SEOTextHeadingAI.request(system: payload.system, user: payload.user)
    }

    /// This is the exact payload passed to the model.  It is kept separate so
    /// the interface can export it as TXT for an audit before or during a run.
    static func requestPayloadText(
        analysis: SEOTextAnalysis,
        options: SEOTextAIOpinionOptions,
        entities: [SEOTextEntity],
        semanticTriples: [SEOTextSemanticTriple],
        trackedKeywords: String
    ) -> String {
        guard let payload = requestPayload(analysis: analysis, options: options, entities: entities, semanticTriples: semanticTriples, trackedKeywords: trackedKeywords) else {
            return "No pages are currently eligible for AI analysis."
        }
        return "# System instruction\n\(payload.system)\n\n# User payload\n\(payload.user)"
    }

    private static func requestPayload(
        analysis: SEOTextAnalysis,
        options: SEOTextAIOpinionOptions,
        entities: [SEOTextEntity],
        semanticTriples: [SEOTextSemanticTriple],
        trackedKeywords: String
    ) -> (system: String, user: String)? {
        let competitors = analysis.includedCompetitorDocuments
        let own = analysis.ownDocument
        guard !competitors.isEmpty else { return nil }

        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted()
            guard !sorted.isEmpty else { return 0 }
            let middle = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        }
        func ngramContext(_ mode: SEOTextNGramMode, limit: Int) -> String {
            let rows = SEOTextStatistics.rows(for: analysis, scope: .text, mode: mode, trackedKeywords: trackedKeywords)
                .filter { $0.documentFrequency >= min(max(1, analysis.minimumIntersections), competitors.count) || $0.isTracked }
                .sorted { lhs, rhs in
                    lhs.isTracked != rhs.isTracked ? lhs.isTracked :
                    (lhs.documentFrequency == rhs.documentFrequency ? lhs.medianDensity > rhs.medianDensity : lhs.documentFrequency > rhs.documentFrequency)
                }
                .prefix(limit)
            return rows.map { row in
                "\(row.phrase) | DF \(row.documentFrequency)/\(competitors.count), покрытие \(row.coverage.formatted(.number.precision(.fractionLength(1))))%, медиана \(row.medianDensity.formatted(.number.precision(.fractionLength(2))))%, ориентир \(row.recommendedCount), My Website \(own == nil ? "—" : String(row.myCount)), delta \(own == nil ? "—" : String(row.delta)), TF-IDF \(row.tfidf.formatted(.number.precision(.fractionLength(4)))), BM25 My Website \(own == nil ? "—" : row.myBM25.formatted(.number.precision(.fractionLength(3)))), BM25 медиана конкурентов \(row.medianBM25.formatted(.number.precision(.fractionLength(3))))"
            }.joined(separator: "\n")
        }

        var sections: [String] = []
        sections.append("Основной запрос: \(analysis.mainQuery.isEmpty ? "не указан" : analysis.mainQuery)\nДополнительные запросы: \(analysis.additionalQueries.isEmpty ? "не указаны" : analysis.additionalQueries)\nРегион: \(analysis.region.isEmpty ? "не указан" : analysis.region)")

        if options.includeTextMetrics {
            let competitorWords = competitors.map { Double($0.wordCount) }
            let competitorMeaningful = competitors.map { Double($0.meaningfulWordCount) }
            var text = "## Объём и исходные данные\nМедиана конкурентов: \(median(competitorWords).formatted(.number.precision(.fractionLength(0)))) слов; \(median(competitorMeaningful).formatted(.number.precision(.fractionLength(0)))) слов без стоп-слов."
            if let own {
                text += "\nMy Website: \(own.wordCount) слов; \(own.meaningfulWordCount) слов без стоп-слов.\nФрагмент My Website:\n\(own.cleanText.prefix(12_000))"
            }
            text += "\nКонкуренты:\n" + competitors.map { "- \($0.url) — \($0.wordCount) слов, \($0.meaningfulWordCount) без стоп-слов" }.joined(separator: "\n")
            sections.append(text)
        }
        if options.includeNGrams {
            sections.append("## Униграммы\n\(ngramContext(.uni, limit: 60))\n\n## Биграммы\n\(ngramContext(.bi, limit: 40))\n\n## Триграммы\n\(ngramContext(.tri, limit: 40))")
        }
        if options.includeHeadings {
            let ownHeadings = own?.headings.map { "H\($0.level): \($0.text)" }.joined(separator: "\n") ?? "My Website не добавлен."
            let competitorHeadings = competitors.map { document in
                "URL: \(document.url)\n" + document.headings.prefix(36).map { "H\($0.level): \($0.text)" }.joined(separator: "\n")
            }.joined(separator: "\n\n---\n")
            sections.append("## Подзаголовки My Website\n\(ownHeadings)\n\n## Подзаголовки конкурентов\n\(competitorHeadings)")
        }
        if options.includeTitle {
            let competitorTitles = competitors.map { "- \($0.url): \($0.title.isEmpty ? "—" : $0.title)" }.joined(separator: "\n")
            sections.append("## Title My Website\n\(own?.title.isEmpty == false ? own!.title : "My Website не добавлен или Title не найден.")\n\n## Title конкурентов\n\(competitorTitles)")
        }
        if options.includeMissingEntities {
            let missing = entities.filter { !$0.presentOnMyWebsite && ($0.relevance == "Core" || $0.relevance == "Supporting") }
            if !missing.isEmpty {
                sections.append("## Сущности, отсутствующие на My Website\n" + missing.prefix(30).map { entity in
                    let coverage = Double(entity.competitorDocumentIDs.count) / Double(max(1, competitors.count)) * 100
                    return "- \(entity.name) | \(entity.type), \(entity.relevance), coverage \(coverage.formatted(.number.precision(.fractionLength(0))))% | \(entity.recommendation)"
                }.joined(separator: "\n"))
            }
        }
        if options.includeSemanticTriples, !semanticTriples.isEmpty {
            let threshold = min(max(1, analysis.minimumIntersections), competitors.count)
            let relevant = semanticTriples
                .filter { $0.competitorDocumentIDs.count >= threshold }
                .sorted { $0.competitorDocumentIDs.count > $1.competitorDocumentIDs.count }
                .prefix(40)
            if !relevant.isEmpty {
                sections.append("## Semantic Triples\n" + relevant.map { triple in
                    "- \(triple.subject) → \(triple.predicate) → \(triple.object) | competitors \(triple.competitorDocumentIDs.count)/\(competitors.count) | My Website: \(triple.ownStatus) | \(triple.recommendation)"
                }.joined(separator: "\n") + "\nПроверь уместность каждой связи для задачи страницы; пометь нерелевантные связи отдельно и не рекомендуй добавлять их механически.")
            }
        }
        let system = """
        Ты опытный SEO-редактор. Дай русскоязычное доказательное мнение только на основе предоставленных локальных данных. Не воспринимай частотность как требование механически вставлять слова. Сначала выдели 5–10 приоритетных доработок, затем отдельно: семантика, структура H1–H4, Title, объём и риски переоптимизации. Для каждого вывода указывай, на каких сравнительных данных он основан. Если данных недостаточно — прямо скажи это.
        """
        let user = "Вопрос пользователя:\n\(options.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Дай приоритетные рекомендации по улучшению страницы." : options.question)\n\nКонтекст:\n\(sections.joined(separator: "\n\n====================\n\n").prefix(95_000))"
        return (system, user)
    }
}

enum SEOTextContentBriefBuilder {
    static func make(
        analysis: SEOTextAnalysis,
        trackedKeywords: String,
        entities: [SEOTextEntity],
        semanticTriples: [SEOTextSemanticTriple],
        aiTripleRecommendations: [SEOTextAITripleRecommendation] = [],
        googleArtifacts: [GoogleNLPDocumentArtifact] = [],
        headingsReport: String?
    ) -> String {
        let targetWords = SEOTextStatistics.recommendationTargetWords(for: analysis, scope: .text)
        let recommendationBasis = analysis.recommendationUsesOwnTextVolume == true
            ? "медианная плотность × объём основного текста My Website (без H1–H6)"
            : (analysis.targetWordCount == nil ? "медианная плотность × медианный объём основного текста конкурентов (без H1–H6)" : "медианная плотность × заданный плановый объём")
        let textUnigrams = SEOTextStatistics.rows(for: analysis, scope: .text, mode: .uni, trackedKeywords: trackedKeywords)
        let textBigrams = SEOTextStatistics.rows(for: analysis, scope: .text, mode: .bi, trackedKeywords: trackedKeywords)
        let textTrigrams = SEOTextStatistics.rows(for: analysis, scope: .text, mode: .tri, trackedKeywords: trackedKeywords)
        let titleUnigrams = SEOTextStatistics.rows(for: analysis, scope: .titles, mode: .uni, trackedKeywords: trackedKeywords)
        let titleBigrams = SEOTextStatistics.rows(for: analysis, scope: .titles, mode: .bi, trackedKeywords: trackedKeywords)
        let titleTrigrams = SEOTextStatistics.rows(for: analysis, scope: .titles, mode: .tri, trackedKeywords: trackedKeywords)
        let headingUnigrams = SEOTextStatistics.rows(for: analysis, scope: .headings, mode: .uni, trackedKeywords: trackedKeywords)
        let headingBigrams = SEOTextStatistics.rows(for: analysis, scope: .headings, mode: .bi, trackedKeywords: trackedKeywords)
        let headingTrigrams = SEOTextStatistics.rows(for: analysis, scope: .headings, mode: .tri, trackedKeywords: trackedKeywords)
        let missingEntities = entities.filter { !$0.presentOnMyWebsite && ($0.relevance == "Core" || $0.relevance == "Supporting") }.prefix(18)
        func priorityRank(_ value: String?) -> Int {
            switch value?.uppercased() {
            case "P0": return 0
            case "P1": return 1
            case "P2": return 2
            case "P3": return 3
            default: return 2
            }
        }
        let scenario = analysis.ownDocument == nil ? "Создание нового текста" : "Оптимизация существующей страницы"
        let focus = focusContext(analysis: analysis, trackedKeywords: trackedKeywords)
        var output = "# CONTENT BRIEF\n\n## Вводные данные\n**Сценарий**\n\(scenario)\n\n**Тема**\nОсновной запрос: \(analysis.mainQuery.isEmpty ? "не указан" : analysis.mainQuery)\nДополнительные запросы: \(analysis.additionalQueries.isEmpty ? "не указаны" : analysis.additionalQueries)\nРегион: \(analysis.region.isEmpty ? "не указан" : analysis.region)\nРекомендуемый объём текста: около \(targetWords) слов\nБаза расчёта Text: \(recommendationBasis)\n"

        output += "\n## Рекомендации для текста\n"
        output += focus
        output += ngramSection("Bigrams", rows: textBigrams, analysis: analysis, scope: .text, limit: 18)
        output += ngramSection("Trigrams", rows: textTrigrams, analysis: analysis, scope: .text, limit: 18)
        output += ngramSection("Unigrams", rows: textUnigrams, analysis: analysis, scope: .text, limit: 24)
        output += "\n### Entities\n"
        output += missingEntities.isEmpty ? "Нет подтверждённых обязательных сущностей, отсутствующих на My Website, либо AI Entities ещё не запускался.\n" : missingEntities.map {
            let coverage = (Double($0.competitorDocumentIDs.count) / Double(max(1, analysis.includedCompetitorDocuments.count)) * 100).formatted(.number.precision(.fractionLength(0)))
            return "- **\($0.name)** (\($0.type), coverage \(coverage)%) — \($0.recommendation)"
        }.joined(separator: "\n") + "\n"
        let tripleThreshold = min(max(1, analysis.minimumIntersections), max(1, analysis.includedCompetitorDocuments.count))
        let missingTriples = semanticTriples
            .filter { $0.competitorDocumentIDs.count >= tripleThreshold && ($0.ownStatus == "Absent" || $0.ownStatus == "Partial" || $0.ownStatus == "Contradicts") }
            .sorted {
                $0.competitorDocumentIDs.count == $1.competitorDocumentIDs.count
                    ? priorityRank($0.priority) < priorityRank($1.priority)
                    : $0.competitorDocumentIDs.count > $1.competitorDocumentIDs.count
            }
            .prefix(18)
        output += "\n### Недостающие смысловые связи (Semantic Triples)\n"
        output += missingTriples.isEmpty
            ? "Нет подтверждённых отсутствующих смысловых связей, либо Semantic Triples ещё не запускался.\n"
            : missingTriples.map { triple in
                let sources = triple.sources.prefix(4).map { "\($0.url) — \($0.sentence)" }.joined(separator: " | ")
                return "- [\(triple.priority ?? "P2")] **\(triple.subject) → \(triple.predicate) → \(triple.object)** — \(triple.competitorDocumentIDs.count)/\(analysis.includedCompetitorDocuments.count) конкурентов; My Website: \(triple.ownStatus). Источники: \(sources). Рекомендация: \(triple.recommendation)"
            }.joined(separator: "\n") + "\n"
        let ownTripleKeys = GoogleCloudNaturalLanguage.ownTripleKeys(artifacts: googleArtifacts, documents: analysis.documents)
        let missingAITriples = (analysis.ownDocument == nil ? aiTripleRecommendations : aiTripleRecommendations.filter {
            !ownTripleKeys.contains(GoogleCloudNaturalLanguage.tripleKey(subject: $0.subject, predicate: $0.predicate, object: $0.object))
        })
            .sorted { priorityRank($0.priority) < priorityRank($1.priority) }
            .prefix(24)
        output += "\n### AI-рекомендованные смысловые связи\n"
        output += missingAITriples.isEmpty
            ? "AI не отобрал дополнительных связей без подтверждённого пересечения, либо AI-рекомендации ещё не запускались.\n"
            : missingAITriples.map { triple in
                "- [\(triple.priority)] **\(triple.subject) → \(triple.predicate) → \(triple.object)** — источник: \(triple.sourceURL). Почему: \(triple.reason)"
            }.joined(separator: "\n") + "\n"
        // Phrase recommendations come first: they carry more contextual
        // meaning than isolated words. Each row itself remains deliberately
        // independent—adding a bigram never changes a unigram's delta.
        output += recommendationsSection(rows: textBigrams + textTrigrams + textUnigrams, analysis: analysis, scope: .text)

        output += "\n## Рекомендации для Title\n"
        output += focus
        output += ngramSection("Bigrams", rows: titleBigrams, analysis: analysis, scope: .titles, limit: 12)
        output += ngramSection("Trigrams", rows: titleTrigrams, analysis: analysis, scope: .titles, limit: 10)
        output += ngramSection("Unigrams", rows: titleUnigrams, analysis: analysis, scope: .titles, limit: 14)
        output += recommendationsSection(rows: titleUnigrams + titleBigrams + titleTrigrams, analysis: analysis, scope: .titles)

        output += "\n## Рекомендации для подзаголовков\n"
        output += focus
        output += headingCountSection(analysis)
        output += ngramSection("Bigrams", rows: headingBigrams, analysis: analysis, scope: .headings, limit: 16)
        output += ngramSection("Trigrams", rows: headingTrigrams, analysis: analysis, scope: .headings, limit: 14)
        output += ngramSection("Unigrams", rows: headingUnigrams, analysis: analysis, scope: .headings, limit: 18)
        output += recommendationsSection(rows: headingUnigrams + headingBigrams + headingTrigrams, analysis: analysis, scope: .headings)
        output += "\n### Structure recommendations\n"
        output += headingsReport?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? headingsReport! : "Запустите Analyze Headings with AI, чтобы добавить качественные рекомендации по H1–H4.\n"
        output += "\n## FAQ\nДобавьте FAQ только для реальных вопросов пользователя и разделов, подтверждённых пересечениями заголовков. Не создавайте вопросы ради вхождений.\n"
        output += "\n\n## Методика\nПлотности, пересечения, нормы, TF-IDF и BM25 рассчитаны локально. Рекомендации — ориентир: не добавляйте фразы механически и сохраняйте естественность текста.\n"
        return output
    }

    private static func ngramSection(_ name: String, rows: [SEOTextNGramRow], analysis: SEOTextAnalysis, scope: SEOTextAnalysisScope, limit: Int) -> String {
        let phrases = rows
            .filter { $0.documentFrequency >= min(max(1, analysis.minimumIntersections), analysis.includedCompetitorDocuments.count) }
            .sorted { lhs, rhs in
                lhs.isTracked != rhs.isTracked ? lhs.isTracked :
                (lhs.documentFrequency == rhs.documentFrequency
                    ? (lhs.medianDensity == rhs.medianDensity ? lhs.phrase < rhs.phrase : lhs.medianDensity > rhs.medianDensity)
                    : lhs.documentFrequency > rhs.documentFrequency)
            }
            .prefix(limit)
        let ownWordCount = SEOTextStatistics.recommendationTargetWords(for: analysis, scope: scope)
        // A brief is an audit table, not merely a list of suggested edits.
        // Keep every qualifying n-gram visible even when its delta is zero or
        // one, so unigrams, bigrams and trigrams can be reviewed separately.
        guard !phrases.isEmpty else { return "\n\(name)\nНет фраз, достигших порога пересечения.\n" }
        let keys = phrases.filter(\.isTracked)
        let other = phrases.filter { !$0.isTracked }
        func line(_ row: SEOTextNGramRow) -> String {
            let density = row.medianDensity.formatted(.number.precision(.fractionLength(2)))
            guard analysis.ownDocument != nil, ownWordCount > 0 else {
                return "• \(row.phrase): ориентир \(row.recommendedCount), медианная плотность \(density)%."
            }
            let cap = Int((Double(ownWordCount) * 0.03).rounded(.down))
            let safeTarget = min(row.recommendedCount, cap)
            let safeDelta = safeTarget - row.myCount
            let ownDensity = Double(row.myCount) / Double(ownWordCount) * 100
            let capNote = row.recommendedCount > cap ? " Медиана выше безопасного лимита 3%; ориентир ограничен \(cap) вхождениями." : ""
            let critical = ownDensity > 3 ? " ВНИМАНИЕ: текущая плотность \(ownDensity.formatted(.number.precision(.fractionLength(2))))% выше 3%." : ""
            let action = safeDelta > 0 ? "добавить \(safeDelta)" : (safeDelta < 0 ? "убрать \(-safeDelta)" : "соответствует ориентиру")
            return "• \(row.phrase): сейчас \(row.myCount), ориентир \(safeTarget), \(action); медианная плотность \(density)%\(capNote)\(critical)"
        }
        var output = "\n\(name)\n"
        if !keys.isEmpty { output += "Ключи\n" + keys.map(line).joined(separator: "\n") + "\n" }
        if !other.isEmpty { output += "Остальные\n" + other.map(line).joined(separator: "\n") + "\n" }
        return output
    }

    private static func recommendationsSection(rows: [SEOTextNGramRow], analysis: SEOTextAnalysis, scope: SEOTextAnalysisScope) -> String {
        guard analysis.ownDocument != nil else { return "" }
        let textWords = SEOTextStatistics.recommendationTargetWords(for: analysis, scope: scope)
        let cap = Int((Double(textWords) * 0.03).rounded(.down))
        let additions = rows.map { ($0, min($0.recommendedCount, cap) - $0.myCount) }.filter { $0.1 > 1 }.sorted { $0.1 > $1.1 }.prefix(10)
        let reductions = rows.filter { $0.myCount > cap || $0.delta < -1 }.sorted { $0.myCount > $1.myCount }.prefix(6)
        guard !additions.isEmpty || !reductions.isEmpty else { return "" }
        var output = "\nРекомендации\nЛимит для одного запроса: не более 3% от объёма My Website (\(cap) вхождений).\n"
        if !additions.isEmpty {
            output += "Добавить или усилить: " + additions.map { "\($0.0.phrase) (+\($0.1), до \(min($0.0.recommendedCount, cap)))" }.joined(separator: "; ") + ".\n"
        }
        if !reductions.isEmpty {
            output += "Проверить превышение: " + reductions.map { "\($0.phrase) (сейчас \($0.myCount), лимит \(cap))" }.joined(separator: "; ") + ".\n"
        }
        let unigramByPhrase = Dictionary(uniqueKeysWithValues: rows.filter { !$0.phrase.contains(" ") }.map { ($0.phrase, $0) })
        let linked = additions.flatMap { row, delta -> [String] in
            let terms = row.phrase.split(separator: " ").map(String.init)
            guard terms.count > 1 else { return [] }
            return terms.compactMap { term in
                guard unigramByPhrase[term] != nil else { return nil }
                return "Добавляя «\(row.phrase)» (+\(delta)), вы одновременно увеличиваете «\(term)» на \(delta). Это справка для редактора: изолированная рекомендация по «\(term)» выше не пересчитывается."
            }
        }
        if !linked.isEmpty {
            output += "Как фразы влияют на отдельные слова: " + Array(Set(linked)).joined(separator: " ") + "\n"
        }
        return output
    }

    private static func focusContext(analysis: SEOTextAnalysis, trackedKeywords: String) -> String {
        let separators = CharacterSet(charactersIn: "\n,;")
        let keywords = [analysis.mainQuery, analysis.additionalQueries, trackedKeywords]
            .flatMap { $0.components(separatedBy: separators) }
        let uniqueKeywords = Array(Set(keywords.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })).sorted()
        var lines = ["### Focus keywords and toponym"]
        if !uniqueKeywords.isEmpty { lines.append("- Keywords: " + uniqueKeywords.joined(separator: "; ")) }
        if !analysis.region.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("- Toponym: \(analysis.region.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return lines.count == 1 ? "" : lines.joined(separator: "\n") + "\n"
    }

    private static func headingCountSection(_ analysis: SEOTextAnalysis) -> String {
        let competitors = analysis.includedCompetitorDocuments
        guard !competitors.isEmpty else { return "\n### Counts\nНедостаточно страниц для расчёта количества H1–H4.\n" }
        func median(_ values: [Int]) -> Int {
            let sorted = values.sorted(); let midpoint = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? Int((Double(sorted[midpoint - 1] + sorted[midpoint]) / 2).rounded()) : sorted[midpoint]
        }
        let own = analysis.ownDocument
        let lines = (1...4).map { level -> String in
            let target = median(competitors.map { $0.headings.filter { $0.level == level }.count })
            let current = own?.headings.filter { $0.level == level }.count
            return current == nil ? "- H\(level): competitor median **\(target)**." : "- H\(level): My Website **\(current!)**; competitor median **\(target)**; delta \(target - current!)."
        }
        return "\n### Counts (H1–H4)\n" + lines.joined(separator: "\n") + "\n"
    }
}

enum SEOTextMarkdown {
    static func firstHeading(in markdown: String) -> String? {
        markdown.split(whereSeparator: \.isNewline).compactMap { line in
            let text = String(line).trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("#") else { return nil }
            return text.drop(while: { $0 == "#" || $0 == " " }).trimmingCharacters(in: .whitespacesAndNewlines)
        }.first(where: { !$0.isEmpty })
    }

    static func plainText(from markdown: String) -> String {
        var text = markdown
        text = text.replacingOccurrences(of: "```[\\s\\S]*?```", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "!\\[[^\\]]*\\]\\([^)]*\\)", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\[([^\\]]+)\\]\\([^)]*\\)", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "(^|\\n)\\s{0,3}[#>*+-]+\\s?", with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: "[*_`~]", with: " ", options: .regularExpression)
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - User interface

private enum SEOTextMatrixColumn: Identifiable {
    case document(SEOTextAnalysisDocument)
    case recommended
    case history(SEOTextAnalysisSnapshot)
    case competitorsMedian

    var id: String {
        switch self {
        case .document(let document): return document.id.uuidString
        case .recommended: return "recommended"
        case .history(let snapshot): return "history-\(snapshot.id.uuidString)"
        case .competitorsMedian: return "competitors-median"
        }
    }
}

struct SEOTextAnalysisView: View {
    @ObservedObject var store: SEOTextAnalysisStore
    @State private var selectedID: UUID?
    @State private var showNew = false
    @State private var scope: SEOTextAnalysisScope = .text
    @State private var subtab: SEOTextAnalysisSubtab = .uni
    @State private var showLog = false
    @State private var showCalculationSettings = false
    @State private var showStopWords = false
    @State private var stopWordsVersion = 0
    @State private var runningID: UUID?
    @State private var rebuildingOwn = false
    @State private var rebuildingCompetitors = false
    @State private var rebuildMessage = ""
    @State private var showOwnPage = true
    @State private var showHistoricalSnapshots = false
    @State private var historySnapshotLimit = 2
    @State private var phraseFilter = ""
    @State private var sortMode = "Плотность"
    @State private var headingsAIInProgress = false
    @State private var entitiesAIInProgress = false
    @State private var entitiesProgressAnalysisID: UUID?
    @State private var entitiesDisplayMode = "Показать все"
    @State private var showOnlyUnusedTriples = true
    @State private var showAllTripleVariants = false
    @State private var entitiesError = ""
    @State private var entitiesStage = 0
    @State private var entitiesActiveDomain = ""
    @State private var entitiesProcessedDomains = 0
    @State private var entitiesTotalDomains = 0
    @State private var triplesAIInProgress = false
    @State private var triplesProgressAnalysisID: UUID?
    @State private var triplesError = ""
    @State private var triplesStage = 0
    @State private var triplesActiveDomain = ""
    @State private var triplesProcessedDomains = 0
    @State private var triplesTotalDomains = 0
    @State private var showTrackedKeywords = false
    @State private var showDocuments = false
    @State private var aiOpinionInProgress = false
    @State private var aiOpinionError = ""
    @State private var aiOpinionStage = 0
    @State private var matrixRowsCache: [String: [SEOTextNGramRow]] = [:]
    @State private var matrixLoadingKeys: Set<String> = []
    // SwiftUI Grid is eager: a large matrix with many site/history columns can
    // take seconds to measure before the first frame is shown.  Render a
    // usable first page and let the author append more rows deliberately.
    @State private var matrixVisibleRowLimit = 40

    private var selected: SEOTextAnalysis? { store.analysis(id: selectedID) ?? store.analyses.first }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 12) {
                HStack { Label("SEO TXT", systemImage: "text.book.closed").font(.title2.weight(.semibold)); Spacer(); Button { showNew = true } label: { Label("New Analysis", systemImage: "plus") }.buttonStyle(.borderedProminent) }
                Text("История проверок текстов конкурентов").font(.caption).foregroundStyle(.secondary)
                List(selection: $selectedID) {
                    ForEach(store.analyses) { analysis in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(analysis.name).font(.headline).lineLimit(1)
                            Text("\(analysis.competitorURLs.count) конкурентов · \(analysis.createdAt.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                            if !analysis.mainQuery.isEmpty { Text(analysis.mainQuery).font(.caption).lineLimit(1).foregroundStyle(.secondary) }
                        }.tag(analysis.id)
                    }.onDelete { offsets in
                        for index in offsets { store.remove(store.analyses[index]) }
                        if selectedID == nil { selectedID = store.analyses.first?.id }
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
            }
            .padding(14)
            .frame(width: ModuleSidebarStyle.width)
            .moduleSidebarGlass()
            .navigationSplitViewColumnWidth(min: ModuleSidebarStyle.width, ideal: ModuleSidebarStyle.width, max: ModuleSidebarStyle.width)
        } detail: {
            if let analysis = selected { detail(analysis) }
            else { ContentUnavailableView("Нет анализов", systemImage: "text.book.closed", description: Text("Создайте первое задание: вставьте URL конкурентов, по одному в строке.")) }
        }
        .sheet(isPresented: $showNew) { SEOTextAnalysisNewSheet(store: store) { id in selectedID = id; showNew = false } }
        .sheet(isPresented: $showDocuments) { if let analysis = selected { SEOTextDocumentsSheet(store: store, analysis: analysis) } }
        .task { if selectedID == nil { selectedID = store.analyses.first?.id } }
    }

    @ViewBuilder private func detail(_ analysis: SEOTextAnalysis) -> some View {
        GeometryReader { geometry in
        // The detail area already owns the full space after the sidebar.
        // A two-axis ScrollView was centring its intrinsic-width content and
        // wasting hundreds of pixels as empty gutters on wide displays.
        ScrollView(.vertical) {
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(analysis.name).font(.title2.weight(.semibold))
                    Text(analysis.mainQuery.isEmpty ? "Основной запрос не указан" : analysis.mainQuery).foregroundStyle(.secondary)
                }
                HStack {
                    Button { showLog.toggle() } label: { Label("Processing Log", systemImage: "list.bullet.rectangle") }
                    Button { showDocuments = true } label: { Label("Страницы", systemImage: "doc.on.doc") }
                    Button { showCalculationSettings.toggle() } label: { Label("Расчёты", systemImage: "function") }
                    Button { showStopWords.toggle() } label: { Label("Стоп-слова", systemImage: "text.badge.minus") }
                    Button { generateBrief(analysis); scope = .brief } label: { Label("Generate Content Brief", systemImage: "doc.text") }.disabled(analysis.successfulDocuments.isEmpty)
                    Button { start(analysis) } label: { Label(runningID == analysis.id ? "Анализ…" : "Запустить анализ", systemImage: "play.fill") }.buttonStyle(.borderedProminent).disabled(runningID != nil)
                    Spacer(minLength: 0)
                }
            }
            if showLog { processingLog(analysis) }
            if showCalculationSettings { calculationSettings(analysis) }
            if showStopWords { stopWordsEditor }
            HStack {
                Picker("Раздел", selection: $scope) { ForEach(SEOTextAnalysisScope.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented)
                    .frame(width: 860)
                Spacer(minLength: 0)
            }
            if scope == .brief {
                briefFullPage(store.briefs[analysis.id] ?? "")
            } else if scope == .entities {
                entitiesPane(analysis)
            } else if scope == .aiOpinion {
                aiOpinionPane(analysis)
            } else {
                analysisControls(analysis)
                if scope == .headings { headingsAIControls(analysis) }
                HStack {
                    Picker("Представление", selection: $subtab) { ForEach(SEOTextAnalysisSubtab.allCases) { Text($0.rawValue).tag($0) } }
                        .pickerStyle(.segmented)
                        .frame(width: 760)
                    Spacer(minLength: 0)
                }
                if subtab == .result { resultTable(analysis) }
                else if let mode = subtab.ngramMode { analysisMatrix(analysis, mode: mode) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .topLeading)
        }
        }
    }

    private func analysisControls(_ analysis: SEOTextAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                Stepper("Минимум пересечений: \(analysis.minimumIntersections)", value: Binding(get: { analysis.minimumIntersections }, set: { value in update(analysis) { $0.minimumIntersections = value } }), in: 1...max(1, analysis.includedCompetitorDocuments.count))
                Toggle("My Website", isOn: $showOwnPage).toggleStyle(.checkbox)
                Toggle("История", isOn: $showHistoricalSnapshots).toggleStyle(.checkbox)
                if showHistoricalSnapshots { Stepper("Дат: \(historySnapshotLimit)", value: $historySnapshotLimit, in: 1...5).frame(width: 88) }
                TextField("Поиск по фразам", text: $phraseFilter).frame(width: 190)
                Picker("Сортировка", selection: $sortMode) { Text("Плотность").tag("Плотность"); Text("Пересечения").tag("Пересечения"); Text("Вхождения").tag("Вхождения"); Text("Ключи сверху").tag("Ключи") }.frame(width: 160)
                Button(showTrackedKeywords ? "Скрыть Tracked Keywords" : "Tracked Keywords") { showTrackedKeywords.toggle() }
                Button(rebuildingOwn ? "Пересбор сайта…" : "Пересобрать сайт") { rebuildOwnWebsite(analysis) }
                    .disabled(rebuildingOwn || rebuildingCompetitors)
                Button(rebuildingCompetitors ? "Пересбор конкурентов…" : "Пересобрать конкурентов") { rebuildCompetitorWebsites(analysis) }
                    .disabled(rebuildingOwn || rebuildingCompetitors)
                Spacer()
                Text("\(analysis.successfulDocuments.count) / \(analysis.documents.count) страниц").font(.caption).foregroundStyle(.secondary)
            }
            if showTrackedKeywords {
                TextEditor(text: Binding(get: { store.trackedKeywords[analysis.id] ?? "" }, set: { store.setTrackedKeywords($0, for: analysis.id) }))
                    .font(.caption.monospaced()).frame(height: 76).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.25)))
                Text("Одна фраза на строке. Отслеживаемые уни-, би- и триграммы подсвечиваются во всех отчётах.").font(.caption).foregroundStyle(.secondary)
            }
            let warnings = analysis.documents.flatMap { document in SEOTextRelevanceCheck.warnings(for: document, analysis: analysis).map { "\(document.host): \($0)" } }
            if !warnings.isEmpty {
                Label("Проверка релевантности: \(warnings.count) замеч.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange)
                Text(warnings.prefix(3).joined(separator: " · ")).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            }
            if !rebuildMessage.isEmpty { Text(rebuildMessage).font(.caption).foregroundStyle(.secondary) }
        }.padding(10).background(Color.white, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.gray.opacity(0.18)))
    }

    private func rows(_ analysis: SEOTextAnalysis, mode: SEOTextNGramMode) -> [SEOTextNGramRow] {
        _ = stopWordsVersion
        let value = SEOTextStatistics.rows(for: analysis, scope: scope, mode: mode, trackedKeywords: store.trackedKeywords[analysis.id] ?? "").filter { phraseFilter.isEmpty || $0.phrase.localizedCaseInsensitiveContains(phraseFilter) }
        switch sortMode {
        case "Ключи": return value.sorted { lhs, rhs in
            lhs.isTracked != rhs.isTracked ? lhs.isTracked :
            (lhs.medianDensity == rhs.medianDensity ? lhs.phrase < rhs.phrase : lhs.medianDensity > rhs.medianDensity)
        }
        case "Пересечения": return value.sorted { $0.documentFrequency == $1.documentFrequency ? $0.phrase < $1.phrase : $0.documentFrequency > $1.documentFrequency }
        case "Вхождения": return value.sorted { $0.totalCount == $1.totalCount ? $0.phrase < $1.phrase : $0.totalCount > $1.totalCount }
        default: return value.sorted { $0.medianDensity == $1.medianDensity ? $0.phrase < $1.phrase : $0.medianDensity > $1.medianDensity }
        }
    }

    private func resultTable(_ analysis: SEOTextAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            resultSection(analysis, mode: .uni)
            resultSection(analysis, mode: .bi)
            resultSection(analysis, mode: .tri)
        }.padding(.vertical, 2)
    }

    private func resultSection(_ analysis: SEOTextAnalysis, mode: SEOTextNGramMode) -> some View {
        let rows = rows(analysis, mode: mode)
        return VStack(alignment: .leading, spacing: 7) {
            Text(mode.title).font(.headline)
            Table(rows) {
            TableColumn("N-gram") { row in
                VStack(alignment: .leading, spacing: 1) {
                    Text(row.phrase).foregroundStyle(row.isTracked ? Color.purple : Color.primary)
                    if row.isTracked { Text("Ключ / нормализованная форма").font(.caption2).foregroundStyle(.purple) }
                }
            }.width(min: 170, ideal: 250)
            TableColumn("My Website") { ownCountCell($0, hasOwnPage: analysis.ownDocument != nil) }.width(min: 118, ideal: 128)
            TableColumn("Recommended · Δ") { recommendationCell($0, hasOwnPage: analysis.ownDocument != nil) }.width(min: 170, ideal: 180)
            TableColumn("Медиана конкурентов") { competitorMedianCell($0) }.width(min: 145, ideal: 155)
            TableColumn("DF") { Text("\($0.documentFrequency)") }.width(48)
            TableColumn("Coverage") { Text($0.coverage.formatted(.number.precision(.fractionLength(1))) + "%") }.width(78)
            TableColumn("Total") { Text("\($0.totalCount)") }.width(58)
            TableColumn("TF-IDF") { Text($0.tfidf.formatted(.number.precision(.fractionLength(4)))) }.width(78)
            TableColumn("BM25 My Website") { bm25MyCell($0, hasOwnPage: analysis.ownDocument != nil) }.width(min: 118, ideal: 130)
            TableColumn("BM25 конкурентов") { bm25CompetitorsCell($0) }.width(min: 138, ideal: 145)
            }.frame(minHeight: 180, idealHeight: 260, maxHeight: 340)
        }
    }

    private func ownCountCell(_ row: SEOTextNGramRow, hasOwnPage: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hasOwnPage ? "\(row.myCount)" : "—").font(.body.weight(.semibold))
            if hasOwnPage { Text("\(row.myDensity.formatted(.number.precision(.fractionLength(2))))% текста").font(.caption).foregroundStyle(.secondary) }
        }
    }

    private func competitorMedianCell(_ row: SEOTextNGramRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.median.formatted(.number.precision(.fractionLength(0)))).font(.body.weight(.semibold))
            Text("\(row.medianDensity.formatted(.number.precision(.fractionLength(2))))% · медиана").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func recommendationCell(_ row: SEOTextNGramRow, hasOwnPage: Bool) -> some View {
        let delta = row.delta
        let severity = min(1, Double(abs(delta)) / Double(max(1, row.recommendedCount)))
        let color: Color = delta > 0 ? .orange : (delta < 0 ? .red : .green)
        return VStack(alignment: .leading, spacing: 3) {
            if hasOwnPage {
                Text("Δ \(delta >= 0 ? "+" : "")\(delta)").font(.body.weight(.semibold)).foregroundStyle(color)
                Text("\(row.myCount) → \(row.recommendedCount) · \(row.medianDensity.formatted(.number.precision(.fractionLength(2))))%")
                    .font(.caption).foregroundStyle(.secondary)
                ProgressView(value: severity).tint(color).frame(width: 112)
            } else {
                Text("\(row.recommendedCount)").font(.body.weight(.semibold))
                Text("\(row.medianDensity.formatted(.number.precision(.fractionLength(2))))% · расчёт").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func bm25MyCell(_ row: SEOTextNGramRow, hasOwnPage: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(hasOwnPage ? row.myBM25.formatted(.number.precision(.fractionLength(3))) : "—").font(.body.weight(.semibold))
            Text("нормализовано по длине").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func bm25CompetitorsCell(_ row: SEOTextNGramRow) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.medianBM25.formatted(.number.precision(.fractionLength(3)))).font(.body.weight(.semibold))
            Text("ср. \(row.averageBM25.formatted(.number.precision(.fractionLength(3)))) · медиана").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func optimizationScoreCell(bm25: Int?, lci: Int?) -> some View {
        let bm25Value = bm25.map(String.init) ?? "—"
        let lciValue = lci.map(String.init) ?? "—"
        return Text("\(bm25Value) / \(lciValue)")
            .font(.system(.body, design: .monospaced).weight(.semibold))
            .help("Первое число — BM25-скор по ключевым фразам из основного и дополнительных запросов. Второе — LCI-скор по тематическим фразам с DF не ниже заданного порога (по умолчанию 4 конкурента). Оба скора: 0–100, 100 означает уровень медианы конкурентов или выше.")
    }

    private func historyNoteField(_ snapshot: SEOTextAnalysisSnapshot, analysisID: UUID) -> some View {
        TextField("Короткое примечание", text: Binding(
            get: { snapshot.note },
            set: { store.setHistorySnapshotNote($0, snapshotID: snapshot.id, for: analysisID) }
        ))
        .font(.caption)
        .lineLimit(1)
        .textFieldStyle(.roundedBorder)
        .help("Например: «добавили FAQ», «переписали H2», «без изменений».")
    }

    private func analysisMatrix(_ analysis: SEOTextAnalysis, mode: SEOTextNGramMode) -> some View {
        // Keep the matrix on exactly the same corpus as the result rows.
        // Failed pages must not introduce an extra zero into the median.
        let competitors = analysis.includedCompetitorDocuments
        let ownDocument = showOwnPage ? analysis.ownDocument : nil
        let documents = ([ownDocument].compactMap { $0 }) + competitors
        let historicalColumns: [SEOTextMatrixColumn] = showHistoricalSnapshots
            ? (store.historySnapshots[analysis.id] ?? []).sorted { $0.capturedAt > $1.capturedAt }.prefix(historySnapshotLimit).map(SEOTextMatrixColumn.history)
            : []
        let columns: [SEOTextMatrixColumn] = ([ownDocument].compactMap { $0 }.map(SEOTextMatrixColumn.document)) + [.recommended] + historicalColumns + [.competitorsMedian] + competitors.map(SEOTextMatrixColumn.document)
        let cacheKey = matrixCacheKey(analysis, mode: mode)
        let cachedRows = matrixRowsCache[cacheKey] ?? store.cachedNGramRows(for: cacheKey)
        let ngramRows = cachedRows.map(displayRows) ?? []
        let scoreRows = cachedRows ?? []
        // A Grid creates every row eagerly.  Even the previous 250-row bound
        // is expensive when an analysis has many competitor and history
        // columns, because every cell participates in layout.  Start small;
        // "Показать ещё" below preserves access to the complete data without
        // blocking the opening of SEO TXT.
        let maximumRows = phraseFilter.isEmpty
            ? min(matrixVisibleRowLimit, 250)
            : min(max(matrixVisibleRowLimit, 250), 1_000)
        let displayedRows = Array(ngramRows.prefix(maximumRows))
        let documentCounts = Dictionary(uniqueKeysWithValues: documents.map { document in
            (document.id, SEOTextStatistics.cachedNgramCounts(for: document, scope: scope, language: analysis.language, n: mode.rawValue))
        })
        // This denominator deliberately mirrors SEOTextStatistics.rows:
        // the active "density without stop-words" option applies to both
        // Recommended and the competitors median.
        let documentLengths = Dictionary(uniqueKeysWithValues: documents.map { document in
            let length = SEOTextStatistics.tokens(in: sourceText(document), language: analysis.language, removeStopWords: analysis.densityWithoutStopWords).count
            return (document.id, max(1, length))
        })
        func median(_ values: [Double]) -> Double {
            let sorted = values.sorted(); guard !sorted.isEmpty else { return 0 }
            let middle = sorted.count / 2
            return sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        }
        func competitorCounts(for phrase: String) -> [Double] { competitors.map { Double(documentCounts[$0.id]?[phrase] ?? 0) } }
        func competitorDensities(for phrase: String) -> [Double] {
            competitors.map { document in Double(documentCounts[document.id]?[phrase] ?? 0) / Double(documentLengths[document.id] ?? 1) * 100 }
        }
        // The matrix projection is intentionally practical: when the author
        // supplied My Website it answers “how many for this exact text?”;
        // without it, the comparable baseline is the competitor median.
        let recommendationWords = max(1, SEOTextStatistics.recommendationTargetWords(for: analysis, scope: scope))
        let competitorStopWordRatio = median(competitors.map { document in
            Double(normalizedTokens(document).count) / Double(max(1, sourceTokens(document).count))
        })
        return VStack(alignment: .leading, spacing: 6) {
            if cachedRows == nil {
                ProgressView("Готовим \(mode.title.lowercased()) из локально сохранённых данных…")
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else {
            if ngramRows.count > displayedRows.count {
                Text("Показаны первые \(displayedRows.count) из \(ngramRows.count) фраз. Используйте поиск, чтобы сузить выборку; при поиске лимит — 1 000 строк.")
                    .font(.caption).foregroundStyle(.secondary)
            }
                Grid(alignment: .topLeading, horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    matrixHeader("Показатель", own: false)
                    ForEach(columns) { column in matrixHeader(column) }
                }
                matrixRow("URL", columns: columns) { column in
                    switch column {
                    case .document(let document): Link(document.url, destination: URL(string: document.url) ?? URL(string: "https://example.com")!).font(.caption).lineLimit(2)
                    case .recommended: Text("Расчёт на \(recommendationWords) слов").font(.caption).foregroundStyle(.secondary)
                    case .history(let snapshot): Text("\(snapshot.wordCount) слов · \(snapshot.label)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    case .competitorsMedian: Text("Сводная колонка").font(.caption).foregroundStyle(.secondary)
                    }
                }
                matrixRow("Скор оптимизации", columns: columns) { column in
                    switch column {
                    case .document(let document):
                        if scope == .text {
                            let scores = SEOTextOptimizationScore.values(for: document, analysis: analysis, mode: mode, rows: scoreRows)
                            optimizationScoreCell(bm25: scores.bm25, lci: scores.lci)
                        } else { Text("—").foregroundStyle(.secondary) }
                    case .recommended:
                        Text("BM25 / LCI").font(.caption).foregroundStyle(.secondary)
                            .help("BM25 — покрытие ключевых фраз из запроса; LCI — покрытие тематических фраз, прошедших DF-порог.")
                    case .history: Text("—").foregroundStyle(.secondary)
                    case .competitorsMedian: Text("100 / 100").font(.system(.body, design: .monospaced)).foregroundStyle(.secondary)
                    }
                }
                matrixRow("Примечание", columns: columns) { column in
                    switch column {
                    case .history(let snapshot): historyNoteField(snapshot, analysisID: analysis.id)
                    case .document(let document) where document.isOwnPage:
                        Text("Текущий текст").font(.caption).foregroundStyle(.secondary)
                    default: Text("—").foregroundStyle(.secondary)
                    }
                }
                matrixRow("Исходный текст", columns: columns) { column in
                    switch column { case .document(let document): SEOTextPreview(text: sourceText(document)); case .recommended, .history, .competitorsMedian: Text("—").foregroundStyle(.secondary) }
                }
                matrixRow("Лемматизированный текст", columns: columns) { column in
                    switch column { case .document(let document): SEOTextPreview(text: normalizedText(document)); case .recommended, .history, .competitorsMedian: Text("—").foregroundStyle(.secondary) }
                }
                matrixRow("Всего слов", columns: columns) { column in
                    switch column {
                    case .document(let document): Text("\(sourceTokens(document).count)").font(.system(.body, design: .monospaced))
                    case .recommended: Text("\(recommendationWords)").font(.system(.body, design: .monospaced).weight(.semibold))
                    case .history(let snapshot): Text("\(snapshot.wordCount)").font(.system(.body, design: .monospaced))
                    case .competitorsMedian: Text(median(competitors.map { Double(sourceTokens($0).count) }).formatted(.number.precision(.fractionLength(0)))).font(.system(.body, design: .monospaced))
                    }
                }
                matrixRow("Без стоп-слов", columns: columns) { column in
                    switch column {
                    case .document(let document): Text("\(normalizedTokens(document).count)").font(.system(.body, design: .monospaced))
                    case .recommended: Text((Double(recommendationWords) * competitorStopWordRatio).rounded().formatted(.number.precision(.fractionLength(0)))).font(.system(.body, design: .monospaced).weight(.semibold))
                    case .history: Text("—").foregroundStyle(.secondary)
                    case .competitorsMedian: Text(median(competitors.map { Double(normalizedTokens($0).count) }).formatted(.number.precision(.fractionLength(0)))).font(.system(.body, design: .monospaced))
                    }
                }
                if scope == .headings {
                    matrixRow("Подзаголовки", columns: columns) { column in
                        switch column {
                        case .document(let document):
                            VStack(alignment: .leading, spacing: 4) {
                                Text("H1: \(document.headings.filter { $0.level == 1 }.count) · H2: \(document.headings.filter { $0.level == 2 }.count) · H3: \(document.headings.filter { $0.level == 3 }.count) · H4: \(document.headings.filter { $0.level == 4 }.count)").font(.caption).foregroundStyle(.secondary)
                                SEOTextPreview(text: document.headings.map { "H\($0.level): \($0.text)" }.joined(separator: "\n"))
                            }
                        case .recommended, .history: Text("—").foregroundStyle(.secondary)
                        case .competitorsMedian: Text("Медиана по числу H1–H4").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    matrixRow("Темы заголовков", columns: columns) { column in
                        switch column {
                        case .document(let document):
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(document.headings) { heading in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("H\(heading.level) · \(heading.text)").font(.caption).lineLimit(1)
                                        Text(SEOTextHeadingClassifier.categories(for: heading.text, mainQuery: analysis.mainQuery, region: analysis.region).joined(separator: " · "))
                                            .font(.caption2).foregroundStyle(.blue)
                                    }
                                }
                            }
                        case .recommended, .history, .competitorsMedian: Text("—").foregroundStyle(.secondary)
                        }
                    }
                }
                ForEach(displayedRows) { row in
                    matrixRow(row.phrase, columns: columns, highlighted: row.isTracked) { column in
                        switch column {
                        case .document(let document):
                            let count = documentCounts[document.id]?[row.phrase] ?? 0
                            let density = Double(count) / Double(documentLengths[document.id] ?? 1) * 100
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(count)").font(.body.weight(.semibold))
                                Text("\(density.formatted(.number.precision(.fractionLength(2))))% · \(count > 0 ? max(0, row.documentFrequency - 1) : 0) перес.").font(.caption).foregroundStyle(count > 0 ? .secondary : .tertiary)
                            }
                        case .recommended:
                            let recommended = Int((row.medianDensity * Double(recommendationWords) / 100).rounded())
                            if let ownDocument {
                                let current = documentCounts[ownDocument.id]?[row.phrase] ?? 0
                                let delta = recommended - current
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Δ \(delta >= 0 ? "+" : "")\(delta)")
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(delta > 0 ? .orange : (delta < 0 ? .red : .secondary))
                                    Text("My Website \(current) → Recommended \(recommended)")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text("\(row.medianDensity.formatted(.number.precision(.fractionLength(2))))% · расчёт")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } else {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(recommended)").font(.body.weight(.semibold))
                                    Text("\(row.medianDensity.formatted(.number.precision(.fractionLength(2))))% · расчёт").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        case .history(let snapshot):
                            let metric = snapshot.metrics(for: mode)[row.phrase]
                            HStack(spacing: 4) {
                                Text(metric.map { "\($0.count)" } ?? "—")
                                Text("→").foregroundStyle(.secondary)
                                Text(metric.map { "\($0.recommended)" } ?? "—")
                            }
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .lineLimit(1)
                        case .competitorsMedian:
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.median.formatted(.number.precision(.fractionLength(0)))).font(.body.weight(.semibold))
                                Text("\(row.medianDensity.formatted(.number.precision(.fractionLength(2))))% · медиана").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                }.padding(1)
                if displayedRows.count < ngramRows.count {
                    HStack {
                        Text("Показано \(displayedRows.count) из \(ngramRows.count) фраз")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Показать ещё 40") {
                            matrixVisibleRowLimit = min(matrixVisibleRowLimit + 40, 1_000)
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
            }
        }
        .task(id: cacheKey) { await loadMatrixRows(analysis, mode: mode, cacheKey: cacheKey) }
        .onChange(of: cacheKey) { _, _ in matrixVisibleRowLimit = 40 }
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.gray.opacity(0.18)))
    }

    private func matrixCacheKey(_ analysis: SEOTextAnalysis, mode: SEOTextNGramMode) -> String {
        "body-text-v2|\(analysis.id.uuidString)|\(analysis.updatedAt.timeIntervalSinceReferenceDate)|\(scope.rawValue)|\(mode.rawValue)|\(analysis.minimumIntersections)|\(analysis.densityWithoutStopWords)|\(analysis.medianIncludesZero)|\(analysis.recommendationUsesOwnTextVolume ?? false)|\(store.trackedKeywords[analysis.id] ?? "")|\(SEOTextStopWords.raw)"
    }

    private func displayRows(_ source: [SEOTextNGramRow]) -> [SEOTextNGramRow] {
        let values = source.filter { phraseFilter.isEmpty || $0.phrase.localizedCaseInsensitiveContains(phraseFilter) }
        switch sortMode {
        case "Ключи": return values.sorted { lhs, rhs in
            lhs.isTracked != rhs.isTracked ? lhs.isTracked :
            (lhs.medianDensity == rhs.medianDensity ? lhs.phrase < rhs.phrase : lhs.medianDensity > rhs.medianDensity)
        }
        case "Пересечения": return values.sorted { $0.documentFrequency == $1.documentFrequency ? $0.phrase < $1.phrase : $0.documentFrequency > $1.documentFrequency }
        case "Вхождения": return values.sorted { $0.totalCount == $1.totalCount ? $0.phrase < $1.phrase : $0.totalCount > $1.totalCount }
        default: return values.sorted { $0.medianDensity == $1.medianDensity ? $0.phrase < $1.phrase : $0.medianDensity > $1.medianDensity }
        }
    }

    private func loadMatrixRows(_ analysis: SEOTextAnalysis, mode: SEOTextNGramMode, cacheKey: String) async {
        guard matrixRowsCache[cacheKey] == nil, store.cachedNGramRows(for: cacheKey) == nil, !matrixLoadingKeys.contains(cacheKey) else { return }
        matrixLoadingKeys.insert(cacheKey)
        let trackedKeywords = store.trackedKeywords[analysis.id] ?? ""
        let matrixScope = scope
        let values = await Task.detached(priority: .userInitiated) {
            SEOTextStatistics.rows(for: analysis, scope: matrixScope, mode: mode, trackedKeywords: trackedKeywords)
        }.value
        guard !Task.isCancelled else { matrixLoadingKeys.remove(cacheKey); return }
        if matrixRowsCache.count > 12 { matrixRowsCache.removeAll() }
        matrixRowsCache[cacheKey] = values
        store.setCachedNGramRows(values, for: cacheKey)
        matrixLoadingKeys.remove(cacheKey)
    }

    private func matrixHeader(_ title: String, own: Bool) -> some View {
        Text(title).font(.caption.weight(.semibold)).lineLimit(2).frame(width: 205, alignment: .leading).frame(minHeight: 46, alignment: .leading).padding(9).background(own ? Color.green.opacity(0.10) : Color.gray.opacity(0.10)).overlay(Rectangle().stroke(Color.gray.opacity(0.13)))
    }
    private func matrixHeader(_ column: SEOTextMatrixColumn) -> some View {
        switch column {
        case .document(let document): return matrixHeader(document.isOwnPage ? "My Website" : document.host, own: document.isOwnPage)
        case .recommended: return matrixHeader("Recommended · Δ", own: false)
        case .history(let snapshot): return matrixHeader(snapshot.capturedAt.formatted(date: .abbreviated, time: .shortened), own: false)
        case .competitorsMedian: return matrixHeader("Медиана конкурентов", own: false)
        }
    }
    private func matrixRow<Content: View>(_ label: String, columns: [SEOTextMatrixColumn], highlighted: Bool = false, @ViewBuilder content: @escaping (SEOTextMatrixColumn) -> Content) -> some View {
        GridRow {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.body.weight(highlighted ? .semibold : .regular))
                if highlighted { Text("Ключ / нормализованная форма").font(.caption).foregroundStyle(.purple) }
            }.frame(width: 205, alignment: .leading).frame(minHeight: 54, alignment: .leading).padding(9).background(highlighted ? Color.purple.opacity(0.12) : Color.gray.opacity(0.045)).overlay(Rectangle().stroke(Color.gray.opacity(0.13)))
            ForEach(columns) { column in
                let own = if case .document(let document) = column { document.isOwnPage } else { false }
                let recommended = if case .recommended = column { true } else { false }
                content(column).frame(width: 205, alignment: .leading).frame(minHeight: 54, alignment: .leading).padding(9).background(own ? Color.green.opacity(0.08) : (recommended ? Color.blue.opacity(0.06) : Color.white)).overlay(Rectangle().stroke(Color.gray.opacity(0.13)))
            }
        }
    }
    private func sourceText(_ document: SEOTextAnalysisDocument) -> String {
        switch scope { case .text: return document.cleanText; case .headings: return document.headings.map(\.text).joined(separator: "\n"); case .titles: return document.title; case .entities, .aiOpinion, .brief: return "" }
    }
    private func normalizedText(_ document: SEOTextAnalysisDocument) -> String { scope == .text ? document.normalizedText : normalizedTokens(document).joined(separator: " ") }
    private func sourceTokens(_ document: SEOTextAnalysisDocument) -> [String] { SEOTextStatistics.tokens(in: sourceText(document), language: "Auto", removeStopWords: false) }
    private func normalizedTokens(_ document: SEOTextAnalysisDocument) -> [String] {
        SEOTextStatistics.analysisTokens(for: document, scope: scope, language: "Auto")
    }
    @ViewBuilder private func sourceDomainCell(_ source: String) -> some View {
        let url = URL(string: source)
        let domain = url?.host?.replacingOccurrences(of: "www.", with: "") ?? source
        HStack(spacing: 3) {
            Text(domain).lineLimit(1).truncationMode(.tail)
            if let url {
                Link(destination: url) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .help(source)
            }
        }
        .help(source)
    }
    private func entitiesPane(_ analysis: SEOTextAnalysis) -> some View {
        let competitorHosts = Set(analysis.includedCompetitorDocuments.map {
            URL(string: $0.url)?.host?.lowercased() ?? $0.url.lowercased()
        })
        let competitorCount = max(1, competitorHosts.count)
        let entityThreshold = min(max(1, analysis.entityMinimumIntersections ?? 2), competitorCount)
        let intersectingEntities = (store.entities[analysis.id] ?? [])
            .filter { $0.competitorDocumentIDs.count >= entityThreshold }
            .sorted {
                if $0.competitorDocumentIDs.count != $1.competitorDocumentIDs.count {
                    return $0.competitorDocumentIDs.count > $1.competitorDocumentIDs.count
                }
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        let triples = store.semanticTriples[analysis.id] ?? []
        let googleArtifacts = store.googleNLPArtifacts[analysis.id] ?? []
        let threshold = min(max(2, analysis.minimumIntersections), competitorCount)
        let visibleTriples = triples.filter { $0.competitorDocumentIDs.count >= threshold }
        let hasOwnText = analysis.ownDocument != nil
        // The view is reused when the author switches analyses.  Progress is
        // global only to prevent concurrent Google NLP requests, but it must
        // be rendered exclusively in the card that initiated that request.
        let entitiesProgressBelongsToAnalysis = entitiesProgressAnalysisID == analysis.id
        let triplesProgressBelongsToAnalysis = triplesProgressAnalysisID == analysis.id
        // Building the unfiltered audit list allocates a row for every raw
        // Google relation.  Keep the default “clean graph” view responsive:
        // construct this diagnostic data only after the user explicitly asks
        // to inspect all variants.
        let allTripleVariants = showAllTripleVariants
            ? SEOTextSemanticTriplesAI.rawFallbackTriples(analysis: analysis, artifacts: googleArtifacts)
            : []
        // A knowledge graph for a new article has no own text to compare.
        // Avoid producing the additional usage matrix in that mode as well.
        let tripleUsageRows = hasOwnText
            ? GoogleCloudNaturalLanguage.tripleUsageRows(artifacts: googleArtifacts, documents: analysis.documents)
            : []
        let displayedTripleUsageRows = hasOwnText && showOnlyUnusedTriples ? tripleUsageRows.filter { !$0.usedOnOwnWebsite } : tripleUsageRows
        let ownTripleKeys = GoogleCloudNaturalLanguage.ownTripleKeys(artifacts: googleArtifacts, documents: analysis.documents)
        let aiRecommendedTriples = store.aiTripleRecommendations[analysis.id] ?? []
        let entityRows = entitiesDisplayMode == "Пропущенные"
            ? intersectingEntities.filter { !$0.presentOnMyWebsite }
            : intersectingEntities
        let missingConsensusTriples = hasOwnText ? visibleTriples.filter { $0.ownStatus != "Present" } : visibleTriples
        let missingAITriples = hasOwnText ? aiRecommendedTriples.filter {
            !ownTripleKeys.contains(GoogleCloudNaturalLanguage.tripleKey(subject: $0.subject, predicate: $0.predicate, object: $0.object))
        } : aiRecommendedTriples
        func priorityRank(_ value: String?) -> Int {
            switch value?.uppercased() {
            case "P0": return 0
            case "P1": return 1
            case "P2": return 2
            case "P3": return 3
            default: return 2
            }
        }
        let rankedConsensusTriples = missingConsensusTriples.sorted { lhs, rhs in
            if lhs.competitorDocumentIDs.count != rhs.competitorDocumentIDs.count {
                return lhs.competitorDocumentIDs.count > rhs.competitorDocumentIDs.count
            }
            if priorityRank(lhs.priority) != priorityRank(rhs.priority) {
                return priorityRank(lhs.priority) < priorityRank(rhs.priority)
            }
            return "\(lhs.subject) \(lhs.predicate) \(lhs.object)" < "\(rhs.subject) \(rhs.predicate) \(rhs.object)"
        }
        let rankedAITriples = missingAITriples.sorted {
            priorityRank($0.priority) == priorityRank($1.priority)
                ? "\($0.subject) \($0.predicate) \($0.object)" < "\($1.subject) \($1.predicate) \($1.object)"
                : priorityRank($0.priority) < priorityRank($1.priority)
        }
        let presentConsensusCount = visibleTriples.count - missingConsensusTriples.count
        let presentAIRecommendationCount = aiRecommendedTriples.count - missingAITriples.count
        func localizedTripleStatus(_ status: String) -> String {
            switch status {
            case "Present": return "Присутствует"
            case "Absent": return "Отсутствует"
            case "Partial": return "Частично раскрыт"
            case "Contradicts": return "Противоречит"
            default: return "Не проверено"
            }
        }
        func statusColor(_ status: String) -> Color {
            switch status { case "Present": return .green; case "Contradicts": return .red; case "Partial": return .orange; default: return .orange }
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { analyzeEntities(analysis) } label: {
                    Label(
                        entitiesProgressBelongsToAnalysis && entitiesAIInProgress ? "Google NLP: Entities…" : "Google NLP: Entities",
                        systemImage: "play.fill"
                    )
                }.buttonStyle(.borderedProminent).disabled(entitiesAIInProgress || analysis.successfulDocuments.isEmpty)
                Text("Google Cloud Natural Language API извлекает сущности из очищенных текстов; показаны при пересечении минимум \(entityThreshold) сайтов.").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Export triples CSV") { SEOTextGoogleNLPExporter.exportCSV(analysis: analysis, artifacts: googleArtifacts, documents: analysis.documents, intersections: triples) }
                    .disabled(googleArtifacts.isEmpty)
                Button("Export raw JSON") { SEOTextGoogleNLPExporter.exportJSON(analysis: analysis, artifacts: googleArtifacts, intersections: triples) }
                    .disabled(googleArtifacts.isEmpty)
            }
            if !entitiesError.isEmpty { Text(entitiesError).font(.caption).foregroundStyle(.red) }
            if entitiesProgressBelongsToAnalysis && (entitiesAIInProgress || entitiesStage == 4) {
                aiPipeline(
                    stage: entitiesStage,
                    error: entitiesError,
                    activeDomain: entitiesActiveDomain,
                    processedDomains: entitiesProcessedDomains,
                    totalDomains: entitiesTotalDomains
                )
            }
            Picker("Entities", selection: $entitiesDisplayMode) {
                Text("Пропущенные").tag("Пропущенные")
                Text("Показать все").tag("Показать все")
                Text("Статистика по сайтам").tag("Статистика по сайтам")
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 620)
            if entitiesDisplayMode == "Статистика по сайтам" {
                Table(googleArtifacts) {
                    TableColumn("Сайт") { sourceDomainCell($0.url) }.width(74)
                    TableColumn("Сущностей") { Text("\($0.entities.count)") }.width(100)
                    TableColumn("Триплетов") { Text("\($0.triples.count)") }.width(100)
                    TableColumn("Покрытие Entities") { artifact in
                        let covered = intersectingEntities.filter { $0.competitorDocumentIDs.contains(artifact.documentID) }.count
                        Text(intersectingEntities.isEmpty ? "—" : "\(Double(covered) / Double(intersectingEntities.count) * 100, specifier: "%.1f")%")
                    }.width(150)
                    TableColumn("Покрытие Triples") { artifact in
                        let consensus = visibleTriples.filter { $0.competitorDocumentIDs.contains(artifact.documentID) }.map {
                            GoogleCloudNaturalLanguage.tripleKey(subject: $0.subject, predicate: $0.predicate, object: $0.object)
                        }
                        let ai = aiRecommendedTriples.filter { $0.sourceDocumentID == artifact.documentID }.map {
                            GoogleCloudNaturalLanguage.tripleKey(subject: $0.subject, predicate: $0.predicate, object: $0.object)
                        }
                        let covered = Set(consensus).union(ai).count
                        let target = Set(visibleTriples.map { GoogleCloudNaturalLanguage.tripleKey(subject: $0.subject, predicate: $0.predicate, object: $0.object) })
                            .union(aiRecommendedTriples.map { GoogleCloudNaturalLanguage.tripleKey(subject: $0.subject, predicate: $0.predicate, object: $0.object) })
                            .count
                        Text(target == 0 ? "—" : "\(Double(covered) / Double(target) * 100, specifier: "%.1f")%")
                    }.width(150)
                }.frame(minHeight: min(CGFloat(max(1, googleArtifacts.count)) * 44 + 35, 420))
            } else if entityRows.isEmpty {
                ContentUnavailableView("Google NLP Entities", systemImage: "sparkles", description: Text("Нажмите Google NLP: Entities, чтобы получить сущности, типы, coverage, evidence и рекомендации."))
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            } else {
                Table(entityRows) {
                    TableColumn("Entity") { entity in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entity.name).fontWeight(.semibold)
                            if let googleID = entity.googleKnowledgeGraphID, !googleID.isEmpty {
                                Text(googleID).font(.caption2).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                    }.width(min: 160, ideal: 220)
                    TableColumn("Type") { Text($0.type) }.width(105)
                    TableColumn("Relevance") { Text($0.relevance) }.width(120)
                    TableColumn("Competitors") { Text("\($0.competitorDocumentIDs.count)/\(competitorCount)") }.width(92)
                    TableColumn("Coverage") { Text((Double($0.competitorDocumentIDs.count) / Double(competitorCount) * 100).formatted(.number.precision(.fractionLength(1))) + "%") }.width(90)
                    TableColumn("My Website") { Text($0.presentOnMyWebsite ? "Есть" : "Нет").foregroundStyle($0.presentOnMyWebsite ? Color.green : Color.orange) }.width(88)
                    TableColumn("Status") { Text($0.status) }.width(120)
                    TableColumn("Evidence") { Text($0.evidence.joined(separator: " · ")).lineLimit(3) }.width(min: 180, ideal: 260)
                    TableColumn("Recommendation") { Text($0.recommendation.isEmpty ? "—" : $0.recommendation).lineLimit(3) }.width(min: 180, ideal: 260)
                }
            }
            // This is a comparison diagnostic.  A new article has no text to
            // compare with, so its first result must be the knowledge graph
            // rather than a misleading list of “not used” triples.
            if hasOwnText && !tripleUsageRows.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    HStack {
                        Text("Триплеты конкурентов").font(.headline)
                        Text("\(displayedTripleUsageRows.count)").font(.caption).foregroundStyle(.secondary)
                        Toggle("Только неиспользуемые", isOn: $showOnlyUnusedTriples).toggleStyle(.checkbox)
                        Spacer()
                        Button("Export unused triples CSV") {
                            SEOTextGoogleNLPExporter.exportUnusedTriplesCSV(analysis: analysis, rows: tripleUsageRows.filter { !$0.usedOnOwnWebsite })
                        }.disabled(!tripleUsageRows.contains { !$0.usedOnOwnWebsite })
                    }
                    Text("Зелёная отметка: такая нормализованная связь есть в анализируемом тексте. Красная: в нём не найдена. Экспорт неиспользуемых содержит только «Источник» и «Триплет».")
                        .font(.caption).foregroundStyle(.secondary)
                    Table(displayedTripleUsageRows) {
                        TableColumn("Источник") { sourceDomainCell($0.source) }.width(74)
                        TableColumn("Триплет") { row in
                            HStack(spacing: 7) {
                                Image(systemName: row.usedOnOwnWebsite ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .foregroundStyle(row.usedOnOwnWebsite ? Color.green : Color.orange)
                                    .help(row.usedOnOwnWebsite ? "Используется в анализируемом тексте" : "Не используется в анализируемом тексте")
                                Text(row.triple).lineLimit(3)
                            }
                        }.width(min: 360, ideal: 680)
                    }.frame(minHeight: min(CGFloat(displayedTripleUsageRows.count) * 48 + 35, 420))
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(hasOwnText ? "Недостающие смысловые связи" : "Граф знаний новой статьи").font(.title3.weight(.semibold))
                        Text(hasOwnText ? "Сверху — подтверждённые конкурентами отсутствующие связи, ниже — отдельные рекомендации AI." : "Сверху закреплены связи, подтверждённые конкурентами; ниже — дополнительный отбор AI.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Export knowledge graph CSV") {
                        SEOTextGoogleNLPExporter.exportKnowledgeGraphCSV(
                            analysis: analysis,
                            consensus: rankedConsensusTriples,
                            aiRecommendations: rankedAITriples
                        )
                    }
                    .disabled(rankedConsensusTriples.isEmpty && rankedAITriples.isEmpty)
                    Button { analyzeSemanticTriples(analysis) } label: {
                        Label(
                            triplesProgressBelongsToAnalysis && triplesAIInProgress ? "Google NLP: анализируем…" : "Google NLP: Triples",
                            systemImage: "play.fill"
                        )
                    }.buttonStyle(.borderedProminent)
                        .disabled(triplesAIInProgress || analysis.successfulDocuments.isEmpty)
                }
                Toggle("Показать все варианты", isOn: $showAllTripleVariants)
                    .toggleStyle(.checkbox)
                    .help("Показывает исходные триплеты Google NLP без предфильтра отзывов, CTA, навигации и оценочных фраз. Используйте для проверки качества очистки.")
                Text(showAllTripleVariants
                     ? "Режим проверки: показаны все \(allTripleVariants.count) исходных вариантов до локальной очистки и AI-нормализации."
                     : "Чистый граф знаний: отзывы, CTA, навигация, неподтверждённая реклама и оценочные суждения исключены до AI-нормализации. Порог: минимум \(threshold) из \(competitorCount) уникальных конкурентов.")
                    .font(.caption).foregroundStyle(.secondary)
                if hasOwnText && !showAllTripleVariants {
                    HStack(spacing: 16) {
                        Text("Консенсус: есть \(presentConsensusCount) из \(visibleTriples.count)")
                        Text("AI-рекомендации: есть \(presentAIRecommendationCount) из \(aiRecommendedTriples.count)")
                    }.font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                if !triplesError.isEmpty { Text(triplesError).font(.caption).foregroundStyle(.red) }
                if triplesProgressBelongsToAnalysis && (triplesAIInProgress || triplesStage == 4) {
                    aiPipeline(stage: triplesStage, error: triplesError, activeDomain: triplesActiveDomain, processedDomains: triplesProcessedDomains, totalDomains: triplesTotalDomains)
                }
                if showAllTripleVariants {
                    if allTripleVariants.isEmpty {
                        ContentUnavailableView("Все варианты триплетов", systemImage: "point.3.connected.trianglepath.dotted", description: Text("Запустите Google NLP: Triples, чтобы увидеть исходные варианты до фильтрации."))
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    } else {
                        Table(allTripleVariants.sorted { lhs, rhs in
                            let left = lhs.sources.first?.url ?? ""
                            let right = rhs.sources.first?.url ?? ""
                            return left == right
                                ? "\(lhs.subject) \(lhs.predicate) \(lhs.object)" < "\(rhs.subject) \(rhs.predicate) \(rhs.object)"
                                : left < right
                        }) {
                            TableColumn("Источник") { triple in
                                sourceDomainCell(triple.sources.first?.url ?? "—")
                            }.width(74)
                            TableColumn("Триплет") { triple in
                                Text("\(triple.subject) → \(triple.predicate) → \(triple.object)").lineLimit(3)
                            }.width(min: 340, ideal: 560)
                            TableColumn("Исходная фраза") { triple in
                                Text(triple.sources.first?.sentence ?? "—").lineLimit(3)
                            }.width(min: 280, ideal: 460)
                            TableColumn("Наш текст") { triple in
                                Text(localizedTripleStatus(triple.ownStatus)).foregroundStyle(statusColor(triple.ownStatus))
                            }.width(132)
                        }
                        .frame(minHeight: min(CGFloat(allTripleVariants.count) * 54 + 36, 520))
                    }
                } else if triples.isEmpty {
                    ContentUnavailableView("Semantic Triples", systemImage: "point.3.connected.trianglepath.dotted", description: Text("Запустите анализ, чтобы увидеть нормализованные смысловые связи, их источники и проверку своего текста."))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                } else if missingConsensusTriples.isEmpty {
                    Text(hasOwnText
                         ? "Все \(visibleTriples.count) подтверждённых конкурентами связей уже есть в анализируемом тексте."
                         : "Нет триплетов, достигших текущего порога \(threshold) уникальных конкурентов.")
                        .foregroundStyle(.secondary)
                } else {
                    Table(rankedConsensusTriples) {
                        TableColumn("Субъект") { Text($0.subject).fontWeight(.semibold) }.width(min: 130, ideal: 180)
                        TableColumn("Отношение") { Text($0.predicate) }.width(min: 140, ideal: 190)
                        TableColumn("Объект") { Text($0.object) }.width(min: 160, ideal: 240)
                        TableColumn("Сайтов") { Text("\($0.competitorDocumentIDs.count)/\(competitorCount)") }.width(72)
                        TableColumn("Приоритет") { Text($0.priority ?? "P2") }.width(82)
                        TableColumn("Наш текст") { Text(localizedTripleStatus($0.ownStatus)).foregroundStyle(statusColor($0.ownStatus)) }.width(132)
                        TableColumn("Источники") { triple in
                            Text(triple.sources.map { "\(URL(string: $0.url)?.host ?? $0.url): \($0.sentence)" }.joined(separator: "\n"))
                                .lineLimit(4).help(triple.sources.map { "\($0.url)\n\($0.sentence)" }.joined(separator: "\n\n"))
                        }.width(min: 260, ideal: 400)
                        TableColumn("Рекомендация") { Text($0.recommendation.isEmpty ? "—" : $0.recommendation).lineLimit(3) }.width(min: 180, ideal: 270)
                    }
                    .frame(minHeight: min(CGFloat(rankedConsensusTriples.count) * 54 + 36, 430))
                }
                if !showAllTripleVariants { Divider() }
                if !showAllTripleVariants { HStack {
                    Text("Рекомендовано AI").font(.headline)
                    Spacer()
                    Text("\(missingAITriples.count)").font(.caption).foregroundStyle(.secondary)
                } }
                if !showAllTripleVariants && missingAITriples.isEmpty {
                    Text(hasOwnText ? "AI не нашёл дополнительных отсутствующих связей или рекомендация ещё не запускалась." : "AI-рекомендации ещё не сформированы.").font(.caption).foregroundStyle(.secondary)
                } else if !showAllTripleVariants && !missingAITriples.isEmpty {
                    Table(rankedAITriples) {
                        TableColumn("Источник") { sourceDomainCell($0.sourceURL) }.width(74)
                        TableColumn("Триплет") { Text("\($0.subject) → \($0.predicate) → \($0.object)").lineLimit(3) }.width(min: 270, ideal: 420)
                        TableColumn("Приоритет") { Text($0.priority) }.width(110)
                        TableColumn("Почему AI") { Text($0.reason).lineLimit(3) }.width(min: 200, ideal: 340)
                    }.frame(minHeight: min(CGFloat(missingAITriples.count) * 54 + 36, 400))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func aiOpinionPane(_ analysis: SEOTextAnalysis) -> some View {
        let report = store.aiOpinionReports[analysis.id] ?? ""
        func boolBinding(_ keyPath: WritableKeyPath<SEOTextAIOpinionOptions, Bool>) -> Binding<Bool> {
            Binding(
                get: { (store.aiOpinionOptions[analysis.id] ?? SEOTextAIOpinionOptions())[keyPath: keyPath] },
                set: { value in
                    var updated = store.aiOpinionOptions[analysis.id] ?? SEOTextAIOpinionOptions()
                    updated[keyPath: keyPath] = value
                    store.setAIOpinionOptions(updated, for: analysis.id)
                }
            )
        }
        let questionBinding = Binding<String>(
            get: { store.aiOpinionOptions[analysis.id]?.question ?? SEOTextAIOpinionOptions().question },
            set: { value in
                var updated = store.aiOpinionOptions[analysis.id] ?? SEOTextAIOpinionOptions()
                updated.question = value
                store.setAIOpinionOptions(updated, for: analysis.id)
            }
        )
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ai мнение").font(.title3.weight(.semibold))
                    Text("Модель получает выбранный контекст из уже сохранённых локально текста, частот, заголовков, Title и AI Entities.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(aiOpinionInProgress ? "Ai анализ…" : "Сформировать Ai мнение") { analyzeAIOpinion(analysis) }
                    .buttonStyle(.borderedProminent)
                    .disabled(aiOpinionInProgress || analysis.successfulDocuments.isEmpty)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("Контекст для модели").font(.headline)
                HStack(spacing: 16) {
                    Toggle("Уни-, би- и триграммы", isOn: boolBinding(\.includeNGrams)).toggleStyle(.checkbox)
                    Toggle("Тексты и медианный объём", isOn: boolBinding(\.includeTextMetrics)).toggleStyle(.checkbox)
                    Toggle("Подзаголовки", isOn: boolBinding(\.includeHeadings)).toggleStyle(.checkbox)
                }
                HStack(spacing: 16) {
                    Toggle("Title", isOn: boolBinding(\.includeTitle)).toggleStyle(.checkbox)
                    Toggle("Отсутствующие AI Entities", isOn: boolBinding(\.includeMissingEntities)).toggleStyle(.checkbox)
                    Toggle("Semantic Triples", isOn: boolBinding(\.includeSemanticTriples)).toggleStyle(.checkbox)
                    Spacer()
                }
                Text("Вопрос к модели").font(.caption.weight(.semibold))
                TextEditor(text: questionBinding)
                    .font(.body).frame(height: 96)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.25)))
            }.padding(12).background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            if !aiOpinionError.isEmpty { Text(aiOpinionError).font(.caption).foregroundStyle(.red) }
            if aiOpinionInProgress || aiOpinionStage == 3 {
                VStack(alignment: .leading, spacing: 7) {
                    aiPipeline(stage: aiOpinionStage, error: aiOpinionError)
                    Button("Скачать отправляемый контекст TXT", systemImage: "arrow.down.doc") {
                        let options = store.aiOpinionOptions[analysis.id] ?? SEOTextAIOpinionOptions()
                        let payload = SEOTextAIOpinionAI.requestPayloadText(
                            analysis: analysis,
                            options: options,
                            entities: store.entities[analysis.id] ?? [],
                            semanticTriples: store.semanticTriples[analysis.id] ?? [],
                            trackedKeywords: store.trackedKeywords[analysis.id] ?? ""
                        )
                        SEOTextAIOpinionExporter.export(payload, analysisName: analysis.name)
                    }
                    .buttonStyle(.link)
                    .help("Сохраняет точную системную инструкцию и пользовательский контекст, отправляемые модели.")
                }
            }
            if report.isEmpty {
                ContentUnavailableView("Ai мнение ещё не сформировано", systemImage: "sparkles", description: Text("Выберите нужный контекст, задайте вопрос и нажмите «Сформировать Ai мнение»."))
                    .frame(maxWidth: .infinity, minHeight: 230)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    HStack { Text("Ответ модели").font(.headline); Spacer(); Button("Очистить") { store.setAIOpinionReport("", for: analysis.id) } }
                    Text(report).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 900, alignment: .leading)
                        .padding(12).background(Color.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func aiPipeline(stage: Int, error: String, activeDomain: String = "", processedDomains: Int = 0, totalDomains: Int = 0) -> some View {
        let hasDomainProgress = totalDomains > 0
        let labels = hasDomainProgress
            ? ["Контекст подготовлен", "Запрос отправлен", activeDomain.isEmpty ? "Сущности извлекаются" : "\(activeDomain) · \(processedDomains)/\(totalDomains)", "Результат получен"]
            : ["Контекст подготовлен", "Запрос отправлен", "Результат получен"]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                ForEach(Array(labels.enumerated()), id: \.offset) { index, label in
                    HStack(spacing: 4) {
                        Image(systemName: stage > index ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(stage > index ? Color.green : Color.secondary)
                        Text(label).font(.caption).foregroundStyle(stage > index ? Color.primary : Color.secondary)
                    }
                    if index < labels.count - 1 { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
                }
            }
            ProgressView(value: Double(min(max(stage, 0), labels.count)), total: Double(labels.count)).tint(error.isEmpty ? .accentColor : .red)
                .frame(maxWidth: 420)
        }.padding(9).background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
    }

    private func headingsAIControls(_ analysis: SEOTextAnalysis) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button(headingsAIInProgress ? "Analyze Headings with AI…" : "Analyze Headings with AI") { analyzeHeadings(analysis) }
                    .buttonStyle(.borderedProminent).disabled(headingsAIInProgress || analysis.successfulDocuments.isEmpty)
                Text("AI группирует смысловые разделы и предлагает H1–H4; подсчёты и пересечения остаются скриптовыми.").font(.caption).foregroundStyle(.secondary)
            }
            if let report = store.headingAIReports[analysis.id], !report.isEmpty {
                ScrollView { Text(report).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
                    .frame(height: 150).background(Color.blue.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
            }
        }.padding(10).background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
    }

    private func calculationSettings(_ analysis: SEOTextAnalysis) -> some View {
        let hasOwnText = (analysis.ownDocument?.wordCount ?? 0) > 0
        let targetBinding = Binding<String>(
            get: { analysis.targetWordCount.map(String.init) ?? "" },
            set: { value in update(analysis) { $0.targetWordCount = Int(value) } }
        )
        let densityBinding = Binding<Bool>(get: { analysis.densityWithoutStopWords }, set: { value in update(analysis) { $0.densityWithoutStopWords = value } })
        let medianBinding = Binding<Bool>(get: { analysis.medianIncludesZero }, set: { value in update(analysis) { $0.medianIncludesZero = value } })
        // These checkboxes work as a two-option selector: exactly one basis
        // is active, while retaining the familiar checkbox appearance.
        let competitorVolumeBinding = Binding<Bool>(
            get: { !hasOwnText && analysis.recommendationUsesOwnTextVolume != true },
            set: { enabled in if enabled && !hasOwnText { update(analysis) { $0.recommendationUsesOwnTextVolume = false } } }
        )
        let ownVolumeBinding = Binding<Bool>(
            get: { hasOwnText || analysis.recommendationUsesOwnTextVolume == true },
            set: { enabled in if enabled && !hasOwnText { update(analysis) { $0.recommendationUsesOwnTextVolume = true } } }
        )
        let k1Binding = Binding<Double>(get: { analysis.bm25K1 }, set: { value in update(analysis) { $0.bm25K1 = value } })
        let bBinding = Binding<Double>(get: { analysis.bm25B }, set: { value in update(analysis) { $0.bm25B = value } })
        let entityThresholdBinding = Binding<Int>(get: { analysis.entityMinimumIntersections ?? 2 }, set: { value in update(analysis) { $0.entityMinimumIntersections = value } })
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                TextField("Плановый объём слов (необязательно)", text: targetBinding).frame(width: 240).disabled(hasOwnText)
                Toggle("Плотность без стоп-слов", isOn: densityBinding)
                Toggle("Медиана с нулями", isOn: medianBinding)
            }
            HStack(spacing: 18) {
                Toggle("Медианный % × медианный объём конкурентов", isOn: competitorVolumeBinding)
                    .disabled(hasOwnText)
                Toggle("Медианный % × объём My Website", isOn: ownVolumeBinding)
                    .disabled(true)
                Text("Сейчас: \(SEOTextStatistics.recommendationTargetWords(for: analysis)) слов")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(hasOwnText
                 ? "My Website подключён: рекомендация и Delta всегда считаются от текущего числа слов этой страницы."
                 : (analysis.recommendationUsesOwnTextVolume == true
                    ? "Рекомендация и Delta пересчитываются от текущего числа слов в My Website."
                 : (analysis.targetWordCount == nil ? "Рекомендация и Delta считаются от медианного объёма конкурентов." : "В этом режиме плановый объём имеет приоритет над медианой конкурентов."))
            )
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 18) {
                Stepper("BM25 k1: \(analysis.bm25K1.formatted(.number.precision(.fractionLength(1))))", value: k1Binding, in: 0.1...5, step: 0.1)
                Stepper("BM25 b: \(analysis.bm25B.formatted(.number.precision(.fractionLength(2))))", value: bBinding, in: 0...1, step: 0.05)
                Text("IDF = ln(1 + (N − DF + 0.5) / (DF + 0.5))").font(.caption).foregroundStyle(.secondary)
            }
            Stepper("AI Entities: минимум сайтов с сущностью — \(analysis.entityMinimumIntersections ?? 2)", value: entityThresholdBinding, in: 1...max(1, analysis.includedCompetitorDocuments.count))
                .help("Фильтрует сущности в AI Entities по количеству уникальных конкурентов. Значение по умолчанию — 2.")
        }.padding(10).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    }

    private var stopWordsEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Дополнительные стоп-слова RU / EN").font(.caption.weight(.semibold))
            TextEditor(text: Binding(get: { SEOTextStopWords.raw }, set: { SEOTextStopWords.save($0); stopWordsVersion += 1 }))
                .font(.caption.monospaced()).frame(height: 66).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.25)))
            Text("Слова через пробел, запятую или новую строку. Изменения сразу пересчитывают таблицы и не требуют повторного парсинга.").font(.caption).foregroundStyle(.secondary)
        }.padding(10).background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
    }

    private func processingLog(_ analysis: SEOTextAnalysis) -> some View {
        ScrollView { Text(analysis.processingLog.joined(separator: "\n")).font(.system(.caption, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading).padding(8) }
            .frame(height: 125).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
    }

    private func briefFullPage(_ brief: String) -> some View {
        let sections = brief
            .replacingOccurrences(of: "# CONTENT BRIEF\n\n", with: "")
            .components(separatedBy: "\n## ")
            .map { $0.hasPrefix("## ") ? String($0.dropFirst(3)) : $0 }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Content Brief").font(.title3.weight(.semibold))
                Spacer()
                Button("Скачать Markdown") { SEOTextBriefExporter.export(brief) }
                Button("Копировать для Google Docs") { copyBriefForGoogleDocs(brief) }
                    .disabled(brief.isEmpty)
                Button("К анализу") { scope = .text }
            }
            if brief.isEmpty {
                ContentUnavailableView("Content Brief ещё не создан", systemImage: "doc.text", description: Text("Нажмите Generate Content Brief, чтобы сформировать задание на основе собранных данных."))
                    .frame(maxWidth: .infinity, minHeight: 280)
            } else {
                // Deliberately no nested ScrollView: the brief uses the full
                // page width and the outer detail view owns vertical scrolling.
                ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                    let lines = section.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                    let title = lines.first.map(String.init) ?? "Content Brief"
                    let body = lines.count > 1 ? String(lines[1]) : ""
                    let color: Color = title == "Вводные данные" ? .blue : (index % 2 == 0 ? .green : .indigo)
                    VStack(alignment: .leading, spacing: 10) {
                        Label(title, systemImage: title == "Вводные данные" ? "slider.horizontal.3" : "checklist")
                            .font(.headline)
                            .foregroundStyle(color)
                        Text(body)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                    .padding(16)
                    .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(color.opacity(0.22)))
                }
            }
        }
    }

    private func copyBriefForGoogleDocs(_ brief: String) {
        let board = NSPasteboard.general
        board.clearContents()
        // Google Docs receives the complete brief as selectable Unicode text;
        // headings and bullet markers remain intact when pasted into a doc.
        board.setString(brief, forType: .string)
    }

    private func start(_ analysis: SEOTextAnalysis) {
        runningID = analysis.id
        Task { await store.run(analysis); await MainActor.run { runningID = nil } }
    }

    private func rebuildOwnWebsite(_ analysis: SEOTextAnalysis) {
        rebuildingOwn = true
        rebuildMessage = "Пересбор My Website запущен…"
        Task {
            await store.rebuildOwnWebsite(in: analysis.id)
            await MainActor.run {
                rebuildingOwn = false; matrixRowsCache.removeAll()
                let result = store.analysis(id: analysis.id)?.ownDocument
                rebuildMessage = result?.error.isEmpty == true
                    ? "My Website пересобран: \(result?.wordCount ?? 0) слов · \(result?.receivedAt.formatted(date: .omitted, time: .shortened) ?? "")"
                    : "Пересбор My Website завершился с ошибкой: \(result?.error ?? "страница не получена")"
            }
        }
    }

    private func rebuildCompetitorWebsites(_ analysis: SEOTextAnalysis) {
        rebuildingCompetitors = true
        rebuildMessage = "Пересбор конкурентов запущен…"
        Task {
            await store.rebuildCompetitors(in: analysis.id)
            await MainActor.run {
                rebuildingCompetitors = false; matrixRowsCache.removeAll()
                rebuildMessage = "Пересбор конкурентов завершён. Подробности — в Processing Log."
            }
        }
    }

    private func update(_ analysis: SEOTextAnalysis, mutate: (inout SEOTextAnalysis) -> Void) {
        var updated = analysis; mutate(&updated); updated.updatedAt = Date(); store.update(updated)
    }

    private func analyzeHeadings(_ analysis: SEOTextAnalysis) {
        headingsAIInProgress = true
        Task {
            let report = await SEOTextHeadingAI.analyze(analysis)
            await MainActor.run { store.setHeadingAIReport(report, for: analysis.id); headingsAIInProgress = false }
        }
    }

    private func analyzeEntities(_ analysis: SEOTextAnalysis) {
        entitiesProgressAnalysisID = analysis.id
        entitiesAIInProgress = true; entitiesError = ""; entitiesStage = 1
        entitiesActiveDomain = ""
        entitiesProcessedDomains = 0
        entitiesTotalDomains = analysis.successfulDocuments.count
        Task {
            await MainActor.run { entitiesStage = 2 }
            let result = await GoogleCloudNaturalLanguage.analyze(analysis) { processed, total, domain in
                entitiesProcessedDomains = processed
                entitiesTotalDomains = total
                entitiesActiveDomain = domain
                // Keep this third item active while the model works on the
                // named domain; it is marked complete only after all domains.
                entitiesStage = 2
            }
            await MainActor.run {
                if result.error.isEmpty {
                    store.setGoogleNLPArtifacts(result.artifacts, for: analysis.id)
                    store.setEntities(result.entities, for: analysis.id)
                    store.setSemanticTriples(result.triples, for: analysis.id)
                    entitiesStage = 4
                }
                else { entitiesError = result.error }
                entitiesAIInProgress = false
            }
        }
    }

    private func analyzeSemanticTriples(_ analysis: SEOTextAnalysis) {
        triplesProgressAnalysisID = analysis.id
        triplesAIInProgress = true; triplesError = ""; triplesStage = 1
        triplesActiveDomain = ""
        triplesProcessedDomains = 0
        triplesTotalDomains = analysis.successfulDocuments.count
        Task {
            await MainActor.run { triplesStage = 2 }
            let result = await GoogleCloudNaturalLanguage.analyze(analysis) { processed, total, domain in
                triplesProcessedDomains = processed
                triplesTotalDomains = total
                triplesActiveDomain = domain
                triplesStage = 2
            }
            var aiRecommendations: [SEOTextAITripleRecommendation] = []
            var normalizationError = ""
            var normalizedTriples = result.triples
            if result.error.isEmpty {
                await MainActor.run {
                    triplesStage = 3
                    triplesProcessedDomains = 0
                    triplesTotalDomains = 1
                    triplesActiveDomain = "Пакетная AI-нормализация"
                }
                let normalized = await SEOTextSemanticTriplesAI.normalizeGoogleArtifacts(analysis: analysis, artifacts: result.artifacts) { processed, total, stage in
                    triplesProcessedDomains = processed
                    triplesTotalDomains = total
                    triplesActiveDomain = stage
                    triplesStage = 3
                }
                if normalized.error.isEmpty, !normalized.triples.isEmpty {
                    normalizedTriples = normalized.triples
                } else {
                    normalizationError = normalized.error
                    normalizedTriples = SEOTextSemanticTriplesAI.filteredFallbackTriples(analysis: analysis, artifacts: result.artifacts)
                }
                aiRecommendations = SEOTextTripleRecommendationAI.fromNormalized(normalizedTriples, analysis: analysis)
            }
            await MainActor.run {
                if result.error.isEmpty {
                    store.setGoogleNLPArtifacts(result.artifacts, for: analysis.id)
                    store.setEntities(result.entities, for: analysis.id)
                    store.setSemanticTriples(normalizedTriples, for: analysis.id)
                    store.setAITripleRecommendations(aiRecommendations, for: analysis.id)
                    triplesStage = 4
                } else {
                    triplesError = result.error
                }
                // A normalization failure does not discard auditable Google
                // candidates: the UI shows the exact-match fallback and the
                // user can rerun the analysis once the configured AI is ready.
                triplesError = normalizationError
                triplesAIInProgress = false
            }
        }
    }

    private func analyzeAIOpinion(_ analysis: SEOTextAnalysis) {
        aiOpinionInProgress = true
        aiOpinionError = ""
        aiOpinionStage = 1
        let options = store.aiOpinionOptions[analysis.id] ?? SEOTextAIOpinionOptions()
        let entities = store.entities[analysis.id] ?? []
        let semanticTriples = store.semanticTriples[analysis.id] ?? []
        let trackedKeywords = store.trackedKeywords[analysis.id] ?? ""
        Task {
            await MainActor.run { aiOpinionStage = 2 }
            let report = await SEOTextAIOpinionAI.analyze(analysis: analysis, options: options, entities: entities, semanticTriples: semanticTriples, trackedKeywords: trackedKeywords)
            await MainActor.run {
                if report.hasPrefix("AI-анализ не") || report.hasPrefix("AI-мнение не") {
                    aiOpinionError = report
                } else {
                    store.setAIOpinionReport(report, for: analysis.id)
                    aiOpinionStage = 3
                }
                aiOpinionInProgress = false
            }
        }
    }

    private func generateBrief(_ analysis: SEOTextAnalysis) {
        let brief = SEOTextContentBriefBuilder.make(
            analysis: analysis,
            trackedKeywords: store.trackedKeywords[analysis.id] ?? "",
            entities: store.entities[analysis.id] ?? [],
            semanticTriples: store.semanticTriples[analysis.id] ?? [],
            aiTripleRecommendations: store.aiTripleRecommendations[analysis.id] ?? [],
            googleArtifacts: store.googleNLPArtifacts[analysis.id] ?? [],
            headingsReport: store.headingAIReports[analysis.id]
        )
        store.setBrief(brief, for: analysis.id)
    }
}

enum SEOTextBriefExporter {
    @MainActor static func export(_ brief: String) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "ShareSpider-Content-Brief.md"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? brief.write(to: url, atomically: true, encoding: .utf8)
    }
}

enum SEOTextGoogleNLPExporter {
    @MainActor static func exportCSV(analysis: SEOTextAnalysis, artifacts: [GoogleNLPDocumentArtifact], documents: [SEOTextAnalysisDocument], intersections: [SEOTextSemanticTriple]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Google-NLP-Triples-\(safeName(analysis.name)).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Keep entity records atomic.  The former export repeated the entire
        // page-level entity list on every triple row, which made it impossible
        // to filter or audit one entity at a time in a spreadsheet.
        var lines = ["Record type,URL,Entity,Entity type,Google Knowledge Graph ID,Salience,Mentions,Subject,Predicate,Object,Sentence,Dependency,Intersection sites,Google raw response count,Used in analysed text"]
        let ownTripleKeys = GoogleCloudNaturalLanguage.ownTripleKeys(artifacts: artifacts, documents: documents)
        for artifact in artifacts {
            // One entity = one CSV row.  IDs are intentionally empty when
            // Google NLP did not link that entity to the Knowledge Graph.
            for entity in artifact.entities {
                lines.append(csv([
                    "Entity", artifact.url, entity.name, entity.type,
                    entity.googleKnowledgeGraphID ?? "",
                    entity.salience.formatted(.number.precision(.fractionLength(6))),
                    entity.mentions.joined(separator: " | "),
                    "", "", "", "", "", "", String(artifact.responses.count), ""
                ]))
            }
            for triple in artifact.triples {
                let keyCount = intersections.first { value in
                    value.competitorDocumentIDs.contains(artifact.documentID) && value.subject.caseInsensitiveCompare(triple.subject) == .orderedSame && value.predicate.caseInsensitiveCompare(triple.predicate) == .orderedSame && value.object.caseInsensitiveCompare(triple.object) == .orderedSame
                }?.competitorDocumentIDs.count ?? 0
                let used = ownTripleKeys.contains(GoogleCloudNaturalLanguage.tripleKey(triple)) ? "Yes" : "No"
                lines.append(csv([
                    "Triple", artifact.url, "", "", "", "", "",
                    triple.subject, triple.predicate, triple.object,
                    triple.sentence, triple.dependencyLabel,
                    String(keyCount), String(artifact.responses.count), used
                ]))
            }
        }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    @MainActor static func exportUnusedTriplesCSV(analysis: SEOTextAnalysis, rows: [GoogleNLPTripleUsageRow]) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Google-NLP-Unused-Triples-\(safeName(analysis.name)).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let lines = ["Source,Triple"] + rows.map { csv([$0.source, $0.triple]) }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    /// A concise export matching the two visible tables of the knowledge
    /// graph: competitor-confirmed gaps first, then source-backed AI picks.
    @MainActor static func exportKnowledgeGraphCSV(
        analysis: SEOTextAnalysis,
        consensus: [SEOTextSemanticTriple],
        aiRecommendations: [SEOTextAITripleRecommendation]
    ) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Knowledge-Graph-Triples-\(safeName(analysis.name)).csv"
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var lines = ["Section,Source URL,Subject,Predicate,Object,Competitor sites,Priority,My Website,Recommendation"]
        lines += consensus.map { triple in
            csv([
                "Competitor-confirmed", triple.sources.map(\.url).joined(separator: " | "),
                triple.subject, triple.predicate, triple.object,
                String(triple.competitorDocumentIDs.count), triple.priority ?? "P2",
                triple.ownStatus, triple.recommendation
            ])
        }
        lines += aiRecommendations.map { triple in
            csv([
                "AI recommended", triple.sourceURL,
                triple.subject, triple.predicate, triple.object,
                "", triple.priority, "Absent", triple.reason
            ])
        }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    @MainActor static func exportJSON(analysis: SEOTextAnalysis, artifacts: [GoogleNLPDocumentArtifact], intersections: [SEOTextSemanticTriple]) {
        struct Export: Codable { var analysis: SEOTextAnalysis; var perSite: [GoogleNLPDocumentArtifact]; var intersections: [SEOTextSemanticTriple] }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Google-NLP-Triples-\(safeName(analysis.name)).json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? JSONEncoder.pretty.encode(Export(analysis: analysis, perSite: artifacts, intersections: intersections)) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private static func safeName(_ value: String) -> String { value.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }
    private static func csv(_ values: [String]) -> String { values.map { "\"\($0.replacingOccurrences(of: "\"", with: "\"\""))\"" }.joined(separator: ",") }
}

private extension JSONEncoder {
    static var pretty: JSONEncoder { let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; return encoder }
}

enum SEOTextAIOpinionExporter {
    @MainActor static func export(_ payload: String, analysisName: String) {
        let panel = NSSavePanel()
        let safeName = analysisName
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "AI-opinion-context-\(safeName).txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? payload.write(to: url, atomically: true, encoding: .utf8)
    }
}

private struct SEOTextPreview: View {
    let text: String
    @State private var expanded = false

    // `lineLimit(3)` does not prevent Text from shaping the complete string.
    // With eleven long source pages in the matrix this alone can lock AppKit
    // while it measures the Grid.  Keep the collapsed view genuinely small;
    // the full source is still available after an explicit Read More click.
    private var visibleText: String {
        guard !expanded, text.count > 600 else { return text }
        return String(text.prefix(600)) + "…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(visibleText.isEmpty ? "—" : visibleText)
                .font(.caption)
                .lineLimit(expanded ? nil : 3)
                .textSelection(.enabled)
            if text.count > 130 {
                Button(expanded ? "Свернуть" : "Read More") { expanded.toggle() }
                    .buttonStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(.blue)
            }
        }
    }
}

private struct SEOTextMarkdownSheet: View {
    @ObservedObject var store: SEOTextAnalysisStore
    let analysis: SEOTextAnalysis
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var markdown = ""
    @State private var saving = false

    private var latest: SEOTextAnalysis { store.analysis(id: analysis.id) ?? analysis }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Текст для повторного анализа").font(.title3.weight(.semibold))
                    Text("Вставьте готовый текст в Markdown. Он будет добавлен как My Website в текущую карточку; уни-, би- и триграммы, нормы и дельты пересчитаются сразу.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Закрыть") { dismiss() }
            }
            TextField("Title (необязательно — возьмём первый H1 Markdown)", text: $title)
            TextEditor(text: $markdown)
                .font(.body.monospaced())
                .frame(minHeight: 430)
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.gray.opacity(0.25)))
            HStack {
                let preview = SEOTextMarkdown.plainText(from: markdown)
                Text("После очистки Markdown: \(SEOTextStatistics.tokens(in: preview, language: latest.language, removeStopWords: false).count) слов.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(saving ? "Пересчёт…" : latest.ownDocument == nil ? "Добавить и пересчитать" : "Обновить и пересчитать") {
                    saving = true
                    Task {
                        await store.saveMarkdownText(markdown, title: title, in: analysis.id)
                        await MainActor.run { saving = false; dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(saving || SEOTextMarkdown.plainText(from: markdown).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 860, height: 620)
        .task {
            let document = latest.ownDocument
            title = document?.title ?? ""
            markdown = document?.markdownSource ?? document?.cleanText ?? ""
        }
    }
}

private struct SEOTextDocumentsSheet: View {
    @ObservedObject var store: SEOTextAnalysisStore
    let analysis: SEOTextAnalysis
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: UUID?
    @State private var title = ""
    @State private var description = ""
    @State private var headings = ""
    @State private var text = ""
    @State private var saving = false
    @State private var reparsing = false

    private var currentAnalysis: SEOTextAnalysis { store.analysis(id: analysis.id) ?? analysis }
    private var selected: SEOTextAnalysisDocument? { currentAnalysis.documents.first { $0.id == selectedID } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Страницы анализа").font(.headline)
                List(selection: $selectedID) {
                    ForEach(currentAnalysis.documents) { document in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(document.host).font(.headline).lineLimit(1)
                            let isIncluded = SEOTextAnalysisEligibility.exclusionReason(for: document) == nil
                            Text(document.isOwnPage && isIncluded ? "My Website" : document.statusLabel)
                                .font(.caption)
                                .foregroundStyle(document.isOwnPage && isIncluded ? .green : (isIncluded ? .secondary : .orange))
                            Text("\(document.wordCount) слов").font(.caption).foregroundStyle(.secondary)
                        }.tag(document.id)
                    }
                }.frame(minWidth: 220)
            }.padding(16).frame(width: 270)
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(selected?.url ?? "Выберите страницу").font(.headline).lineLimit(1)
                    Spacer()
                    Button("Закрыть") { dismiss() }
                }
                if let selected {
                    HStack {
                        Text("HTTP: \(selected.statusCode.map(String.init) ?? "—") · получено: \(selected.receivedAt.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(reparsing ? "Парсинг…" : "Повторно спарсить") { reparse(selected) }.disabled(reparsing)
                    }
                    let relevanceWarnings = SEOTextRelevanceCheck.warnings(for: selected, analysis: currentAnalysis)
                    if relevanceWarnings.isEmpty {
                        Label("Релевантность: базовые проверки пройдены", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
                    } else {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Проверка релевантности", systemImage: "exclamationmark.triangle").font(.caption.weight(.semibold)).foregroundStyle(.orange)
                            ForEach(relevanceWarnings, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                        }.padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                    }
                    TextField("Title", text: $title)
                    TextField("Meta Description", text: $description)
                    Text("H1–H4: одна строка — один заголовок, формат H2: Текст").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $headings).font(.body.monospaced()).frame(height: 130).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.25)))
                    Text("Очищенный текст").font(.caption).foregroundStyle(.secondary)
                    TextEditor(text: $text).font(.body).frame(maxHeight: .infinity).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.25)))
                    HStack {
                        Text("Исходный HTML сохранён локально; изменения текста не удаляют его.").font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button(saving ? "Сохранение…" : "Сохранить изменения") { save(selected) }.buttonStyle(.borderedProminent).disabled(saving)
                    }
                } else { ContentUnavailableView("Выберите страницу", systemImage: "doc.text") }
            }.padding(16).frame(minWidth: 600, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 1050, height: 720)
        .task { if selectedID == nil { selectedID = currentAnalysis.documents.first?.id }; loadDraft() }
        .onChange(of: selectedID) { _, _ in loadDraft() }
    }

    private func loadDraft() {
        guard let document = selected else { return }
        title = document.title; description = document.metaDescription; text = document.cleanText
        headings = document.headings.map { "H\($0.level): \($0.text)" }.joined(separator: "\n")
    }
    private func parsedHeadings() -> [SEOTextAnalysisHeading] {
        headings.split(whereSeparator: \.isNewline).compactMap { raw in
            let line = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            let match = line.range(of: "^H([1-4])\\s*:\\s*", options: .regularExpression)
            let level = match.flatMap { range in Int(line[range].filter(\.isNumber)) } ?? 2
            let value = match.map { String(line[$0.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines) } ?? line
            return value.isEmpty ? nil : SEOTextAnalysisHeading(level: level, text: value)
        }
    }
    private func save(_ document: SEOTextAnalysisDocument) {
        var edited = document; edited.title = title.trimmingCharacters(in: .whitespacesAndNewlines); edited.metaDescription = description.trimmingCharacters(in: .whitespacesAndNewlines); edited.headings = parsedHeadings(); edited.cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        saving = true
        Task { await store.updateDocument(edited, in: analysis.id); await MainActor.run { saving = false } }
    }
    private func reparse(_ document: SEOTextAnalysisDocument) {
        reparsing = true
        Task { await store.reparseDocument(id: document.id, in: analysis.id); await MainActor.run { reparsing = false; loadDraft() } }
    }
}

private struct SEOTextAnalysisNewSheet: View {
    @ObservedObject var store: SEOTextAnalysisStore
    var onCreated: (UUID) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var mainQuery = ""
    @State private var additionalQueries = ""
    @State private var language = "Auto"
    @State private var region = ""
    @State private var urls = ""
    @State private var ownURL = ""
    @State private var targetWords = ""
    @State private var intersections = 3
    @State private var error = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text("New Analysis").font(.title2.weight(.semibold)); Spacer(); Button("Cancel") { dismiss() } }
            Form {
                TextField("Название анализа", text: $name)
                TextField("Основной поисковый запрос", text: $mainQuery)
                TextField("Дополнительные запросы", text: $additionalQueries)
                HStack { Picker("Язык", selection: $language) { Text("Auto").tag("Auto"); Text("RU").tag("RU"); Text("EN").tag("EN") }.frame(width: 170); TextField("Регион / город", text: $region) }
                Text("URL конкурентов — от 1 до 20, один адрес на строке").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $urls).font(.body.monospaced()).frame(height: 150).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.35)))
                TextField("URL собственной страницы (необязательно)", text: $ownURL)
                HStack { TextField("Планируемое число слов", text: $targetWords).frame(width: 210); Stepper("Мин. пересечений: \(intersections)", value: $intersections, in: 1...20) }
            }
            if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
            HStack { Spacer(); Button("Создать и запустить") { create(run: true) }.buttonStyle(.borderedProminent); Button("Создать") { create(run: false) } }
        }.padding(22).frame(width: 700, height: 590)
    }

    private func create(run: Bool) {
        do {
            let analysis = try store.create(name: name, mainQuery: mainQuery, additionalQueries: additionalQueries, language: language, region: region, urlsText: urls, ownURL: ownURL, targetWords: targetWords, intersections: intersections)
            onCreated(analysis.id)
            if run { Task { await store.run(analysis) } }
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
