import Foundation

/// Protocol for key-value persistence (UserDefaults in production, in-memory for tests).
protocol StorageProvider: Sendable {
    func string(forKey key: String) -> String?
    func set(_ value: String?, forKey key: String)
    func data(forKey key: String) -> Data?
    func set(_ value: Data?, forKey key: String)
    func removeObject(forKey key: String)
    /// Flushes pending writes to disk; false when the store says they were not saved. Used after
    /// writes that must survive an immediate kill (the device id, the registration record).
    func synchronize() -> Bool
}

extension StorageProvider {
    func synchronize() -> Bool { true }
}

/// The `UserDefaults` suite every client persists to: `ai.goatech.sdk`, always, in a shipped app.
///
/// `name` is a seam for SheepitKit's own test target alone (`StorageIsolation` there). The suite is
/// per USER, not per process, so concurrent test processes on one machine (two clones, the
/// self-hosted runners) shared device id, session and config-cache keys and failed different suites
/// each run. Nothing here detects XCTest: a customer's app-hosted tests keep the production suite.
enum SDKStorageSuite {
    static let production = "ai.goatech.sdk"
    nonisolated(unsafe) static var name = production
}

/// UserDefaults-backed storage for production use.
final class UserDefaultsStorage: StorageProvider, @unchecked Sendable {
    private let defaults: UserDefaults
    let suiteName: String?

    init(suiteName: String? = nil) {
        self.suiteName = suiteName
        self.defaults = suiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    func string(forKey key: String) -> String? {
        defaults.string(forKey: key)
    }

    func set(_ value: String?, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    func data(forKey key: String) -> Data? {
        defaults.data(forKey: key)
    }

    func set(_ value: Data?, forKey key: String) {
        defaults.set(value, forKey: key)
    }

    func removeObject(forKey key: String) {
        defaults.removeObject(forKey: key)
    }

    func synchronize() -> Bool {
        defaults.synchronize()
    }
}

/// In-memory storage for tests — no side effects.
final class InMemoryStorage: StorageProvider, @unchecked Sendable {
    private var store: [String: Any] = [:]

    func string(forKey key: String) -> String? {
        store[key] as? String
    }

    func set(_ value: String?, forKey key: String) {
        store[key] = value
    }

    func data(forKey key: String) -> Data? {
        store[key] as? Data
    }

    func set(_ value: Data?, forKey key: String) {
        store[key] = value
    }

    func removeObject(forKey key: String) {
        store.removeValue(forKey: key)
    }
}
