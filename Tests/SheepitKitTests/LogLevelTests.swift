import XCTest
@testable import SheepitKit

final class LogLevelTests: IsolatedTestCase {
    func testDefaultIsWarning() {
        XCTAssertNil(SheepitConfig(apiKey: "k").logLevel)
        XCTAssertNil(SheepitConfig(infoDictionary: ["SheepitAPIKey": "k"]).logLevel)
        XCTAssertEqual(SheepitLogLevel.effective(logLevel: nil, debug: false), .warning)
    }

    func testGatingMatrix() {
        let message: [SheepitLogLevel] = [.error, .warning, .info, .debug]
        for configured in SheepitLogLevel.allCases {
            for m in message {
                XCTAssertEqual(configured.allows(m), configured.rawValue >= m.rawValue, "\(configured) vs \(m)")
            }
        }
        XCTAssertFalse(SheepitLogLevel.debug.allows(.off))
        for m in message { XCTAssertFalse(SheepitLogLevel.off.allows(m)) }
    }

    func testExplicitLevelBeatsDebugFlagAndDebugTrueDefaultsToDebug() {
        XCTAssertEqual(SheepitLogLevel.effective(logLevel: nil, debug: true), .debug)
        XCTAssertEqual(SheepitLogLevel.effective(logLevel: .off, debug: true), .off)
        XCTAssertEqual(SheepitLogLevel.effective(logLevel: .error, debug: true), .error)
        let plist = SheepitConfig(infoDictionary: ["SheepitAPIKey": "k", "SheepitLogLevel": "info"])
        XCTAssertEqual(SheepitLogLevel.effective(logLevel: plist.logLevel, debug: true), .info)
        XCTAssertEqual(SheepitLogLevel.effective(logLevel: .info, debug: false), .info)
        XCTAssertEqual(SheepitLogLevel.effective(logLevel: .off, debug: false), .off)
    }

    func testInfoPlistParsing() {
        func level(_ v: Any?) -> (SheepitLogLevel?, [String]) {
            var info: [String: Any] = ["SheepitAPIKey": "k"]
            if let v { info["SheepitLogLevel"] = v }
            let c = SheepitConfig(infoDictionary: info)
            return (c.logLevel, c.activeInfoPlistWarnings)
        }
        XCTAssertEqual(level("off").0, .off)
        XCTAssertEqual(level("None").0, .off)
        XCTAssertEqual(level("DeBuG").0, .debug)
        XCTAssertEqual(level("  Error ").0, .error)
        XCTAssertTrue(level("INFO").1.isEmpty)
        let bad = level("verbose")
        XCTAssertNil(bad.0)
        XCTAssertEqual(bad.1.count, 1)
        XCTAssertFalse(bad.1[0].contains("verbose"))
        XCTAssertNil(level("").0)
        XCTAssertNil(level(3).0)
    }

    func testOffWithDebugTrueIsSilentThroughSink() {
        final class Box: @unchecked Sendable { var n = 0 }
        let box = Box()
        let level = SheepitLogLevel.effective(logLevel: .off, debug: true)
        let logger = Logger(level: level, sink: { _, _ in box.n += 1 })
        logger.debug("d"); logger.warn("w"); logger.error("e"); logger.fault("f")
        XCTAssertEqual(box.n, 0)
    }

    func testPinnedNames() {
        XCTAssertEqual(SheepitLogLevel.allCases.map(\.name), ["off", "error", "warning", "info", "debug"])
        for l in SheepitLogLevel.allCases { XCTAssertEqual(SheepitLogLevel(name: l.name), l) }
    }

    func testInvalidLogLevelWarnsInEveryEnvironment() {
        for env in ["production", "staging"] {
            var c = SheepitConfig(infoDictionary: ["SheepitAPIKey": "k", "SheepitLogLevel": "loud"])
            c.environment = env
            XCTAssertEqual(c.activeInfoPlistWarnings.count, 1, env)
        }
    }

