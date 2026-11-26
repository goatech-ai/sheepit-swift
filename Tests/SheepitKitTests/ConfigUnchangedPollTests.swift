import XCTest
@testable import SheepitKit

/// `/v1/config` answers a full 200 on every poll (no-store, no 304 in assignment-token mode), and
/// each one carries a fresh `assignment_token` and compat `etag`. SheepitKit used to treat every
/// such 200 as a change: it published on `flagChanges()` and rewrote the cached body each time.
/// A poll whose flag values and assignments are unchanged must do neither.
final class ConfigUnchangedPollTests: IsolatedTestCase {
    override func setUp() {
        super.setUp()
        SharedSDKStorage.clear()
        AttributionCaptureProtocol.reset()
        AttributionCaptureProtocol.honorIfNoneMatch = false
        TeardownFlushes.install()
    }

    override func tearDown() async throws {
        await TeardownFlushes.drain(context: name)
        SharedSDKStorage.clear()
        AttributionCaptureProtocol.reset()
        try await super.tearDown()
    }

    private func body(flag: Bool, token: String, etag: String, variant: String = "a") -> String {
        #"{"data":{"config_version":"7","etag":"\#(etag)","assignment_token":"\#(token)","flags":{"f":\#(flag)},"experiments":{"x":{"variant_key":"\#(variant)","payload":{}}}}}"#
    }

    /// Counts writes of the cached body, the thing that hits the disk.
    private final class CountingStorage: StorageProvider, @unchecked Sendable {
        let inner = InMemoryStorage()
        let bodyWrites = LockedBox(0)
        func string(forKey key: String) -> String? { inner.string(forKey: key) }
        func set(_ value: String?, forKey key: String) { inner.set(value, forKey: key) }
        func data(forKey key: String) -> Data? { inner.data(forKey: key) }
        func set(_ value: Data?, forKey key: String) {
            if key == StorageKeys.sdkConfig { bodyWrites.mutate { $0 += 1 } }
            inner.set(value, forKey: key)
        }
        func removeObject(forKey key: String) { inner.removeObject(forKey: key) }
    }

    private func makeSync(
        _ storage: StorageProvider, bus: DiagnosticBus = DiagnosticBus(),
        clock: LockedBox<Date> = LockedBox(Date(timeIntervalSince1970: 1_800_000_000)),
        tokens: LockedBox<[String?]> = LockedBox([]),
        identity: LockedBox<ConfigIdentity> = LockedBox(.fetchedUnder(nil)),
        gate: ConfigResetGate = ConfigResetGate()
    ) -> ConfigSync {
        ConfigSync(
            http: HTTPClient(
                config: SheepitConfig(apiKey: "lp_pub_tst_" + String(repeating: "a", count: 64),
                                      apiUrl: "https://stub.invalid", retryAttempts: 1),
                log: Logger(debug: false),
                urlProtocolClasses: [AttributionCaptureProtocol.self]),
            storage: storage,
            refreshInterval: 3600,
            log: Logger(debug: false),
            resetGate: gate,
            now: { clock.get() },
            diagnostics: bus,
            identityProvider: { (identity.get(), 0) },
            onConfig: { response, _, _ in tokens.mutate { $0.append(response.assignmentToken) } }
        )
    }

    func testPollsDifferingOnlyInTokenAndEtagWriteTheBodyOnceButStillDeliverEveryToken() async {
        let storage = CountingStorage()
        let bus = DiagnosticBus()
        let clock = LockedBox(Date(timeIntervalSince1970: 1_800_000_000))
        let tokens = LockedBox<[String?]>([])
        let sync = makeSync(storage, bus: bus, clock: clock, tokens: tokens)

        for index in 1...3 {
            clock.set(Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * 60))
            AttributionCaptureProtocol.serveConfig(body(flag: true, token: "tok-\(index)", etag: "\\\"e\(index)\\\""))
            await sync.refresh(deviceId: "device-1")
        }

