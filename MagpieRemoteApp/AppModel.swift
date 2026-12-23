import Foundation
import Observation
import MagpieRemoteCore

/// 底栏的一个标签：前 4 个是用户选的页面（见 `DockLayout`），最后一个固定是「更多」。
enum AppTab: Hashable {
    case page(AppPage)
    case more
}

enum AppSheet: String, Identifiable {
    case hosts, guide
    var id: String { rawValue }
}

enum ConnectionState: Equatable {
    case noHost
    case connecting
    case connected(ConnectionReport)
    case failed(MagpieError)
}

@MainActor
@Observable
final class AppModel {
    let environment: AppEnvironment
    private let store: HostStore
    private let service: any RemoteServing
    /// 「对话」页的状态（对话列表、当前对话、模型目录）。
    let chat: ChatController
    /// 底栏放哪些页面（存本机 UserDefaults，不分主机）。
    let dock: DockStore
    /// 主屏 / 锁屏小组件的快照（App Group）。
    let widgets: WidgetBridge
    /// 每台主机的 mTLS 客户端证书（三件套 PEM，存钥匙串；fixture 模式存内存）。
    let certificates: any ClientCertificateStore

    private(set) var hosts: HostList
    private(set) var connection: ConnectionState = .noHost
    var selectedTab: AppTab = .more
    var sheet: AppSheet?
    /// 点小组件打开时：要「主页」切到的分页（HomeView 读到后清掉）。
    var requestedHomeSegment: HomeSegment?
    /// 「主页」这次启动里选过的分页（nil：还没选过，用保存的那页）。放在这里而不是 HomeView 里：
    /// 「主页」在底栏时，换分页会换一个新的导航栈（见 MainTabs），HomeView 会重建。
    var homeSegmentChoice: HomeSegment?
    /// 点小组件打开、而目标页面在「更多」里时：要推入的页面（MoreView 读到后推入）。
    var morePush: AppPage?

    var activeHost: HostProfile? { hosts.active }
    var isFixture: Bool { environment.isFixture }

    init(environment: AppEnvironment) {
        self.environment = environment
        if environment.isFixture {
            let keychain = InMemoryKeychainStore()
            var list = HostList()
            if !environment.fixtureEmpty, let host = HostProfile(name: "示例 Mac", address: "100.64.0.1") {
                list.upsert(host)
                try? keychain.setSecret("sk-magpie-key-EXAMPLE", .gatewayKey, host: host.id)
                try? keychain.setSecret("web-key-EXAMPLE", .webKey, host: host.id)
            }
            store = HostStore(persistence: InMemoryHostListPersistence(list), keychain: keychain)
            service = FixtureRemoteService(offline: environment.fixtureOffline)
            // 每次启动一个全新的临时目录：UI 测试互不影响。
            chat = ChatController(store: ChatStore(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("fixture-chats-\(UUID().uuidString)", isDirectory: true)), defaults: nil)
            // 示例模式不读写真实设置：每次启动都是默认底栏，UI 测试互不影响。
            dock = DockStore(defaults: nil)
            widgets = WidgetBridge(enabled: false)
            certificates = InMemoryClientCertificateStore()
        } else {
            store = HostStore(persistence: UserDefaultsHostListPersistence(), keychain: SystemKeychainStore())
            service = LiveRemoteService()
            chat = ChatController(store: .applicationSupport(), defaults: .standard)
            dock = DockStore(defaults: .standard)
            widgets = WidgetBridge(enabled: true)
            certificates = SystemClientCertificateStore()
        }
        hosts = store.load()
        selectedTab = dock.layout.pages.first.map(AppTab.page) ?? .more
    }

    func start() async {
        // UI 测试模拟「点小组件打开」：`--ui-open-url magpieremote://widget/…`（只在示例模式里认）。
        let args = ProcessInfo.processInfo.arguments
        if isFixture, let i = args.firstIndex(of: "--ui-open-url"), i + 1 < args.count, let url = URL(string: args[i + 1]) {
            open(url)
        }
        await reconnect()
    }

    /// 重新连接当前主机（切换主机、保存设置、点「重试」后调用）。
    func reconnect() async {
        guard let host = activeHost else {
            connection = .noHost
            await refreshWidgets(force: true)
            return
        }
        connection = .connecting
        do {
            let report = try await service.testConnection(host: host, gatewayKey: store.secret(.gatewayKey, host: host.id))
            guard activeHost?.id == host.id else { return }
            connection = .connected(report)
            await refreshWidgets(force: true)
        } catch {
            guard activeHost?.id == host.id else { return }
            connection = .failed(MagpieError.from(error))
        }
    }

    // MARK: 主机管理

    func hasSecret(_ kind: HostSecretKind, host: UUID) -> Bool {
        store.keychain.hasSecret(kind, host: host)
    }

