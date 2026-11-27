import XCTest
@testable import SheepitKit

/// Offline capacity configuration, clamp diagnostics and persisted oldest-first eviction.
final class OfflineQueueConfigurationTests: IsolatedTestCase {
    override func setUp() {
        super.setUp()
        SharedSDKStorage.clear()
        StubURLProtocol.reset()
        TeardownFlushes.install()
    }

    override func tearDown() async throws {
        await TeardownFlushes.drain(context: name)
        SharedSDKStorage.clear()
        StubURLProtocol.reset()
    }

    private func config(capacity: Int = 500) -> SheepitConfig {
        SheepitConfig(
            apiKey: "lp_pub_tst_\(String(repeating: "a", count: 64))",
            apiUrl: "https://stub.invalid",
            flushSize: 1000,
            maxOfflineQueueSize: capacity,
            crashes: CrashConfig(enabled: false)
        )
    }

    func testDefaultOfflineCapacityRemains500() {
        let config = SheepitConfig(apiKey: "lp_pub_tst_\(String(repeating: "a", count: 64))")
        XCTAssertEqual(config.maxOfflineQueueSize, 500)
        XCTAssertEqual(OfflineQueue(storage: InMemoryStorage()).capacity, 500)
    }

    func testCustomCapacityEvictsOldestAndPersistsNewestInOrder() {
        let storage = InMemoryStorage()
        let bus = DiagnosticBus()
        let queue = OfflineQueue(storage: storage, maxSize: config(capacity: 100).maxOfflineQueueSize, diagnostics: bus)
        let events = (0..<150).map { makeStubEvent(name: "e\($0)") }
        queue.enqueue(Array(events.prefix(75)))
        queue.enqueue(Array(events.suffix(75)))

        XCTAssertEqual(queue.capacity, 100)
        XCTAssertEqual(queue.peek().map(\.eventId), events.suffix(100).map(\.eventId))
        XCTAssertEqual(OfflineQueue(storage: storage, maxSize: 100).peek().map(\.eventId), events.suffix(100).map(\.eventId))
        let trim = bus.getRecentDiagnostics().first { $0.code == "offline_queue.trimmed" }
        XCTAssertEqual(trim?.data?["max_size"]?.value as? Int, 100)
        XCTAssertEqual(trim?.data?["dropped_count"]?.value as? Int, 50)
        XCTAssertFalse(bus.getRecentDiagnostics().contains { $0.code == "offline_queue.capacity_clamped" })
    }

    func testConfigInitializerClampsAndReportsOriginalRequestAtClientCreation() {
        for (requested, expected) in [(Int.min, 100), (1, 100), (2001, 2000), (Int.max, 2000)] {
            let cfg = config(capacity: requested)
            XCTAssertEqual(cfg.maxOfflineQueueSize, expected)
            let client = SheepitClient.constructOnlyForTesting(config: cfg)
            let diagnostic = client.getRecentDiagnostics().first { $0.code == "offline_queue.capacity_clamped" }
            XCTAssertEqual(diagnostic?.data?["requested_size"]?.value as? Int, requested)
            XCTAssertEqual(diagnostic?.data?["max_size"]?.value as? Int, expected)
            client.destroy()
        }
    }

    func testValidMutationClearsInitializerClampDiagnostic() {
        var cfg = config(capacity: 1)
        cfg.maxOfflineQueueSize = 150
        let client = SheepitClient.constructOnlyForTesting(config: cfg)
        XCTAssertEqual(cfg.maxOfflineQueueSize, 150)
        XCTAssertFalse(client.getRecentDiagnostics().contains { $0.code == "offline_queue.capacity_clamped" })
        client.destroy()
    }

    func testClampAtBothEndsReportsRequestedAndEffectiveSizes() {
        for (requested, expected) in [(Int.min, 100), (0, 100), (2001, 2000), (Int.max, 2000)] {
            let bus = DiagnosticBus()
            let observed = LockedBox<[DiagnosticEvent]>([])
            bus.subscribe { event in observed.mutate { $0.append(event) } }
            let queue = OfflineQueue(storage: InMemoryStorage(), maxSize: requested, diagnostics: bus)
            XCTAssertEqual(queue.capacity, expected)
            let clamped = bus.getRecentDiagnostics().filter { $0.code == "offline_queue.capacity_clamped" }
            XCTAssertEqual(clamped.count, 1)
            XCTAssertEqual(clamped.first?.data?["requested_size"]?.value as? Int, requested)
            XCTAssertEqual(clamped.first?.data?["max_size"]?.value as? Int, expected)
            XCTAssertEqual(observed.get().filter { $0.code == "offline_queue.capacity_clamped" }.count, 1)
        }
    }

