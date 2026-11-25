import XCTest
import SheepitCrashHandler
@testable import SheepitKit

/// What a `track` crash breadcrumb carries: the event name plus at most two allowlisted
/// values, a category of `sdk` for `$` events, and a message that fits the C ring slot.
/// Memory 0 is covered at the bottom (`CrashReportReader`).
final class TrackBreadcrumbDetailTests: IsolatedTestCase {
    private var dir: URL!

    override func setUp() {
        super.setUp()
        SharedSDKStorage.clear()
        TeardownFlushes.install()
        dir = CrashFixtures.tempDirectory("track-breadcrumb")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: dir)
        await TeardownFlushes.drain(context: name)
        SharedSDKStorage.clear()
        try await super.tearDown()
    }

    private func crumbs(after body: (SheepitClient) -> Void) -> [SheepitBreadcrumb] {
        let client = SheepitClient.constructOnlyForTesting(config: SheepitConfig(
            apiKey: "lp_pub_tst_\(String(repeating: "a", count: 64))",
            apiUrl: "http://127.0.0.1:1",
            retryAttempts: 1,
            crashes: CrashConfig(enabled: false)
        ))
        defer { client.destroy() }
        let seen = LockedBox<[SheepitBreadcrumb]>([])
        client.breadcrumbHookForTesting.value = { crumb in seen.mutate { $0.append(crumb) } }
        body(client)
        return seen.get()
    }

    func testExposureBreadcrumbCarriesTheFlagKey() {
        let seen = crumbs { $0.track("$flag_exposure", properties: ["flag_key": "new_checkout", "flag_value": true]) }
        XCTAssertEqual(seen.map(\.message).last, "$flag_exposure flag_key=new_checkout flag_value=true")
    }

    func testOnlyAllowlistedKeysEverAppear() {
        let message = SheepitClient.trackBreadcrumbMessage("purchase", [
            "name": "Ada", "phone": "555", "email": "a@b.co", "auth_token": "t", "plan": "pro",
            "path": "/cart", "screen": "Cart",
        ])
        XCTAssertEqual(message, "purchase path=/cart", "a customer event carries path only: screen can be free text")
        XCTAssertEqual(SheepitClient.trackBreadcrumbMessage("purchase", ["name": "Ada", "phone": "555"]), "purchase")
        XCTAssertEqual(SheepitClient.trackBreadcrumbMessage("$flag_exposure", ["flag_key": "f", "flag_value": 7,
                                                                             "exposure_reason": "x", "user": "u"]),
                       "$flag_exposure flag_key=f flag_value=7")
        XCTAssertEqual(SheepitClient.trackBreadcrumbMessage("$experiment_exposure", ["experiment_key": "e", "variant": "b", "device": "d"]),
                       "$experiment_exposure experiment_key=e variant=b")
    }

    func testValuesLoseControlCharactersAndEqualsAndTypesAreTold() {
        XCTAssertEqual(SheepitClient.trackBreadcrumbMessage("$flag_exposure", ["flag_key": "a=b\nc\u{7}d"]),
                       "$flag_exposure flag_key=abcd")
        let types: [(Any, String)] = [(true, "true"), (1, "1"), (Int64(5), "5"), (UInt(6), "6"), (Float(1.5), "1.5"),
                                      (Decimal(2), "2"), (Int8(3), "3"), (Int8(1), "1"), (NSNumber(value: Int8(3)), "3"), (false, "false"), (NSNumber(value: true), "true"), (NSNumber(value: 1), "1"),
                                      (Double.nan, ""), (["a"], ""), (NSNull(), "")]
        for (value, text) in types {
            let message = SheepitClient.trackBreadcrumbMessage("$flag_exposure", ["flag_value": value])
            XCTAssertEqual(message, text.isEmpty ? "$flag_exposure" : "$flag_exposure flag_value=\(text)")
        }
    }

    func testAnUrlShapedScreenAndPathAreScrubbed() {
        XCTAssertEqual(SheepitClient.trackBreadcrumbMessage("x", ["path": "https://h.example/orders/12345?token=abc#f"]),
                       "x path=/orders/:id")
    }

    func testSdkErrorEventsLeaveNoSecondCrumbButACustomerEventNamedTheSameDoes() {
        let seen = crumbs { client in
            client.captureError("boom")
            client.track("$error", properties: ["path": "/mine"])
        }
        XCTAssertEqual(seen.filter { $0.category == "error" }.map(\.message), ["boom"])
        XCTAssertEqual(seen.filter { $0.message.hasPrefix("$error") }.map(\.message), ["$error path=/mine"],
                       "only the SDK's own $error is skipped, not a customer's track(\"$error\")")
    }

    func testTheSdksInternalFailureKeepsItsSingleSdkCrumb() {
        let seen = crumbs { $0.trackSDKError(source: "crashes", error: SDKError.httpError(500)) }
        XCTAssertEqual(seen.filter { $0.message.hasPrefix("$error") }.map(\.category), ["sdk"],
                       "trackSDKError leaves no `error` crumb of its own, so its track crumb stays")
    }

    func testScreenHeadKeepsTheLabelExactlyAsBefore() {
        XCTAssertEqual(SheepitClient.trackBreadcrumbMessage("$screen", ["screen": "Settings: Privacy"]), "$screen: Settings: Privacy")
        XCTAssertEqual(SheepitClient.trackBreadcrumbMessage("$screen", ["screen": "12345"]), "$screen: 12345")
    }

    func testControlCharactersAreStrippedFromTheEventName() {
        XCTAssertEqual(SheepitClient.trackBreadcrumbMessage("a\u{0}b\nc\u{7}", nil), "abc")
    }

    #if DEBUG
    func testNoMessageIsBuiltWhenNothingWouldReceiveIt() {
        let client = SheepitClient.constructOnlyForTesting(config: SheepitConfig(
            apiKey: "lp_pub_tst_\(String(repeating: "a", count: 64))",
            apiUrl: "http://127.0.0.1:1",
            retryAttempts: 1,
            crashes: CrashConfig(enabled: false)
        ))
        defer { client.destroy() }
        let before = TrackBreadcrumb.builtCountForTesting.value
        client.track("purchase", properties: ["path": "/cart"])
        XCTAssertEqual(TrackBreadcrumb.builtCountForTesting.value, before, "crash reporting off: no work")
        client.breadcrumbHookForTesting.value = { _ in }
        client.track("purchase", properties: ["path": "/cart"])
        XCTAssertGreaterThan(TrackBreadcrumb.builtCountForTesting.value, before)
    }
    #endif

    func testAMessageThroughTheRealRingReadsBack() throws {
        let url = dir.appendingPathComponent("ring.crash")
        XCTAssertEqual(sheepit_crash_handler_install(url.path), 0, "precondition: handler must install")
        defer { sheepit_crash_handler_uninstall() }
        let message = SheepitClient.trackBreadcrumbMessage("$flag_exposure", ["flag_key": "日本語🙂" + String(repeating: "é", count: 200), "flag_value": true])
        sheepit_add_breadcrumb(TrackBreadcrumb.category(for: "$flag_exposure"), message)
        stampReportMagic()
        let crumb = try XCTUnwrap(CrashReportReader.read(from: url.path)?.breadcrumbs?.last)
        XCTAssertEqual(crumb.category, "sdk")
        XCTAssertEqual(crumb.message, message, "the ring stored the whole message, no mid-scalar cut")
        XCTAssertTrue(crumb.message.hasPrefix("$flag_exposure flag_key=日本語🙂"))
    }

    func testScreenKeepsItsShapeAndAddsThePath() {
        XCTAssertEqual(SheepitClient.trackBreadcrumbMessage("$screen", ["screen": "Checkout", "path": "/cart", "x": "y"]),
                       "$screen: Checkout path=/cart")
    }

    func testLongMultibyteMessageIsCutOnACharacterBoundaryWithinTheSlot() {
        let long = String(repeating: "日本語🙂", count: 100)
        let message = SheepitClient.trackBreadcrumbMessage(String(repeating: "é", count: 300), ["path": long, "screen": long])
        XCTAssertLessThanOrEqual(message.utf8.count, Int(SHEEPIT_BREADCRUMB_MSG_LEN) - 1)
        XCTAssertLessThanOrEqual(message.utf16.count, 256, "the server's limit is in UTF-16 units")
        XCTAssertNotNil(String(validatingUTF8: Array(message.utf8CString)), "valid UTF-8, no half scalar")
        XCTAssertFalse(message.unicodeScalars.contains("\u{FFFD}"))
        let value = SheepitClient.trackBreadcrumbMessage("e", ["path": long])
        XCTAssertLessThanOrEqual(value.utf8.count, "e path=".utf8.count + TrackBreadcrumb.maxValueBytes)
    }

    func testInternalEventsGetTheSdkCategoryAndOthersKeepTrack() {
        let seen = crumbs {
            $0.track("$session_start")
            $0.track("purchase")
        }
        // A first `track` also opens the session, which leaves its own `$session_start` crumb.
        XCTAssertEqual(seen.map(\.category).suffix(2), ["sdk", "track"])
        XCTAssertEqual(seen.filter { $0.category == "sdk" }.allSatisfy { $0.message.hasPrefix("$") }, true)
    }

    // MARK: - Memory 0

    func testZeroMemoryShipsOnlyFromABuildThatWritesTheSentinel() {
        XCTAssertEqual(CrashReportReader.freeMemoryMb(0, sentinelWriter: true), 0, "an OOM crash reads 0 MB left")
        XCTAssertNil(CrashReportReader.freeMemoryMb(0, sentinelWriter: false), "an older capture zero-filled never-sampled")
        XCTAssertEqual(CrashReportReader.freeMemoryMb(77, sentinelWriter: false), 77)
        XCTAssertNil(CrashReportReader.freeMemoryMb(SHEEPIT_FREE_MEMORY_UNSET, sentinelWriter: true), "never sampled")
    }

    func testTheSupplementTheCurrentBuildInstallsMarksTheSentinel() throws {
        let path = dir.appendingPathComponent("marker.supp").path
        XCTAssertEqual(sheepit_crash_supplement_install(path, "x"), 0)
        defer { sheepit_crash_handler_uninstall() }
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        let offset = MemoryLayout<sheepit_crash_supplement_t>.offset(of: \.flags)!
        let flags = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
        XCTAssertNotEqual(flags & UInt32(SHEEPIT_SUPPLEMENT_MEMORY_SENTINEL), 0)
    }

    func testAnExtensionOrUnsampledHostStaysNilAndAClampedValueIsNil() throws {
        let app = "/p/My.app", appex = "/p/My.app/PlugIns/X.appex"
        XCTAssertNil(CrashReporter.availableMemoryMB(rawBytes: 0, bundlePath: appex, runsOnMac: false), "an extension's 0 is not a reading")
        XCTAssertEqual(CrashReporter.availableMemoryMB(rawBytes: 0, bundlePath: app, runsOnMac: false), 0, "an app's 0 is an OOM")
        XCTAssertEqual(CrashReporter.availableMemoryMB(rawBytes: 50 * 1024 * 1024, bundlePath: appex, runsOnMac: false), 50)
        XCTAssertNil(CrashReporter.availableMemoryMB(rawBytes: 50 * 1024 * 1024, bundlePath: app, runsOnMac: true),
                     "Mac Catalyst / an iOS app on Apple silicon: never measured")
        XCTAssertNil(CrashReporter.availableMemoryMB(rawBytes: 0, bundlePath: app, runsOnMac: true))

        let url = dir.appendingPathComponent("clamp.crash")
        XCTAssertEqual(sheepit_crash_handler_install(url.path), 0)
        defer { sheepit_crash_handler_uninstall() }
        let ctx = try XCTUnwrap(sheepit_get_crash_context())
        stampReportMagic()
        ctx.pointee.free_memory_mb = UInt32(Int32.max) + 1
        XCTAssertNil(CrashReportReader.read(from: url.path)?.freeMemoryMb, "above Int32.max would be a 22003")
        ctx.pointee.free_memory_mb = 0
        XCTAssertNil(CrashReportReader.read(from: url.path)?.freeMemoryMb, "no supplement: an older capture")
        ctx.pointee.free_memory_mb = UInt32(Int32.max)
        XCTAssertEqual(CrashReportReader.read(from: url.path)?.freeMemoryMb, Int(Int32.max))
    }

    private func stampReportMagic() {
        guard let ctx = sheepit_get_crash_context() else { return XCTFail("handler not installed") }
        let contextOffset = MemoryLayout<sheepit_crash_report_t>.offset(of: \.context)!
        let magicOffset = MemoryLayout<sheepit_crash_report_t>.offset(of: \.magic)!
        UnsafeMutableRawPointer(ctx)
            .advanced(by: magicOffset - contextOffset)
            .assumingMemoryBound(to: UInt32.self)
            .pointee = UInt32(SHEEPIT_CRASH_REPORT_MAGIC)
    }
}
