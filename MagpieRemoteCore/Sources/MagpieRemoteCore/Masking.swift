import Foundation

// 脱敏（magpie「隐私遮盖」/ masking）页的数据模型与 Web 接口。
// 契约是 magpie 的管理接口：/api/masking/*、POST /api/settings/redact-actions，
// 以及改脱敏开关时对 /api/settings 的整份回写（见 WebClient.mergingSettings）。
// 和本项目其它模型一样：用 init(json:) 容错读取（缺字段 / null 不是错）。

// MARK: - 概览

/// GET /api/masking/summary?days= ：近 N 天的脱敏概览。
public struct MaskingSummary: Hashable, Sendable {
    /// 按天的统计（最早在前，最后一个是今天）。
    public var days: [MaskingDay]
    /// 经过脱敏器的请求数。
    public var requests: Int
    /// 脱敏（替换成占位符）的总处数。
    public var n: Int
    /// 不同的敏感值个数。
    public var distinct: Int
    /// 明文放行（warn）的次数。
    public var warned: Int?
    /// 被拦截的请求数。
    public var blocked: Int?
    /// 返回 Agent 前还原的处数。
    public var putBack: Int?
    /// 没还原的处数。
    public var notPutBack: Int?
    /// 没读出文字、按原样发送的图片张数。
    public var unread: Int?
    /// 24 小时里每个小时的脱敏次数。
    public var hours: [Int]
    /// 按类型的脱敏次数。
    public var kinds: [MaskingCount]
    /// 按来源的脱敏次数（rule / yours / word / model / known）。
    public var by: [String: Int]
    /// 按 Agent 的脱敏次数。
    public var agents: [MaskingCount]
    /// 按供应商的脱敏次数。
    public var providers: [MaskingCount]
    /// 脱敏最多的高频值（不含原值，只有前缀与长度）。
    public var values: [MaskingSeen]
    /// 每个 Agent 被审查过的轮次与遮掉的次数。
    public var checked: [MaskingChecked]
    /// 统计开始的时间（ISO 8601）。
    public var since: String?

    public init(json: WebJSON) {
        days = (json["days"]?.array ?? []).map(MaskingDay.init(json:))
        requests = json["requests"]?.int ?? 0
        n = json["n"]?.int ?? 0
        distinct = json["distinct"]?.int ?? 0
        warned = json["warned"]?.int
        blocked = json["blocked"]?.int
        putBack = json["putBack"]?.int
        notPutBack = json["notPutBack"]?.int
        unread = json["unread"]?.int
        hours = (json["hours"]?.array ?? []).compactMap(\.int)
        kinds = (json["kinds"]?.array ?? []).map(MaskingCount.init(json:))
        by = (json["by"]?.object ?? [:]).compactMapValues(\.int)
        agents = (json["agents"]?.array ?? []).map(MaskingCount.init(json:))
        providers = (json["providers"]?.array ?? []).map(MaskingCount.init(json:))
        values = (json["values"]?.array ?? []).map(MaskingSeen.init(json:))
        checked = (json["checked"]?.array ?? []).map(MaskingChecked.init(json:))
        since = json["since"]?.string
    }
}

/// 一天（day 是 yyyy-MM-dd）。
public struct MaskingDay: Hashable, Identifiable, Sendable {
    public var day: String
    public var requests: Int
    public var n: Int
    public var distinct: Int

    public var id: String { day }

    public init(json: WebJSON) {
        day = json["day"]?.string ?? ""
        requests = json["requests"]?.int ?? 0
        n = json["n"]?.int ?? 0
        distinct = json["distinct"]?.int ?? 0
    }
}

/// 一个名字 + 次数（类型、Agent、供应商）。
public struct MaskingCount: Hashable, Identifiable, Sendable {
    public var name: String
    public var n: Int
    public var distinct: Int?

    public var id: String { name }

    public init(name: String, n: Int, distinct: Int? = nil) {
        self.name = name
        self.n = n
        self.distinct = distinct
    }

    public init(json: WebJSON) {
        name = json["name"]?.string ?? ""
        n = json["n"]?.int ?? 0
        distinct = json["distinct"]?.int
    }
}

/// 一个 Agent 被脱敏器审查过的轮次（checked）。
public struct MaskingChecked: Hashable, Identifiable, Sendable {
    public var name: String
    public var looked: Int
    public var masked: Int
    /// 整段被遮掉的次数。
    public var whole: Int?
    /// 按自定义规则遮掉的次数。
    public var rules: Int?