    func testValidBoundaryCapacitiesDoNotEmitClampDiagnostic() {
        for capacity in [100, 2000] {
            let bus = DiagnosticBus()
            let queue = OfflineQueue(storage: InMemoryStorage(), maxSize: capacity, diagnostics: bus)
            XCTAssertEqual(queue.capacity, capacity)
            XCTAssertTrue(bus.getRecentDiagnostics().isEmpty)
        }
    }

    func testClientUsesCustomOfflineCapacityDuringFailedDelivery() async {
        StubURLProtocol.stub = .status(429, body: "{}", headers: ["Retry-After": "3600"])
        let client = SheepitClient.createForTesting(
            config: config(capacity: 100), now: { Date() },
            urlProtocolClasses: [StubURLProtocol.self], beginsWork: false
        )
        defer { client.destroy() }
        for index in 0..<150 { client.track("e\(index)") }

        await client.flush()

        // Disk takes the oldest 100 (its capacity); the other 50 go back to memory. Nothing is
        // dropped: a failed flush must not evict past the offline capacity (0.11.0 retention).
        XCTAssertEqual(client.status().offlineQueueDepth, 100)
        XCTAssertEqual(client.queuedDepthExcludingConfigApplied(), 51, "150 tracked + the automatic $session_start")
        let defaults = UserDefaults(suiteName: SharedSDKStorage.suite)
        let data = defaults?.data(forKey: SharedSDKStorage.key(StorageKeys.offlineQueue, for: config(capacity: 100)))
        let kept = data.flatMap { try? JSONDecoder().decode([EnrichedEvent].self, from: $0) }
        XCTAssertEqual(kept?.map(\.eventName), ["$session_start"] + (0..<99).map { "e\($0)" })
    }

    func testDefaultsKeepEveryEventAcrossOneFailedFlush() async {
        // Regression: with the defaults (maxQueueSize 1000, maxOfflineQueueSize 500) one
        // retryable failure used to persist all 1000 into a 500-slot disk queue and drop 500.
        StubURLProtocol.stub = .status(503, body: "{}", headers: [:])
        let client = SheepitClient.createForTesting(
            config: config(capacity: 500), now: { Date() },
            urlProtocolClasses: [StubURLProtocol.self], beginsWork: false
        )
        defer { client.destroy() }
        for index in 0..<999 { client.track("d\(index)") }  // + $session_start = 1000, the default maxQueueSize

        await client.flush()

        XCTAssertEqual(client.status().offlineQueueDepth + client.queuedDepthExcludingConfigApplied(), 1000, "nothing dropped")
        XCTAssertEqual(client.status().offlineQueueDepth, 500)
    }

