import Foundation

/// One literal backlink returned by Ahrefs. The raw snapshot is retained so
/// donor views can be calculated locally without paying Ahrefs again.
struct AhrefsRawBacklink: Identifiable, Codable, Hashable, Sendable {
    var sourceURL = ""
    var targetURL = ""
    var sourceDomain = ""
    var title = ""
    var anchor = ""
    var isDofollow = false
    var isNofollow = false
    var isSpam = false
    var domainRating = 0.0
    var urlRating = 0.0
    var traffic = 0
    var trafficDomain = 0
    var firstSeen = ""
    var lastSeen = ""
    var httpCode = 0
    var linkType = ""
    var snippetLeft = ""
    var snippetRight = ""
    var isUGC = false
    var isSponsored = false
    var isContent = false
    var isLost = false
    var lostReason = ""
    var pageType = ""
    var pageCategory = ""
    var languages: [String] = []
    var id: String { "\(sourceURL)|\(targetURL)|\(anchor)|\(linkType)" }
}

/// Cached Ahrefs backup. Older snapshots had donor domains only; `links` is
/// optional while decoding so those snapshots remain usable.
struct AhrefsBacklinkImport: Codable, Hashable, Sendable {
    var target = ""
    var importedAt = Date()
    var domains: [String] = []
    var domainRatings: [String: Double] = [:]
    var spamDomains: [String] = []
    var linkCount = 0
    var limit = 100
    var links: [AhrefsRawBacklink] = []

    enum CodingKeys: String, CodingKey { case target, importedAt, domains, domainRatings, spamDomains, linkCount, limit, links }
    init(target: String = "", importedAt: Date = Date(), domains: [String] = [], domainRatings: [String: Double] = [:], spamDomains: [String] = [], linkCount: Int = 0, limit: Int = 100, links: [AhrefsRawBacklink] = []) {
        self.target = target; self.importedAt = importedAt; self.domains = domains; self.domainRatings = domainRatings; self.spamDomains = spamDomains; self.linkCount = linkCount; self.limit = limit; self.links = links
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        target = try values.decodeIfPresent(String.self, forKey: .target) ?? ""
        importedAt = try values.decodeIfPresent(Date.self, forKey: .importedAt) ?? Date()
        domains = try values.decodeIfPresent([String].self, forKey: .domains) ?? []
        domainRatings = try values.decodeIfPresent([String: Double].self, forKey: .domainRatings) ?? [:]
        spamDomains = try values.decodeIfPresent([String].self, forKey: .spamDomains) ?? []
        linkCount = try values.decodeIfPresent(Int.self, forKey: .linkCount) ?? domains.count
        limit = try values.decodeIfPresent(Int.self, forKey: .limit) ?? 100
        links = try values.decodeIfPresent([AhrefsRawBacklink].self, forKey: .links) ?? []
    }

    var hasRawBackup: Bool { !links.isEmpty }
    var dofollowCount: Int { links.filter(\.isDofollow).count }
    var nofollowCount: Int { links.filter { $0.isNofollow || !$0.isDofollow }.count }
    var spamCount: Int { links.filter(\.isSpam).count }
    var medianDomainRating: Double {
        let values = links.map(\.domainRating).filter { $0 > 0 }.sorted()
        guard !values.isEmpty else { return 0 }
        let middle = values.count / 2
        return values.count.isMultiple(of: 2) ? (values[middle - 1] + values[middle]) / 2 : values[middle]
    }
}

