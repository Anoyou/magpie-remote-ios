import Foundation
import MagpieRemoteCore

/// 「脱敏」页访问主机的方式：真实实现走 Web 管理接口（3430），fixture 实现只返回示例数据。
protocol MaskingServing: Sendable {
    func summary(days: Int) async throws -> MaskingSummary
    func records(_ query: MaskingRecordsQuery) async throws -> MaskingRecords
    func preview(text: String) async throws -> MaskingPreview
    func clear() async throws
    func sent(key: String) async throws -> String
    func record(key: String) async throws -> MaskingRecord
    func value(placeholder: String) async throws -> String?
    func values(_ placeholders: [String]) async throws -> [String: String]
    func allow(placeholder: String) async throws
    func exportWords(list: String) async throws -> MaskingWordsExport
    func setRedact(_ on: Bool, personal: Bool?) async throws -> WebSettings
    func setActions(_ actions: [String: String]) async throws -> WebSettings
}

enum MaskingServices {
    /// 跟「管理」页用同一台主机、同一把 Web 密钥。
    static func make(from service: (any ManageServing)?) -> (any MaskingServing)? {
        if let live = service as? LiveManageService {
            return LiveMaskingService(web: WebClient(baseURL: live.web.baseURL, key: live.web.key,
                                                              session: live.web.session, timeout: 60))
        }
        if service is FixtureManageService { return FixtureMaskingService.shared }
        return nil
    }
}

struct LiveMaskingService: MaskingServing {
    let web: WebClient

    func summary(days: Int) async throws -> MaskingSummary { try await web.maskingSummary(days: days) }
    func records(_ query: MaskingRecordsQuery) async throws -> MaskingRecords { try await web.maskingRecords(query) }
    func preview(text: String) async throws -> MaskingPreview { try await web.maskingPreview(text: text) }
    func clear() async throws { try await web.maskingClear() }
    func sent(key: String) async throws -> String { try await web.maskingSent(key: key) }
    func record(key: String) async throws -> MaskingRecord { try await web.maskingRecord(key: key) }
    func value(placeholder: String) async throws -> String? { try await web.maskingValue(placeholder: placeholder) }
    func values(_ placeholders: [String]) async throws -> [String: String] { try await web.maskingValues(placeholders) }
    func allow(placeholder: String) async throws { try await web.maskingAllow(placeholder: placeholder) }
    func exportWords(list: String) async throws -> MaskingWordsExport { try await web.maskingExportWords(list: list) }
    func setRedact(_ on: Bool, personal: Bool?) async throws -> WebSettings { try await web.setRedact(on, personal: personal) }
    func setActions(_ actions: [String: String]) async throws -> WebSettings { try await web.maskingActions(actions) }
}

/// fixture 模式：示例数据，不访问网络。
struct FixtureMaskingService: MaskingServing {
    static let shared = FixtureMaskingService()

    private static let recordJSON: [WebJSON] = [
        ["key": "1766300000123-7", "t": "2026-12-21T09:12:44Z", "route": 12, "what": "chat",
         "agent": "claude", "session": "2f7a1c", "provider": "relay-one", "model": "claude-sonnet-4-6", "n": 3,
         "values": [
            ["p": "<api_key:1>", "k": "API_KEY", "b": "rule", "h": "sk-a", "l": 51, "n": 2, "a": "mask", "known": true],
            ["p": "<email:2>", "k": "EMAIL", "b": "yours", "h": "an", "l": 21, "n": 1, "a": "mask", "img": true],
         ],
         "hits": ["<email:2>"], "blocked": false, "took": 812,
         "snips": ["/messages/0/content": "我的密钥是 <api_key:1>"],
         "back": ["<api_key:1>": 2], "restarted": false, "unread": 1],
        ["key": "1766290000456-1", "t": "2026-12-21T08:55:02Z", "n": 1, "blocked": true,
         "agent": "codex", "provider": "deepseek", "model": "deepseek-chat", "what": "chat",
         "values": [["p": "<email:3>", "k": "EMAIL", "b": "yours", "h": "bo", "l": 19, "n": 1, "a": "block"]],
         "hits": [], "back": [:], "snips": [:]],
    ]

