import Foundation

/// Measures cold start (process launch to first frame) and warm start durations.
/// Every field below is read and written under `lock`: foreground notifications arrive on main, the
/// summary reads on the monitor actor. Sampling (`captureContext`) always runs outside it.
final class StartupTracker: @unchecked Sendable {
    private let onMetric: @Sendable (PerformanceMetric) -> Void
    private let processStartTime: TimeInterval
    private let captureContext: @Sendable () -> PerfBatchContext?
    private let epoch: IdentityEpoch
    private let lock = NSLock()
    /// Test seam: runs between the sample and `lock`, where an identity switch used to slip through.
    var testHookBeforeLock: (() -> Void)?
    /// Test seam: runs right after the single read of the window under `lock`.
    var testHookAfterWindowRead: (() -> Void)?
    private var coldStartRecorded = false
    private var warmStartBegin: TimeInterval?
    private var coldContext: PerfBatchContext?
    private var warmContext: PerfBatchContext?
    /// An identity change (`IdentityEpoch.window`) before the first frame drops a pending warm start
    /// and re-captures the cold context; neither may carry the previous identity.
    private var seenEpoch: UInt64
    private var _coldStartMs: Double?
    private var _warmStartMs: Double?

    var coldStartMs: Double? { lock.lock(); defer { lock.unlock() }; return _coldStartMs }
    var warmStartMs: Double? { lock.lock(); defer { lock.unlock() }; return _warmStartMs }

    init(captureContext: @escaping @Sendable () -> PerfBatchContext? = { nil },
         initialContext: PerfBatchContext? = nil,
         epoch: IdentityEpoch = IdentityEpoch(),
         onMetric: @escaping @Sendable (PerformanceMetric) -> Void) {
        self.captureContext = captureContext
        self.coldContext = initialContext ?? captureContext()
        self.epoch = epoch
        self.seenEpoch = epoch.window
        self.onMetric = onMetric
        self.processStartTime = ProcessInfo.processInfo.systemUptime
    }

    /// Call when the first frame is rendered after launch or foregrounding.
    func markFirstFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        // The sample's window is compared to the epoch INSIDE the lock: a switch between the sample
        // and the lock would otherwise store the previous user's context as the new cold context.
        let sampledWindow = epoch.window
        let sampled = captureContext()
        testHookBeforeLock?()
        lock.lock()
        // One read of the window for every decision below: it sits behind another lock, so a switch
        // between two reads would split them.
        let window = epoch.window
        testHookAfterWindowRead?()
        let live = window == sampledWindow ? sampled : nil
        let epochMoved = window != seenEpoch
        if epochMoved {
            seenEpoch = window
            warmStartBegin = nil
            warmContext = nil
            // A sample that does not belong to this window ships the start anonymized, not nil
            // (the monitor backfills nil with the live identity and receipt).
            if !coldStartRecorded { coldContext = live?.deviceId != nil ? live : PerfBatchContext.anonymous(from: sampled) }
        }

        if let warmStart = warmStartBegin {
            let duration = (now - warmStart) * 1000
            _warmStartMs = duration
            warmStartBegin = nil
            // A warm start spans a foreground transition; if the user or device changed inside it the
            // start context's receipt belongs to someone else.
            var context = warmContext
            if let held = context, let live, !held.sameIdentity(as: live) {
                context = live.deviceId != nil ? live.withoutReceipt() : held.anonymized()
            }
            lock.unlock()
            onMetric(PerformanceMetric(
                metricType: "startup",
                metricName: "warm_start",
                valueMs: duration,
                statusCode: nil,
                isError: false,
                timestamp: ISO8601DateFormatter().string(from: Date()),
                context: context ?? PerfBatchContext.anonymous(from: nil)
            ))
            return
        }

        guard !coldStartRecorded else { lock.unlock(); return }
        coldStartRecorded = true
        let duration = (now - processStartTime) * 1000
        _coldStartMs = duration
        let context = coldContext ?? PerfBatchContext.anonymous(from: nil)
        lock.unlock()
        onMetric(PerformanceMetric(
            metricType: "startup",
            metricName: "cold_start",
            valueMs: duration,
            statusCode: nil,
            isError: false,
            timestamp: ISO8601DateFormatter().string(from: Date()),
            context: context
        ))
    }

    /// Call when the app enters the foreground (warm start begins).
    func markWarmStart() {
        let started = ProcessInfo.processInfo.systemUptime
        let sampledWindow = epoch.window
        let sampled = captureContext()
        testHookBeforeLock?()
        lock.lock()
        // A sample a reset overtook names the old identity: keep only the measurement. Checked under
        // the lock so a switch between the sample and the lock is caught too, with one read of the window.
        let window = epoch.window
        testHookAfterWindowRead?()
        let context = window == sampledWindow ? sampled : sampled?.anonymized()
        if window != seenEpoch {
            seenEpoch = window
            if !coldStartRecorded { coldContext = context }
        }
        warmStartBegin = started
        warmContext = context
        lock.unlock()
    }
}
