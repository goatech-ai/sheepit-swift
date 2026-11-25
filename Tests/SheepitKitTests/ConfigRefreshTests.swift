import XCTest
@testable import SheepitKit

/// Public/foreground config refresh: compatible fetch sharing, monotonic throttle and failures.
final class ConfigRefreshTests: IsolatedTestCase {
    private static let body = #"{"data":{"config_version":"7","etag":"v7","flags":{"native_home":true},"experiments":{}}}"#

    override func setUp() {
        super.setUp()
        SharedSDKStorage.clear()
        RefreshProtocol.reset()
        TeardownFlushes.install()
    }

    override func tearDown() async throws {
        RefreshProtocol.release()
        await TeardownFlushes.drain(context: name)
        SharedSDKStorage.clear()
        RefreshProtocol.reset()
    }

    private func config() -> SheepitConfig {
        SheepitConfig(apiKey: "lp_pub_tst_" + String(repeating: "a", count: 64),
                      apiUrl: "https://refresh.invalid", flushInterval: 3600, configRefreshInterval: 3600,
                      retryAttempts: 1, crashes: CrashConfig(enabled: false))
    }

    private func client() -> SheepitClient {
        SheepitClient.createForTesting(config: config(), now: { Date() },
                                       urlProtocolClasses: [RefreshProtocol.self], beginsWork: false)
    }

    private func sync(
        uptime: LockedBox<TimeInterval> = LockedBox(0), bus: DiagnosticBus = DiagnosticBus(),
        storage: InMemoryStorage = InMemoryStorage(), applied: LockedBox<Int> = LockedBox(0),
        gate: ConfigResetGate = ConfigResetGate(), epoch: LockedBox<UInt64> = LockedBox(0)
    ) -> ConfigSync {
        ConfigSync(http: HTTPClient(config: config(), log: Logger(debug: false), urlProtocolClasses: [RefreshProtocol.self]),
                   storage: storage, refreshInterval: 3600, log: Logger(debug: false), resetGate: gate,
                   uptime: { uptime.get() }, diagnostics: bus,
                   identityProvider: { (.fetchedUnder(nil), epoch.get()) },
                   onConfig: { _, _, _ in applied.mutate { $0 += 1 } })
    }