    private static let summaryJSON: WebJSON = [
        "days": [
            ["day": "2026-12-19", "requests": 12, "n": 20, "distinct": 5],
            ["day": "2026-12-20", "requests": 9, "n": 14, "distinct": 4],
            ["day": "2026-12-21", "requests": 21, "n": 37, "distinct": 9],
        ],
        "requests": 42, "n": 71, "distinct": 11, "warned": 2, "blocked": 1,
        "putBack": 68, "notPutBack": 3, "unread": 4,
        "hours": [0, 0, 1, 2, 0, 0, 5, 12, 9, 3, 0, 0, 0, 0, 2, 7, 11, 8, 4, 1, 0, 0, 0, 6],
        "kinds": [["name": "API_KEY", "n": 40, "distinct": 6], ["name": "EMAIL", "n": 31, "distinct": 5]],
        "by": ["rule": 52, "yours": 4, "word": 3, "model": 9, "known": 3],
        "agents": [["name": "claude", "n": 48], ["name": "codex", "n": 23]],
        "providers": [["name": "deepseek", "n": 44], ["name": "relay-one", "n": 27]],
        "values": [
            ["p": "<api_key:1>", "kind": "API_KEY", "by": "rule", "head": "sk-a", "len": 51, "n": 18, "requests": 7, "last": "2026-12-21T09:12:44Z"],
            ["p": "<email:2>", "kind": "EMAIL", "by": "rule", "head": "an", "len": 21, "n": 12, "requests": 5, "last": "2026-12-20T22:01:03Z"],
        ],
        "checked": [["name": "claude", "looked": 30, "masked": 48, "whole": 1, "rules": 7], ["name": "codex", "looked": 12, "masked": 23]],
        "since": "2026-12-01T00:00:00Z",
    ]

    private func pause() async throws { try await Task.sleep(for: .milliseconds(60)) }

    func summary(days: Int) async throws -> MaskingSummary {
        try await pause()
        return MaskingSummary(json: Self.summaryJSON)
    }

    func records(_ query: MaskingRecordsQuery) async throws -> MaskingRecords {
        try await pause()
        return MaskingRecords(json: ["records": .array(Self.recordJSON), "more": false, "unknown": false])
    }

    func preview(text: String) async throws -> MaskingPreview {
        try await pause()
        return MaskingPreview(json: ["text": .string("（示例）" + text + " → <api_key:1>"),
                                     "hits": [["kind": .string("API_KEY"), "by": .string("rule"),
                                               "placeholder": .string("<api_key:1>"), "head": .string("sk-"),
                                               "len": .int(51)]]])
    }

    func clear() async throws { try await pause() }
    func sent(key: String) async throws -> String { "（示例）厂商收到的正文只有占位符 <api_key:1>。" }
    func record(key: String) async throws -> MaskingRecord {
        let list = Self.recordJSON.map(MaskingRecord.init(json:))
        return list.first { $0.key == key } ?? list[0]
    }
    func value(placeholder: String) async throws -> String? { "（示例原值）" + placeholder }
    func values(_ placeholders: [String]) async throws -> [String: String] {
        Dictionary(uniqueKeysWithValues: placeholders.map { ($0, "（示例原值）" + $0) })
    }
    func allow(placeholder: String) async throws { try await pause() }
    func exportWords(list: String) async throws -> MaskingWordsExport {
        MaskingWordsExport(json: ["path": .string("~/Downloads/masking-\(list).txt"), "n": .int(2)])
    }
    func setRedact(_ on: Bool, personal: Bool?) async throws -> WebSettings {
        WebSettings(json: ["version": "0.0.0-fixture", "lan": true, "redact": .bool(on),
                           "redactPersonal": .bool(personal ?? false)])
    }
    func setActions(_ actions: [String: String]) async throws -> WebSettings {
        WebSettings(json: ["version": "0.0.0-fixture", "lan": true,
                           "redactActions": .object(actions.mapValues(WebJSON.string))])
    }
}