    public var id: String { name }

    public init(json: WebJSON) {
        name = json["name"]?.string ?? ""
        looked = json["looked"]?.int ?? 0
        masked = json["masked"]?.int ?? 0
        whole = json["whole"]?.int
        rules = json["rules"]?.int
    }
}

/// 高频脱敏值：只有占位符、类型与形态（前缀 + 长度），永远不含原值。
public struct MaskingSeen: Hashable, Identifiable, Sendable {
    /// 占位符（详情里按它查原值）。
    public var p: String
    /// 类型（API_KEY、EMAIL 等）。
    public var kind: String
    /// 谁的判断：rule / yours / word / model / known。
    public var by: String
    /// 原值的前缀（可以显示的几字符）。
    public var head: String?
    /// 原值的长度。
    public var len: Int
    /// 脱敏次数。
    public var n: Int
    /// 出现在多少个请求里。
    public var requests: Int
    /// 最后一次出现的时间（ISO 8601）。
    public var last: String?

    public var id: String { p }

    public init(json: WebJSON) {
        p = json["p"]?.string ?? ""
        kind = json["kind"]?.string ?? ""
        by = json["by"]?.string ?? ""
        head = json["head"]?.string
        len = json["len"]?.int ?? 0
        n = json["n"]?.int ?? 0
        requests = json["requests"]?.int ?? 0
        last = json["last"]?.string
    }
}

// MARK: - 记录

/// GET /api/masking/records 的查询条件（before 翻页，其余是筛选）。
public struct MaskingRecordsQuery: Hashable, Sendable {
    public var limit: Int
    /// 只要比这条记录更早的（用列表里最后一条的 key）。
    public var before: String?
    /// 类型（逗号分隔可以同时筛几种）。
    public var kind: String?
    /// 来源（rule / yours / word / model / known）。
    public var by: String?
    public var agent: String?
    public var provider: String?
    /// 关键字（搜索脱敏过的词或占位符）。
    public var q: String?
    /// 只看被拦截的。
    public var blocked: Bool

    public init(limit: Int = 40, before: String? = nil, kind: String? = nil, by: String? = nil,
                agent: String? = nil, provider: String? = nil, q: String? = nil, blocked: Bool = false) {
        self.limit = limit
        self.before = before
        self.kind = kind
        self.by = by
        self.agent = agent
        self.provider = provider
        self.q = q
        self.blocked = blocked
    }

    public var queryItems: [URLQueryItem] {
        var items = [URLQueryItem(name: "limit", value: String(limit))]
        if let before, !before.isEmpty { items.append(URLQueryItem(name: "before", value: before)) }
        if let kind = kind?.trimmingCharacters(in: .whitespacesAndNewlines), !kind.isEmpty {
            items.append(URLQueryItem(name: "kind", value: kind))
        }
        if let by = by?.trimmingCharacters(in: .whitespacesAndNewlines), !by.isEmpty {
            items.append(URLQueryItem(name: "by", value: by))
        }
        if let agent, !agent.isEmpty { items.append(URLQueryItem(name: "agent", value: agent)) }
        if let provider, !provider.isEmpty { items.append(URLQueryItem(name: "provider", value: provider)) }
        let trimmed = q?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty { items.append(URLQueryItem(name: "q", value: trimmed)) }
        if blocked { items.append(URLQueryItem(name: "blocked", value: "1")) }
        return items
    }
}

/// GET /api/masking/records 的响应。
public struct MaskingRecords: Hashable, Sendable {
    /// 最新的在前。
    public var records: [MaskingRecord]
    /// 还有更早的记录。
    public var more: Bool
    /// 搜索时有记录因为主机重启丢了正文，只能按占位符匹配。
    public var unknown: Bool

    public init(json: WebJSON) {
        records = (json["records"]?.array ?? []).map(MaskingRecord.init(json:))
        more = json["more"]?.bool ?? false
        unknown = json["unknown"]?.bool ?? false
    }
}

