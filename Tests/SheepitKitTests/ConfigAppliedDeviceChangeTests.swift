import XCTest
@testable import SheepitKit

/// `$config_applied` is reported once per (device, version), and the last reported version is kept
/// in `gt_config_applied_version`. A fresh device must report its first apply, so the key goes with
/// the device (`reset()` rotation, C5 replacement); a `reset()` that keeps the device keeps the key,
/// because the server already holds that device's apply and a repeat is only noise.
final class ConfigAppliedDeviceChangeTests: IsolatedTestCase {
    private static let oldDevice = "dev_old_device"
    private static let newDevice = "dev_rotated_device"
    private static let body = #"{"data":{"config_version":"7","etag":"\"v7\"","flags":{"f":true},"experiments":{}}}"#

    /// Same version 7, other ETags: a body the stub does not answer with a 304 to the held validator.
    private static let erasedBody = #"{"data":{"config_version":"7","etag":"\"u7\"","flags":{"f":false},"experiments":{}}}"#
    private static let freshBody = #"{"data":{"config_version":"7","etag":"\"f7\"","flags":{"f":true},"experiments":{}}}"#

    override func setUp() {
        super.setUp()
        SharedSDKStorage.clear()
        AttributionCaptureProtocol.reset()
        SharedSDKStorage.markRegistered(Self.oldDevice)
        AttributionCaptureProtocol.registerDeviceId = Self.newDevice
        TeardownFlushes.install()
    }

    override func tearDown() async throws {
        await TeardownFlushes.drain(context: name)
        SharedSDKStorage.clear()
        AttributionCaptureProtocol.reset()
        try await super.tearDown()
    }

    private func makeClient() -> SheepitClient {
        let client = SheepitClient.createForTesting(
            config: SheepitConfig(
                apiKey: "lp_pub_tst_" + String(repeating: "a", count: 64),
                apiUrl: "https://stub.invalid",
                flushInterval: 3600, flushSize: 1000, configRefreshInterval: 3600, retryAttempts: 1,
                crashes: CrashConfig(enabled: false)),
            now: { Date() },
            urlProtocolClasses: [AttributionCaptureProtocol.self])
        client.deviceRotationRetryDelayForTesting = { _ in .milliseconds(20) }
        return client
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    private func applied(_ client: SheepitClient) -> [EnrichedEvent] {
        client.drainQueuedEventsForTesting().filter { $0.eventName == "$config_applied" }
    }

    /// A started client whose first apply (version 7, network) is already queued and drained.
    private func startedAndReported() async -> SheepitClient {
        AttributionCaptureProtocol.serveConfig(Self.body)
        let client = makeClient()
        let reported = await waitUntil { client.queuedEventNamesForTesting().contains("$config_applied") }
        XCTAssertTrue(reported, "precondition: the first apply was reported")
        XCTAssertEqual(applied(client).count, 1)
        return client
    }

    func testResetThatRotatesTheDeviceReportsTheFreshDevicesFirstApply() async {
        let client = await startedAndReported()
        defer { client.destroy() }
        client.identify(userId: "user-a-\(UUID().uuidString)")
        await client.awaitIdentityPostForTesting()

        client.reset()

        let again = await waitUntil { client.queuedEventNamesForTesting().contains("$config_applied") }
        XCTAssertTrue(again, "the rotated device's first apply of the same version was never reported")
        XCTAssertEqual(client.status().deviceId, Self.newDevice)
    }

    func testResetThatKeepsTheDeviceDoesNotReportTheSameVersionAgain() async {
        UserDefaults(suiteName: SharedSDKStorage.suite)?.set(
            try? JSONEncoder().encode(ServerHeldUser.known(nil)), forKey: SharedSDKStorage.slot(StorageKeys.serverHeldUser))
        let client = await startedAndReported()
        defer { client.destroy() }

        client.reset()
        await client.refreshConfigForTesting()

        XCTAssertEqual(client.status().deviceId, Self.oldDevice, "precondition: no rotation")
        XCTAssertEqual(applied(client).count, 0, "the same device re-reported a version the server already holds")
        XCTAssertEqual(
            UserDefaults(suiteName: SharedSDKStorage.suite)?.string(forKey: SharedSDKStorage.slot(StorageKeys.sdkConfigAppliedVersion)),
            "7")
    }

    func testReplacingAnErasedDeviceReportsTheFreshDevicesFirstApply() async {
        let erased = LockedBox(false)
        AttributionCaptureProtocol.configResponder = { id, hasRow in
            if id == Self.oldDevice { return erased.get() ? (Self.erasedBody, "unknown_device") : (Self.body, "resolved") }
            return hasRow ? (Self.freshBody, "resolved") : (Self.erasedBody, "unknown_device")
        }
        AttributionCaptureProtocol.echoRegisteredDeviceId = true
        let client = makeClient()
        defer { client.destroy() }
        let first = await waitUntil { client.queuedEventNamesForTesting().contains("$config_applied") }
        XCTAssertTrue(first, "precondition: the first apply was reported")
        XCTAssertEqual(applied(client).count, 1)

        erased.set(true)
        await client.refreshConfigForTesting()

        let swapped = await waitUntil { client.status().deviceId != Self.oldDevice }
        XCTAssertTrue(swapped, "precondition: C5 replaced the erased device")
        let reported = await waitUntil { client.queuedEventNamesForTesting().contains("$config_applied") }
        XCTAssertTrue(reported, "the replacement device's first apply of the same version was never reported")
    }
}