    func testOfflineCapacityDoesNotCapHealthyLiveDelivery() async throws {
        StubURLProtocol.stub = .status(202, body: #"{"data":{"accepted":100}}"#)
        let queue = EventQueue(maxSize: 1000)
        let offline = OfflineQueue(storage: InMemoryStorage(), maxSize: 100)
        let cfg = config(capacity: 100)
        let transport = Transport(
            http: HTTPClient(config: cfg, log: Logger(debug: false), urlProtocolClasses: [StubURLProtocol.self]),
            queue: queue, offlineQueue: offline, connectivity: ConnectivityMonitor(), log: Logger(debug: false)
        )
        (0..<150).forEach { queue.add(makeStubEvent(name: "e\($0)")) }
        await transport.flush()
        let sent = try StubURLProtocol.requestBodies.flatMap { data -> [[String: Any]] in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try XCTUnwrap(body["batch"] as? [[String: Any]])
        }
        XCTAssertEqual(sent.count, 150)
        XCTAssertEqual(queue.size(), 0)
        XCTAssertEqual(offline.size(), 0)
    }

    func testFullOfflineBacklogCannotStarveHealthyLiveDelivery() async throws {
        StubURLProtocol.stub = .status(202, body: #"{"data":{"accepted":100}}"#)
        let queue = EventQueue(maxSize: 1000)
        let offline = OfflineQueue(storage: InMemoryStorage(), maxSize: 100)
        offline.enqueue((0..<100).map { makeStubEvent(name: "old\($0)") })
        let transport = Transport(
            http: HTTPClient(config: config(), log: Logger(debug: false), urlProtocolClasses: [StubURLProtocol.self]),
            queue: queue, offlineQueue: offline, connectivity: ConnectivityMonitor(), log: Logger(debug: false)
        )
        (0..<50).forEach { queue.add(makeStubEvent(name: "live\($0)")) }
        await transport.flush()
        let sent = try StubURLProtocol.requestBodies.flatMap { data -> [[String: Any]] in
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try XCTUnwrap(body["batch"] as? [[String: Any]])
        }
        XCTAssertEqual(sent.count, 150)
        XCTAssertEqual(queue.size(), 0)
        XCTAssertEqual(offline.size(), 0)
    }

    func testLowerLimitTrimsPersistedBacklogBeforeStartupWork() throws {
        let cfg = config(capacity: 100)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: SharedSDKStorage.suite))
        let key = SharedSDKStorage.key(StorageKeys.offlineQueue, for: cfg)
        let events = (0..<150).map { makeStubEvent(name: "e\($0)") }
        let original = try JSONEncoder().encode(events)
        defaults.set(original, forKey: key)
        let snapshots = LockedBox<[[String]]>([])
        var observedConfig = cfg
        observedConfig.onDiagnostic = { event in
            guard event.code == "offline_queue.trimmed",
                  let data = UserDefaults(suiteName: SharedSDKStorage.suite)?.data(forKey: key),
                  let kept = try? JSONDecoder().decode([EnrichedEvent].self, from: data) else { return }
            snapshots.mutate { $0.append(kept.map(\.eventId)) }
        }
        StubURLProtocol.stub = .status(429, body: "{}", headers: ["Retry-After": "3600"])
        let client = SheepitClient.createForTesting(
            config: observedConfig, now: { Date() }, urlProtocolClasses: [StubURLProtocol.self], beginsWork: false
        )
        defer { client.destroy() }
        XCTAssertEqual(defaults.data(forKey: key), original, "unpublished candidates remain read-only")
        client.beginWorkForTesting()
        XCTAssertEqual(snapshots.get().first, events.suffix(100).map(\.eventId))
        let trim = client.getRecentDiagnostics().first { $0.code == "offline_queue.trimmed" }
        XCTAssertEqual(trim?.data?["dropped_count"]?.value as? Int, 50)
    }

    func testInertClientNeverTrimsPersistedBacklog() throws {
        var cfg = config(capacity: 100)
        cfg = SheepitConfig(apiKey: "lp_sec_tst_\(String(repeating: "a", count: 64))", apiUrl: cfg.apiUrl,
                            maxOfflineQueueSize: 100, crashes: CrashConfig(enabled: false))
        let defaults = try XCTUnwrap(UserDefaults(suiteName: SharedSDKStorage.suite))
        let key = SharedSDKStorage.key(StorageKeys.offlineQueue, for: cfg)
        let original = try JSONEncoder().encode((0..<150).map { makeStubEvent(name: "e\($0)") })
        defaults.set(original, forKey: key)
        let client = SheepitClient.constructOnlyForTesting(config: cfg)
        client.beginWorkForTesting()
        XCTAssertEqual(defaults.data(forKey: key), original)
        client.destroy()
    }

    func testClientClampsMutatedConfigAndBuffersDiagnostic() {
        for (requested, expected) in [(0, 100), (Int.max, 2000)] {
            var config = config()
            config.maxOfflineQueueSize = requested
            let client = SheepitClient.constructOnlyForTesting(config: config)
            let clamped = client.getRecentDiagnostics().filter { $0.code == "offline_queue.capacity_clamped" }
            XCTAssertEqual(clamped.count, 1)
            XCTAssertEqual(clamped.first?.data?["requested_size"]?.value as? Int, requested)
            XCTAssertEqual(clamped.first?.data?["max_size"]?.value as? Int, expected)
            client.destroy()
        }
    }
}
