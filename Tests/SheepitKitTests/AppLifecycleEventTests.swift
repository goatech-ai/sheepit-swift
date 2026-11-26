import XCTest
@testable import SheepitKit

/// Coverage for `$app_install` / `$app_update` — DEVICE_CONTEXT_AND_AUDIENCE_ANALYTICS.md
/// § 8, decision 7.
///
/// Two layers, deliberately: `AppLifecycleEventDecider` is pure and tested directly so the
/// decision logic itself is verified independent of whether the XCTest host bundle happens
/// to carry a `CFBundleShortVersionString` (it may or may not — see
/// `CrashContextDeviceProfileTests.swift`'s own comment). The end-to-end `SheepitClient`
/// tests below exercise the real wiring against `DeviceProfile.infoDictionaryOverride`, so
/// they run in every host instead of skipping when the bundle has no version.
final class AppLifecycleEventDeciderTests: IsolatedTestCase {
    func testBuildMarkerIsBoundToItsVersion() {
        let marker = AppLifecycleEventDecider.buildMarker(version: "2.0", build: "41")
        XCTAssertEqual(AppLifecycleEventDecider.storedBuild(marker: marker, forVersion: "2.0"), "41")
        XCTAssertNil(AppLifecycleEventDecider.storedBuild(marker: marker, forVersion: "2.1"), "another version = legacy")
        XCTAssertNil(AppLifecycleEventDecider.storedBuild(marker: "41", forVersion: "2.0"), "bare pre-binding value = legacy")
        XCTAssertNil(AppLifecycleEventDecider.storedBuild(marker: nil, forVersion: "2.0"))
        XCTAssertNil(
            AppLifecycleEventDecider.storedBuild(
                marker: AppLifecycleEventDecider.buildMarker(version: "2.0", build: ""), forVersion: "2.0"
            ),
            "an empty build is unknown, never a stored build"
        )
    }

    /// A host `appVersion` may contain U+001F. Splitting on the FIRST separator cut the version
    /// short, so `storedBuild` was nil (read as a legacy marker) and `decide` returned `.none`: a
    /// build-only `$app_update` was never emitted for that install. The last separator yields "41".
    func testMarkerSplitsOnTheLastSeparator() {
        let version = "1.0\u{1F}rc"
        let marker = AppLifecycleEventDecider.buildMarker(version: version, build: "41")
        XCTAssertEqual(AppLifecycleEventDecider.storedBuild(marker: marker, forVersion: version), "41")
        XCTAssertNil(AppLifecycleEventDecider.storedBuild(marker: marker, forVersion: "1.0"))
    }

    func testEmptyBundleBuildIsUnknown() {
        XCTAssertNil(DeviceProfile.hostOverride(""))
        XCTAssertEqual(DeviceProfile.hostOverride("7"), "7")
    }

    func testAFreshInstallEmitsInstall() {
        XCTAssertEqual(
            AppLifecycleEventDecider.decide(storedVersion: nil, currentVersion: "1.0", didMintDeviceId: true),
            .install
        )
    }

    /// The regression that actually bites customers (decision 7): an EXISTING install —
    /// one that already had a device id before this launch — must not report a fake
    /// install the day it upgrades to a version of the SDK that ships this feature.
    func testAnExistingInstallUpgradingSuppressesInstall() {
        XCTAssertEqual(
            AppLifecycleEventDecider.decide(storedVersion: nil, currentVersion: "1.0", didMintDeviceId: false),
            .none,
            "an install with no version marker yet but a PRE-EXISTING device id must not " +
            "report $app_install — it is upgrading, not installing"
        )
    }

    func testAVersionChangeEmitsUpdate() {
        XCTAssertEqual(
            AppLifecycleEventDecider.decide(storedVersion: "1.0", currentVersion: "1.1", didMintDeviceId: false),
            .update(
                previousVersion: "1.0", currentVersion: "1.1",
                previousBuild: nil, currentBuild: nil, trigger: "version"
            )
        )
    }

    private func decide(
        _ sv: String?, _ cv: String, sb: String?, cb: String?
    ) -> AppLifecycleEvent {
        AppLifecycleEventDecider.decide(
            storedVersion: sv, currentVersion: cv, storedBuild: sb, currentBuild: cb, didMintDeviceId: false
        )
    }

