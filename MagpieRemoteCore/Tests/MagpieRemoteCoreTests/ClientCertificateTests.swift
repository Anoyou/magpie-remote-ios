import XCTest
@testable import MagpieRemoteCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class ClientCertificateTests: XCTestCase {
    private func derLength(_ n: Int) -> [UInt8] {
        if n < 128 { return [UInt8(n)] }
        var bytes: [UInt8] = []
        var value = n
        while value > 0 {
            bytes.insert(UInt8(value & 0xff), at: 0)
            value >>= 8
        }
        return [0x80 | UInt8(bytes.count)] + bytes
    }

    /// 模拟 Go 把 P-256 私钥按 PKCS#8 包装：SEQUENCE { INTEGER 0, AlgorithmIdentifier, OCTET STRING sec1 }。
    private func wrapPKCS8(_ sec1: Data) -> Data {
        let version: [UInt8] = [0x02, 0x01, 0x00]
        let algorithm: [UInt8] = [
            0x30, 0x13,
            0x06, 0x07, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01,
            0x06, 0x08, 0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07,
        ]
        let octet: [UInt8] = [0x04] + derLength(sec1.count) + [UInt8](sec1)
        let inner: [UInt8] = version + algorithm + octet
        return Data([0x30] + derLength(inner.count) + inner)
    }

    func testPKCS8ExtractionReturnsInnerSEC1() throws {
        let sec1 = Data([0x30, 0x05, 0x02, 0x01, 0x01, 0x04, 0x00])
        let pkcs8 = wrapPKCS8(sec1)
        XCTAssertEqual(try ClientCertificatePEM.extractSEC1(from: pkcs8), sec1)
    }

    func testPKCS8ExtractionRejectsGarbage() {
        XCTAssertThrowsError(try ClientCertificatePEM.extractSEC1(from: Data([0x01, 0x02])))
    }

    func testPEMDecodingHandlesWhitespace() throws {
        let der = Data([0x30, 0x03, 0x02, 0x01, 0x01])
        let body = der.base64EncodedString(options: [.lineLength64Characters, .endLineWithLineFeed])
        let pem = "-----BEGIN CERTIFICATE-----\n\(body)\n-----END CERTIFICATE-----\n"
        XCTAssertEqual(try ClientCertificatePEM.der(from: pem, name: "ca.pem"), der)
    }

    func testPEMDecodingRejectsWrongLabel() {
        let label = "PRIVATE " + "KEY"
        let pem = "-----BEGIN \(label)-----\nAAAA\n-----END \(label)-----\n"
        XCTAssertThrowsError(try ClientCertificatePEM.der(from: pem, name: "client.pem", label: "CERTIFICATE")) { error in
            XCTAssertEqual(error as? ClientCertificateError, .invalidPEM("client.pem"))
        }
    }

    func testValidateRejectsMalformedBundle() {
        let bundle = ClientCertificateBundle(clientCertPEM: "not a pem", clientKeyPEM: "nope", caPEM: "nope")
        XCTAssertThrowsError(try ClientCertificatePEM.validate(bundle))
    }

    func testInMemoryCertificateStoreRoundTrip() throws {
        let store = InMemoryClientCertificateStore()
        let id = UUID()
        let bundle = ClientCertificateBundle(clientCertPEM: "cert", clientKeyPEM: "key", caPEM: "ca")
        XCTAssertNil(try store.load(for: id))
        try store.save(bundle, for: id)
        XCTAssertEqual(try store.load(for: id), bundle)
        try store.save(nil, for: id)
        XCTAssertNil(try store.load(for: id))
    }

    func testSessionPoolFallsBackToSharedWithoutCertificate() {
        let pool = ClientCertificateSessionPool(store: InMemoryClientCertificateStore())
        XCTAssertTrue(pool.session(for: UUID()) === URLSession.shared)
    }

    func testSessionPoolUsesInjectedStore() throws {
        let store = InMemoryClientCertificateStore()
        let id = UUID()
        // 证书格式不对时也退回 .shared，不崩、不阻塞其它请求。
        try store.save(ClientCertificateBundle(clientCertPEM: "x", clientKeyPEM: "y", caPEM: "z"), for: id)
        let pool = ClientCertificateSessionPool(store: store)
        XCTAssertTrue(pool.session(for: id) === URLSession.shared)
        pool.invalidate(id)
        XCTAssertTrue(pool.session(for: id) === URLSession.shared)
    }
}
