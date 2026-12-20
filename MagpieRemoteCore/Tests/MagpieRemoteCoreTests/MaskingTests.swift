import XCTest
@testable import MagpieRemoteCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

final class MaskingModelTests: XCTestCase {
    func testDecodesSummaryFixture() throws {
        let summary = MaskingSummary(json: try WebFixture.json("masking-summary.json"))
        XCTAssertEqual(summary.requests, 42)
        XCTAssertEqual(summary.n, 71)
        XCTAssertEqual(summary.distinct, 11)
        XCTAssertEqual(summary.blocked, 1)
        XCTAssertEqual(summary.warned, 2)
        XCTAssertEqual(summary.days.map(\.day), ["2026-12-19", "2026-12-20", "2026-12-21"])
        XCTAssertEqual(summary.kinds.first?.name, "API_KEY")
        XCTAssertEqual(summary.kinds.first?.n, 40)
        XCTAssertEqual(summary.by["rule"], 52)
        XCTAssertEqual(summary.agents.map(\.name), ["claude", "codex"])
        XCTAssertEqual(summary.values.first?.p, "<api_key:1>")
        XCTAssertEqual(summary.checked.first?.looked, 30)
        XCTAssertEqual(summary.hours.count, 24)
    }

    func testDecodesRecordsFixture() throws {
        let page = MaskingRecords(json: try WebFixture.json("masking-records.json"))
        XCTAssertEqual(page.records.count, 2)
        XCTAssertTrue(page.more)
        XCTAssertTrue(page.unknown)
        let first = try XCTUnwrap(page.records.first)
        XCTAssertEqual(first.key, "1766300000123-7")
        XCTAssertEqual(first.agent, "claude")
        XCTAssertEqual(first.values.first?.k, "API_KEY")
        XCTAssertEqual(first.values.first?.action, "mask")
        XCTAssertEqual(first.back["<api_key:1>"], 2)
        XCTAssertEqual(first.totalRestored, 2)
        XCTAssertEqual(first.unread, 1)
        XCTAssertTrue(page.records.last?.isBlocked ?? false)
    }

    func testRecordsQueryItems() {
        let query = MaskingRecordsQuery(limit: 40, before: "k0", kind: "API_KEY,EMAIL", by: "rule",
                                        agent: "claude", provider: "relay-one", q: " sk ", blocked: true)
        var items: [String: String] = [:]
        for item in query.queryItems { items[item.name] = item.value ?? "" }
        XCTAssertEqual(items["limit"], "40")
        XCTAssertEqual(items["before"], "k0")
        XCTAssertEqual(items["kind"], "API_KEY,EMAIL")
        XCTAssertEqual(items["by"], "rule")
        XCTAssertEqual(items["agent"], "claude")
        XCTAssertEqual(items["provider"], "relay-one")
        XCTAssertEqual(items["q"], "sk")
        XCTAssertEqual(items["blocked"], "1")
        XCTAssertNil(MaskingRecordsQuery().queryItems.first { $0.name == "blocked" })
    }

    func testPreviewDecode() {
        let json: WebJSON = ["text": "我的 <api_key:1>",
                             "hits": [["kind": "API_KEY", "by": "rule", "placeholder": "<api_key:1>", "head": "sk-", "len": 51]],
                             "off": false]
        let preview = MaskingPreview(json: json)
        XCTAssertEqual(preview.hits.first?.kind, "API_KEY")
        XCTAssertEqual(preview.hits.first?.placeholder, "<api_key:1>")
        XCTAssertFalse(preview.off)
    }
}

final class MaskingClientTests: XCTestCase {
    private var session: URLSession!
    private let base = URL(string: "http://100.64.0.1:3430")!