    func testPublicAsyncRefreshAppliesBeforeReturningAndCompletionWorks() async {
        RefreshProtocol.setBody(Self.body)
        let sdk = client()
        defer { sdk.destroy() }
        await sdk.refreshConfig()
        XCTAssertEqual(sdk.flag("native_home"), .bool(true))
        let done = expectation(description: "completion after apply")
        sdk.refreshConfig {
            XCTAssertEqual(sdk.flag("native_home"), .bool(true))
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(RefreshProtocol.count, 2)
    }

    func testForegroundThrottleAndManualBypassAtExactBoundary() async {
        RefreshProtocol.setBody(Self.body)
        let clock = LockedBox<TimeInterval>(10)
        let bus = DiagnosticBus()
        let sync = sync(uptime: clock, bus: bus)
        await sync.refreshOnForeground(deviceId: "d")
        clock.set(39.999)
        await sync.refreshOnForeground(deviceId: "d")
        XCTAssertEqual(RefreshProtocol.count, 1)
        XCTAssertEqual(bus.getRecentDiagnostics().filter { $0.code == "config.foreground_refresh_throttled" }.count, 1)
        await sync.refreshCoalesced(deviceId: "d")
        XCTAssertEqual(RefreshProtocol.count, 2, "explicit refresh bypasses the foreground window")
        clock.set(40)
        await sync.refreshOnForeground(deviceId: "d")
        XCTAssertEqual(RefreshProtocol.count, 3)
        await sync.stop()
    }

    func testConcurrentManualCallsJoinUntilApplicationCompletes() async {
        RefreshProtocol.setBody(Self.body)
        RefreshProtocol.hold()
        let began = expectation(description: "first request")
        RefreshProtocol.onRequest = { began.fulfill() }
        let joined = expectation(description: "second caller joined")
        let sdk = client()
        defer { sdk.destroy() }
        sdk.diagnostics().subscribe { if $0.code == "config.refresh_coalesced" { joined.fulfill() } }
        let first = Task { await sdk.refreshConfig() }
        await fulfillment(of: [began], timeout: 5)
        let second = Task { await sdk.refreshConfig() }
        await fulfillment(of: [joined], timeout: 5)
        XCTAssertEqual(RefreshProtocol.count, 1)
        XCTAssertEqual(sdk.flag("native_home", default: .bool(false)), .bool(false))
        RefreshProtocol.release()
        await first.value
        await second.value
        XCTAssertEqual(sdk.flag("native_home"), .bool(true))
    }

    func testManualJoinsPeriodicAndMandatoryFetches() async {
        for mandatory in [false, true] {
            RefreshProtocol.reset()
            RefreshProtocol.setBody(Self.body)
            RefreshProtocol.hold()
            let began = expectation(description: "fetch started")
            RefreshProtocol.onRequest = { began.fulfill() }
            let joined = expectation(description: "manual joined")
            let bus = DiagnosticBus()
            bus.subscribe { if $0.code == "config.refresh_coalesced" { joined.fulfill() } }
            let sync = sync(bus: bus)
            let owner: Task<Void, Never>?
            if mandatory {
                owner = Task { await sync.refetchUnconditionally(deviceId: "d") }
            } else {
                owner = nil
                await sync.start(deviceIdGetter: { "d" })
            }
            await fulfillment(of: [began], timeout: 5)
            let manual = Task { await sync.refreshCoalesced(deviceId: "d") }
            await fulfillment(of: [joined], timeout: 5)
            XCTAssertEqual(RefreshProtocol.count, 1)
            RefreshProtocol.release()
            await manual.value
            if let owner { await owner.value }
            await sync.stop()
        }
    }

    func testMandatoryIdentifyFetchDoesNotJoinEarlierPoll() async {
        RefreshProtocol.setBody(Self.body)
        RefreshProtocol.hold()
        let first = expectation(description: "poll started")
        RefreshProtocol.onRequest = { first.fulfill() }
        let sync = sync()
        let poll = Task { await sync.refreshCoalesced(deviceId: "d") }
        await fulfillment(of: [first], timeout: 5)
        let second = expectation(description: "mandatory request started after settlement")
        RefreshProtocol.onRequest = { second.fulfill() }
        let mandatory = Task { await sync.refetchUnconditionally(deviceId: "d") }
        await fulfillment(of: [second], timeout: 5)
        XCTAssertEqual(RefreshProtocol.count, 2)
        RefreshProtocol.release()
        await poll.value
        await mandatory.value
        await sync.stop()
    }

    func testFailedRefreshPreservesAppliedConfigAndCache() async {
        RefreshProtocol.setBody(Self.body)
        let storage = InMemoryStorage()
        let applied = LockedBox(0)
        let sync = sync(storage: storage, applied: applied)
        await sync.refreshCoalesced(deviceId: "d")
        let cached = storage.data(forKey: StorageKeys.sdkConfig)
        XCTAssertNotNil(cached)
        RefreshProtocol.setFailure()
        await sync.refreshCoalesced(deviceId: "d")
        XCTAssertEqual(applied.get(), 1)
        XCTAssertEqual(storage.data(forKey: StorageKeys.sdkConfig), cached)
        await sync.stop()
    }

    func testOfflineCompletionFinishesAndKeepsLastAppliedFlags() async {
        RefreshProtocol.setBody(Self.body)
        let sdk = client()
        defer { sdk.destroy() }
        await sdk.refreshConfig()
        RefreshProtocol.setFailure()
        let done = expectation(description: "offline completion")
        sdk.refreshConfig { done.fulfill() }
        await fulfillment(of: [done], timeout: 5)
        XCTAssertEqual(sdk.flag("native_home"), .bool(true))
        XCTAssertEqual(RefreshProtocol.count, 2)
    }

    func testIdentityEpochChangePreventsJoiningAnOlderFetch() async {
        RefreshProtocol.setBody(Self.body)
        RefreshProtocol.hold()
        let began = expectation(description: "request before reset")
        RefreshProtocol.onRequest = { began.fulfill() }
        let epoch = LockedBox<UInt64>(0)
        let sync = sync(epoch: epoch)
        let old = Task { await sync.refreshCoalesced(deviceId: "d") }
        await fulfillment(of: [began], timeout: 5)
        epoch.set(1)
        let next = expectation(description: "new request after identity settlement")
        RefreshProtocol.onRequest = { next.fulfill() }
        let newer = Task { await sync.refreshCoalesced(deviceId: "d") }
        await fulfillment(of: [next], timeout: 5)
        XCTAssertEqual(RefreshProtocol.count, 2)
        RefreshProtocol.release()
        await old.value
        await newer.value
        await sync.stop()
    }

    func testDestroyedAndInertClientsAreNoOpsButComplete() async {
        let sdk = client()
        sdk.destroy()
        await sdk.refreshConfig()
        let completed = expectation(description: "destroyed completion")
        sdk.refreshConfig { completed.fulfill() }
        await fulfillment(of: [completed], timeout: 5)
        let bad = SheepitClient.constructOnlyForTesting(config: SheepitConfig(apiKey: "invalid"))
        await bad.refreshConfig()
        bad.destroy()
        XCTAssertEqual(RefreshProtocol.count, 0)
    }

    func testForegroundCallbackRefetchesWithoutRelaunch() async {
        RefreshProtocol.setBody(Self.body)
        let sdk = client()
        defer { sdk.destroy() }
        let began = expectation(description: "foreground refresh")
        RefreshProtocol.onRequest = { began.fulfill() }
        await sdk.handleWillEnterForeground()
        await fulfillment(of: [began], timeout: 5)
        RefreshProtocol.onRequest = nil
        await sdk.refreshConfig()
        XCTAssertEqual(sdk.flag("native_home"), .bool(true))
    }

    func testStoppedCoordinatorDoesNotStartAnotherRequest() async {
        let sync = sync()
        await sync.stop()
        await sync.refreshCoalesced(deviceId: "d")
        await sync.refreshOnForeground(deviceId: "d")
        XCTAssertEqual(RefreshProtocol.count, 0)
    }
}

/// Isolated held-response transport; no timers or real network are used for coalescing tests.
private final class RefreshProtocol: URLProtocol, @unchecked Sendable {
    private struct State {
        var count = 0
        var body = "{}"
        var fail = false
        var holding = false
        var pending: [@Sendable () -> Void] = []
        var onRequest: (@Sendable () -> Void)?
    }
    private static let state = LockedBox(State())
    private let cancelled = LockedBox(false)
    static var count: Int { state.get().count }
    static var onRequest: (@Sendable () -> Void)? {
        get { state.get().onRequest }
        set { state.mutate { $0.onRequest = newValue } }
    }
    static func reset() { release(); state.set(State()) }
    static func hold() { state.mutate { $0.holding = true } }
    static func setBody(_ body: String) { state.mutate { $0.body = body; $0.fail = false } }
    static func setFailure() { state.mutate { $0.fail = true } }
    static func release() {
        var pending: [@Sendable () -> Void] = []
        state.mutate { pending = $0.pending; $0.pending = []; $0.holding = false }
        pending.forEach { $0() }
    }
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == "refresh.invalid" }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard request.url?.path.hasSuffix(SDKEndpoints.config) == true else {
            answer(body: "{}", fail: false)
            return
        }
        var hook: (@Sendable () -> Void)?
        Self.state.mutate { state in
            state.count += 1
            hook = state.onRequest
            let body = state.body
            let fail = state.fail
            let reply: @Sendable () -> Void = { self.answer(body: body, fail: fail) }
            if state.holding { state.pending.append(reply) }
            else { DispatchQueue.global().async(execute: reply) }
        }
        hook?()
    }
    override func stopLoading() { cancelled.set(true) }
    private func answer(body: String, fail: Bool) {
        guard !cancelled.get(), let url = request.url else { return }
        if fail {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        } else if let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [:]) {
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(body.utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}