/// 一条脱敏记录（一次请求的脱敏结果）。
public struct MaskingRecord: Hashable, Identifiable, Sendable {
    public var key: String
    /// 时间（ISO 8601）。
    public var t: String?
    public var route: Int?
    /// 请求的类型（chat / search / image …）。
    public var what: String?
    public var agent: String?
    public var session: String?
    public var provider: String?
    public var model: String?
    /// 这次请求里脱敏的处数。
    public var n: Int
    public var values: [MaskingValue]
    /// 搜索命中的占位符。
    public var hits: [String]
    /// 被拦截（没有发往厂商）。
    public var blocked: Bool
    /// 脱敏耗时（微秒）。
    public var took: Int?
    /// 替换过占位符的请求正文片段（key = JSON 路径）。
    public var snips: [String: String]
    /// 返回给 Agent 前还原了几处（key = 占位符）。
    public var back: [String: Int]
    /// 正文是否因主机重启 / 释放内存而被清除。
    public var restarted: Bool?
    /// 本条记录里包含几张没读出文字的图片。
    public var unread: Int?

    public var id: String { key }
    public var isBlocked: Bool { blocked }
    /// 返回前还原的总处数。
    public var totalRestored: Int { back.values.reduce(0, +) }
    /// 被设为「拦截」的类型（去重排序）。
    public var blockedKinds: [String] {
        Array(Set(values.filter { $0.action == "block" }.map(\.k))).sorted()
    }

    public init(json: WebJSON) {
        key = json["key"]?.string ?? ""
        t = json["t"]?.string
        route = json["route"]?.int
        what = json["what"]?.string
        agent = json["agent"]?.string
        session = json["session"]?.string
        provider = json["provider"]?.string
        model = json["model"]?.string
        n = json["n"]?.int ?? 0
        values = (json["values"]?.array ?? []).map(MaskingValue.init(json:))
        hits = json["hits"]?.strings ?? []
        blocked = json["blocked"]?.bool ?? false
        took = json["took"]?.int
        snips = (json["snips"]?.object ?? [:]).compactMapValues(\.string)
        back = (json["back"]?.object ?? [:]).compactMapValues(\.int)
        restarted = json["restarted"]?.bool
        unread = json["unread"]?.int
    }
}

/// 一条记录里被脱敏的一个值。
public struct MaskingValue: Hashable, Identifiable, Sendable {
    /// 占位符。
    public var p: String
    /// 类型（API_KEY、PRIVATE_KEY …）。
    public var k: String
    /// 谁判断的：rule / yours / word / model / known。
    public var b: String
    /// 原值的前缀。
    public var h: String?
    /// 原值的长度。
    public var l: Int
    /// 在这一条请求里出现几次。
    public var n: Int
    /// 动作：mask（默认）/ warn（明文放行并记录）/ block（拦截请求）。
    public var a: String
    /// 是不是主机上已经认识的密钥。
    public var known: Bool
    /// 这个值是不是从图片文字里识别的。
    public var img: Bool

    public var id: String { p }
    public var action: String { a }

    public init(json: WebJSON) {
        p = json["p"]?.string ?? ""
        k = json["k"]?.string ?? ""
        b = json["b"]?.string ?? ""
        h = json["h"]?.string
        l = json["l"]?.int ?? 0
        n = max(1, json["n"]?.int ?? 1)
        a = json["a"]?.string ?? ""
        known = json["known"]?.bool ?? false
        img = json["img"]?.bool ?? false
    }
}

// MARK: - 沙盒预览与词表导出

/// POST /api/masking/preview 的响应：沙盒里脱敏后的文本与命中的项。
public struct MaskingPreview: Hashable, Sendable {
    /// 脱敏之后（要发给厂商）的文本。
    public var text: String
    public var hits: [MaskingHit]
    /// 脱敏总开关是关着的（没有替换）。
    public var off: Bool

    public init(json: WebJSON) {
        text = json["text"]?.string ?? ""
        hits = (json["hits"]?.array ?? []).map(MaskingHit.init(json:))
        off = json["off"]?.bool ?? false
    }
}

/// 预览里命中的一项。
public struct MaskingHit: Hashable, Identifiable, Sendable {
    public var kind: String
    public var by: String
    public var action: String?
    public var placeholder: String
    public var head: String?
    public var len: Int

    public var id: String { placeholder + "|" + kind }

    public init(json: WebJSON) {
        kind = json["kind"]?.string ?? ""
        by = json["by"]?.string ?? ""
        action = json["action"]?.string
        placeholder = json["placeholder"]?.string ?? ""
        head = json["head"]?.string
        len = json["len"]?.int ?? 0
    }
}

/// POST /api/masking/words/export 的响应：主机上导出的文件位置与词数。
public struct MaskingWordsExport: Hashable, Sendable {
    public var path: String?
    public var n: Int?