    /// The pilot bug: builds 5, 7, 8, 9 of one version reached existing testers and emitted nothing.
    func testABuildOnlyChangeEmitsUpdate() {
        XCTAssertEqual(
            decide("4.5.0", "4.5.0", sb: "5", cb: "7"),
            .update(
                previousVersion: "4.5.0", currentVersion: "4.5.0",
                previousBuild: "5", currentBuild: "7", trigger: "build"
            )
        )
    }

    func testSameVersionAndBuildEmitsNothing() {
        XCTAssertEqual(decide("4.5.0", "4.5.0", sb: "7", cb: "7"), .none)
    }

    /// A legacy marker (version only) on the same version must not fire a false update on the
    /// first launch after the SDK upgrade; the emitter backfills the build silently.
    func testLegacyMarkerOnTheSameVersionEmitsNothing() {
        XCTAssertEqual(decide("4.5.0", "4.5.0", sb: nil, cb: "7"), .none)
    }

    func testLegacyMarkerOnADifferentVersionStillEmitsUpdateWithoutPreviousBuild() {
        XCTAssertEqual(
            decide("4.4.0", "4.5.0", sb: nil, cb: "7"),
            .update(
                previousVersion: "4.4.0", currentVersion: "4.5.0",
                previousBuild: nil, currentBuild: "7", trigger: "version"
            )
        )
    }

    func testVersionAndBuildBothChangingReportsVersionTrigger() {
        XCTAssertEqual(
            decide("4.4.0", "4.5.0", sb: "3", cb: "7"),
            .update(
                previousVersion: "4.4.0", currentVersion: "4.5.0",
                previousBuild: "3", currentBuild: "7", trigger: "version"
            )
        )
    }

    func testAnUnresolvableCurrentBuildNeverTriggersAnUpdate() {
        XCTAssertEqual(decide("4.5.0", "4.5.0", sb: "7", cb: nil), .none)
        XCTAssertEqual(decide("4.5.0", "4.5.0", sb: nil, cb: nil), .none)
    }

    func testAFreshInstallStillEmitsInstallWithBuilds() {
        XCTAssertEqual(
            AppLifecycleEventDecider.decide(
                storedVersion: nil, currentVersion: "1.0", storedBuild: nil, currentBuild: "1", didMintDeviceId: true
            ),
            .install
        )
    }

    func testTheSameVersionEmitsNothing() {
        XCTAssertEqual(
            AppLifecycleEventDecider.decide(storedVersion: "1.0", currentVersion: "1.0", didMintDeviceId: false),
            .none
        )
    }

    /// A marker already present means SOME launch has already run this bookkeeping, so it
    /// can never be a fresh install regardless of `didMintDeviceId` — covers the
    /// (unreachable in practice, but not type-excluded) case where a marker survives
    /// without a device id.
    func testAStoredMarkerWinsOverDidMintDeviceIdEvenIfTrue() {
        XCTAssertEqual(
            AppLifecycleEventDecider.decide(storedVersion: "1.0", currentVersion: "1.0", didMintDeviceId: true),
            .none
        )
    }
}

/// End-to-end wiring through a real `SheepitClient`. Must control `StorageKeys.deviceId`
/// and `StorageKeys.installedAppVersion` directly in the REAL `ai.goatech.sdk` suite —
/// `SheepitClient` hardcodes that suite, never `InMemoryStorage` — the same pattern
/// `BeginWorkDiskAndDestroyRaceTests` and `IsFirstSessionPropertyTests` use.
final class AppInstallAndUpdateEmissionTests: IsolatedTestCase {
    private let suiteName = StorageIsolation.suiteName

    override func setUp() {
        super.setUp()
        DeviceProfile.infoDictionaryOverride = ["CFBundleShortVersionString": "7.7.7", "CFBundleVersion": "77"]
    }

    override func tearDown() {
        DeviceProfile.infoDictionaryOverride = nil
        super.tearDown()
    }