    func testNearMissKeyWarnsAndLeavesLevelUnsetSoDefaultApplies() {
        var c = SheepitConfig(infoDictionary: ["SheepitAPIKey": "k", "SheepitLoglevel": "off"])
        c.environment = "staging"
        XCTAssertNil(c.logLevel)
        XCTAssertEqual(c.activeInfoPlistWarnings.count, 1)
        XCTAssertTrue(c.activeInfoPlistWarnings[0].contains("SheepitLoglevel"))
    }

    func testNearMissKeyResolvesToWarningOrDebugDependingOnDebugFlag() {
        let c = SheepitConfig(infoDictionary: ["SheepitAPIKey": "k", "SheepitLoglevel": "off"])
        XCTAssertEqual(SheepitLogLevel.effective(logLevel: c.logLevel, debug: false), .warning)
        XCTAssertEqual(SheepitLogLevel.effective(logLevel: c.logLevel, debug: true), .debug)
    }

    /// A level set in code makes a bad or misspelled Info.plist level moot: no warning about it.
    func testLogLevelSetInCodeSuppressesTheInfoPlistLogLevelWarnings() {
        for plist in [["SheepitLogLevel": "loud"], ["SheepitLoglevel": "off"]] {
            var c = SheepitConfig(infoDictionary: ["SheepitAPIKey": "k"].merging(plist) { a, _ in a })
            XCTAssertEqual(c.activeInfoPlistWarnings.count, 1, "unset in code: still warns")
            c.logLevel = .info
            XCTAssertTrue(c.activeInfoPlistWarnings.isEmpty, "set in code: \(plist)")
        }
    }

    func testOnlyStaticKeyReasonsAreLoggedPublicly() {
        let hex = String(repeating: "a", count: 64)
        let reasons = [
            SheepitClient.create(config: SheepitConfig(apiKey: "nope", apiUrl: "https://stub.invalid")),
            SheepitClient.create(config: SheepitConfig(apiKey: "lp_dev_xxx_\(hex)", apiUrl: "https://stub.invalid")),
            SheepitClient.create(config: SheepitConfig(apiKey: "lp_sec_xxx_\(hex)", apiUrl: "https://stub.invalid")),
        ].compactMap(\.inertReason)
        XCTAssertEqual(reasons.count, 3)
        for reason in reasons { XCTAssertEqual(SheepitClient.publiclyLoggableInertReason(reason), reason) }
        let urlReason = SheepitClient.apiURLRejectionReason(for: "https://host.example/?token=s3cret")
        XCTAssertNotNil(urlReason)
        XCTAssertNil(SheepitClient.publiclyLoggableInertReason(urlReason ?? ""), "echoes the URL")
    }

    func testEnvironmentVariantWarningStillProductionOnly() {
        var c = SheepitConfig(infoDictionary: ["SheepitAPIKey": "k", "SHEEPIT_ENVIRONMENT": "x"])
        XCTAssertEqual(c.activeInfoPlistWarnings.count, 1)
        c.environment = "staging"
        XCTAssertTrue(c.activeInfoPlistWarnings.isEmpty)
    }

    func testLoggerMethodsConsultAllows() {
        final class Box: @unchecked Sendable {
            let lock = NSLock()
            var seen: [SheepitLogLevel] = []
        }
        for configured in SheepitLogLevel.allCases {
            let box = Box()
            let logger = Logger(level: configured, sink: { kind, _ in
                box.lock.lock(); box.seen.append(kind); box.lock.unlock()
            })
            logger.debug("d"); logger.warn("w"); logger.notice("n"); logger.error("e"); logger.fault("f")
            let expected: [SheepitLogLevel] = [.debug, .warning, .info, .error, .error]
                .filter { configured.allows($0) }
            XCTAssertEqual(box.seen, expected, "\(configured)")
        }
    }
}
