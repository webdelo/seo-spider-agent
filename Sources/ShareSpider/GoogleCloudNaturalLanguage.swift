import Foundation

/// Local storage for the user-supplied Google Cloud Natural Language key.
/// It is deliberately never bundled, logged, exported or sent to any provider
/// other than language.googleapis.com.
enum GoogleCloudNLPKeychain {
    private static var keyURL: URL {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("ShareSpider", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("google-cloud-nlp-api-key.txt")
    }
    static func load() -> String { (try? String(contentsOf: keyURL, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
    static func save(_ key: String) {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { try? FileManager.default.removeItem(at: keyURL); return }
        try? value.write(to: keyURL, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyURL.path)
    }
}

struct GoogleNLPDocumentArtifact: Codable, Hashable, Identifiable {
    var id = UUID()
    var documentID: UUID
    var url: String
    var entities: [GoogleNLPEntityArtifact] = []
    var triples: [GoogleNLPTripleArtifact] = []
    /// Raw Google responses per semantic block. Kept locally for CSV/JSON
    /// export and auditability; API keys are never present in these values.
    var responses: [String] = []
}

struct GoogleNLPEntityArtifact: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    /// `metadata.mid` is supplied only for entities Google can resolve to its
    /// Knowledge Graph. It is absent for ordinary concepts by design.
    var googleKnowledgeGraphID: String? = nil
    var type: String
    var salience: Double
    var mentions: [String]
}

struct GoogleNLPTripleArtifact: Codable, Hashable, Identifiable {
    var id = UUID()
    var subject: String
    var predicate: String
    var object: String
    var sentence: String
    var dependencyLabel: String
}

/// A competitor relation together with its exact normalized presence in the
/// analysed page. The source URL intentionally remains the first field so an
/// editor can review a candidate in context before deciding to use it.
struct GoogleNLPTripleUsageRow: Hashable, Identifiable {
    var id: String
    var source: String
    var triple: String
    var usedOnOwnWebsite: Bool
}

enum GoogleCloudNaturalLanguage {
    private struct Token {
        var index: Int; var content: String; var lemma: String; var tag: String; var head: Int; var edge: String; var offset: Int
    }

    static func analyze(
        _ analysis: SEOTextAnalysis,
        progress: @escaping @MainActor (_ processed: Int, _ total: Int, _ domain: String) -> Void
    ) async -> (artifacts: [GoogleNLPDocumentArtifact], entities: [SEOTextEntity], triples: [SEOTextSemanticTriple], error: String) {
        let key = GoogleCloudNLPKeychain.load()
        guard !key.isEmpty else { return ([], [], [], "Добавьте Google Cloud NLP API key в Settings → Google Cloud Natural Language.") }
        let documents = analysis.successfulDocuments
        guard !documents.isEmpty else { return ([], [], [], "Нет страниц, допущенных к анализу.") }
        let jobs = documents.flatMap { document in SEOTextSemanticBlocks.make(for: document).map { (document, $0) } }
        guard !jobs.isEmpty else { return ([], [], [], "В текстах нет достаточных смысловых блоков.") }
        var artifacts: [UUID: GoogleNLPDocumentArtifact] = [:]
        for (index, job) in jobs.enumerated() {
            let document = job.0; let block = job.1
            let host = URL(string: document.url)?.host ?? document.url
            await progress(index + 1, jobs.count, "Google NLP: \(host) · \(block.label)")
            do {
                let response = try await annotate(text: block.text, language: analysis.language, key: key)
                var artifact = artifacts[document.id] ?? GoogleNLPDocumentArtifact(documentID: document.id, url: document.url)
                artifact.entities += entities(from: response)
                artifact.triples += triples(from: response)
                artifact.responses.append(String(data: response, encoding: .utf8) ?? "{}")
                artifacts[document.id] = artifact
            } catch {
                return ([], [], [], "\(host): Google Cloud Natural Language API — \(error.localizedDescription)")
            }
        }
        let values = artifacts.values.map { artifact -> GoogleNLPDocumentArtifact in
            var item = artifact
            item.entities = unique(item.entities) { $0.name.lowercased() + "|" + $0.type }
            item.triples = unique(item.triples) { canonical($0.subject) + "|" + canonical($0.predicate) + "|" + canonical($0.object) }.prefix(100).map { $0 }
            return item
        }
        let resultEntities = mergeEntities(values, documents: documents)
        let resultTriples = mergeTriples(values, documents: documents, hasOwn: analysis.ownDocument != nil)
        return (values.sorted { $0.url < $1.url }, resultEntities, resultTriples, "")
    }

    private static func annotate(text: String, language: String, key: String) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://language.googleapis.com/v1/documents:annotateText")!)
        request.httpMethod = "POST"; request.timeoutInterval = 90
        request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "X-goog-api-key")
        let lang = language.uppercased() == "AUTO" ? "" : language.lowercased()
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "document": ["type": "PLAIN_TEXT", "content": String(text.prefix(20_000)), "language": lang],
            "encodingType": "UTF8",
            "features": ["extractEntities": true, "extractSyntax": true, "extractDocumentSentiment": false, "classifyText": false]
        ])
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard 200..<300 ~= http.statusCode else {
            let detail = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? [String: Any]
            throw NSError(domain: "GoogleCloudNLP", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: detail?["message"] as? String ?? "HTTP \(http.statusCode)"])
        }
        return data
    }

    private static func entities(from data: Data) -> [GoogleNLPEntityArtifact] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let values = root["entities"] as? [[String: Any]] else { return [] }
        return values.compactMap { value in
            guard let name = value["name"] as? String, !name.isEmpty else { return nil }
            let type = value["type"] as? String ?? "OTHER"
            let salience = value["salience"] as? Double ?? 0
            let googleKnowledgeGraphID = ((value["metadata"] as? [String: Any])?["mid"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let mentions = (value["mentions"] as? [[String: Any]] ?? []).compactMap { ($0["text"] as? [String: Any])?["content"] as? String }
            return GoogleNLPEntityArtifact(name: name, googleKnowledgeGraphID: googleKnowledgeGraphID?.isEmpty == false ? googleKnowledgeGraphID : nil, type: type, salience: salience, mentions: Array(Set(mentions)).prefix(8).map { $0 })
        }
    }

    private static func triples(from data: Data) -> [GoogleNLPTripleArtifact] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let raw = root["tokens"] as? [[String: Any]] else { return [] }
        let tokens: [Token] = raw.enumerated().compactMap { index, value in
            guard let text = value["text"] as? [String: Any], let content = text["content"] as? String else { return nil }
            let dep = value["dependencyEdge"] as? [String: Any] ?? [:]
            let pos = value["partOfSpeech"] as? [String: Any] ?? [:]
            return Token(index: index, content: content, lemma: value["lemma"] as? String ?? content, tag: pos["tag"] as? String ?? "", head: dep["headTokenIndex"] as? Int ?? index, edge: dep["label"] as? String ?? "", offset: text["beginOffset"] as? Int ?? 0)
        }
        let sentenceValues = root["sentences"] as? [[String: Any]] ?? []
        let sentences = sentenceValues.compactMap { ($0["text"] as? [String: Any]).flatMap { text in (text["beginOffset"] as? Int).map { ($0, text["content"] as? String ?? "") } } }
        let children = Dictionary(grouping: tokens.filter { $0.head != $0.index }, by: \.head)
        func phrase(_ node: Token) -> String {
            var seen = Set<Int>(); var queue = [node.index]
            while let current = queue.popLast(), seen.insert(current).inserted { queue += children[current, default: []].map(\.index) }
            return tokens.filter { seen.contains($0.index) }.sorted { $0.index < $1.index }.map(\.content).joined(separator: " ")
        }
        func sentence(for token: Token) -> String {
            sentences.last(where: { $0.0 <= token.offset })?.1 ?? ""
        }
        var output: [GoogleNLPTripleArtifact] = []
        for predicate in tokens where predicate.tag == "VERB" || predicate.tag == "AUX" || predicate.edge == "ROOT" {
            let dependents = children[predicate.index, default: []]
            let subjects = dependents.filter { $0.edge.contains("SUBJ") }
            let objects = dependents.filter { ["DOBJ", "IOBJ", "POBJ", "ATTR", "OBJ", "XCOMP", "CCOMP"].contains($0.edge) }
            for subject in subjects.prefix(2) { for object in objects.prefix(3) {
                let s = phrase(subject), o = phrase(object)
                guard !s.isEmpty, !o.isEmpty else { continue }
                output.append(GoogleNLPTripleArtifact(subject: s, predicate: predicate.lemma, object: o, sentence: sentence(for: predicate), dependencyLabel: "\(subject.edge) → \(predicate.tag) → \(object.edge)"))
            }}
        }
        return output
    }

    private static func mergeEntities(_ artifacts: [GoogleNLPDocumentArtifact], documents: [SEOTextAnalysisDocument]) -> [SEOTextEntity] {
        let own = Set(documents.filter(\.isOwnPage).map(\.id))
        var result: [String: SEOTextEntity] = [:]
        for artifact in artifacts { for item in artifact.entities {
            let key = canonical(item.name)
            var current = result[key] ?? SEOTextEntity(name: item.name, type: item.type, relevance: item.salience >= 0.1 ? "Core" : "Supporting", status: item.salience >= 0.1 ? "Core" : "Supporting")
            if current.googleKnowledgeGraphID == nil, let googleID = item.googleKnowledgeGraphID { current.googleKnowledgeGraphID = googleID }
            if !own.contains(artifact.documentID) { current.competitorDocumentIDs = Array(Set(current.competitorDocumentIDs + [artifact.documentID])) } else { current.presentOnMyWebsite = true }
            current.evidence = Array(Set(current.evidence + item.mentions)).prefix(8).map { $0 }
            result[key] = current
        }}
        return result.values.sorted { $0.competitorDocumentIDs.count > $1.competitorDocumentIDs.count }
    }

    private static func mergeTriples(_ artifacts: [GoogleNLPDocumentArtifact], documents: [SEOTextAnalysisDocument], hasOwn: Bool) -> [SEOTextSemanticTriple] {
        let own = Set(documents.filter(\.isOwnPage).map(\.id)); var result: [String: SEOTextSemanticTriple] = [:]
        for artifact in artifacts { for item in artifact.triples {
            let key = canonical(item.subject) + "|" + canonical(item.predicate) + "|" + canonical(item.object)
            var current = result[key] ?? SEOTextSemanticTriple(subject: item.subject, predicate: item.predicate, object: item.object, ownStatus: hasOwn ? "Absent" : "Not checked", recommendation: "Раскройте эту связь в тексте, если она фактически верна для страницы.")
            current.sources.append(SEOTextSemanticTripleSource(documentID: artifact.documentID, url: artifact.url, sentence: item.sentence))
            if own.contains(artifact.documentID) {
                current.ownStatus = "Present"
            } else {
                let host = URL(string: artifact.url)?.host?.lowercased() ?? artifact.url.lowercased()
                let existingHosts = Set(current.sources.dropLast().compactMap { URL(string: $0.url)?.host?.lowercased() ?? $0.url.lowercased() })
                if !existingHosts.contains(host) {
                    current.competitorDocumentIDs.append(artifact.documentID)
                }
            }
            result[key] = current
        }}
        return result.values.filter { $0.competitorDocumentIDs.count >= 2 }.sorted { $0.competitorDocumentIDs.count > $1.competitorDocumentIDs.count }
    }

    static func tripleKey(_ triple: GoogleNLPTripleArtifact) -> String {
        tripleKey(subject: triple.subject, predicate: triple.predicate, object: triple.object)
    }

    static func tripleKey(subject: String, predicate: String, object: String) -> String {
        canonical(subject) + "|" + canonical(predicate) + "|" + canonical(object)
    }

    static func ownTripleKeys(artifacts: [GoogleNLPDocumentArtifact], documents: [SEOTextAnalysisDocument]) -> Set<String> {
        let ownIDs = Set(documents.filter(\.isOwnPage).map(\.id))
        return Set(artifacts.filter { ownIDs.contains($0.documentID) }.flatMap(\.triples).map(tripleKey))
    }

    static func tripleUsageRows(artifacts: [GoogleNLPDocumentArtifact], documents: [SEOTextAnalysisDocument]) -> [GoogleNLPTripleUsageRow] {
        let ownIDs = Set(documents.filter(\.isOwnPage).map(\.id))
        let ownKeys = ownTripleKeys(artifacts: artifacts, documents: documents)
        var rows: [GoogleNLPTripleUsageRow] = []
        for artifact in artifacts where !ownIDs.contains(artifact.documentID) {
            for triple in artifact.triples {
                let row = GoogleNLPTripleUsageRow(
                    id: "\(artifact.documentID.uuidString)|\(triple.id.uuidString)",
                    source: artifact.url,
                    triple: "\(triple.subject) → \(triple.predicate) → \(triple.object)",
                    usedOnOwnWebsite: ownKeys.contains(tripleKey(triple))
                )
                rows.append(row)
            }
        }
        return rows.sorted { lhs, rhs in lhs.source == rhs.source ? lhs.triple < rhs.triple : lhs.source < rhs.source }
    }

    private static func canonical(_ value: String) -> String {
        value.lowercased().folding(options: [.diacriticInsensitive], locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            .map { word in word.count > 4 && word.hasSuffix("s") ? String(word.dropLast()) : word }.joined(separator: " ")
    }
    private static func unique<T>(_ items: [T], key: (T) -> String) -> [T] {
        var seen = Set<String>(); return items.filter { seen.insert(key($0)).inserted }
    }
}