    private func restoring(_ key: String, to value: String?, _ body: () -> Void) {
        let defaults = UserDefaults(suiteName: suiteName)!
        let original = defaults.string(forKey: key)
        defer {
            if let original {
                defaults.set(original, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }
        if let value {
            defaults.set(value, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
        body()
    }

    private func makeClient(_ recorder: EventLifecycleRecorder, appVersion: String? = nil) -> SheepitClient {
        SheepitClient.create(
            config: SheepitConfig(
                apiKey: "lp_pub_tst_\(String(repeating: "a", count: 64))",
                apiUrl: "https://stub.invalid",
                onEvent: { name, props in recorder.record(name, props) },
                crashes: CrashConfig(enabled: false),
                appVersion: appVersion
            )
        )
    }

    func testAFreshInstallEmitsAppInstallEndToEnd() throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalMarker = defaults.string(forKey: StorageKeys.installedAppVersion)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalMarker { defaults.set(originalMarker, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
        }
        // Every slot too: the device id is scoped (0.10.0), and a slot left by an earlier suite
        // would make this launch an existing install.
        SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults)
        defaults.removeObject(forKey: StorageKeys.installedAppVersion)

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder)
        defer { client.destroy() }

        XCTAssertEqual(recorder.count(of: "$app_install"), 1)
        XCTAssertEqual(recorder.count(of: "$app_update"), 0)
        XCTAssertEqual(
            defaults.string(forKey: StorageKeys.installedAppVersion),
            DeviceProfile.appVersion(),
            "the marker must be written so the NEXT launch does not report a second install"
        )
    }

    /// Pins the ACTUAL emission order on a fresh install, not the claim a stale comment
    /// used to make. `SheepitClient.start()` calls `emitAppInstallOrUpdateIfOwed()` before
    /// `emitSessionStartIfOwed()` textually, but `track("$app_install")` itself recurses
    /// into `emitSessionStartIfOwed()` before `queue.add()`-ing its own event — so
    /// `$session_start` is actually enqueued and delivered to `onEvent` FIRST. This is the
    /// review follow-up on commit `ff9e51ab` MUST FIX 2a: a comment claimed the opposite
    /// ("install-then-open ordering"), and nothing pinned the real sequence to catch it.
    func testSessionStartActuallyPrecedesAppInstallOnAFreshInstall() throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalMarker = defaults.string(forKey: StorageKeys.installedAppVersion)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalMarker { defaults.set(originalMarker, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
        }
        SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults)
        defaults.removeObject(forKey: StorageKeys.installedAppVersion)
        // `SheepitClient` hardcodes its `UserDefaults` suite, so a session left behind by
        // an earlier test would still be live (well within the 30-minute timeout) and no
        // $session_start would be owed — see `SessionStartEmissionTests.clearStoredSession`
        // for the same fix applied there.
        defaults.removeObject(forKey: StorageKeys.sessionId)
        defaults.removeObject(forKey: StorageKeys.sessionLastSeen)

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder)
        defer { client.destroy() }

        let names = recorder.names
        guard let sessionStartIndex = names.firstIndex(of: "$session_start"),
              let appInstallIndex = names.firstIndex(of: "$app_install")
        else {
            return XCTFail("expected both events, got \(names)")
        }
        XCTAssertLessThan(
            sessionStartIndex, appInstallIndex,
            "$session_start is actually delivered before $app_install, despite the " +
            "opposite textual call order in start()"
        )
    }

    /// PR12: `$app_update` resolves its version like every other stream (bounded to the crash
    /// buffer's 63 UTF-8 bytes). An older SDK stored the marker unbounded, so the stored value is
    /// bounded too before comparing; otherwise a host with a 64+ character `appVersion` would see
    /// one spurious `$app_update` on the first launch after upgrading the SDK.
    func testALongVersionStoredUnboundedByAnOlderSDKDoesNotFireAnUpdate() throws {
        let long = String(repeating: "v", count: 70)
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalMarker = defaults.string(forKey: StorageKeys.installedAppVersion)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalMarker { defaults.set(originalMarker, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
        }
        defaults.set(UUID().uuidString, forKey: StorageKeys.deviceId)
        defaults.set(long, forKey: StorageKeys.installedAppVersion)

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder, appVersion: long)
        defer { client.destroy() }

        XCTAssertEqual(recorder.count(of: "$app_update"), 0)
        XCTAssertEqual(
            defaults.string(forKey: StorageKeys.installedAppVersion),
            DeviceProfile.wireAppVersion(override: long),
            "the marker is rewritten in the bounded form every stream sends"
        )
    }

