import SwiftUI
import UniformTypeIdentifiers
import MagpieRemoteCore

/// 「主机」设置（空状态的「添加主机」、「更新 Web 密钥」等处弹出）：添加 / 编辑 / 删除 / 切换主机。
struct HostSettingsView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HostListContent()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                            .accessibilityIdentifier("hosts.done")
                    }
                }
        }
    }
}

/// 主机列表本身：「更多 › 当前主机」推入的就是它（切换主机的唯一入口），也用在弹出的「主机」设置里。
struct HostListContent: View {
    @Environment(AppModel.self) private var model
    @Environment(ManageStore.self) private var store
    @State private var editing: HostEditorTarget?
    @State private var reconnecting = false

    var body: some View {
        List {
            if model.hosts.hosts.isEmpty {
                Section {
                    Text("还没有添加主机。主机就是运行 magpie 的那台 Mac。")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(model.hosts.hosts) { host in
                        HostRow(host: host, isActive: host.id == model.activeHost?.id) {
                            model.activate(host.id)
                        } edit: {
                            editing = .existing(host)
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { model.hosts.hosts[$0].id }
                        for id in ids { model.delete(id) }
                    }
                } header: {
                    Text("我的主机")
                } footer: {
                    Text("点一下切换当前主机；左滑可删除，删除时会一并清除这台主机保存在本机钥匙串里的密钥。")
                }

                Section {
                    Button {
                        Task { await reconnect() }
                    } label: {
                        HStack(spacing: 6) {
                            Label("重新连接", systemImage: "arrow.clockwise")
                            if reconnecting { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(reconnecting)
                    .accessibilityIdentifier("hosts.reconnect")
                } footer: {
                    Text("重新测试当前主机的连接，并重新读取各管理页的数据（主机上的 magpie 更新或改过设置之后点这里）。")
                }
            }

            Section {
                Button {
                    editing = .new
                } label: {
                    Label("添加主机", systemImage: "plus.circle.fill")
                }
                .accessibilityIdentifier("hosts.add")
                NavigationLink {
                    SetupGuideView(showsDone: false)
                } label: {
                    Label("配置引导", systemImage: "list.number")
                }
                .accessibilityIdentifier("guide.open")
            }
        }
        .cardSpacing()
        .pageHeader("主机")
        .navigationDestination(item: $editing) { target in
            HostEditorView(target: target)
        }
    }

    /// 重新测连接，并让各管理页重新读取（ManageStore 只在主机 / 密钥变了时自己重读）。
    private func reconnect() async {
        reconnecting = true
        defer { reconnecting = false }
        await model.reconnect()
        await store.refresh()
    }
}

enum HostEditorTarget: Hashable, Identifiable {
    case new
    case existing(HostProfile)

    var id: String {
        switch self {
        case .new: "new"
        case .existing(let host): host.id.uuidString
        }
    }
}

private struct HostRow: View {
    let host: HostProfile
    let isActive: Bool
    let select: () -> Void
    let edit: () -> Void

    var body: some View {
        HStack {
            Button(action: select) {
                HStack(spacing: 12) {
                    Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(host.name).foregroundStyle(.primary)
                        Text(host.hostLabel).font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button(action: edit) {
                Image(systemName: "info.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("编辑 \(host.name)")
            .accessibilityIdentifier("hosts.edit")
        }
        .accessibilityIdentifier("hosts.row")
    }
}

/// 主机 mTLS 客户端证书的三份文件（magpie 签发）。
enum HostCertificateKind: String, CaseIterable, Identifiable {
    case clientCert, clientKey, ca
    var id: String { rawValue }
    var fileName: String {
        switch self {
        case .clientCert: "client.pem"
        case .clientKey: "client-key.pem"
        case .ca: "ca.pem"
        }
    }
    /// PEM 块类型：私钥是 PRIVATE KEY，证书是 CERTIFICATE。
    var pemLabel: String {
        switch self {
        case .clientKey: "PRIVATE KEY"
        default: "CERTIFICATE"
        }
    }
}

/// 添加 / 编辑一台主机：地址、三种密钥（存 Keychain）、可选 mTLS 客户端证书、测试连接。
struct HostEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private let original: HostProfile?
    @State private var hostID: UUID
    @State private var name: String
    @State private var address: String
    @State private var webAddress: String
    @State private var keys: [HostSecretKind: String] = [:]
    @State private var certPEM: [HostCertificateKind: String] = [:]
    @State private var certError: String?
    @State private var importingCert = false
    @State private var pendingCertKind: HostCertificateKind?
    @State private var didSave = false
    @State private var stagedCert = false
    @State private var testing = false
    @State private var testResult: Result<ConnectionReport, MagpieError>?
    @State private var saveError: String?
    @State private var confirmDelete = false

    init(target: HostEditorTarget) {
        switch target {
        case .new:
            original = nil
            _hostID = State(initialValue: UUID())
            _name = State(initialValue: "我的 Mac")
            _address = State(initialValue: "")
            _webAddress = State(initialValue: "")
        case .existing(let host):
            original = host
            _hostID = State(initialValue: host.id)
            _name = State(initialValue: host.name)
            _address = State(initialValue: host.gatewayURL.absoluteString)
            _webAddress = State(initialValue: host.webURL.absoluteString)
        }
    }

    /// 由表单生成主机；地址无效时为 nil。Web 地址留空则用网关地址的主机名 + 3430。
    private var draft: HostProfile? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty,
              let gateway = HostProfile.normalizedURL(address, defaultPort: HostProfile.defaultGatewayPort) else { return nil }
        let web: URL?
        if webAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var components = URLComponents(url: gateway, resolvingAgainstBaseURL: false)
            components?.port = HostProfile.defaultWebPort
            web = components?.url
        } else {
            web = HostProfile.normalizedURL(webAddress, defaultPort: HostProfile.defaultWebPort)
        }
        guard let web else { return nil }
        return HostProfile(id: hostID, name: trimmedName, gatewayURL: gateway, webURL: web)
    }

    var body: some View {
        Form {
            Section {
                TextField("名称", text: $name)
                    .accessibilityIdentifier("host.name")
                TextField("主机地址，如 100.64.0.1", text: $address)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("host.address")
                TextField("Web 地址（可不填，默认端口 3430）", text: $webAddress)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("host.webAddress")
            } header: {
                Text("主机")
            } footer: {
                Text("在家可以填 Mac 的局域网地址；在外面请先打开 Tailscale（或 WireGuard），填它分配的地址，例如 100.64.0.1 或 my-mac.tailnet.example。网关默认端口 3425。")
            }

            Section {
                ForEach(HostSecretKind.allCases, id: \.self) { kind in
                    SecureField(placeholder(kind), text: binding(kind))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("host.secret.\(kind.rawValue)")
                }
            } header: {
                Text("密钥")
            } footer: {
                Text("密钥只保存在这台 iPhone 的钥匙串里，不会上传到任何地方。网关密钥用于额度和对话；Web 密钥（主机上的 MAGPIE_WEB_KEY）用于用量和管理；签发密钥用于管理网关密钥，可以先不填。")
            }

            Section {
                ForEach(HostCertificateKind.allCases) { kind in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.fileName)
                            Text(certPEM[kind] == nil ? "未导入" : "已导入")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(certPEM[kind] == nil ? "导入" : "重新导入") {
                            pendingCertKind = kind
                            importingCert = true
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("host.cert.\(kind.rawValue)")
                    }
                }
                if !certPEM.isEmpty {
                    Button("移除客户端证书", role: .destructive) {
                        certPEM = [:]; certError = nil
                    }
                    .accessibilityIdentifier("host.cert.clear")
                }
            } header: {
                Text("客户端证书（mTLS）")
            } footer: {
                Text("主机在 magpie 设置里开启「要求客户端证书」时，导入 magpie 签发的 client.pem、client-key.pem、ca.pem 三份文件。三份必须成套；不用 mTLS 时留空即可。证书只保存在这台 iPhone 的钥匙串里。")
            }

            if let certError {
                Section { Text(certError).foregroundStyle(.red) }
            }

            Section {
                Button {
                    Task { await runTest() }
                } label: {
                    HStack {
                        Text("测试连接")
                        if testing { Spacer(); ProgressView() }
                    }
                }
                .disabled(draft == nil || testing)
                .accessibilityIdentifier("host.test")
                if let testResult {
                    TestResultView(result: testResult)
                }
            }

            if let saveError {
                Section { Text(saveError).foregroundStyle(.red) }
            }

            if let original {
                Section {
                    Button("删除这台主机", role: .destructive) { confirmDelete = true }
                        .accessibilityIdentifier("host.delete")
                }
            }
        }
        .cardSpacing()
        .detailHeader(original == nil ? "添加主机" : "编辑主机")
        .fileImporter(isPresented: $importingCert, allowedContentTypes: [.data, .text]) { result in
            importCertificate(result)
        }
        .onAppear(perform: loadCertificate)
        .onDisappear { cleanupStagedCertificate() }
        // 确认弹窗挂在整个表单上，不挂在列表里懒加载的那一节上（那样一节里每一行都会各挂一份）。
        .confirmationDialog("删除「\(original?.name ?? "")」？", isPresented: $confirmDelete, titleVisibility: .visible) {
            if let original {
                Button("删除主机和它的密钥", role: .destructive) {
                    model.delete(original.id)
                    dismiss()
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("保存") { save() }
                    .disabled(draft == nil)
                    .accessibilityIdentifier("host.save")
            }
        }
    }

    private func placeholder(_ kind: HostSecretKind) -> String {
        if let original, model.hasSecret(kind, host: original.id) { return "\(kind.title)（已保存，留空保持不变）" }
        return kind.title
    }

    private func binding(_ kind: HostSecretKind) -> Binding<String> {
        Binding(get: { keys[kind] ?? "" }, set: { keys[kind] = $0 })
    }

    private func loadCertificate() {
        guard certPEM.isEmpty, let original, let bundle = model.certificate(for: original.id) else { return }
        certPEM = [.clientCert: bundle.clientCertPEM, .clientKey: bundle.clientKeyPEM, .ca: bundle.caPEM]
    }

    private func importCertificate(_ result: Result<URL, Error>) {
        guard let kind = pendingCertKind else { return }
        pendingCertKind = nil
        guard case .success(let url) = result else { return }
        let secured = url.startAccessingSecurityScopedResource()
        defer { if secured { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
            certError = "无法读取证书文件。"
            return
        }
        do {
            _ = try ClientCertificatePEM.der(from: text, name: kind.fileName, label: kind.pemLabel)
            certPEM[kind] = text
            certError = nil
        } catch {
            certError = (error as? ClientCertificateError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// 三份都齐时返回合集；一份都没有返回 nil；只导入了一部分或格式不对时抛错。
    private func certificateBundle() throws -> ClientCertificateBundle? {
        let imported = HostCertificateKind.allCases.filter { certPEM[$0] != nil }
        if imported.isEmpty { return nil }
        guard imported.count == HostCertificateKind.allCases.count else {
            throw CertificateDraftError.incomplete
        }
        let bundle = ClientCertificateBundle(
            clientCertPEM: certPEM[.clientCert] ?? "",
            clientKeyPEM: certPEM[.clientKey] ?? "",
            caPEM: certPEM[.ca] ?? ""
        )
        try ClientCertificatePEM.validate(bundle)
        return bundle
    }

    /// 测试连接时给「还没保存的新主机」临时写入的证书，没保存就退出时清掉。
    private func cleanupStagedCertificate() {
        guard !didSave, original == nil, stagedCert else { return }
        try? model.setCertificate(nil, for: hostID)
    }

    private func runTest() async {
        guard let host = draft else { return }
        do {
            if let bundle = try certificateBundle() {
                // 测试连接也走同一套会话：先按这台主机的 UUID 暂存证书，连得上再保存主机。
                try model.setCertificate(bundle, for: host.id)
                stagedCert = true
            }
        } catch {
            certError = error.localizedDescription
            return
        }
        testing = true
        testResult = await model.testConnection(host, gatewayKey: keys[.gatewayKey]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        testing = false
    }

    private func save() {
        guard let host = draft else { return }
        let bundle: ClientCertificateBundle?
        do {
            bundle = try certificateBundle()
        } catch {
            certError = error.localizedDescription
            return
        }
        var secrets: [HostSecretKind: String?] = [:]
        for (kind, value) in keys {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { secrets[kind] = trimmed }
        }
        do {
            try model.save(host, secrets: secrets)
            try model.setCertificate(bundle, for: host.id)
            didSave = true
            dismiss()
        } catch {
            saveError = "保存失败：\(error.localizedDescription)"
        }
    }
}

/// 客户端证书草稿不完整时的提示。
enum CertificateDraftError: LocalizedError {
    case incomplete
    var errorDescription: String? {
        "客户端证书需要 client.pem、client-key.pem 和 ca.pem 三份文件，请全部导入。"
    }
}

private struct TestResultView: View {
    let result: Result<ConnectionReport, MagpieError>

    var body: some View {
        switch result {
        case .success(let report):
            VStack(alignment: .leading, spacing: 4) {
                Label("连接成功", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Text(details(report)).font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("host.testResult")
        case .failure(let error):
            VStack(alignment: .leading, spacing: 4) {
                Label(error.title, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                Text(error.message).font(.footnote)
                if let hint = error.hint { Text(hint).font(.footnote).foregroundStyle(.secondary) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("host.testResult")
        }
    }

    private func details(_ report: ConnectionReport) -> String {
        var parts: [String] = []
        if let version = report.hostVersion { parts.append("magpie \(version)") }
        if let count = report.modelCount { parts.append("\(count) 个模型") }
        let ms = Int(report.latency.components.seconds * 1000 + report.latency.components.attoseconds / 1_000_000_000_000_000)
        parts.append("耗时 \(ms) 毫秒")
        return parts.joined(separator: " · ")
    }
}
