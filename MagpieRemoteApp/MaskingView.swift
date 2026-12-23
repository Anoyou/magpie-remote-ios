import SwiftUI
import MagpieRemoteCore

/// 脱敏的类型 / 来源 / 动作的中文名。
enum MaskingText {
    static func kind(_ name: String) -> String {
        let up = name.uppercased()
        if up == "API_KEY" { return "API Key" }
        if up == "PRIVATE_KEY" { return "私钥" }
        if up == "PASSWORD" { return "密码" }
        if up == "TOKEN" { return "Token" }
        if up == "EMAIL" { return "邮箱" }
        if up == "PHONE" { return "电话" }
        if up == "SECRET" { return "机密" }
        return name.replacingOccurrences(of: "_", with: " ").capitalized
    }

    static func by(_ value: String) -> String {
        let names = ["rule": "内置规则", "yours": "自定义规则", "word": "词表", "model": "本地模型", "known": "已知密钥"]
        return names[value] ?? value
    }

    static func action(_ value: String) -> String {
        let names = ["mask": "脱敏", "warn": "明文放行", "block": "拦截"]
        return names[value] ?? "脱敏"
    }
}

/// 记录筛选的类型。
enum MaskingFacet: String, CaseIterable, Identifiable {
    case all, secret, rule, model, blocked

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "全部"
        case .secret: return "机密"
        case .rule: return "内置规则"
        case .model: return "本地模型"
        case .blocked: return "已拦截"
        }
    }

    var kindValue: String? {
        self == .secret ? "API_KEY,PRIVATE_KEY,TOKEN,PASSWORD,SECRET" : nil
    }

    var byValue: String? {
        if self == .rule { return "rule" }
        if self == .model { return "model" }
        return nil
    }
}

/// 「脱敏」页：概览、记录、规则与沙盒预览。
struct MaskingView: View {
    let store: ManageStore
    let service: any MaskingServing

    @State private var days = 7
    @State private var summary: MaskingSummary?
    @State private var records: [MaskingRecord] = []
    @State private var hasMore = false
    @State private var loading = false
    @State private var loadingMore = false
    @State private var errorText: String?
    @State private var facet: MaskingFacet = .all
    @State private var searchText = ""
    @State private var queryText = ""
    @State private var previewInput = ""
    @State private var preview: MaskingPreview?
    @State private var previewing = false
    @State private var previewError: String?
    @State private var busy = false
    @State private var confirmClear = false
    @State private var exportNote: String?

    private var taskKey: String { "\(days)|\(facet.rawValue)|\(queryText)" }

