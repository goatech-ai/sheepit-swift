import Foundation
@testable import SheepitKit

/// Every `SheepitClient` built in this test target reads and writes the ONE hardcoded
/// `ai.goatech.sdk` `UserDefaults` suite. A suite that leaves keys behind (a device id, a session,
/// an offline backlog) changes what the next suite's client starts from. Clear it in BOTH `setUp`
/// and `tearDown` of any suite that builds a client.
///
/// The suite name carries the process id under XCTest (`SDKStorageSuite`), so a concurrent test run in
/// another clone or runner no longer shares it. Leaked `ai.goatech.sdk.xctest.<pid>` plists in
/// `~/Library/Preferences` are per run and safe to delete.
///
/// Key by key with `removeObject`, the same operation every other suite in this target uses.
/// `SharedSDKStorageTests` fails if a `StorageKeys` entry is missing from `keys`.
enum SharedSDKStorage {
    static let suite = StorageIsolation.suiteName

    static let keys: [String] = [
        StorageKeys.deviceId, StorageKeys.anonymousId, StorageKeys.identity, StorageKeys.sdkConfig,
        StorageKeys.sdkConfigCachedAt, StorageKeys.sdkConfigFetchedUnder, StorageKeys.sdkConfigResolvedFor, StorageKeys.sdkConfigAppliedVersion, StorageKeys.serverHeldUser,
        StorageKeys.offlineQueue, StorageKeys.sessionId, StorageKeys.sessionLastSeen, StorageKeys.sessionStartedAt, StorageKeys.sessionEndedId, StorageKeys.sessionAppVersion, StorageKeys.sessionAppBuild,
        StorageKeys.experimentAssignments, StorageKeys.deviceRegistered, StorageKeys.deviceBindAttempted,
        StorageKeys.deviceRegisteredAppVersion, StorageKeys.deviceRegistrationBackoff,
        StorageKeys.legacyDeviceRegistrationBackoffUntil, StorageKeys.legacyDeviceRegistrationBackoffSDKVersion,
        StorageKeys.installedAppVersion, StorageKeys.installedAppBuild,
    ]

    /// Also every `key:<hash>` slot (`StorageScope`): each config a suite uses writes its own.
    static func clear() {
        guard let defaults = UserDefaults(suiteName: suite) else { return }
        for key in keys { remove(key, from: defaults) }
    }

    /// `key` and every scoped slot of it.
    static func remove(_ key: String, from defaults: UserDefaults? = UserDefaults(suiteName: suite)) {
        guard let defaults else { return }
        defaults.removeObject(forKey: key)
        for stored in defaults.dictionaryRepresentation().keys where stored.hasPrefix(key + ":") {
            defaults.removeObject(forKey: stored)
        }
    }

    /// `key(_:for:)` for the config most client suites share (`lp_pub_tst_a…`, production,
    /// `https://stub.invalid`): the slot a suite seeds and reads through the real suite.
    static func slot(_ key: String) -> String {
        self.key(key, for: standardConfig)
    }

    /// Seeds "this device registered" for the standard config: `deviceId` (or the stored id, or a new
    /// one) as `gt_device_id`, and the same id in the registered slot, which counts only when it names
    /// the current id. Returns the id.
    @discardableResult
    static func markRegistered(_ deviceId: String? = nil) -> String {
        let defaults = UserDefaults(suiteName: suite)
        let id = deviceId ?? currentDeviceId() ?? UUID().uuidString.lowercased()
        defaults?.set(id, forKey: slot(StorageKeys.deviceId))
        defaults?.set(id, forKey: slot(StorageKeys.deviceRegistered))
        defaults?.set(registeredAppVersion, forKey: slot(StorageKeys.deviceRegisteredAppVersion))
        return id
    }

    /// The standard config's device id: its slot, else a not-yet-adopted legacy unscoped one.
    static func currentDeviceId() -> String? {
        let defaults = UserDefaults(suiteName: suite)
        return defaults?.string(forKey: slot(StorageKeys.deviceId)) ?? defaults?.string(forKey: StorageKeys.deviceId)
    }

    /// The app version the registered marker records for a client with no `appVersion` override.
    static var registeredAppVersion: String { DeviceProfile.wireAppVersion(override: nil) ?? "" }

    /// The standard config's backoff record, if any.
    static func backoffRecord() -> RegistrationBackoffRecord? {
        guard let raw = UserDefaults(suiteName: suite)?.string(forKey: slot(StorageKeys.deviceRegistrationBackoff)) else {
            return nil
        }
        return try? JSONDecoder().decode(RegistrationBackoffRecord.self, from: Data(raw.utf8))
    }

    /// Seeds the standard config's backoff record (`sdkVersion` defaults to this build's).
    static func seedBackoff(until: Date, failuresTotal: Int = 1, sdkVersion: String = SDKDefaults.sdkVersion) {
        RegistrationBackoff.write(
            RegistrationBackoffRecord(until: until.timeIntervalSince1970, failuresTotal: failuresTotal, writtenBy: sdkVersion),
            storage: slotStorage()
        )
    }

    /// Seeds "an identify POST was sent for `deviceId`" in the shared bind marker, in its current
    /// format (`BindMarker`). A bare id is the 0.6.0–0.7.x format: seed that only to test the upgrade.
    static func markBindAttempted(_ deviceId: String) {
        BindMarker.insert(deviceId, in: UserDefaultsStorage(suiteName: suite))
    }

    /// The device ids the shared bind marker holds, oldest first.
    static func bindAttempted() -> [String] {
        BindMarker.ids(in: UserDefaultsStorage(suiteName: suite))
    }

    /// Whether the standard config's registered slot names the stored device id.
    static func isRegistered() -> Bool {
        let defaults = UserDefaults(suiteName: suite)
        guard let registered = defaults?.string(forKey: slot(StorageKeys.deviceRegistered)) else { return false }
        return registered == currentDeviceId()
    }

    /// The real suite as a client on that config sees it.
    static func slotStorage() -> StorageProvider {
        ScopedStorage(base: UserDefaultsStorage(suiteName: suite), scope: StorageScope.hash(for: standardConfig))
    }

    private static let standardConfig = SheepitConfig(
        apiKey: "lp_pub_tst_" + String(repeating: "a", count: 64), apiUrl: "https://stub.invalid"
    )

    /// The key a client on `config` reads `key` from: its slot for a scoped key, `key` itself otherwise.
    static func key(_ key: String, for config: SheepitConfig) -> String {
        ScopedStorage(base: InMemoryStorage(), scope: StorageScope.hash(for: config)).resolve(key)
    }
}
