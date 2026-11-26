import XCTest
@testable import SheepitKit

/// An identity switch that lands between a tracker's sample and its lock must not leave the
/// previous user's context on the new user's window (C9). The hook runs exactly in that gap.
final class PerformanceWindowRaceTests: IsolatedTestCase {
    private func context(token: String, user: String) -> PerfBatchContext {
        let manager = ContextManager(storage: InMemoryStorage())
        manager.setUserId(user)
        manager.setDeviceId("test-device")
        let captured = PerfBatchContext.capture(manager.eventContext(), appVersion: "1", receipt: AssignmentReceipt(token: token))
        var result = PerfBatchContext(platform: captured.platform, appVersion: captured.appVersion, buildNumber: "10",
            osVersion: captured.osVersion, deviceModel: captured.deviceModel, userId: captured.userId,
            sessionId: captured.sessionId, deviceId: captured.deviceId, country: captured.country,
            networkType: nil, activeFlags: nil)
        result.assignmentToken = captured.assignmentToken
        return result
    }

    func testASwitchBetweenTheSampleAndTheLockNeverShipsUserAsReceiptOnUserBsFrames() {
        let current = LockedBox(context(token: "receipt-a", user: "a"))
        let epoch = IdentityEpoch()
        let metrics = LockedBox<[PerformanceMetric]>([])
        let tracker = FrameTracker(slowFrameThresholdMs: 16, frozenFrameThresholdMs: 700,
            captureContext: { current.get() }, epoch: epoch, onMetric: { metric in metrics.mutate { $0.append(metric) } })
        tracker.recordFrame(durationMs: 5)
        // identify(b) lands after the sample of a and before the lock; b's first frame follows.
        tracker.testHookBeforeLock = {
            tracker.testHookBeforeLock = nil
            current.set(self.context(token: "receipt-b", user: "b"))
            epoch.advanceWindow()
            tracker.recordFrame(durationMs: 5)
        }
        tracker.reportSummary()
        let first = metrics.get().last
        XCTAssertEqual(first?.metricName, "frame_summary")
        XCTAssertNil(first?.context?.assignmentToken, "a's receipt must not ride b's frames")
        XCTAssertNotEqual(first?.context?.userId, "a")

        tracker.reportSummary()
        let second = metrics.get().last
        XCTAssertEqual(second?.context?.userId, "b", "the window is attributed once a sample of b's own lands")
        XCTAssertEqual(second?.context?.assignmentToken, "receipt-b")
    }

    func testASwitchBetweenTheSampleAndTheLockNeverMakesTheColdStartUserAs() {
        let current = LockedBox(context(token: "receipt-a", user: "a"))
        let epoch = IdentityEpoch()
        let metrics = LockedBox<[PerformanceMetric]>([])
        let tracker = StartupTracker(captureContext: { current.get() }, initialContext: current.get(), epoch: epoch,
            onMetric: { metric in metrics.mutate { $0.append(metric) } })
        tracker.testHookBeforeLock = {
            current.set(self.context(token: "receipt-b", user: "b"))
            epoch.advanceWindow()
        }
        tracker.markFirstFrame()
        let cold = metrics.get().first
        XCTAssertEqual(cold?.metricName, "cold_start")
        XCTAssertNil(cold?.context?.assignmentToken, "a's receipt must not ride a start that b's switch overtook")
        XCTAssertNotEqual(cold?.context?.userId, "a")
    }

    /// `epoch.window` sits behind another lock. A switch landing between two reads under the tracker's
    /// lock used to make the first call believe the window had not moved and the second that it had,
    /// dropping the pending warm start. One read decides both.
    func testASwitchAfterTheSingleWindowReadKeepsThePendingWarmStart() {
        let current = LockedBox(context(token: "receipt-a", user: "a"))
        let epoch = IdentityEpoch()
        let metrics = LockedBox<[PerformanceMetric]>([])
        let tracker = StartupTracker(captureContext: { current.get() }, initialContext: current.get(), epoch: epoch,
            onMetric: { metric in metrics.mutate { $0.append(metric) } })
        tracker.markWarmStart()
        tracker.testHookAfterWindowRead = {
            current.set(self.context(token: "receipt-b", user: "b"))
            epoch.advanceWindow()
        }
        tracker.markFirstFrame()
        XCTAssertEqual(metrics.get().first?.metricName, "warm_start",
                       "the window was read once, before the switch; a second read would drop the warm start")
    }

    private func contextWithoutDevice(token: String, user: String) -> PerfBatchContext {
        var result = context(token: token, user: user)
        result.deviceId = nil
        return result
    }

    /// Through the monitor, whose backfill stamps the LIVE identity and receipt on a nil context: a
    /// window that cannot be attributed (no device id) after an identity switch must ship anonymized.
    func testAnUnattributableWindowAfterASwitchShipsAnonymizedThroughTheMonitor() async throws {
        StubURLProtocol.reset()
        defer { StubURLProtocol.reset() }
        let current = LockedBox(contextWithoutDevice(token: "receipt-a", user: "a"))
        let http = HTTPClient(config: SheepitConfig(apiKey: "lp_pub_tst_" + String(repeating: "a", count: 64),
            apiUrl: "https://stub.invalid", retryAttempts: 1), log: Logger(debug: false),
            urlProtocolClasses: [StubURLProtocol.self])
        let monitor = PerformanceMonitor(http: http, context: ContextManager(storage: InMemoryStorage()),
            config: PerformanceConfig(enabled: true, startupTrackingEnabled: false, frameTrackingEnabled: true,
                memoryTrackingEnabled: false, anrThresholdMs: 600_000, maxBatchSize: 100),
            appVersionOverride: nil, log: Logger(debug: false), captureContext: { current.get() })
        await monitor.start()
        defer { Task { await monitor.stop() } }
        let trackers = await monitor.trackersForTesting()
        let frames = try XCTUnwrap(trackers.frame)
        for _ in 0..<3 { frames.recordFrame(durationMs: 5) }
        // identify(b): the device id is still unknown (a contended sample), the window restarts.
        current.set(contextWithoutDevice(token: "receipt-b", user: "b"))
        monitor.identitySwitched()
        frames.recordFrame(durationMs: 5)
        StubURLProtocol.stub = .status(200, body: "{}")
        frames.reportSummary()
        let deadline = Date().addingTimeInterval(10)
        var summaries: [[String: Any]] = []
        repeat {
            await monitor.flush()
            summaries = StubURLProtocol.requestBodies
                .compactMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
                .flatMap { ($0["batch"] as? [[String: Any]]) ?? [] }
                .filter { $0["metric_name"] as? String == "frame_summary" }
            if summaries.isEmpty { await Task.yield() }
        } while summaries.isEmpty && Date() < deadline
        XCTAssertFalse(summaries.isEmpty, "no frame_summary shipped")
        for summary in summaries {
            let ctx = summary["context"] as? [String: Any] ?? [:]
            XCTAssertNil(ctx["user_id"], "\(ctx)")
            XCTAssertNil(ctx["device_id"], "\(ctx)")
            XCTAssertNil(ctx["assignment_token"], "the live receipt must not be backfilled onto an unattributable window")
        }
    }
}