    var body: some View {
        List {
            PageTopStripSection()
            overviewSection
            toggleSection
            filterSection
            recordsSection
            previewSection
            actionsSection
            dangerSection
        }
        .cardSpacing()
        .pageHeader(AppPage.masking.title)
        .refreshable { await load() }
        .task(id: taskKey) { await load() }
        .confirmationDialog("清空全部脱敏记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清空记录", role: .destructive) { Task { await clearRecords() } }
        } message: {
            Text("只清除脱敏记录，脱敏规则、词表和设置不变。")
        }
        .manageAlerts(store: store, id: "masking")
    }

    private var overviewSection: some View {
        Section {
            Picker("时间范围", selection: $days) {
                Text("7 天").tag(7)
                Text("30 天").tag(30)
            }
            .pickerStyle(.segmented)
            if let s = summary {
                LabeledContent("经过脱敏的请求", value: "\(s.requests)")
                LabeledContent("脱敏处数", value: "\(s.n)")
                LabeledContent("不同的值", value: "\(s.distinct)")
                if let blocked = s.blocked, blocked > 0 { LabeledContent("被拦截", value: "\(blocked)") }
                if let warned = s.warned, warned > 0 { LabeledContent("明文放行", value: "\(warned)") }
                ForEach(Array(s.kinds.prefix(6))) { item in
                    LabeledContent(MaskingText.kind(item.name), value: "\(item.n)")
                }
            } else if loading {
                ProgressView("正在读取…")
            }
        } header: {
            Text("概览")
        }
    }

    private var toggleSection: some View {
        Section {
            Toggle("脱敏总开关", isOn: Binding(get: { store.settings?.redact ?? false }, set: { on in
                Task { await setRedact(on) }
            }))
            .disabled(busy)
            .accessibilityIdentifier("masking.toggle")
            if store.settings?.redactPersonal == true {
                LabeledContent("个人信息（PII）", value: "已开启")
            }
        } header: {
            Text("开关")
        } footer: {
            Text("关闭后密钥、个人信息和词表里的词会原样发给厂商。")
        }
    }

    private var filterSection: some View {
        Section {
            Picker("筛选", selection: $facet) {
                ForEach(MaskingFacet.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            HStack {
                TextField("搜索占位符或类型", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { queryText = searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
                Button("搜索") { queryText = searchText.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .buttonStyle(.borderless)
            }
            if !queryText.isEmpty {
                Button("清除搜索") { searchText = ""; queryText = "" }
            }
        } header: {
            Text("筛选")
        }
    }

    private var recordsSection: some View {
        Section {
            if records.isEmpty {
                Text(loading ? "正在读取…" : "没有符合条件的脱敏记录。").foregroundStyle(.secondary)
            }
            ForEach(records) { record in
                NavigationLink {
                    MaskingRecordDetailView(service: service, store: store, record: record) {
                        Task { await load() }
                    }
                } label: {
                    MaskingRecordRow(record: record)
                }
            }
            if hasMore {
                Button {
                    Task { await loadMore() }
                } label: {
                    HStack {
                        Text("加载更多")
                        if loadingMore { Spacer(); ProgressView() }
                    }
                }
                .disabled(loadingMore)
            }
            if let errorText {
                Text(errorText).foregroundStyle(.red).font(.footnote)
            }
        } header: {
            Text("脱敏记录")
        } footer: {
            Text("每一条是一次请求的脱敏结果；点进去看厂商收到的正文与每个值的原值。")
        }
    }

    private var previewSection: some View {
        Section {
            TextField("粘贴要检查的文本", text: $previewInput, axis: .vertical)
                .lineLimit(1...4)
            Button("沙盒预览") { Task { await runPreview() } }
                .disabled(previewing || previewInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let preview {
                VStack(alignment: .leading, spacing: 4) {
                    Text("脱敏后").font(.caption).foregroundStyle(.secondary)
                    Text(preview.text).textSelection(.enabled)
                    if preview.off {
                        Text("脱敏总开关是关着的，没有替换。").font(.footnote).foregroundStyle(.orange)
                    }
                    if !preview.hits.isEmpty {
                        Text("命中 \(preview.hits.count) 处：" + preview.hits.map { "\(MaskingText.kind($0.kind)) → \($0.placeholder)" }.joined(separator: "、"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            if let previewError {
                Text(previewError).foregroundStyle(.red).font(.footnote)
            }
        } header: {
            Text("沙盒预览")
        } footer: {
            Text("在主机上试一遍，不会发请求，也不写记录。")
        }
    }

    private var sortedActions: [(key: String, value: String)] {
        (store.settings?.redactActions ?? [:]).sorted { $0.key < $1.key }.map { (key: $0.key, value: $0.value) }
    }

    private var actionsSection: some View {
        Section {
            if sortedActions.isEmpty {
                Text("主机还没有单独设置过类型动作（默认全部脱敏）。").font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(sortedActions, id: \.key) { item in
                Picker(MaskingText.kind(item.key), selection: Binding(get: { item.value }, set: { next in
                    Task { await setAction(kind: item.key, action: next) }
                })) {
                    Text("脱敏").tag("mask")
                    Text("明文放行").tag("warn")
                    Text("拦截").tag("block")
                }
                .disabled(busy)
            }
            Button("导出词表") { Task { await exportWords("words") } }
            Button("导出白名单") { Task { await exportWords("allow") } }
            if let exportNote {
                Text(exportNote).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("按类型的动作")
        } footer: {
            Text("脱敏 = 换成占位符再发；明文放行 = 照发但记一笔；拦截 = 这次请求不发出去。")
        }
    }

    private var dangerSection: some View {
        Section {
            Button("清空脱敏记录", role: .destructive) { confirmClear = true }
                .disabled(busy)
        } footer: {
            Text("清掉概览和记录里的历史，规则和设置不变。")
        }
    }

    private func query(before: String?) -> MaskingRecordsQuery {
        MaskingRecordsQuery(limit: 40, before: before,
                            kind: facet.kindValue, by: facet.byValue,
                            q: queryText.isEmpty ? nil : queryText,
                            blocked: facet == .blocked)
    }

    private func load() async {
        loading = true
        errorText = nil
        do {
            let latest = try await service.summary(days: days)
            let page = try await service.records(query(before: nil))
            summary = latest
            records = page.records
            hasMore = page.more
        } catch {
            errorText = Self.message(error)
        }
        loading = false
    }

    private func loadMore() async {
        guard let last = records.last?.key else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await service.records(query(before: last))
            records.append(contentsOf: page.records)
            hasMore = page.more
        } catch {
            errorText = Self.message(error)
        }
    }

    private func setRedact(_ on: Bool) async {
        busy = true
        defer { busy = false }
        do {
            _ = try await service.setRedact(on, personal: on ? nil : false)
            await store.refresh()
        } catch {
            errorText = Self.message(error)
        }
    }

    private func clearRecords() async {
        busy = true
        defer { busy = false }
        do {
            try await service.clear()
            await load()
        } catch {
            errorText = Self.message(error)
        }
    }

    private func setAction(kind: String, action: String) async {
        busy = true
        defer { busy = false }
        var actions = store.settings?.redactActions ?? [:]
        actions[kind] = action
        do {
            _ = try await service.setActions(actions)
            await store.refresh()
        } catch {
            errorText = Self.message(error)
        }
    }

    private func exportWords(_ list: String) async {
        busy = true
        defer { busy = false }
        do {
            let result = try await service.exportWords(list: list)
            if let path = result.path {
                exportNote = "已导出到主机：\(path)"
            } else {
                exportNote = "已导出。"
            }
        } catch {
            errorText = Self.message(error)
        }
    }

    private func runPreview() async {
        previewing = true
        previewError = nil
        defer { previewing = false }
        do {
            preview = try await service.preview(text: previewInput)
        } catch {
            previewError = Self.message(error)
        }
    }

    private static func message(_ error: Error) -> String {
        let wrapped = MagpieError.from(error)
        return wrapped.title + "：" + wrapped.message
    }
}

/// 记录列表里的一行。
struct MaskingRecordRow: View {
    let record: MaskingRecord

    private var title: String {
        [record.agent, record.provider, record.model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var summary: String {
        record.values.prefix(3).map { MaskingText.kind($0.k) + " " + $0.p }.joined(separator: "、")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(record.t ?? "时间未知").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if record.isBlocked { Text("已拦截").font(.caption).foregroundStyle(.red) }
                Text("\(record.n) 处").font(.caption).foregroundStyle(.secondary)
            }
            if !title.isEmpty { Text(title).lineLimit(1) }
            if !summary.isEmpty {
                Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .accessibilityIdentifier("masking.record")
    }
}

/// 单条脱敏记录的详情：脱敏了什么、原值、厂商收到的正文。
struct MaskingRecordDetailView: View {
    let service: any MaskingServing
    let store: ManageStore
    let record: MaskingRecord
    let reload: () -> Void

    @State private var revealed: [String: String] = [:]
    @State private var sent: String?
    @State private var loadingSent = false
    @State private var busy = false
    @State private var errorText: String?

    var body: some View {
        List {
            Section("概况") {
                LabeledContent("时间", value: record.t ?? "—")
                if let agent = record.agent { LabeledContent("Agent", value: agent) }
                if let provider = record.provider { LabeledContent("供应商", value: provider) }
                if let model = record.model { LabeledContent("模型", value: model) }
                if let what = record.what { LabeledContent("类型", value: what) }
                LabeledContent("脱敏处数", value: "\(record.n)")
            }
            if record.isBlocked {
                Section {
                    Label("这次请求被拦截，没有发往厂商。", systemImage: "hand.raised.fill").foregroundStyle(.red)
                    if !record.blockedKinds.isEmpty {
                        Button("把这些类型改为脱敏发送：\(record.blockedKinds.joined(separator: "、"))") {
                            Task { await switchToMask() }
                        }
                        .disabled(busy)
                    }
                }
            }
            Section("脱敏的值") {
                if record.values.isEmpty {
                    Text("没有记录到具体的值。").foregroundStyle(.secondary)
                }
                ForEach(record.values) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.p).font(.callout.monospaced())
                            Spacer()
                            Text(MaskingText.kind(item.k)).font(.caption).foregroundStyle(.secondary)
                        }
                        Text("来源：\(MaskingText.by(item.b)) · 动作：\(MaskingText.action(item.action)) · 出现 \(item.n) 次")
                            .font(.caption).foregroundStyle(.secondary)
                        if let original = revealed[item.p] {
                            Text("原值：\(original)").font(.footnote).textSelection(.enabled)
                        } else {
                            Button("查看原值") { Task { await reveal(item.p) } }
                                .buttonStyle(.borderless)
                        }
                        Button("设为永不脱敏") { Task { await allow(item.p) } }
                            .buttonStyle(.borderless)
                            .disabled(busy)
                    }
                }
            }
            Section("厂商收到的正文") {
                if let sent {
                    Text(sent.isEmpty ? "（空）" : sent).font(.footnote).textSelection(.enabled)
                } else if loadingSent {
                    ProgressView()
                } else {
                    Button("读取厂商收到的正文") { Task { await loadSent() } }
                }
            }
            if let errorText {
                Section { Text(errorText).foregroundStyle(.red) }
            }
        }
        .pageHeader("脱敏记录")
    }

    private func reveal(_ placeholder: String) async {
        do {
            if let value = try await service.value(placeholder: placeholder) {
                revealed[placeholder] = value
            }
        } catch {
            errorText = Self.message(error)
        }
    }

    private func allow(_ placeholder: String) async {
        busy = true
        defer { busy = false }
        do {
            try await service.allow(placeholder: placeholder)
            reload()
        } catch {
            errorText = Self.message(error)
        }
    }

    private func loadSent() async {
        loadingSent = true
        defer { loadingSent = false }
        do {
            sent = try await service.sent(key: record.key)
        } catch {
            errorText = Self.message(error)
        }
    }

    private func switchToMask() async {
        busy = true
        defer { busy = false }
        var actions = store.settings?.redactActions ?? [:]
        for kind in record.blockedKinds { actions[kind] = "mask" }
        do {
            _ = try await service.setActions(actions)
            await store.refresh()
            reload()
        } catch {
            errorText = Self.message(error)
        }
    }

    private static func message(_ error: Error) -> String {
        let wrapped = MagpieError.from(error)
        return wrapped.title + "：" + wrapped.message
    }
}