enum AhrefsBacklinkService {
    private static var directory: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShareSpider/ahrefs-backlinks", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    static func load(target: String) -> AhrefsBacklinkImport? {
        guard let data = try? Data(contentsOf: cacheURL(target: target)) else { return nil }
        return try? JSONDecoder().decode(AhrefsBacklinkImport.self, from: data)
    }

    struct Progress: Sendable { var completed: Int; var total: Int; var message: String }

    /// Downloads raw rows from `all-backlinks`. Ahrefs can cap a page below its
    /// requested size, so we advance by returned rows and stop on repetition.
    static func backlinks(target rawTarget: String, maximum: Int, progress: @escaping @Sendable (Progress) async -> Void = { _ in }) async throws -> AhrefsBacklinkImport {
        guard AhrefsKeychain.isConfigured else { throw ServiceError.notConfigured }
        let target = normalizedTarget(rawTarget)
        guard !target.isEmpty else { throw ServiceError.invalidTarget }
        let cappedMaximum = min(max(1, maximum), 50_000)
        let pageSize = min(1_000, cappedMaximum)
        var offset = 0
        var unique = [String: AhrefsRawBacklink]()

        while unique.count < cappedMaximum {
            try Task.checkCancellation()
            let values = try await page(target: target, offset: offset, limit: min(pageSize, cappedMaximum - unique.count))
            guard !values.isEmpty else { break }
            let before = unique.count
            for value in values {
                let link = decode(value)
                guard !link.sourceURL.isEmpty else { continue }
                unique[link.id] = link
            }
            await progress(.init(completed: unique.count, total: cappedMaximum, message: "Downloaded \(unique.count) raw Ahrefs backlinks…"))
            guard unique.count > before else { break }
            offset += values.count
        }

        let links = Array(unique.values).sorted { $0.traffic == $1.traffic ? $0.urlRating > $1.urlRating : $0.traffic > $1.traffic }
        guard !links.isEmpty else { throw ServiceError.empty }
        let domains = Set(links.map(\.sourceDomain).filter { !$0.isEmpty }).sorted()
        let ratings = links.reduce(into: [String: Double]()) { result, link in
            guard !link.sourceDomain.isEmpty else { return }
            result[link.sourceDomain] = max(result[link.sourceDomain] ?? 0, link.domainRating)
        }
        let spamDomains = Set(links.filter(\.isSpam).map(\.sourceDomain).filter { !$0.isEmpty }).sorted()
        let result = AhrefsBacklinkImport(target: target, importedAt: Date(), domains: domains, domainRatings: ratings, spamDomains: spamDomains, linkCount: links.count, limit: cappedMaximum, links: links)
        if let cached = try? JSONEncoder().encode(result) { try? cached.write(to: cacheURL(target: target), options: .atomic) }
        await progress(.init(completed: links.count, total: links.count, message: "Saved \(links.count) raw Ahrefs backlinks."))
        return result
    }

    private static func page(target: String, offset: Int, limit: Int) async throws -> [[String: Any]] {
        var components = URLComponents(string: "https://api.ahrefs.com/v3/site-explorer/all-backlinks")!
        let select = "url_from,title,languages,link_type,first_seen_link,lost_reason,http_code,discovered_status,is_dofollow,is_nofollow,is_ugc,is_sponsored,is_content,domain_rating_source,traffic_domain,is_spam,root_name_source,traffic,positions,page_type_source,page_category_source,url_rating_source,last_visited,anchor,snippet_left,snippet_right,url_to,js_crawl,http_crawl,last_seen"
        var items: [URLQueryItem] = [
            .init(name: "target", value: target), .init(name: "mode", value: "domain"), .init(name: "history", value: "live"), .init(name: "aggregation", value: "all"),
            .init(name: "limit", value: String(limit)), .init(name: "select", value: select), .init(name: "order_by", value: "traffic:desc,url_rating_source:desc"), .init(name: "output", value: "json")
        ]
        if offset > 0 { items.append(.init(name: "offset", value: String(offset))) }
        components.queryItems = items
        var request = URLRequest(url: components.url!)
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(AhrefsKeychain.load())", forHTTPHeaderField: "Authorization")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ServiceError.request(message(data), status: status) }
        let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (object?["backlinks"] as? [[String: Any]]) ?? []
    }

    private static func decode(_ value: [String: Any]) -> AhrefsRawBacklink {
        let sourceURL = string(value["url_from"])
        let domain = string(value["root_name_source"]).lowercased()
        return AhrefsRawBacklink(sourceURL: sourceURL, targetURL: string(value["url_to"]), sourceDomain: domain.isEmpty ? host(sourceURL) : domain, title: string(value["title"]), anchor: string(value["anchor"]), isDofollow: bool(value["is_dofollow"]), isNofollow: bool(value["is_nofollow"]), isSpam: bool(value["is_spam"]), domainRating: number(value["domain_rating_source"]), urlRating: number(value["url_rating_source"]), traffic: integer(value["traffic"]), trafficDomain: integer(value["traffic_domain"]), firstSeen: string(value["first_seen_link"]), lastSeen: string(value["last_seen"]), httpCode: integer(value["http_code"]), linkType: string(value["link_type"]), snippetLeft: string(value["snippet_left"]), snippetRight: string(value["snippet_right"]), isUGC: bool(value["is_ugc"]), isSponsored: bool(value["is_sponsored"]), isContent: bool(value["is_content"]), isLost: !string(value["lost_reason"]).isEmpty, lostReason: string(value["lost_reason"]), pageType: string(value["page_type_source"]), pageCategory: string(value["page_category_source"]), languages: value["languages"] as? [String] ?? [])
    }
    private static func string(_ value: Any?) -> String { (value as? String) ?? (value.map { String(describing: $0) } ?? "") }
    private static func bool(_ value: Any?) -> Bool { (value as? Bool) ?? (value as? NSNumber)?.boolValue ?? false }
    private static func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init) ?? 0 }
    private static func integer(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? (value as? String).flatMap(Int.init) ?? 0 }
    private static func host(_ raw: String) -> String { URL(string: raw)?.host?.lowercased() ?? "" }
    private static func normalizedTarget(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: value.contains("://") ? value : "https://\(value)") else { return "" }
        return url.host ?? value
    }
    private static func cacheURL(target: String) -> URL {
        let name = GSCBacklinkImportService.normalizedDomain(target).replacingOccurrences(of: "[^a-z0-9.-]", with: "_", options: .regularExpression)
        return directory.appendingPathComponent("\(name).json")
    }
    private static func message(_ data: Data) -> String {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "Ahrefs request failed." }
        return (object["message"] as? String) ?? (object["error"] as? String) ?? "Ahrefs request failed."
    }
    enum ServiceError: LocalizedError {
        case notConfigured, invalidTarget, empty, request(String, status: Int)
        var errorDescription: String? {
            switch self {
            case .notConfigured: "Configure an Ahrefs API key in Settings first."
            case .invalidTarget: "The project domain is invalid."
            case .empty: "Ahrefs returned no backlinks for this target."
            case .request(let message, let status): "Ahrefs backlink backup failed (HTTP \(status)): \(message)"
            }
        }
    }
}
