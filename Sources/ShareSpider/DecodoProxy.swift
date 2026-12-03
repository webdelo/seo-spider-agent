import Foundation

struct DecodoProxySettings: Codable, Hashable {
    var provider = "Decodo"
    var host = "gate.decodo.com"
    var port = 7000
}

enum DecodoProxySettingsStore {
    private static var file: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShareSpider", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("decodo-proxy-settings.json")
    }
    static func load() -> DecodoProxySettings {
        guard let data = try? Data(contentsOf: file), let value = try? JSONDecoder().decode(DecodoProxySettings.self, from: data) else { return .init() }
        return value
    }
    static func save(_ value: DecodoProxySettings) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}

enum DecodoProxyCredentials {
    private static var file: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ShareSpider", isDirectory: true)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root.appendingPathComponent("decodo-proxy-credentials.json")
    }
    private struct Value: Codable { var username = ""; var password = "" }
    static func load() -> (username: String, password: String) {
        guard let data = try? Data(contentsOf: file), let value = try? JSONDecoder().decode(Value.self, from: data) else { return ("", "") }
        return (value.username, value.password)
    }
    static func save(username: String, password: String) {
        let value = Value(username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !value.username.isEmpty || !value.password.isEmpty else { try? FileManager.default.removeItem(at: file); return }
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    /// Imports the user-provided local credential file once, without logging
    /// its contents or committing it into the application bundle.
    static func importDownloadsFileIfPresent() {
        let saved = load(); guard saved.username.isEmpty && saved.password.isEmpty else { return }
        let source = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/Decodo.txt")
        guard let text = try? String(contentsOf: source, encoding: .utf8) else { return }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        func value(named name: String) -> String? {
            lines.first { $0.lowercased().hasPrefix(name) }.flatMap { line in
                let parts = line.split(separator: ":", maxSplits: 1).map(String.init)
                return parts.count == 2 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : nil
            }
        }
        let username = value(named: "username") ?? (lines.count >= 1 ? lines[0].components(separatedBy: ":").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : "")
        let password = value(named: "password") ?? (lines.count >= 2 ? lines[1].components(separatedBy: ":").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : "")
        if !username.isEmpty && !password.isEmpty { save(username: username, password: password) }
    }
}

struct DecodoProxyCountry: Identifiable, Hashable {
    var code: String
    var name: String
    var id: String { code }
    static let direct = DecodoProxyCountry(code: "DIRECT", name: "Без прокси (Direct)")
    static let pinned = [direct, DecodoProxyCountry(code: "US", name: "США (US)"), DecodoProxyCountry(code: "CA", name: "Канада (CA)"), DecodoProxyCountry(code: "RU", name: "Россия (RU)"), DecodoProxyCountry(code: "IL", name: "Израиль (IL)")]
    /// ISO regions give the UI an extensible country list. Availability depends
    /// on the user's Decodo residential subscription.
    static var all: [DecodoProxyCountry] {
        let pinnedCodes = Set(pinned.map(\.code))
        let rest = Locale.isoRegionCodes.compactMap { code -> DecodoProxyCountry? in
            guard !pinnedCodes.contains(code), let name = Locale.current.localizedString(forRegionCode: code) else { return nil }
            return DecodoProxyCountry(code: code, name: "\(name) (\(code))")
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        return pinned + rest
    }
    static func title(for code: String) -> String { all.first { $0.code == code }?.name ?? "\(code) (custom)" }
}

struct DecodoRuntimeProxy: Codable, Hashable {
    var server = ""
    var username = ""
    var password = ""
}

struct DecodoProxyError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum DecodoProxy {
    static func runtime(countryCode: String) -> Result<DecodoRuntimeProxy?, DecodoProxyError> {
        guard countryCode.uppercased() != "DIRECT" else { return .success(nil) }
        let settings = DecodoProxySettingsStore.load(); let credential = DecodoProxyCredentials.load()
        guard !settings.host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, settings.port > 0 else { return .failure(.init(message: "Decodo Proxy Host or Port is invalid.")) }
        guard !credential.username.isEmpty, !credential.password.isEmpty else { return .failure(.init(message: "Decodo proxy is selected, but Username or Password is not configured in Settings → Proxy Settings.")) }
        // Settings accept either Decodo's base login or a copied complete
        // gateway login. Remove an existing country suffix before adding the
        // project country, otherwise a pasted `...-country-us` would become
        // an invalid `...-country-us-country-ca` login and Chrome would show
        // its own proxy-password dialog.
        var base = credential.username.hasPrefix("user-") ? String(credential.username.dropFirst(5)) : credential.username
        if let country = base.range(of: "-country-", options: .caseInsensitive) {
            base = String(base[..<country.lowerBound])
        }
        guard !base.isEmpty else { return .failure(.init(message: "Decodo proxy username is invalid.")) }
        return .success(DecodoRuntimeProxy(server: "http://\(settings.host):\(settings.port)", username: "user-\(base)-country-\(countryCode.lowercased())", password: credential.password))
    }

    static func apply(_ proxy: DecodoRuntimeProxy?, to configuration: URLSessionConfiguration) {
        guard let proxy, let parts = URLComponents(string: proxy.server), let host = parts.host, let port = parts.port else { return }
        configuration.connectionProxyDictionary = [
            "HTTPEnable": 1, "HTTPProxy": host, "HTTPPort": port,
            "HTTPSEnable": 1, "HTTPSProxy": host, "HTTPSPort": port
        ]
    }

    static func test(countryCode: String = "US") async -> Result<(ip: String, country: String), DecodoProxyError> {
        let proxy: DecodoRuntimeProxy
        switch runtime(countryCode: countryCode) {
        case .success(let value?): proxy = value
        case .success(nil): return .failure(.init(message: "Select a proxy country to test Decodo."))
        case .failure(let error): return .failure(error)
        }
        let configuration = URLSessionConfiguration.ephemeral; configuration.timeoutIntervalForRequest = 20; apply(proxy, to: configuration)
        let delegate = DecodoProxyAuthenticationDelegate(proxy: proxy)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        guard let url = URL(string: "https://ipinfo.io/json") else { return .failure(.init(message: "Could not create proxy test request.")) }
        do {
            let (data, response) = try await session.data(from: url)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else { return .failure(.init(message: "Decodo connection failed (HTTP \(code)).")) }
            let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let ip = json?["ip"] as? String else { return .failure(.init(message: "Decodo connected, but the IP test did not return an address.")) }
            return .success((ip, json?["country"] as? String ?? "Unknown"))
        } catch { return .failure(.init(message: "Decodo connection failed: \(error.localizedDescription)")) }
    }
}

final class DecodoProxyAuthenticationDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let proxy: DecodoRuntimeProxy
    init(proxy: DecodoRuntimeProxy) { self.proxy = proxy }
    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        if challenge.protectionSpace.authenticationMethod == "NSURLAuthenticationMethodHTTPProxy" {
            completionHandler(.useCredential, URLCredential(user: proxy.username, password: proxy.password, persistence: .none))
        } else { completionHandler(.performDefaultHandling, nil) }
    }
}
