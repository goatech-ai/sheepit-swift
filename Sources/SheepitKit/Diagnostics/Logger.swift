import Foundation
import os.log

/// How much the SDK writes to the unified log (Xcode console, Console.app). Local only: logs are
/// never sent anywhere. Cases are ordered by verbosity; each includes every less verbose one.
public enum SheepitLogLevel: Int, Sendable, Comparable, CaseIterable {
    /// Nothing, not even the `.fault` for a missing `SheepitAPIURL` (that stays visible through
    /// `getRecentDiagnostics()` / `onDiagnostic`, code `config.hosted_default_api_url`).
    case off = 0
    case error = 1
    /// The default.
    case warning = 2
    case info = 3
    case debug = 4

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }

    /// The Info.plist spelling, pinned so renaming a case cannot change what apps have shipped.
    var name: String {
        switch self {
        case .off: return "off"
        case .error: return "error"
        case .warning: return "warning"
        case .info: return "info"
        case .debug: return "debug"
        }
    }

    /// Case-insensitive, whitespace-trimmed name (`"WARNING"`, `" off "`); `"none"` is an alias
    /// of `"off"`. `nil` if unknown.
    public init?(name: String) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key == "none" { self = .off; return }
        guard let match = Self.allCases.first(where: { $0.name == key }) else { return nil }
        self = match
    }

    /// The level a client runs at. An explicit `logLevel` always wins; `debug: true` only raises
    /// the default (unset) level to `.debug`.
    static func effective(logLevel: SheepitLogLevel?, debug: Bool) -> SheepitLogLevel {
        logLevel ?? (debug ? .debug : .warning)
    }

    /// Whether a message of `messageLevel` is written under `self`. `.off` is not a message level.
    func allows(_ messageLevel: SheepitLogLevel) -> Bool {
        messageLevel != .off && messageLevel <= self
    }
}

/// Internal logger, gated by `SheepitLogLevel`.
final class Logger: Sendable {
    private let level: SheepitLogLevel
    private let osLog = OSLog(subsystem: "ai.sheepit.sdk", category: "SDK")
    /// Test seam: receives each message that passed the gate, instead of os_log.
    private let sink: (@Sendable (SheepitLogLevel, String) -> Void)?

    init(level: SheepitLogLevel, sink: (@Sendable (SheepitLogLevel, String) -> Void)? = nil) {
        self.level = level
        self.sink = sink
    }

    private func intercepted(_ kind: SheepitLogLevel, _ message: String) -> Bool {
        guard let sink else { return false }
        sink(kind, message)
        return true
    }

    convenience init(debug: Bool) {
        self.init(level: debug ? .debug : .warning)
    }

    func debug(_ message: String, _ context: Any?...) {
        guard level.allows(.debug) else { return }
        if intercepted(.debug, message) { return }
        os_log(.debug, log: osLog, "[Sheepit] %{public}@", message)
    }

    func warn(_ message: String, _ context: Any?...) {
        guard level.allows(.warning) else { return }
        if intercepted(.warning, message) { return }
        os_log(.default, log: osLog, "[Sheepit] ⚠️ %{public}@", message)
    }

    /// Shown at `.info` and above, unredacted in the Xcode console. Only for text the SDK
    /// composed itself that carries no credential, e.g. which host an Info.plist config resolved to.
    func notice(_ message: String) {
        guard level.allows(.info) else { return }
        if intercepted(.info, message) { return }
        os_log(.default, log: osLog, "[Sheepit] %{public}@", message)
    }

    /// `.fault` level: persisted by the unified log and surfaced by Console and sysdiagnose
    /// without a debug build. For text the SDK composed itself that carries no credential, and
    /// only for a configuration an app almost certainly did not intend. Gated like `error`:
    /// `.off` silences it, and the same text stays in the diagnostics buffer.
    func fault(_ message: String) {
        guard level.allows(.error) else { return }
        if intercepted(.error, message) { return }
        os_log(.fault, log: osLog, "[Sheepit] %{public}@", message)
    }

    func error(_ message: String, _ context: Any?...) {
        guard level.allows(.error) else { return }
        if intercepted(.error, message) { return }
        // %{private}@ — error messages can carry host/attacker-influenced strings (e.g. a
        // rejected apiUrl's rejection reason), and the redaction regex protecting that one
        // string has already had an under-redaction bug of its own
        // (`SheepitClient.redactingUserinfo`, 2026-09 security follow-up round 3, finding
        // SF-1). Default to NOT dumping error content into the unredacted unified log /
        // sysdiagnose rather than trusting every caller to have already sanitized it.
        os_log(.error, log: osLog, "[Sheepit] ❌ %{private}@", message)
    }
}
