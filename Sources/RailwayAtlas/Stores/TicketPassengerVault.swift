import Foundation
import Security

/// A ticket profile never participates in a journey, backup, settings export, or telemetry.
struct TicketPassengerIdentity: Codable, Equatable {
    let name: String
    let number: String
    let document: String

    init(name: String, number: String, document: String) throws {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = number.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty, !id.isEmpty, n.count <= 80, id.count <= 80,
              !(n + id).unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
              ["JM","HZ","other"].contains(document) else { throw TicketVaultError.invalid }
        self.name = n; self.number = id; self.document = document
    }
}

enum TicketVaultError: LocalizedError {
    case invalid, unavailable(OSStatus)
    var errorDescription: String? {
        switch self {
        case .invalid: "请填写姓名、证件类型和证件号（每项最多 80 字）。"
        case .unavailable(let status): "本机钥匙串暂不可用（\(status)），未将证件改存到普通文件。"
        }
    }
}

enum TicketPassengerVault {
    static let defaultKey = "railway-atlas-paper-use-local-passenger"
    static let revisionKey = "railway-atlas-paper-passenger-revision"
    private static let device = TicketKeychainStore(service:"app.railwayatlas.ticket-identity")
    @MainActor static var current: TicketProfilePreferences { .init(store:device,defaults:.standard) }
}

/// Only the opt-in and refresh number belong in preferences. Save the profile first:
/// a locked or unavailable keychain must not turn on the default.
@MainActor
struct TicketProfilePreferences {
    let store: TicketKeychainStore
    let defaults: UserDefaults
    var enabled: Bool { defaults.bool(forKey:TicketPassengerVault.defaultKey) }
    func saveAndEnable(_ identity: TicketPassengerIdentity) throws {
        try store.save(identity)
        setEnabled(true)
    }
    func remove() throws {
        try store.remove()
        setEnabled(false)
    }
    func setEnabled(_ value: Bool) {
        defaults.set(value,forKey:TicketPassengerVault.defaultKey)
        defaults.set(defaults.integer(forKey:TicketPassengerVault.revisionKey)+1,forKey:TicketPassengerVault.revisionKey)
    }
    func readForReceipt() throws -> TicketPassengerIdentity? { try enabled ? store.read() : nil }
}

struct TicketKeychainStore {
    let service: String
    private var query: [String:Any] {
        var q: [String:Any] = [kSecClass as String:kSecClassGenericPassword,
            kSecAttrAccount as String:"paper-receipt", kSecAttrService as String:service]
        #if os(macOS)
        // Ad-hoc SwiftPM distributions have no Keychain access group. Use the local
        // login keychain and its application ACL, never a synchronizable item.
        q[kSecUseDataProtectionKeychain as String] = false
        #else
        q[kSecAttrSynchronizable as String] = false
        #endif
        return q
    }
    func read() throws -> TicketPassengerIdentity? {
        var q = query
        q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = result as? Data else { throw TicketVaultError.unavailable(status) }
        let profile = try JSONDecoder().decode(TicketPassengerIdentity.self, from:bytes)
        return try TicketPassengerIdentity(name:profile.name, number:profile.number, document:profile.document)
    }
    func save(_ profile: TicketPassengerIdentity) throws {
        let q = query, payload = try JSONEncoder().encode(profile)
        let values = [kSecValueData as String:payload]
        var status = SecItemUpdate(q as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var new = q.merging(values) { _, new in new }
            #if os(iOS)
            new[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #endif
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw TicketVaultError.unavailable(status) }
    }
    func remove() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TicketVaultError.unavailable(status) }
    }
}
