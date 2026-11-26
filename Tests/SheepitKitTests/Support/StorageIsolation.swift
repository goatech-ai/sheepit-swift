import XCTest
@testable import SheepitKit

/// Gives this test process its own `UserDefaults` suite (`SDKStorageSuite.name`), so concurrent
/// `swift test` runs on one machine cannot read or write each other's device id, session or config
/// cache. Installed once, before any test runs, by `StorageIsolationInstaller.defaultTestSuite`;
/// `suiteName` installs on first use too, so a filtered run that skips the installer still isolates.
/// The suite is removed when the process exits, and the plists of runs whose process is gone are swept.
enum StorageIsolation {
    private static let prefix = SDKStorageSuite.production + ".xctest."

    private static let installed: String = {
        // The pid alone recycles; the UUID keeps a later run from inheriting an earlier one's state.
        let name = "\(prefix)\(ProcessInfo.processInfo.processIdentifier).\(UUID().uuidString)"
        SDKStorageSuite.name = name
        // Keeps every client built without an injected directory off the developer's real queues.
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai.goatech.sdk-xctest-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)", isDirectory: true)
        PendingCrashStore.directoryOverride = root.appendingPathComponent("crashes/pending", isDirectory: true)
        PendingFeedbackStore.baseDirectoryOverride = root.appendingPathComponent("feedback", isDirectory: true)
        // `testBundleDidFinish` is not delivered to an observer registered mid-run under `swift test`
        // (measured: the plist survived), so the process exit does the removal.
        sweepDead()
        atexit { StorageIsolation.remove(suite: SDKStorageSuite.name) }
        return name
    }()

    static var suiteName: String { installed }

    /// `removePersistentDomain` empties the domain but leaves a 42-byte plist behind; the file goes too.
    private static func remove(suite: String) {
        let defaults = UserDefaults(suiteName: suite)
        defaults?.removePersistentDomain(forName: suite)
        // Flushed before the file goes: the daemon's own async write of the emptied domain otherwise
        // lands after the removal and recreates the plist.
        _ = defaults?.synchronize()
        let file = preferences.appendingPathComponent(suite + ".plist")
        try? FileManager.default.removeItem(at: file)
    }

    private static var preferences: URL {
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return library.appendingPathComponent("Preferences", isDirectory: true)
    }

    private static func sweepDead() {
        let files = (try? FileManager.default.contentsOfDirectory(at: preferences, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.lastPathComponent.hasPrefix(prefix) && file.pathExtension == "plist" {
            // `<prefix><pid>.<uuid>.plist`. The daemon recreates an emptied plist after its process
            // has exited, so a run cannot reliably delete its own: the next run removes it once the
            // pid is gone. A live pid is never touched, so a concurrent run keeps its suite.
            let rest = file.lastPathComponent.dropFirst(prefix.count)
            guard let pid = rest.split(separator: ".").first.flatMap({ Int32($0) }), pid > 0 else { continue }
            if kill(pid, 0) == -1, errno == ESRCH { try? FileManager.default.removeItem(at: file) }
        }
    }
}

/// The base of every test class in this target. XCTest runs `setUp()` on a class before its first
/// test, so the isolated suite is installed ahead of any client in every class, including a
/// single-class or filtered run, where `StorageIsolationInstaller` is never discovered.
/// `SharedSDKStorageTests.testEveryTestClassInheritsTheIsolationBase` fails for any class that does not inherit it.
class IsolatedTestCase: XCTestCase {
    override class func setUp() {
        _ = StorageIsolation.suiteName
        super.setUp()
    }
}

/// Discovered with the rest of the bundle: XCTest asks every test class for its suite before the
/// first test runs, which installs the isolated suite ahead of any client.
final class StorageIsolationInstaller: IsolatedTestCase {
    override class var defaultTestSuite: XCTestSuite {
        _ = StorageIsolation.suiteName
        return XCTestSuite(name: "StorageIsolationInstaller")
    }
}
