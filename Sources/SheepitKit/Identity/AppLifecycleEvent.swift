import Foundation

/// What (if anything) `SheepitClient.emitAppInstallOrUpdateIfOwed()` should announce this
/// launch. See `DEVICE_CONTEXT_AND_AUDIENCE_ANALYTICS.md` § 8, decision 7.
enum AppLifecycleEvent: Equatable {
    /// The very first launch of a genuinely fresh install.
    case install
    /// The stored version or build marker differs from the one running now. `trigger` says
    /// which (`"version"` wins when both moved); build fields are nil when unknown.
    case update(
        previousVersion: String, currentVersion: String,
        previousBuild: String?, currentBuild: String?,
        trigger: String
    )
    /// Nothing to announce — an existing install's ordinary launch, or a version-marker
    /// backfill with nothing yet to diff against.
    case none
}

/// Decides between `$app_install` / `$app_update` / nothing, from the stored version
/// marker (`StorageKeys.installedAppVersion`) and whether THIS launch minted a fresh
/// device id.
///
/// Kept pure — no `Bundle.main`, no `UserDefaults` — so it is unit-testable independent of
/// whether the XCTest host bundle carries a `CFBundleShortVersionString`
/// (`CrashContextDeviceProfileTests.swift`'s own comment: it may or may not, depending on
/// the environment running the suite).
///
/// 🔴 Decision 7 ("suppress `$app_install` on upgrade") is NOT "does `StorageKeys.deviceId`
/// exist in storage" — by the time `SheepitClient.start()` runs, `beginWork()` has already
/// called `context.persistOnBeginWork()`, so that key is ALWAYS present, even on a
/// genuinely fresh install. (This is the exact dead-guard shape D-1's fix exists to avoid
/// repeating.) The real signal is `ContextManager.didMintDeviceId`, captured inside `init`
/// BEFORE that write: true only when THIS launch minted a fresh device id from empty
/// storage — i.e., a device nobody has ever seen before.
enum AppLifecycleEventDecider {
    /// Separates the version from the build inside the stored build marker.
    private static let markerSeparator: Character = "\u{1F}"

    /// The value stored under `StorageKeys.installedAppBuild`: the build bound to the version it
    /// was recorded for. An older SDK on a downgrade rewrites only the version key, so a bare
    /// build could outlive its version and fire one spurious `trigger=build` after the
    /// re-upgrade. Empty builds are unknown and never stored.
    static func buildMarker(version: String, build: String) -> String {
        "\(version)\(markerSeparator)\(build)"
    }

    /// The build recorded for `version`, or nil when the marker is absent, empty, a bare
    /// pre-binding value, or was recorded for a different version (all read as "legacy": the
    /// emitter backfills silently).
    static func storedBuild(marker: String?, forVersion version: String) -> String? {
        // The LAST separator: a host `appVersion` may itself contain U+001F, while a build is not
        // expected to (`CFBundleVersion` is digits and dots), so the build is whatever follows the
        // last one. Trade-off: a build that does contain U+001F is now unreadable (read as legacy).
        guard let marker, let index = marker.lastIndex(of: markerSeparator) else { return nil }
        let build = marker[marker.index(after: index)...]
        guard marker[..<index] == version, !build.isEmpty else { return nil }
        return String(build)
    }

    static func decide(
        storedVersion: String?,
        currentVersion: String,
        storedBuild: String? = nil,
        currentBuild: String? = nil,
        didMintDeviceId: Bool
    ) -> AppLifecycleEvent {
        guard let storedVersion else {
            // No marker yet — either a genuinely fresh install, or an existing install
            // running this bookkeeping for the very first time after upgrading to >=0.4.0.
            // `didMintDeviceId` is what tells those two apart: an existing install already
            // holds a device id restored from storage, so it backfills the marker silently
            // rather than reporting a fake install the day it upgrades.
            return didMintDeviceId ? .install : .none
        }
        if storedVersion != currentVersion {
            return .update(
                previousVersion: storedVersion, currentVersion: currentVersion,
                previousBuild: storedBuild, currentBuild: currentBuild, trigger: "version"
            )
        }
        // Same version. A build-only change is an update (TestFlight / ad-hoc builds of one
        // marketing version). No stored build = legacy marker (written before builds were
        // tracked): the emitter backfills it silently. No current build = unresolvable: never
        // an update on its own.
        guard let storedBuild, let currentBuild, storedBuild != currentBuild else { return .none }
        return .update(
            previousVersion: storedVersion, currentVersion: currentVersion,
            previousBuild: storedBuild, currentBuild: currentBuild, trigger: "build"
        )
    }
}