    /// 保存主机。`secrets` 里只放用户这次填写的密钥：值为 nil 表示清除，没有出现的保持不变。
    func save(_ host: HostProfile, secrets: [HostSecretKind: String?]) throws {
        hosts = try store.save(host, secrets: secrets)
        if host.id == activeHost?.id { Task { await reconnect() } }
    }

    func delete(_ id: UUID) {
        let wasActive = id == activeHost?.id
        try? certificates.save(nil, for: id)
        HostTLSSessions.invalidate(id)
        hosts = (try? store.remove(id)) ?? store.load()
        if wasActive { Task { await reconnect() } }
    }

    /// 读取这台主机的 mTLS 三件套（没有则为 nil）。
    func certificate(for host: UUID) -> ClientCertificateBundle? {
        (try? certificates.load(for: host)) ?? nil
    }

    /// 保存或清除这台主机的 mTLS 证书；会话池会按新证书重建。
    func setCertificate(_ bundle: ClientCertificateBundle?, for host: UUID) throws {
        try certificates.save(bundle, for: host)
        HostTLSSessions.invalidate(host)
    }

    func activate(_ id: UUID) {
        guard id != activeHost?.id else { return }
        hosts = store.activate(id)
        Task { await reconnect() }
    }

    /// 编辑页「测试连接」：优先用刚输入的密钥，没输入则用已保存的。
    func testConnection(_ host: HostProfile, gatewayKey typed: String) async -> Result<ConnectionReport, MagpieError> {
        let key = typed.isEmpty ? store.secret(.gatewayKey, host: host.id) : typed
        do {
            return .success(try await service.testConnection(host: host, gatewayKey: key))
        } catch {
            return .failure(MagpieError.from(error))
        }
    }

    // MARK: 页面数据

    func loadQuotaSnapshot() async throws -> QuotaSnapshot {
        guard let host = activeHost else { return .cards([]) }
        return try await service.quotaSnapshot(host: host, gatewayKey: store.secret(.gatewayKey, host: host.id))
    }

    func loadQuotaHistory(days: Int) async throws -> [QuotaHistorySeries] {
        guard let host = activeHost else { return [] }
        return try await service.quotaHistory(host: host, gatewayKey: store.secret(.gatewayKey, host: host.id), days: days)
    }

    func refreshQuotas(provider: String? = nil, user: String? = nil) async throws -> [QuotaCard] {
        guard let host = activeHost else { return [] }
        return try await service.refreshQuotas(host: host, gatewayKey: store.secret(.gatewayKey, host: host.id), provider: provider, user: user)
    }

    func loadUsageSummary(_ period: UsagePeriod) async throws -> UsageAccess<UsageSummary> {
        guard let host = activeHost else { throw MagpieError.invalidURL }
        return try await service.usageSummary(host: host, gatewayKey: store.secret(.gatewayKey, host: host.id), period: period)
    }

    func loadUsageRequests(_ query: UsageRequestQuery) async throws -> UsageRequestPage {
        guard let host = activeHost else { throw MagpieError.invalidURL }
        return try await service.usageRequests(host: host, gatewayKey: store.secret(.gatewayKey, host: host.id), query: query)
    }

    func loadConcurrency() async throws -> UsageAccess<ConcurrencySnapshot> {
        guard let host = activeHost else { throw MagpieError.invalidURL }
        return try await service.concurrency(host: host, gatewayKey: store.secret(.gatewayKey, host: host.id))
    }

    func loadGatewayKeys() async throws -> [GatewayKeySummary] {
        guard let host = activeHost else { return [] }
        return try await service.gatewayKeys(host: host, issuerKey: store.secret(.issuerKey, host: host.id))
    }

    // MARK: 对话

    func chatModels() async throws -> ModelCatalog {
        guard let host = activeHost else { throw MagpieError.invalidURL }
        return try await service.chatModels(host: host, gatewayKey: store.secret(.gatewayKey, host: host.id))
    }

    func chatStream(_ request: ChatCompletionRequest, sessionID: UUID) -> AsyncThrowingStream<ChatStreamEvent, any Error> {
        guard let host = activeHost else { return AsyncThrowingStream { $0.finish(throwing: MagpieError.invalidURL) } }
        return service.chatStream(host: host, gatewayKey: store.secret(.gatewayKey, host: host.id), request: request, sessionID: sessionID)
    }

    // MARK: 管理页

    /// 当前主机保存在钥匙串里的某种密钥（管理页用 Web 密钥与签发密钥）。
    func manageSecret(_ kind: HostSecretKind) -> String? {
        guard let host = activeHost else { return nil }
        return store.secret(kind, host: host.id)
    }

    /// 把刚创建的网关密钥保存为当前主机的网关密钥。
    func useAsGatewayKey(_ secret: String) throws {
        guard let host = activeHost else { return }
        try save(host, secrets: [.gatewayKey: secret])
    }
}
