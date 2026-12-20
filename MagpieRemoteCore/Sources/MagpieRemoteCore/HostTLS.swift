import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(Security)
import Security

/// 一次 TLS 握手所需的客户端身份与服务端 CA 信任锚。
public struct ClientTLSMaterial: @unchecked Sendable {
    let identity: SecIdentity
    let clientCertificate: SecCertificate
    let caCertificates: [SecCertificate]
}

/// 从三件套构造 SecIdentity 与 CA 锚点。导入私钥 / 证书时会写进钥匙串（按主机 UUID 标记）。
enum ClientTLSMaterialFactory {
    static func make(from bundle: ClientCertificateBundle, account: String) throws -> ClientTLSMaterial {
        try ClientCertificatePEM.validate(bundle)
        let certDER = try ClientCertificatePEM.der(from: bundle.clientCertPEM, name: "client.pem")
        let keyDER = try ClientCertificatePEM.der(from: bundle.clientKeyPEM, name: "client-key.pem", label: "PRIVATE KEY")
        let caDER = try ClientCertificatePEM.der(from: bundle.caPEM, name: "ca.pem")

        guard let certificate = SecCertificateCreateWithData(nil, certDER as CFData) else {
            throw ClientCertificateError.invalidPEM("client.pem")
        }
        guard let caCert = SecCertificateCreateWithData(nil, caDER as CFData) else {
            throw ClientCertificateError.caInvalid
        }
        let sec1 = try ClientCertificatePEM.extractSEC1(from: keyDER)
        let tag = keyTag(for: account)

        // 先清掉同一主机旧的私钥 / 证书，保证重新导入后配对到最新证书。
        deleteKeyMaterial(account: account)

        let addKey: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tag,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
            kSecValueData as String: sec1,
        ]
        let keyStatus = SecItemAdd(addKey as CFDictionary, nil)
        guard keyStatus == errSecSuccess else { throw ClientCertificateError.keyImport(keyStatus) }

        let addCert: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: certificate,
            kSecAttrLabel as String: keyTagLabel(for: account),
        ]
        let certStatus = SecItemAdd(addCert as CFDictionary, nil)
        guard certStatus == errSecSuccess || certStatus == errSecDuplicateItem else {
            throw ClientCertificateError.invalidPEM("client.pem")
        }

        let identityQuery: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecAttrApplicationTag as String: tag,
            kSecReturnRef as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var idItem: CFTypeRef?
        guard SecItemCopyMatching(identityQuery as CFDictionary, &idItem) == errSecSuccess else {
            throw ClientCertificateError.identityMissing
        }
        let identity = idItem as! SecIdentity

        // 确认钥匙串配出的 identity 确实是本次导入的证书，避免命中旧的同名条目。
        var pairedCert: SecCertificate?
        SecIdentityCopyCertificate(identity, &pairedCert)
        guard let pairedCert, (SecCertificateCopyData(pairedCert) as Data) == certDER else {
            throw ClientCertificateError.identityMissing
        }

        return ClientTLSMaterial(identity: identity, clientCertificate: certificate, caCertificates: [caCert])
    }

    static func deleteKeyMaterial(account: String) {
        let tag = keyTag(for: account)
        let key: [String: Any] = [kSecClass as String: kSecClassKey, kSecAttrApplicationTag as String: tag]
        SecItemDelete(key as CFDictionary)
        let cert: [String: Any] = [kSecClass as String: kSecClassCertificate, kSecAttrLabel as String: keyTagLabel(for: account)]
        SecItemDelete(cert as CFDictionary)
    }

    private static func keyTag(for account: String) -> Data {
        Data("MagpieRemote.HostClientCertificate.\(account)".utf8)
    }

    private static func keyTagLabel(for account: String) -> String {
        "MagpieRemote.HostClientCertificate.\(account)"
    }
}

/// 处理 mTLS 连接的两个 TLS 质询：
///  - 服务器要求客户端证书时，出示该主机导入的 identity；
///  - 服务端证书校验时，用 magpie 签发的 CA 作为锚点，并保留主机名校验。
///
/// 没有配置客户端证书的主机不使用此 delegate，行为与以前完全一致。
final class MutualTLSSessionDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let material: ClientTLSMaterial

    init(material: ClientTLSMaterial) {
        self.material = material
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodClientCertificate:
            let credential = URLCredential(
                identity: material.identity,
                certificates: [material.clientCertificate],
                persistence: .forSession
            )
            completionHandler(.useCredential, credential)

        case NSURLAuthenticationMethodServerTrust:
            guard let trust = challenge.protectionSpace.serverTrust else {
                completionHandler(.cancelAuthenticationChallenge, nil)
                return
            }
            // 信任锚点加入该主机导入的 CA，同时保留系统根证书：既能直连
            // magpie 自签 CA 的 mTLS，也兼容公共 CA 的反代。质询自带的
            // SSL 策略仍会校验主机名。
            SecTrustSetAnchorCertificates(trust, material.caCertificates as CFArray)
            SecTrustSetAnchorCertificatesOnly(trust, false)
            var error: CFError?
            if SecTrustEvaluateWithError(trust, &error) {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                completionHandler(.cancelAuthenticationChallenge, nil)
            }

        default:
            completionHandler(.performDefaultHandling, nil)
        }
    }
}
#endif

/// 每台主机一个 URLSession：装了 mTLS 客户端证书就用带证书的会话，否则用 `.shared`。
/// 证书变化（导入 / 移除）后调用 `invalidate(_:)`，下次取会话时重建。
public final class ClientCertificateSessionPool: @unchecked Sendable {
    public static let shared = ClientCertificateSessionPool()

    private struct Entry {
        let digest: String
        let session: URLSession
    }

    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]
    private let store: any ClientCertificateStore

    public init(store: any ClientCertificateStore) {
        self.store = store
    }

    private static var defaultStore: any ClientCertificateStore {
        #if canImport(Security)
        SystemClientCertificateStore()
        #else
        InMemoryClientCertificateStore()
        #endif
    }

    private convenience init() {
        self.init(store: Self.defaultStore)
    }

    public func session(for hostID: UUID) -> URLSession {
        #if canImport(Security)
        guard let bundle = try? store.load(for: hostID) else {
            lock.lock(); entries[hostID] = nil; lock.unlock()
            return .shared
        }
        let digest = [bundle.clientCertPEM, bundle.clientKeyPEM, bundle.caPEM].joined(separator: "\n")
        lock.lock()
        if let entry = entries[hostID], entry.digest == digest {
            lock.unlock()
            return entry.session
        }
        lock.unlock()
        guard let material = try? ClientTLSMaterialFactory.make(from: bundle, account: hostID.uuidString) else {
            return .shared
        }
        let configuration = URLSessionConfiguration.default
        configuration.waitsForConnectivity = false
        let delegate = MutualTLSSessionDelegate(material: material)
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        lock.lock()
        entries[hostID] = Entry(digest: digest, session: session)
        lock.unlock()
        return session
        #else
        return .shared
        #endif
    }

    /// 主机证书变化后调用：丢掉旧会话，下次取时按新证书重建。
    public func invalidate(_ hostID: UUID) {
        lock.lock(); entries[hostID] = nil; lock.unlock()
    }
}

/// App 里按主机取会话的统一入口。
public enum HostTLSSessions {
    public static func session(for hostID: UUID) -> URLSession {
        ClientCertificateSessionPool.shared.session(for: hostID)
    }

    public static func invalidate(_ hostID: UUID) {
        ClientCertificateSessionPool.shared.invalidate(hostID)
    }
}