    /// An older SDK stored a host's `appVersion: ""` verbatim. Empty now means "unset" on every
    /// stream, so the stored `""` is no previous version: without that, the upgrade fired one
    /// `$app_update` with `previous_version: ""`.
    func testAnEmptyMarkerStoredByAnOlderSDKDoesNotFireAnUpdate() throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalMarker = defaults.string(forKey: StorageKeys.installedAppVersion)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalMarker { defaults.set(originalMarker, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
        }
        defaults.set(UUID().uuidString, forKey: StorageKeys.deviceId)
        defaults.set("", forKey: StorageKeys.installedAppVersion)

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder, appVersion: "2.0.0")
        defer { client.destroy() }

        XCTAssertEqual(recorder.count(of: "$app_update"), 0)
        XCTAssertEqual(recorder.count(of: "$app_install"), 0)
        XCTAssertEqual(defaults.string(forKey: StorageKeys.installedAppVersion), "2.0.0")
    }

    /// The regression that matters (decision 7): an install that already has a device id
    /// must write the marker and emit NOTHING — not `$app_install`, and not `$app_update`
    /// either, since there is nothing yet to diff against.
    func testAnExistingInstallUpgradingWritesTheMarkerWithoutEmitting() throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalMarker = defaults.string(forKey: StorageKeys.installedAppVersion)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalMarker { defaults.set(originalMarker, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
        }
        // An existing install: a device id already on disk, from BEFORE this launch.
        defaults.set(UUID().uuidString, forKey: StorageKeys.deviceId)
        // ...upgrading to a version of the SDK that ships this feature for the first time.
        defaults.removeObject(forKey: StorageKeys.installedAppVersion)

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder)
        defer { client.destroy() }

        XCTAssertEqual(
            recorder.count(of: "$app_install"), 0,
            "every existing install in the field upgrading to >=0.4.0 would otherwise " +
            "report a fake install the day it upgrades, corrupting install counts"
        )
        XCTAssertEqual(recorder.count(of: "$app_update"), 0)
        XCTAssertEqual(
            defaults.string(forKey: StorageKeys.installedAppVersion),
            DeviceProfile.appVersion(),
            "the marker must still be written (silently) so a REAL future update is detectable"
        )
    }

    func testAVersionChangeEmitsAppUpdateEndToEnd() throws {
        let currentVersion = try XCTUnwrap(DeviceProfile.appVersion())
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalMarker = defaults.string(forKey: StorageKeys.installedAppVersion)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalMarker { defaults.set(originalMarker, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
        }
        defaults.set(UUID().uuidString, forKey: StorageKeys.deviceId)
        let previousVersion = "\(currentVersion)-previous-test-marker"
        defaults.set(previousVersion, forKey: StorageKeys.installedAppVersion)

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder)
        defer { client.destroy() }

        XCTAssertEqual(recorder.count(of: "$app_install"), 0)
        XCTAssertEqual(recorder.count(of: "$app_update"), 1)
        XCTAssertEqual(recorder.stringProperty("previous_version", on: "$app_update"), previousVersion)
        XCTAssertEqual(recorder.stringProperty("current_version", on: "$app_update"), currentVersion)
        XCTAssertEqual(defaults.string(forKey: StorageKeys.installedAppVersion), currentVersion)
    }

    /// MUST FIX 1 in the review of commit `ff9e51ab`: `emitAppInstallOrUpdateIfOwed()` used
    /// to read `DeviceProfile.appVersion()` (bare `CFBundleShortVersionString`) directly,
    /// ignoring `config.appVersion` entirely — the same host-provided override
    /// `Transport.buildPayload` (audit L-005) prefers for every other event's
    /// `app.version`, because a release-binding customer sets it to a commit SHA / build
    /// tag rather than the marketing version. This test needs NO `CFBundleShortVersionString`
    /// in the XCTest host at all: `config.appVersion` alone must decide the outcome, and a
    /// launch whose ONLY change is `config.appVersion` (not the bundle version) must still
    /// fire `$app_update` carrying the host-provided values — the exact release-upgrade
    /// scenario the event exists for.
    func testAppUpdateUsesTheHostProvidedConfigAppVersionNotTheBundleVersion() throws {
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalMarker = defaults.string(forKey: StorageKeys.installedAppVersion)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalMarker { defaults.set(originalMarker, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
        }
        // An existing install, so this is an update, not an install.
        defaults.set(UUID().uuidString, forKey: StorageKeys.deviceId)
        let previousVersion = "deadbee-previous-build-sha"
        defaults.set(previousVersion, forKey: StorageKeys.installedAppVersion)

        let recorder = EventLifecycleRecorder()
        // A release-binding commit SHA / build tag — deliberately NOT a plausible
        // `CFBundleShortVersionString`, so the assertion below fails loudly if the fix
        // regresses to reading the bundle version instead.
        let hostProvidedVersion = "cafebab-current-build-sha"
        let client = makeClient(recorder, appVersion: hostProvidedVersion)
        defer { client.destroy() }

        XCTAssertEqual(recorder.count(of: "$app_install"), 0)
        XCTAssertEqual(recorder.count(of: "$app_update"), 1)
        XCTAssertEqual(
            recorder.stringProperty("previous_version", on: "$app_update"), previousVersion
        )
        XCTAssertEqual(
            recorder.stringProperty("current_version", on: "$app_update"), hostProvidedVersion,
            "current_version must be the host-provided config.appVersion, matching what " +
            "Transport stamps as app.version on every other event in the same batch — not " +
            "the bundle's CFBundleShortVersionString"
        )
        XCTAssertEqual(
            defaults.string(forKey: StorageKeys.installedAppVersion), hostProvidedVersion,
            "the marker must be written under the host-provided version so the NEXT " +
            "launch's diff is against the same source"
        )
    }

    /// Legacy marker (version, no build key) on the current version: the build key is written and
    /// nothing is tracked. Fails on the old code, which never wrote the build key.
    func testLegacyMarkerMigratesTheBuildKeyWithoutAnEvent() throws {
        let currentBuild = try XCTUnwrap(DeviceProfile.wireBuildNumber())
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalVersion = defaults.string(forKey: StorageKeys.installedAppVersion)
        let originalBuild = defaults.string(forKey: StorageKeys.installedAppBuild)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalVersion { defaults.set(originalVersion, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
            if let originalBuild { defaults.set(originalBuild, forKey: StorageKeys.installedAppBuild) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppBuild) }
        }
        defaults.set(UUID().uuidString, forKey: StorageKeys.deviceId)
        defaults.set("9.9.9", forKey: StorageKeys.installedAppVersion)
        defaults.removeObject(forKey: StorageKeys.installedAppBuild)

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder, appVersion: "9.9.9")
        defer { client.destroy() }

        XCTAssertEqual(recorder.count(of: "$app_update"), 0)
        XCTAssertEqual(recorder.count(of: "$app_install"), 0)
        XCTAssertEqual(
            defaults.string(forKey: StorageKeys.installedAppBuild),
            AppLifecycleEventDecider.buildMarker(version: "9.9.9", build: currentBuild)
        )
    }

    /// Same version, different stored build: `$app_update` with the build properties and
    /// `trigger: "build"`, and the build marker advances.
    func testABuildOnlyChangeEmitsAppUpdateEndToEnd() throws {
        let currentBuild = try XCTUnwrap(DeviceProfile.wireBuildNumber())
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalVersion = defaults.string(forKey: StorageKeys.installedAppVersion)
        let originalBuild = defaults.string(forKey: StorageKeys.installedAppBuild)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalVersion { defaults.set(originalVersion, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
            if let originalBuild { defaults.set(originalBuild, forKey: StorageKeys.installedAppBuild) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppBuild) }
        }
        defaults.set(UUID().uuidString, forKey: StorageKeys.deviceId)
        defaults.set("9.9.9", forKey: StorageKeys.installedAppVersion)
        defaults.set(
            AppLifecycleEventDecider.buildMarker(version: "9.9.9", build: "\(currentBuild)-previous"),
            forKey: StorageKeys.installedAppBuild
        )

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder, appVersion: "9.9.9")
        defer { client.destroy() }

        XCTAssertEqual(recorder.count(of: "$app_update"), 1)
        XCTAssertEqual(recorder.stringProperty("trigger", on: "$app_update"), "build")
        XCTAssertEqual(recorder.stringProperty("previous_build", on: "$app_update"), "\(currentBuild)-previous")
        XCTAssertEqual(recorder.stringProperty("current_build", on: "$app_update"), currentBuild)
        XCTAssertEqual(recorder.stringProperty("current_version", on: "$app_update"), "9.9.9")
        XCTAssertEqual(
            defaults.string(forKey: StorageKeys.installedAppBuild),
            AppLifecycleEventDecider.buildMarker(version: "9.9.9", build: currentBuild)
        )
    }

    /// Downgrade then re-upgrade: an older SDK rewrote only the version key, so the stored build
    /// is bound to a different version. No event; the marker is rebound to the running version.
    func testBuildMarkerFromAnotherVersionIsSilentlyMigrated() throws {
        let currentBuild = try XCTUnwrap(DeviceProfile.wireBuildNumber())
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalVersion = defaults.string(forKey: StorageKeys.installedAppVersion)
        let originalBuild = defaults.string(forKey: StorageKeys.installedAppBuild)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalVersion { defaults.set(originalVersion, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
            if let originalBuild { defaults.set(originalBuild, forKey: StorageKeys.installedAppBuild) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppBuild) }
        }
        defaults.set(UUID().uuidString, forKey: StorageKeys.deviceId)
        defaults.set("9.9.9", forKey: StorageKeys.installedAppVersion)
        defaults.set(
            AppLifecycleEventDecider.buildMarker(version: "1.0.0", build: "\(currentBuild)-stale"),
            forKey: StorageKeys.installedAppBuild
        )

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder, appVersion: "9.9.9")
        defer { client.destroy() }

        XCTAssertEqual(recorder.count(of: "$app_update"), 0)
        XCTAssertEqual(
            defaults.string(forKey: StorageKeys.installedAppBuild),
            AppLifecycleEventDecider.buildMarker(version: "9.9.9", build: currentBuild)
        )
    }

    func testTheSameVersionEmitsNothingEndToEnd() throws {
        let currentVersion = try XCTUnwrap(DeviceProfile.appVersion())
        let defaults = UserDefaults(suiteName: suiteName)!
        let originalDeviceId = defaults.string(forKey: StorageKeys.deviceId)
        let originalMarker = defaults.string(forKey: StorageKeys.installedAppVersion)
        defer {
            if let originalDeviceId { defaults.set(originalDeviceId, forKey: StorageKeys.deviceId) }
            else { SharedSDKStorage.remove(StorageKeys.deviceId, from: defaults) }
            if let originalMarker { defaults.set(originalMarker, forKey: StorageKeys.installedAppVersion) }
            else { defaults.removeObject(forKey: StorageKeys.installedAppVersion) }
        }
        defaults.set(UUID().uuidString, forKey: StorageKeys.deviceId)
        defaults.set(currentVersion, forKey: StorageKeys.installedAppVersion)

        let recorder = EventLifecycleRecorder()
        let client = makeClient(recorder)
        defer { client.destroy() }

        XCTAssertEqual(recorder.count(of: "$app_install"), 0)
        XCTAssertEqual(recorder.count(of: "$app_update"), 0)
    }
}

/// `onEvent` fires on whatever thread called `track()`, so this is lock-guarded rather
/// than actor-isolated — mirrors `EventNameRecorder` in `SessionEventTests.swift`, kept
/// separate (file-private there) rather than shared.
private final class EventLifecycleRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _names: [String] = []
    private var _propertiesByName: [String: [String: Any]] = [:]

    func record(_ name: String, _ properties: [String: Any]? = nil) {
        lock.lock(); defer { lock.unlock() }
        _names.append(name)
        if let properties { _propertiesByName[name] = properties }
    }

    func count(of name: String) -> Int {
        lock.lock(); defer { lock.unlock() }; return _names.filter { $0 == name }.count
    }

    /// The full emission order, in the order `record` was called. Added alongside the
    /// review follow-up on commit `ff9e51ab` MUST FIX 2a — before this, the recorder only
    /// exposed `count(of:)`, so nothing pinned emission order and a false ordering claim
    /// in `SheepitClient.start()`'s comments went unnoticed.
    var names: [String] {
        lock.lock(); defer { lock.unlock() }; return _names
    }

    func stringProperty(_ key: String, on name: String) -> String? {
        lock.lock(); defer { lock.unlock() }; return _propertiesByName[name]?[key] as? String
    }
}
