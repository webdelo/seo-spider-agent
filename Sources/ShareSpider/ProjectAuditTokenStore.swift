import Foundation
import Security

/// Stores each project's access token outside the project journal. The value is
/// only read when that project is crawled and is never included in exports or
/// diagnostics.
enum ProjectAuditTokenStore {
    private static let service = "com.sharespider.project-x-bd-audit"

    static func load(projectID: UUID) -> String {
        var query = baseQuery(projectID: projectID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else { return "" }
        return value
    }

    static func save(_ value: String, projectID: UUID) throws {
        let token = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if token.isEmpty {
            delete(projectID: projectID)
            return
        }
        guard token.count <= 4_096, token.rangeOfCharacter(from: .newlines) == nil else {
            throw ValidationError()
        }
        let data = Data(token.utf8)
        let query = baseQuery(projectID: projectID)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        } else if status != errSecSuccess {
            throw KeychainError(status: status)
        }
    }

    static func delete(projectID: UUID) {
        SecItemDelete(baseQuery(projectID: projectID) as CFDictionary)
    }

    private static func baseQuery(projectID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: projectID.uuidString
        ]
    }

    private struct KeychainError: LocalizedError {
        let status: OSStatus
        var errorDescription: String? {
            SecCopyErrorMessageString(status, nil) as String? ?? "Keychain error \(status)."
        }
    }

    private struct ValidationError: LocalizedError {
        var errorDescription: String? { "The token must be one line and no longer than 4096 characters." }
    }
}
