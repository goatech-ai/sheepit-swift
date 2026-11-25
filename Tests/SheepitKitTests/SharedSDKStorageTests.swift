import XCTest
@testable import SheepitKit

/// `SharedSDKStorage.keys` is a hand list; `StorageKeys` is the source of truth. Reads the
/// `StorageKeys` enum's string values straight from `PublicTypes.swift`, so a key added there and
/// not here fails this test instead of leaking between suites.
final class SharedSDKStorageTests: IsolatedTestCase {
    func testTheHelperClearsEveryStorageKey() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SheepitKit/Types/PublicTypes.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        let start = try XCTUnwrap(text.range(of: "enum StorageKeys"))
        let body = String(text[start.upperBound...].prefix { $0 != "}" })
        // `static let name = "…"` or `static let name: String = "…"`.
        let regex = try NSRegularExpression(pattern: #"static let \w+(?:\s*:\s*String)?\s*=\s*"([^"]+)""#)
        let declared = regex.matches(in: body, range: NSRange(body.startIndex..., in: body)).compactMap {
            Range($0.range(at: 1), in: body).map { String(body[$0]) }
        }
        // Exact, both ways: a parse that silently finds fewer keys fails here instead of passing.
        XCTAssertEqual(declared.count, SharedSDKStorage.keys.count, "parsed \(declared)")
        XCTAssertEqual(Set(declared), Set(SharedSDKStorage.keys))
    }

    /// The shipped name is pinned, the test target isolates itself, and a client built without the
    /// seam (an app, including a customer's app-hosted tests) persists to the production suite.
    func testTheProductionSuiteIsPinnedAndOnlyTheSeamMovesIt() {
        XCTAssertEqual(SDKStorageSuite.production, "ai.goatech.sdk")
        let isolated = SDKStorageSuite.name
        XCTAssertNotEqual(isolated, SDKStorageSuite.production, "the test target did not install its own suite")
        XCTAssertTrue(isolated.hasPrefix("ai.goatech.sdk.xctest.\(ProcessInfo.processInfo.processIdentifier)."), isolated)

        // An invalid key makes the client inert, which writes nothing to the suite it is pointed at.
        let config = SheepitConfig(apiKey: "not-a-key", apiUrl: "https://stub.invalid", crashes: CrashConfig(enabled: false))
        SDKStorageSuite.name = SDKStorageSuite.production
        defer { SDKStorageSuite.name = isolated }
        let client = SheepitClient.constructOnlyForTesting(config: config)
        defer { client.destroy() }
        XCTAssertEqual(client.storageSuiteForTesting, "ai.goatech.sdk")
        SDKStorageSuite.name = isolated
        let seamed = SheepitClient.constructOnlyForTesting(config: config)
        defer { seamed.destroy() }
        XCTAssertEqual(seamed.storageSuiteForTesting, isolated)
    }

    /// A class that builds a client before the isolated suite is installed writes the real
    /// `~/Library/Preferences/ai.goatech.sdk.plist` on a filtered or single-class run. Every test
    /// class in this target must inherit `IsolatedTestCase`, which installs it in `class func setUp()`.
    func testEveryTestClassInheritsTheIsolationBase() {
        guard let image = class_getImageName(IsolatedTestCase.self) else { return XCTFail("no image") }
        var count: UInt32 = 0
        guard let names = objc_copyClassNamesForImage(image, &count) else { return XCTFail("no class names") }
        defer { free(names) }
        func inherits(_ cls: AnyClass, from base: AnyClass) -> Bool {
            var current: AnyClass? = class_getSuperclass(cls)
            while let next = current {
                if next == base { return true }
                current = class_getSuperclass(next)
            }
            return false
        }
        var offenders: [String] = []
        for index in 0..<Int(count) {
            let name = String(cString: names[index])
            guard let cls = NSClassFromString(name), inherits(cls, from: XCTestCase.self),
                  cls != IsolatedTestCase.self, !inherits(cls, from: IsolatedTestCase.self) else { continue }
            offenders.append(name)
        }
        XCTAssertEqual(offenders.sorted(), [], "these classes do not get the isolated storage suite")
    }
}
