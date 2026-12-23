import Foundation
#if canImport(Security)
import Security
#endif

/// 每台主机一份的客户端证书存储。真实实现走系统钥匙串，fixture / 测试用内存实现。
public protocol ClientCertificateStore: Sendable {
    func load(for host: UUID) throws -> ClientCertificateBundle?
    /// 传 `nil` 表示删除这台主机的证书（连同导入的私钥 / 证书条目）。
    func save(_ bundle: ClientCertificateBundle?, for host: UUID) throws
}

/// 测试与 fixture 模式使用：只存在内存里，进程结束即消失。
public final class InMemoryClientCertificateStore: ClientCertificateStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [UUID: ClientCertificateBundle] = [:]

    public init(_ initial: [UUID: ClientCertificateBundle] = [:]) { values = initial }

    public func load(for host: UUID) throws -> ClientCertificateBundle? {
        lock.lock(); defer { lock.unlock() }
        return values[host]
    }

    public func save(_ bundle: ClientCertificateBundle?, for host: UUID) throws {
        lock.lock(); defer { lock.unlock() }
        values[host] = bundle
    }
}

#if canImport(Security)
/// 系统钥匙串：每台主机一条 generic password（存三份 PEM 的 JSON），仅本机、解锁后可读。
public struct SystemClientCertificateStore: ClientCertificateStore {
    public let service: String

    public init(service: String = "MagpieRemote.HostClientCertificate") {
        self.service = service
    }

    private func query(_ host: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: host.uuidString,
         kSecAttrSynchronizable as String: false]
    }

    public func load(for host: UUID) throws -> ClientCertificateBundle? {
        var q = query(host)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainStoreError.status(status) }
        return try? JSONDecoder().decode(ClientCertificateBundle.self, from: data)
    }

    public func save(_ bundle: ClientCertificateBundle?, for host: UUID) throws {
        guard let bundle else {
            let status = SecItemDelete(query(host) as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainStoreError.status(status)
            }
            ClientTLSMaterialFactory.deleteKeyMaterial(account: host.uuidString)
            return
        }
        let data = try JSONEncoder().encode(bundle)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(query(host) as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var item = query(host)
            item.merge(attributes) { _, new in new }
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainStoreError.status(added) }
        } else if status != errSecSuccess {
            throw KeychainStoreError.status(status)
        }
    }
}
#endif
