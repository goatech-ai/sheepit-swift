import XCTest
@testable import SheepitKit

/// `$config_applied` (P1-5): one event per newly applied config version, stamped with the moment it
/// was applied, so the server can measure publish-to-apply latency
/// (`GET /v1/config-versions/apply-latency`). The wire contract is `config_version` as digits and
/// `source` as `network` | `launch_cache`; the server keeps the earliest apply per device and version.
final class ConfigAppliedEventTests: IsolatedTestCase {
    private static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        super.setUp()
        SharedSDKStorage.clear()
        AttributionCaptureProtocol.reset()
        AttributionCaptureProtocol.honorIfNoneMatch = true
        TeardownFlushes.install()
    }

    override func tearDown() async throws {
        await TeardownFlushes.drain(context: name)
        SharedSDKStorage.clear()
        AttributionCaptureProtocol.reset()
        try await super.tearDown()
    }

    private struct Applied: Equatable {
        let version: String
        let source: ConfigAppliedSource
        let at: Date
    }

    private func body(version: String, etag: String? = nil) -> String {
        let tag = etag ?? "v\(version)"
        return #"{"data":{"config_version":"\#(version)","etag":"\#(tag)","flags":{"f":true},"experiments":{}}}"#
    }

    private func makeSync(
        storage: StorageProvider = InMemoryStorage(),
        clock: LockedBox<Date> = LockedBox(ConfigAppliedEventTests.t0),
        applied: LockedBox<[Applied]>,
        configs: LockedBox<Int> = LockedBox(0),
        wireSink: Bool = true,
        resetGate: ConfigResetGate = ConfigResetGate(),
        sink: (@Sendable (String) -> Void)? = nil
    ) -> ConfigSync {
        let sync = ConfigSync(
            http: HTTPClient(
                config: SheepitConfig(apiKey: "lp_pub_tst_" + String(repeating: "a", count: 64),
                                      apiUrl: "https://stub.invalid", retryAttempts: 1),
                log: Logger(debug: false),
                urlProtocolClasses: [AttributionCaptureProtocol.self]),
            storage: storage,
            refreshInterval: 3600,
            log: Logger(debug: false),
            resetGate: resetGate,
            now: { clock.get() },
            identityProvider: { (.fetchedUnder(nil), 0) },
            onConfig: { _, _, _ in configs.mutate { $0 += 1 } }
        )
        if wireSink {
            sync.setVersionSink { version, source, at in
                applied.mutate { $0.append(Applied(version: version, source: source, at: at)) }
                sink?(version)
                return true
            }
        }
        return sync
    }

    private func seedLaunchCache(_ storage: StorageProvider, version: String, stampedAt: Date) {
        storage.set(Data(body(version: version).utf8), forKey: StorageKeys.sdkConfig)
        storage.set(String(stampedAt.timeIntervalSince1970), forKey: StorageKeys.sdkConfigCachedAt)
    }

    func testANetworkApplyReportsOnceWithTheApplyMoment() async {
        let applied = LockedBox<[Applied]>([])
        let sync = makeSync(applied: applied)
        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await sync.refresh(deviceId: "device-1")
        XCTAssertEqual(applied.get(), [Applied(version: "42", source: .network, at: Self.t0)])
    }

    func testA304ReportsNothing() async {
        let applied = LockedBox<[Applied]>([])
        let configs = LockedBox(0)
        let sync = makeSync(applied: applied, configs: configs)
        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await sync.refresh(deviceId: "device-1")
        await sync.refresh(deviceId: "device-1")
        XCTAssertEqual(configs.get(), 1, "precondition: the second answer was a 304, not an applied body")
        XCTAssertEqual(applied.get().count, 1)
    }

    func testAnUnchangedVersionAnsweredAsAFull200ReportsNothing() async {
        AttributionCaptureProtocol.honorIfNoneMatch = false
        let applied = LockedBox<[Applied]>([])
        let configs = LockedBox(0)
        let sync = makeSync(applied: applied, configs: configs)
        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await sync.refresh(deviceId: "device-1")
        await sync.refresh(deviceId: "device-1")
        await sync.refresh(deviceId: "device-1")
        XCTAssertEqual(configs.get(), 3, "precondition: every poll applied a full 200")
        XCTAssertEqual(applied.get().map(\.version), ["42"])
    }

    func testANewVersionReportsAgain() async {
        let applied = LockedBox<[Applied]>([])
        let clock = LockedBox(Self.t0)
        let sync = makeSync(clock: clock, applied: applied)
        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await sync.refresh(deviceId: "device-1")
        clock.set(Self.t0.addingTimeInterval(90))
        AttributionCaptureProtocol.serveConfig(body(version: "43"))
        await sync.refresh(deviceId: "device-1")
        XCTAssertEqual(applied.get(), [
            Applied(version: "42", source: .network, at: Self.t0),
            Applied(version: "43", source: .network, at: Self.t0.addingTimeInterval(90)),
        ])
    }

    func testTheLaunchCacheReportsLaunchCacheAndALaterFetchOfTheSameVersionReportsNothing() async {
        let storage = InMemoryStorage()
        seedLaunchCache(storage, version: "42", stampedAt: Self.t0.addingTimeInterval(-3600))
        let applied = LockedBox<[Applied]>([])
        let sync = makeSync(storage: storage, applied: applied)
        sync.applyLaunchCache(deviceId: "device-1")
        XCTAssertEqual(applied.get(), [Applied(version: "42", source: .launchCache, at: Self.t0)])

        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await sync.refresh(deviceId: "device-1")
        XCTAssertEqual(applied.get().count, 1, "launch_cache N then network N must report once")

        AttributionCaptureProtocol.serveConfig(body(version: "43"))
        await sync.refresh(deviceId: "device-1")
        XCTAssertEqual(applied.get().map(\.version), ["42", "43"])
    }

    /// A rotating `reset()` that lands between the sink and the persist (here: inside the sink, the
    /// way a host `onEvent` handler can) clears the key under the gate. The persist that follows must
    /// not put the old device's version back, or the new device skips its first apply.
    func testARotatingResetInsideTheSinkIsNotOverwrittenByThePersist() async {
        AttributionCaptureProtocol.honorIfNoneMatch = false
        let storage = InMemoryStorage()
        let gate = ConfigResetGate()
        let applied = LockedBox<[Applied]>([])
        let rotated = LockedBox(false)
        let sync = makeSync(storage: storage, applied: applied, resetGate: gate, sink: { _ in
            guard !rotated.get() else { return }
            rotated.set(true)
            gate.reset { storage.removeObject(forKey: StorageKeys.sdkConfigAppliedVersion) }
        })
        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await sync.refresh(deviceId: "device-old")
        XCTAssertTrue(rotated.get(), "precondition: the reset ran inside the sink")
        XCTAssertNil(storage.string(forKey: StorageKeys.sdkConfigAppliedVersion), "the persist resurrected the cleared key")

        await sync.refresh(deviceId: "device-new")
        XCTAssertEqual(applied.get().map(\.version), ["42", "42"], "the new device's first apply of the same version was skipped")
    }

    /// The persist is gated on the token the APPLY ran under, not one read when the report goes out:
    /// an apply that waited for the sink across a rotating reset must not write its version back.
    func testAPendingApplyReplayedAfterARotatingResetDoesNotPersistItsVersion() async {
        AttributionCaptureProtocol.honorIfNoneMatch = false
        let storage = InMemoryStorage()
        let gate = ConfigResetGate()
        let applied = LockedBox<[Applied]>([])
        let sync = makeSync(storage: storage, applied: applied, wireSink: false, resetGate: gate)
        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await sync.refresh(deviceId: "device-old")
        gate.reset { storage.removeObject(forKey: StorageKeys.sdkConfigAppliedVersion) }

        sync.setVersionSink { version, source, at in
            applied.mutate { $0.append(Applied(version: version, source: source, at: at)) }
            return true
        }

        XCTAssertEqual(applied.get().map(\.version), ["42"], "precondition: the pending apply was replayed")
        XCTAssertNil(storage.string(forKey: StorageKeys.sdkConfigAppliedVersion),
                     "a replay across a rotating reset wrote the old device's version back")
    }

    /// The kept body belongs to the fresh device (its refetch landed first), so its reported-version
    /// key is its own too: clearing it would re-report the version as `launch_cache` on relaunch.
    func testReplacementKeepsTheAppliedVersionWhenTheBodyIsTheFreshDevicesOwn() {
        let storage = InMemoryStorage()
        seedLaunchCache(storage, version: "42", stampedAt: Self.t0.addingTimeInterval(-3600))
        storage.set("device-fresh", forKey: StorageKeys.sdkConfigResolvedFor)
        storage.set("42", forKey: StorageKeys.sdkConfigAppliedVersion)
        let sync = makeSync(storage: storage, applied: LockedBox([]))

        sync.dropPersistedCacheForDeviceReplacement(freshId: "device-fresh")

        XCTAssertEqual(storage.string(forKey: StorageKeys.sdkConfigAppliedVersion), "42")
        XCTAssertNotNil(storage.data(forKey: StorageKeys.sdkConfig), "precondition: the fresh device's body is kept")
        let relaunch = LockedBox<[Applied]>([])
        makeSync(storage: storage, applied: relaunch).applyLaunchCache(deviceId: "device-fresh")
        XCTAssertEqual(relaunch.get(), [], "the fresh device's own apply was re-reported on relaunch")
    }

    func testReplacementClearsTheAppliedVersionWhenTheBodyIsTheOldDevices() {
        let storage = InMemoryStorage()
        seedLaunchCache(storage, version: "42", stampedAt: Self.t0.addingTimeInterval(-3600))
        storage.set("device-old", forKey: StorageKeys.sdkConfigResolvedFor)
        storage.set("42", forKey: StorageKeys.sdkConfigAppliedVersion)
        let sync = makeSync(storage: storage, applied: LockedBox([]))

        sync.dropPersistedCacheForDeviceReplacement(freshId: "device-fresh")

        XCTAssertNil(storage.string(forKey: StorageKeys.sdkConfigAppliedVersion))
        XCTAssertNil(storage.data(forKey: StorageKeys.sdkConfig))
    }

    func testARelaunchOnTheSameCachedVersionReportsNothing() {
        let storage = InMemoryStorage()
        seedLaunchCache(storage, version: "42", stampedAt: Self.t0.addingTimeInterval(-3600))
        let first = LockedBox<[Applied]>([])
        makeSync(storage: storage, applied: first).applyLaunchCache(deviceId: "device-1")
        XCTAssertEqual(first.get().count, 1)

        let second = LockedBox<[Applied]>([])
        makeSync(storage: storage, applied: second).applyLaunchCache(deviceId: "device-1")
        XCTAssertEqual(second.get(), [], "every launch on one cache must not re-report it")
    }

    /// Queued before persisted: while the sink runs the version is not yet stored, so a death inside
    /// it re-reports on the next launch (the server dedupes) instead of losing the sample.
    func testTheVersionIsPersistedOnlyAfterTheEventIsQueued() {
        let storage = InMemoryStorage()
        seedLaunchCache(storage, version: "42", stampedAt: Self.t0.addingTimeInterval(-3600))
        let sync = makeSync(storage: storage, applied: LockedBox([]))
        let seenDuringSink = LockedBox<String??>(nil)
        sync.setVersionSink { _, _, _ in
            seenDuringSink.set(.some(storage.string(forKey: StorageKeys.sdkConfigAppliedVersion)))
            return true
        }
        sync.applyLaunchCache(deviceId: "device-1")
        XCTAssertEqual(seenDuringSink.get(), .some(nil), "the version was stored before the event was queued")
        XCTAssertEqual(storage.string(forKey: StorageKeys.sdkConfigAppliedVersion), "42")
    }

    func testAVersionTheServerCannotCastIsNeverSent() async {
        let applied = LockedBox<[Applied]>([])
        let configs = LockedBox(0)
        let sync = makeSync(applied: applied, configs: configs)
        for bad in ["", "v7", "-1", "7.5", String(repeating: "9", count: 19)] {
            AttributionCaptureProtocol.serveConfig(body(version: bad, etag: "e\(bad.count)\(bad.hashValue)"))
            await sync.refresh(deviceId: "device-1")
        }
        XCTAssertEqual(configs.get(), 5, "precondition: every one of those bodies was applied")
        XCTAssertEqual(applied.get(), [])
        XCTAssertTrue(ConfigSync.isReportableVersion(String(repeating: "9", count: 18)))
    }

    /// A refused event (destroyed client) must not spend the version: the next launch, or the next
    /// apply of it, still reports.
    func testAVersionTheSinkRefusedIsNotRecordedAsReported() async {
        let storage = InMemoryStorage()
        let refusing = makeSync(storage: storage, applied: LockedBox([]), wireSink: false)
        let offered = LockedBox<[String]>([])
        refusing.setVersionSink { version, _, _ in
            offered.mutate { $0.append(version) }
            return false
        }
        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await refusing.refresh(deviceId: "device-1")
        XCTAssertEqual(offered.get(), ["42"], "precondition: the sink was offered the version")
        XCTAssertNil(storage.string(forKey: StorageKeys.sdkConfigAppliedVersion), "a refused event was recorded as reported")

        let applied = LockedBox<[Applied]>([])
        let next = makeSync(storage: storage, applied: applied)
        AttributionCaptureProtocol.serveConfig(body(version: "42", etag: "again"))
        await next.refresh(deviceId: "device-1")
        XCTAssertEqual(applied.get().map(\.version), ["42"])
    }

    /// The launch apply (caller's thread) and a fetch (actor) can both hold version 42 while the
    /// sink is still running outside the lock; the in-flight marker makes the second one report nothing.
    func testAConcurrentLaunchApplyAndNetworkApplyOfOneVersionReportOnce() async {
        let storage = InMemoryStorage()
        seedLaunchCache(storage, version: "42", stampedAt: Self.t0.addingTimeInterval(-3600))
        let sync = makeSync(storage: storage, applied: LockedBox([]), wireSink: false)
        let calls = LockedBox(0)
        let entered = expectation(description: "sink entered")
        let release = DispatchSemaphore(value: 0)
        sync.setVersionSink { _, _, _ in
            calls.mutate { $0 += 1 }
            entered.fulfill()
            release.wait()
            return true
        }
        let launched = expectation(description: "launch apply returned")
        DispatchQueue.global().async {
            sync.applyLaunchCache(deviceId: "device-1")
            launched.fulfill()
        }
        await fulfillment(of: [entered], timeout: 5)
        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await sync.refresh(deviceId: "device-1")
        release.signal()
        await fulfillment(of: [launched], timeout: 5)
        XCTAssertEqual(calls.get(), 1, "the same version was reported by both appliers")
    }

    /// A refetch can finish before `SheepitClient.init` wires the sink: the apply waits for it.
    func testAnApplyBeforeTheSinkIsWiredIsReportedWhenItIs() async {
        let storage = InMemoryStorage()
        let applied = LockedBox<[Applied]>([])
        let sync = makeSync(storage: storage, applied: applied, wireSink: false)
        AttributionCaptureProtocol.serveConfig(body(version: "42"))
        await sync.refresh(deviceId: "device-1")
        XCTAssertEqual(applied.get(), [], "precondition: nobody was listening")
        XCTAssertNil(storage.string(forKey: StorageKeys.sdkConfigAppliedVersion))

        sync.setVersionSink { version, source, at in
            applied.mutate { $0.append(Applied(version: version, source: source, at: at)) }
            return true
        }
        XCTAssertEqual(applied.get(), [Applied(version: "42", source: .network, at: Self.t0)])
        XCTAssertEqual(storage.string(forKey: StorageKeys.sdkConfigAppliedVersion), "42")
    }

    // MARK: - Through the client

    /// The event the host's queue holds carries the apply moment as its timestamp, not the moment it
    /// is queued or flushed, and exactly the two contract properties.
    func testTheClientQueuesTheEventStampedWithTheApplyMoment() throws {
        let launch = Date(timeIntervalSince1970: 1_800_000_000)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: SharedSDKStorage.suite))
        defaults.set(Data(body(version: "7").utf8), forKey: SharedSDKStorage.slot(StorageKeys.sdkConfig))
        defaults.set(String(launch.addingTimeInterval(-3600).timeIntervalSince1970),
                     forKey: SharedSDKStorage.slot(StorageKeys.sdkConfigCachedAt))
        let client = SheepitClient.createForTesting(
            config: SheepitConfig(apiKey: "lp_pub_tst_" + String(repeating: "a", count: 64),
                                  apiUrl: "https://stub.invalid", flushInterval: 3600, configRefreshInterval: 3600,
                                  retryAttempts: 1, crashes: CrashConfig(enabled: false)),
            now: { launch }, urlProtocolClasses: [OfflineURLProtocol.self])
        defer { client.destroy() }

        let events = client.drainQueuedEventsForTesting().filter { $0.eventName == "$config_applied" }
        let event = try XCTUnwrap(events.first)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(event.timestamp, SheepitClient.formatEventTimestamp(launch))
        XCTAssertEqual(event.eventProperties?["config_version"]?.value as? String, "7")
        XCTAssertEqual(event.eventProperties?["source"]?.value as? String, "launch_cache")
    }
}