    override func setUp() {
        super.setUp()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: configuration)
        StubURLProtocol.handler = nil
        StubURLProtocol.lastRequest = nil
    }

    private var client: WebClient { WebClient(baseURL: base, key: "test-web-key-xyz", session: session) }

    private static func bodyData(of request: URLRequest) -> Data? {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var collected = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let read = stream.read(&buffer, maxLength: buffer.count)
            if read <= 0 { break }
            collected.append(buffer, count: read)
        }
        return collected
    }

    func testSummaryAndRecordsRequests() async throws {
        StubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/masking/summary")
            return (200, ["Content-Type": "application/json"], try WebFixture.data("masking-summary.json"))
        }
        _ = try await client.maskingSummary(days: 30)
        XCTAssertEqual(StubURLProtocol.lastRequest?.url?.absoluteString,
                       "http://100.64.0.1:3430/api/masking/summary?days=30")

        StubURLProtocol.handler = { request in
            XCTAssertEqual(request.url?.path, "/api/masking/records")
            return (200, ["Content-Type": "application/json"], try WebFixture.data("masking-records.json"))
        }
        let page = try await client.maskingRecords(MaskingRecordsQuery(limit: 20, before: "k9", kind: "EMAIL"))
        XCTAssertEqual(page.records.count, 2)
        let url = try XCTUnwrap(StubURLProtocol.lastRequest?.url?.absoluteString)
        XCTAssertTrue(url.contains("/api/masking/records?"))
        XCTAssertTrue(url.contains("limit=20"))
        XCTAssertTrue(url.contains("before=k9"))
        XCTAssertTrue(url.contains("kind=EMAIL"))
    }

    func testPreviewAndClearSendPost() async throws {
        StubURLProtocol.handler = { _ in
            (200, ["Content-Type": "application/json"], Data(#"{"text":"hi <api_key:1>","hits":[]}"#.utf8))
        }
        let preview = try await client.maskingPreview(text: "hello secret")
        XCTAssertEqual(preview.text, "hi <api_key:1>")
        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.path, "/api/masking/preview")
        let body = try XCTUnwrap(Self.bodyData(of: request))
        XCTAssertEqual(String(decoding: body, as: UTF8.self), #"{"text":"hello secret"}"#)

        StubURLProtocol.handler = { _ in (204, [:], Data()) }
        try await client.maskingClear()
        XCTAssertEqual(StubURLProtocol.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(StubURLProtocol.lastRequest?.url?.path, "/api/masking/clear")
    }

    func testRedactActionsPostsMap() async throws {
        StubURLProtocol.handler = { _ in (200, ["Content-Type": "application/json"], Data("{}".utf8)) }
        _ = try await client.maskingActions(["API_KEY": "mask", "EMAIL": "warn"])
        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.url?.path, "/api/settings/redact-actions")
        let body = try XCTUnwrap(Self.bodyData(of: request))
        let json = try WebJSON.decode(body)
        XCTAssertEqual(json["actions"]?["API_KEY"]?.string, "mask")
        XCTAssertEqual(json["actions"]?["EMAIL"]?.string, "warn")
    }

    func testSetRedactMergesFullSettings() async throws {
        let settings: WebJSON = ["lan": true, "version": "0.1.6760", "redact": false,
                                 "proxies": [["name": "x"]], "gpu": ["on": true],
                                 "agentOrder": ["claude", "codex"]]
        StubURLProtocol.handler = { request in
            if request.httpMethod == "GET" {
                return (200, ["Content-Type": "application/json"], try settings.encoded())
            }
            XCTAssertEqual(request.url?.path, "/api/settings")
            let data = try XCTUnwrap(Self.bodyData(of: request))
            let body = try WebJSON.decode(data)
            XCTAssertNil(body["proxies"])
            XCTAssertNil(body["gpu"])
            XCTAssertEqual(body["lan"]?.bool, true)
            XCTAssertEqual(body["redact"]?.bool, true)
            XCTAssertEqual(body["redactPersonal"]?.bool, false)
            XCTAssertEqual(body["agentOrder"]?.strings, ["claude", "codex"])
            return (200, ["Content-Type": "application/json"], data)
        }
        let updated = try await client.setRedact(true, personal: false)
        XCTAssertTrue(updated.redact)
        XCTAssertFalse(updated.redactPersonal)
    }
}
