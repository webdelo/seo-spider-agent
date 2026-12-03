import Foundation

/// Page-level backlink evidence from Bing Webmaster. Unlike several domain
/// providers, Bing returns the referring URL and its anchor text, so neither
/// value is guessed from a donor domain.
struct BingWebmasterBacklinkImport: Codable, Hashable, Sendable {
    var target = ""
    var importedAt = Date()
    var links: [BacklinkSourceDetail] = []
}

enum BingWebmasterBacklinkService {
    enum ServiceError: LocalizedError {
        case noKey, invalidTarget, request(String), noLinks
        var errorDescription: String? {
            switch self {
            case .noKey: "Bing Webmaster API key is not configured. Add it in Settings or place Bing.txt in Downloads."
            case .invalidTarget: "The project URL is not valid for Bing Webmaster."
            case .request(let message): message
            case .noLinks: "Bing Webmaster returned no backlink rows for this verified site."
            }
        }
    }

    private static var directory: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShareSpider/bing-backlinks", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private static var keyFile: URL {
        directory.deletingLastPathComponent().appendingPathComponent("bing-webmaster-api-key.txt")
    }

    static func load(target: String) -> BingWebmasterBacklinkImport? {
        guard let data = try? Data(contentsOf: cacheURL(target)),
              let value = try? JSONDecoder().decode(BingWebmasterBacklinkImport.self, from: data) else { return nil }
        return value
    }

    static func importDownloadsKeyIfPresent() {
        guard loadKey().isEmpty else { return }
        let downloads = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
        let candidates = [downloads.appendingPathComponent("Bing.txt"), downloads.appendingPathComponent("bing.txt")]
        guard let text = candidates.compactMap({ try? String(contentsOf: $0, encoding: .utf8) }).first else { return }
        saveKey(text)
    }

    static func loadKey() -> String {
        (try? String(contentsOf: keyFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
    static func saveKey(_ raw: String) {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { try? FileManager.default.removeItem(at: keyFile); return }
        try? key.write(to: keyFile, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: keyFile.path)
    }

    static func backlinks(target rawTarget: String, progress: @escaping @Sendable (Int, Int, String) async -> Void = { _, _, _ in }) async throws -> BingWebmasterBacklinkImport {
        importDownloadsKeyIfPresent()
        let key = loadKey()
        guard !key.isEmpty else { throw ServiceError.noKey }
        let target = canonicalSiteURL(rawTarget)
        guard !target.isEmpty else { throw ServiceError.invalidTarget }

        var targets: [String] = []
        var page = 0
        var totalPages = 1
        repeat {
            let payload = try await request(method: "GetLinkCounts", key: key, values: ["siteUrl": target, "page": String(page)])
            let root = unwrap(payload)
            targets.append(contentsOf: array(root["Links"]).compactMap { string($0["Url"]) })
            totalPages = max(1, integer(root["TotalPages"]))
            page += 1
        } while page < totalPages && page < 100
        targets = Array(Set(targets)).sorted()
        guard !targets.isEmpty else { throw ServiceError.noLinks }

        var links: [BacklinkSourceDetail] = []
        for (index, destination) in targets.enumerated() {
            await progress(index, targets.count, "Bing: loading links for \(destination)")
            var detailPage = 0
            var detailPages = 1
            repeat {
                // Bing's JSON/HTTP API expects `link` as a JSON string in a
                // query parameter, hence the explicit wrapping quotes.
                let payload = try await request(method: "GetUrlLinks", key: key, values: ["siteUrl": target, "link": "\"\(destination)\"", "page": String(detailPage)])
                let root = unwrap(payload)
                for row in array(root["Details"]) {
                    let sourceURL = string(row["Url"])
                    guard let source = URL(string: sourceURL), let host = source.host, !sourceURL.isEmpty else { continue }
                    let anchor = string(row["AnchorText"])
                    links.append(BacklinkSourceDetail(sourceURL: sourceURL, targetURL: destination, sourceDomain: GSCBacklinkImportService.normalizedDomain(host), anchor: anchor, platformTypes: ["Bing Webmaster"]))
                }
                detailPages = max(1, integer(root["TotalPages"]))
                detailPage += 1
            } while detailPage < detailPages && detailPage < 100
        }
        var seen = Set<String>()
        links = links.filter { seen.insert($0.id).inserted }
        guard !links.isEmpty else { throw ServiceError.noLinks }
        let result = BingWebmasterBacklinkImport(target: target, importedAt: Date(), links: links)
        if let data = try? JSONEncoder().encode(result) { try? data.write(to: cacheURL(target), options: .atomic) }
        await progress(targets.count, targets.count, "Bing: loaded \(links.count) exact backlinks")
        return result
    }

    private static func request(method: String, key: String, values: [String: String]) async throws -> [String: Any] {
        var components = URLComponents(string: "https://ssl.bing.com/webmaster/api.svc/json/\(method)")!
        components.queryItems = ([URLQueryItem(name: "apikey", value: key)] + values.map { URLQueryItem(name: $0.key, value: $0.value) })
        guard let url = components.url else { throw ServiceError.request("Could not prepare Bing Webmaster request.") }
        let (data, response) = try await URLSession.shared.data(from: url)
        guard let http = response as? HTTPURLResponse else { throw ServiceError.request("Bing Webmaster did not return an HTTP response.") }
        guard (200..<300).contains(http.statusCode) else {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw ServiceError.request("Bing Webmaster API request failed (HTTP \(http.statusCode)): \(text.prefix(300))")
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ServiceError.request("Bing Webmaster returned unreadable JSON.") }
        return json
    }
    private static func unwrap(_ value: [String: Any]) -> [String: Any] { (value["d"] as? [String: Any]) ?? value }
    private static func array(_ value: Any?) -> [[String: Any]] { value as? [[String: Any]] ?? [] }
    private static func string(_ value: Any?) -> String { value as? String ?? "" }
    private static func integer(_ value: Any?) -> Int { (value as? Int) ?? Int(value as? String ?? "") ?? 0 }
    private static func canonicalSiteURL(_ raw: String) -> String {
        let value = raw.hasPrefix("http") ? raw : "https://\(raw)"
        guard var url = URL(string: value), let host = url.host else { return "" }
        url = URL(string: "\(url.scheme ?? "https")://\(host)/")!
        return url.absoluteString
    }
    private static func cacheURL(_ target: String) -> URL {
        let host = URL(string: target)?.host ?? target
        return directory.appendingPathComponent(host.lowercased().replacingOccurrences(of: "[^a-z0-9.-]", with: "_", options: .regularExpression) + ".json")
    }
}
