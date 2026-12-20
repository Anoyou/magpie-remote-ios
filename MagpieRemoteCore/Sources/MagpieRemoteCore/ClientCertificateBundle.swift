import Foundation

/// magpie 的 mTLS 三件套：`client.pem`、`client-key.pem`（PKCS#8）、`ca.pem`。
/// PEM 原文存进钥匙串（按主机 UUID 区分），不落其它位置。
public struct ClientCertificateBundle: Codable, Equatable, Sendable {
    public var clientCertPEM: String
    public var clientKeyPEM: String
    public var caPEM: String

    public init(clientCertPEM: String, clientKeyPEM: String, caPEM: String) {
        self.clientCertPEM = clientCertPEM
        self.clientKeyPEM = clientKeyPEM
        self.caPEM = caPEM
    }
}

public enum ClientCertificateError: LocalizedError, Equatable, Sendable {
    case invalidPEM(String)
    case keyImport(Int32)
    case identityMissing
    case caInvalid

    public var errorDescription: String? {
        switch self {
        case .invalidPEM(let name):
            "\(name) 不是有效的 PEM 证书文件。"
        case .keyImport(let status):
            "客户端私钥导入失败（\(status)）。"
        case .identityMissing:
            "无法将客户端证书与私钥配对，请确认三者来自同一次签发。"
        case .caInvalid:
            "CA 证书无效。"
        }
    }
}

/// PEM 解码与 PKCS#8 → SEC1 转换（解析本身不依赖 Security，Linux 单测也能跑）。
public enum ClientCertificatePEM {
    /// 解析 PEM 正文并做 base64 解码。`label` 为 PEM 块类型，默认证书。
    public static func der(from pem: String, name: String, label: String = "CERTIFICATE") throws -> Data {
        let begin = "-----BEGIN \(label)-----"
        let end = "-----END \(label)-----"
        guard let startRange = pem.range(of: begin),
              let endRange = pem.range(of: end, range: startRange.upperBound..<pem.endIndex)
        else { throw ClientCertificateError.invalidPEM(name) }
        let body = pem[startRange.upperBound..<endRange.lowerBound].filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: String(body)) else {
            throw ClientCertificateError.invalidPEM(name)
        }
        return data
    }

    /// 从 PKCS#8 中取出 SEC1 `ECPrivateKey`。Apple 的 SecItemAdd 导入 EC 私钥
    /// 需要 SEC1，而 magpie 导出的是 PKCS#8 包装。
    public static func extractSEC1(from pkcs8: Data) throws -> Data {
        let bytes = [UInt8](pkcs8)

        func tlv(_ offset: Int) throws -> (tag: UInt8, header: Int, length: Int) {
            guard offset + 2 <= bytes.count else { throw ClientCertificateError.keyImport(-50) }
            let tag = bytes[offset]
            let first = Int(bytes[offset + 1])
            if first & 0x80 == 0 { return (tag, 2, first) }
            let count = first & 0x7f
            guard count > 0, count <= 4, offset + 2 + count <= bytes.count else {
                throw ClientCertificateError.keyImport(-50)
            }
            var length = 0
            for i in 0..<count { length = (length << 8) | Int(bytes[offset + 2 + i]) }
            return (tag, 2 + count, length)
        }

        let outer = try tlv(0)
        guard outer.tag == 0x30 else { throw ClientCertificateError.keyImport(-50) }
        var offset = outer.header
        let version = try tlv(offset); offset += version.header + version.length
        let algorithm = try tlv(offset); offset += algorithm.header + algorithm.length
        let octet = try tlv(offset)
        guard octet.tag == 0x04, offset + octet.header + octet.length <= bytes.count else {
            throw ClientCertificateError.keyImport(-50)
        }
        return Data(bytes[offset + octet.header ..< offset + octet.header + octet.length])
    }

    /// 保存前只做格式校验（不写钥匙串），出错时能在表单里立刻显示。
    public static func validate(_ bundle: ClientCertificateBundle) throws {
        let certDER = try der(from: bundle.clientCertPEM, name: "client.pem")
        let keyDER = try der(from: bundle.clientKeyPEM, name: "client-key.pem", label: "PRIVATE KEY")
        let caDER = try der(from: bundle.caPEM, name: "ca.pem")
        _ = try extractSEC1(from: keyDER)
        #if canImport(Security)
        guard SecCertificateCreateWithData(nil, certDER as CFData) != nil else {
            throw ClientCertificateError.invalidPEM("client.pem")
        }
        guard SecCertificateCreateWithData(nil, caDER as CFData) != nil else {
            throw ClientCertificateError.caInvalid
        }
        #endif
    }
}