    public init(json: WebJSON) {
        path = json["path"]?.string
        n = json["n"]?.int
    }
}

// MARK: - WebClient

extension WebClient {
    /// GET /api/masking/summary?days= ：近 N 天的脱敏概览。
    public func maskingSummary(days: Int = 7) async throws -> MaskingSummary {
        MaskingSummary(json: try await get("/api/masking/summary",
                                           query: [URLQueryItem(name: "days", value: String(days))]))
    }

    /// GET /api/masking/records ：脱敏记录（最新在前，before 翻页）。
    public func maskingRecords(_ query: MaskingRecordsQuery = MaskingRecordsQuery()) async throws -> MaskingRecords {
        MaskingRecords(json: try await get("/api/masking/records", query: query.queryItems))
    }

    /// POST /api/masking/preview ：沙盒预览（不写记录）。
    public func maskingPreview(text: String) async throws -> MaskingPreview {
        MaskingPreview(json: try await post("/api/masking/preview", ["text": .string(text)]))
    }

    /// POST /api/masking/clear ：清空全部记录（脱敏规则不变）。
    public func maskingClear() async throws {
        _ = try await send(makeRequest("/api/masking/clear", method: "POST"))
    }

    /// GET /api/masking/sent?key= ：厂商实际收到的正文（占位符）。
    public func maskingSent(key: String) async throws -> String {
        try await get("/api/masking/sent", query: [URLQueryItem(name: "key", value: key)])["body"]?.string ?? ""
    }

    /// GET /api/masking/record?key= ：单条记录。
    public func maskingRecord(key: String) async throws -> MaskingRecord {
        MaskingRecord(json: try await get("/api/masking/record", query: [URLQueryItem(name: "key", value: key)]))
    }

    /// GET /api/masking/value?p= ：某个占位符对应的原值。
    public func maskingValue(placeholder: String) async throws -> String? {
        try await get("/api/masking/value", query: [URLQueryItem(name: "p", value: placeholder)])["value"]?.string
    }

    /// POST /api/masking/values ：一次取多个占位符的原值。
    public func maskingValues(_ placeholders: [String]) async throws -> [String: String] {
        let json = try await post("/api/masking/values", ["ps": .strings(placeholders)])
        return (json["values"]?.object ?? [:]).compactMapValues(\.string)
    }

    /// POST /api/masking/allow ：把这个值加进「永不脱敏」。
    public func maskingAllow(placeholder: String) async throws {
        _ = try await post("/api/masking/allow", ["p": .string(placeholder)])
    }

    /// POST /api/masking/import ：导入另一台机器导出的脱敏设置。
    public func maskingImport(text: String) async throws -> WebSettings {
        WebSettings(json: try await post("/api/masking/import", ["text": .string(text)]))
    }

    /// POST /api/masking/words/export ：把词表（words）或白名单（allow）导出到主机的 Downloads。
    public func maskingExportWords(list: String) async throws -> MaskingWordsExport {
        MaskingWordsExport(json: try await post("/api/masking/words/export", ["list": .string(list)]))
    }

    /// POST /api/settings/redact-actions ：按类型设动作（mask / warn / block）。
    public func maskingActions(_ actions: [String: String]) async throws -> WebSettings {
        let body: WebJSON = ["actions": .object(actions.mapValues(WebJSON.string))]
        return WebSettings(json: try await post("/api/settings/redact-actions", body))
    }

    /// POST /api/settings 是整份替换：省略的字段会被主机当成零值。
    /// 所以先读整份 /api/settings，去掉只读的计算结果（proxies、gpu，形状和写入时不同），
    /// 改上要改的几项，再整份写回。
    public func mergingSettings(_ edits: [String: WebJSON]) async throws -> WebSettings {
        let base = try await get("/api/settings").removing(["proxies", "gpu"])
        guard case .object(var object) = base else { throw MagpieError.decoding("设置不是 JSON 对象") }
        for (key, value) in edits { object[key] = value }
        return WebSettings(json: try await post("/api/settings", .object(object)))
    }

    /// 开 / 关脱敏总开关。给了 personal 就一起改（关总开关时按网页端的做法把「个人信息」也关掉）。
    public func setRedact(_ on: Bool, personal: Bool? = nil) async throws -> WebSettings {
        var edits: [String: WebJSON] = ["redact": .bool(on)]
        if let personal { edits["redactPersonal"] = .bool(personal) }
        return try await mergingSettings(edits)
    }
}