        XCTAssertEqual(storage.bodyWrites.get(), 1, "an unchanged poll rewrote the cached body")
        XCTAssertEqual(tokens.get(), ["tok-1", "tok-2", "tok-3"], "the live token must still reach memory on every 200")
        let onDisk = storage.data(forKey: StorageKeys.sdkConfig).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertTrue(onDisk.contains("tok-1") && !onDisk.contains("tok-3"), "the first response's body stays on disk")
        XCTAssertEqual(storage.string(forKey: StorageKeys.sdkConfigCachedAt), String(1_800_000_000 + 3 * 60.0),
                       "the freshness stamp must keep moving or the cache ages out under a live client")
        let codes = bus.getRecentDiagnostics().map(\.code).filter { $0.hasPrefix("config.applied_") }
        XCTAssertEqual(codes, ["config.applied_changed", "config.applied_unchanged", "config.applied_unchanged"])
    }

    func testAChangedFlagValueOrAssignmentIsWrittenAgain() async {
        let storage = CountingStorage()
        let tokens = LockedBox<[String?]>([])
        let clock = LockedBox(Date(timeIntervalSince1970: 1_800_000_000))
        let sync = makeSync(storage, bus: DiagnosticBus(), clock: clock, tokens: tokens)

        AttributionCaptureProtocol.serveConfig(body(flag: true, token: "tok-1", etag: "\\\"e1\\\""))
        await sync.refresh(deviceId: "device-1")
        AttributionCaptureProtocol.serveConfig(body(flag: false, token: "tok-2", etag: "\\\"e2\\\""))
        await sync.refresh(deviceId: "device-1")
        XCTAssertEqual(storage.bodyWrites.get(), 2, "a changed flag value must be persisted")
        XCTAssertTrue(storage.data(forKey: StorageKeys.sdkConfig).flatMap { String(data: $0, encoding: .utf8) }?
            .contains("tok-2") == true)

        AttributionCaptureProtocol.serveConfig(body(flag: false, token: "tok-3", etag: "\\\"e3\\\"", variant: "b"))
        await sync.refresh(deviceId: "device-1")
        XCTAssertEqual(storage.bodyWrites.get(), 3, "a changed assignment must be persisted")
    }

    func testABodyRemovedFromDiskIsWrittenBackEvenWhenTheValuesAreUnchanged() async {
        let storage = CountingStorage()
        let sync = makeSync(storage, bus: DiagnosticBus(), clock: LockedBox(Date(timeIntervalSince1970: 1_800_000_000)),
                            tokens: LockedBox([]))
        AttributionCaptureProtocol.serveConfig(body(flag: true, token: "tok-1", etag: "\\\"e1\\\""))
        await sync.refresh(deviceId: "device-1")
        storage.removeObject(forKey: StorageKeys.sdkConfig)

        AttributionCaptureProtocol.serveConfig(body(flag: true, token: "tok-2", etag: "\\\"e2\\\""))
        await sync.refresh(deviceId: "device-1")

        XCTAssertEqual(storage.bodyWrites.get(), 2, "a cache a reset or drop removed must be restored")
    }

    func testAWithheldReceiptOverAStoredOneIsWrittenSoAnOfflineLaunchCannotAttributeToIt() async {
        let storage = CountingStorage()
        let sync = makeSync(storage, bus: DiagnosticBus(), clock: LockedBox(Date(timeIntervalSince1970: 1_800_000_000)),
                            tokens: LockedBox([]))
        AttributionCaptureProtocol.serveConfig(body(flag: true, token: "tok-1", etag: "\\\"e1\\\""))
        await sync.refresh(deviceId: "device-1")
        AttributionCaptureProtocol.serveConfig(
            #"{"data":{"config_version":"7","etag":"\"e2\"","assignment_token":null,"flags":{"f":true},"experiments":{"x":{"variant_key":"a","payload":{}}}}}"#)
        await sync.refresh(deviceId: "device-1")

        XCTAssertEqual(storage.bodyWrites.get(), 2)
        XCTAssertFalse(storage.data(forKey: StorageKeys.sdkConfig).flatMap { String(data: $0, encoding: .utf8) }?
            .contains("tok-1") == true)
    }

    // MARK: - Other writers of the same state

    private func poll(_ sync: ConfigSync, token: String, flag: Bool = true, device: String = "device-1") async {
        AttributionCaptureProtocol.serveConfig(body(flag: flag, token: token, etag: "\\\"\(token)\\\""))
        await sync.refresh(deviceId: device)
    }

    func testTheFirstServerBodyAfterALaunchCacheApplyIsWrittenThenLaterOnesAreNot() async throws {
        let storage = CountingStorage()
        storage.inner.set(Data(body(flag: true, token: "cached", etag: "\\\"c\\\"").utf8), forKey: StorageKeys.sdkConfig)
        storage.inner.set("1799999000", forKey: StorageKeys.sdkConfigCachedAt)
        storage.inner.set(try JSONEncoder().encode(ServerHeldUser.known(nil)), forKey: StorageKeys.sdkConfigFetchedUnder)
        let sync = makeSync(storage)
        await sync.start(deviceIdGetter: { "device-1" })
        await sync.stop()

        await poll(sync, token: "tok-1")
        await poll(sync, token: "tok-2")

        XCTAssertEqual(storage.bodyWrites.get(), 1, "the fingerprint is memory-only: the launch's first 200 writes, the next does not")
    }

    func testAnIdenticalPollAfterResetIsWrittenBack() async {
        let storage = CountingStorage()
        let gate = ConfigResetGate()
        let sync = makeSync(storage, gate: gate)
        await poll(sync, token: "tok-1")
        gate.reset {
            for key in [StorageKeys.sdkConfig, StorageKeys.sdkConfigCachedAt, StorageKeys.sdkConfigFetchedUnder,
                        StorageKeys.sdkConfigResolvedFor] { storage.removeObject(forKey: key) }
        }
        await poll(sync, token: "tok-2")
        XCTAssertEqual(storage.bodyWrites.get(), 2)
        XCTAssertNotNil(storage.data(forKey: StorageKeys.sdkConfigFetchedUnder))
    }

    func testAChangedLabelDeviceOrResolutionWithIdenticalFlagsIsRewritten() async {
        let storage = CountingStorage()
        let identity = LockedBox<ConfigIdentity>(.fetchedUnder(nil))
        let sync = makeSync(storage, identity: identity)
        await poll(sync, token: "tok-1")
        identity.set(.fetchedUnder("user-1"))
        await poll(sync, token: "tok-2")
        XCTAssertEqual(storage.bodyWrites.get(), 2, "a new label")
        await poll(sync, token: "tok-3", device: "device-2")
        XCTAssertEqual(storage.bodyWrites.get(), 3, "a new device")
        AttributionCaptureProtocol.configResolution = { _, _ in "resolved" }
        await poll(sync, token: "tok-4", device: "device-2")
        XCTAssertEqual(storage.bodyWrites.get(), 4, "resolution moved from absent to resolved")
        XCTAssertEqual(storage.string(forKey: StorageKeys.sdkConfigResolvedFor), "device-2")
        await poll(sync, token: "tok-5", device: "device-2")
        XCTAssertEqual(storage.bodyWrites.get(), 4, "and then nothing moved")
    }

    func testAnOwedRefetchRewritesTheBodySoARecreatedRowGetsItsToken() async {
        let storage = CountingStorage()
        let sync = makeSync(storage)
        await poll(sync, token: "tok-1")
        await poll(sync, token: "tok-2")
        XCTAssertEqual(storage.bodyWrites.get(), 1)
        AttributionCaptureProtocol.serveConfig(body(flag: true, token: "tok-3", etag: "\\\"t3\\\""))
        await sync.refetchUnconditionally(deviceId: "device-1")
        XCTAssertEqual(storage.bodyWrites.get(), 2)
        XCTAssertTrue(storage.data(forKey: StorageKeys.sdkConfig).flatMap { String(data: $0, encoding: .utf8) }?
            .contains("tok-3") == true)
    }

    func testAStoredLabelThatDoesNotMatchTheAppliedOneIsRewrittenNotJustPresent() async throws {
        let storage = CountingStorage()
        let sync = makeSync(storage)
        await poll(sync, token: "tok-1")
        storage.inner.set(try JSONEncoder().encode(ServerHeldUser.known("someone-else")),
                          forKey: StorageKeys.sdkConfigFetchedUnder)
        await poll(sync, token: "tok-2")
        XCTAssertEqual(storage.bodyWrites.get(), 2, "a present but mismatched label must not satisfy the skip guard")
        let label = storage.data(forKey: StorageKeys.sdkConfigFetchedUnder)
            .flatMap { try? JSONDecoder().decode(ServerHeldUser.self, from: $0) }
        XCTAssertEqual(label, .known(nil))
    }

    /// A body applied to memory only (persist held, or oversize) leaves the disk as it was, so the
    /// fingerprint of the older write must not vouch for it: the next identical body is written.
    func testAHeldPersistClearsTheFingerprint() async throws {
        let storage = CountingStorage()
        let identity = LockedBox<ConfigIdentity>(.fetchedUnder("user-b"))
        let sync = makeSync(storage, identity: identity)
        await poll(sync, token: "tok-1")
        XCTAssertEqual(storage.bodyWrites.get(), 1)
        let body = storage.data(forKey: StorageKeys.sdkConfig)
        let label = storage.data(forKey: StorageKeys.sdkConfigFetchedUnder)

        sync.dropPersistedCacheForUserChange(newUserId: "user-b")
        identity.set(.fetchedUnder(nil))
        await poll(sync, token: "tok-2")
        XCTAssertEqual(storage.bodyWrites.get(), 1, "held: nothing written")

        // Put the earlier body back, as if the drop had not happened, so only the fingerprint can skip.
        storage.inner.set(body, forKey: StorageKeys.sdkConfig)
        storage.inner.set(label, forKey: StorageKeys.sdkConfigFetchedUnder)
        identity.set(.fetchedUnder("user-b"))
        await poll(sync, token: "tok-3")
        XCTAssertEqual(storage.bodyWrites.get(), 2, "the held body cleared the fingerprint, so this one is written")
    }

    func testAnOversizeBodyClearsTheFingerprint() async throws {
        let storage = CountingStorage()
        let sync = makeSync(storage)
        await poll(sync, token: "tok-1")
        let body = storage.data(forKey: StorageKeys.sdkConfig)
        let label = storage.data(forKey: StorageKeys.sdkConfigFetchedUnder)

        let padding = String(repeating: "x", count: SDKDefaults.configCacheMaxBytes + 1)
        AttributionCaptureProtocol.serveConfig(
            #"{"data":{"config_version":"7","etag":"\"big\"","assignment_token":"tok-big","flags":{"f":true},"experiments":{"x":{"variant_key":"a","payload":{"pad":"\#(padding)"}}}}}"#)
        await sync.refresh(deviceId: "device-1")
        XCTAssertNil(storage.data(forKey: StorageKeys.sdkConfig), "an oversize body deletes the cached one")

        storage.inner.set(body, forKey: StorageKeys.sdkConfig)
        storage.inner.set(label, forKey: StorageKeys.sdkConfigFetchedUnder)
        await poll(sync, token: "tok-3")
        XCTAssertEqual(storage.bodyWrites.get(), 2, "the oversize body cleared the fingerprint, so this one is written")
    }

    // MARK: - Publishing (`flagChanges()` itself, not the crash mirror)

    private final class Harness: @unchecked Sendable {
        let gate = ExposureDecisionGate()
        let flags = FlagManager()
        let experiments = ExperimentManager(storage: InMemoryStorage())
        let publishes = LockedBox(0)
        private var listener: Task<Void, Never>?

        init() {
            let counter = publishes
            let stream = flags.changes()
            listener = Task { for await _ in stream { counter.mutate { $0 += 1 } } }
        }

        deinit { listener?.cancel() }

        /// Yields are delivered to the listener task asynchronously.
        func count() async -> Int {
            try? await Task.sleep(for: .milliseconds(40))
            return publishes.get()
        }

        func apply(_ flagValue: Bool, variant: String, under: ConfigIdentity = .fetchedUnder(nil), token: String?) {
            let assignment = try? JSONDecoder().decode(
                SDKExperimentAssignment.self, from: Data(#"{"variant_key":"\#(variant)","payload":{}}"#.utf8))
            gate.apply(
                flags: ["f": AnyCodable(flagValue)], assignments: assignment.map { ["x": $0] } ?? [:],
                appliedUnder: under, origin: .server(fetch: .max), assignmentToken: token as Any?,
                to: flags, experiments)
        }
    }

    func testIdenticalConfigsPublishOnceDespiteFreshTokens() async {
        let harness = Harness()
        for index in 1...3 { harness.apply(true, variant: "a", token: "tok-\(index)") }
        let count = await harness.count()
        XCTAssertEqual(count, 1, "only the first apply moves the values; the rest are polls")
    }

    func testAChangedFlagValuePublishes() async {
        let harness = Harness()
        harness.apply(true, variant: "a", token: "tok-1")
        harness.apply(false, variant: "a", token: "tok-2")
        let count = await harness.count()
        XCTAssertEqual(count, 2)
    }

    func testAChangedAssignmentPublishesWithTheFlagValuesUnchanged() async {
        let harness = Harness()
        harness.apply(true, variant: "a", token: "tok-1")
        harness.apply(true, variant: "b", token: "tok-2")
        let count = await harness.count()
        XCTAssertEqual(count, 2)
    }

    func testAMovedAppliedIdentityPublishesWithTheValuesUnchanged() async {
        let harness = Harness()
        harness.apply(true, variant: "a", under: .fetchedUnder(nil), token: "tok-1")
        harness.apply(true, variant: "a", under: .fetchedUnder("user-1"), token: "tok-2")
        let count = await harness.count()
        XCTAssertEqual(count, 2)
    }

    func testAHeldFlagExposureReleasedByARecoveredReceiptPublishes() async {
        let harness = Harness()
        harness.apply(true, variant: "a", token: nil)
        _ = harness.experiments.receipt(eventUserId: nil, flagKey: "f")
        harness.apply(true, variant: "a", token: "tok-1")
        let count = await harness.count()
        XCTAssertEqual(count, 2, "the released flag exposure re-fires on the next read, which needs a publish")
    }

    func testAHeldExperimentExposureReleasedByARecoveredReceiptPublishes() async {
        let harness = Harness()
        harness.apply(true, variant: "a", token: nil)
        _ = harness.experiments.resolve(experimentKey: "x") { _, _, _, set in
            _ = harness.experiments.receipt(set, eventUserId: nil, experimentKey: "x", variant: "a")
        }
        harness.apply(true, variant: "a", token: "tok-1")
        let count = await harness.count()
        XCTAssertEqual(count, 2, "same values and assignments, but the held experiment exposure was released")
        harness.apply(true, variant: "a", token: "tok-2")
        let after = await harness.count()
        XCTAssertEqual(after, 2, "and an ordinary poll afterwards publishes nothing")
    }
}
