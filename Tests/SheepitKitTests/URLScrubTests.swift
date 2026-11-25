import XCTest
@testable import SheepitKit

/// Swift-specific traps the shared vectors cannot express: `String`/`Character` semantics. The
/// rule itself is tested by `ConformanceTests.testURLScrubVectors` (`packages/conformance/privacy`).
final class URLScrubTests: IsolatedTestCase {
    /// A combining mark fuses with the delimiter before it in a `Character` view, so `#` + U+0301
    /// is one Character and a Character-level split would keep the fragment.
    func testADelimiterFollowedByACombiningMarkStillSplits() {
        XCTAssertEqual(URLScrub.scrubPath("/a#\u{301}secret", queryPolicy: .drop), "/a")
        XCTAssertEqual(URLScrub.scrubPath("/a?\u{301}x=1", queryPolicy: .drop), "/a")
        XCTAssertEqual(URLScrub.scrubPath("/a/\u{301}/12345", queryPolicy: .drop), "/a/\u{301}/:id")
        XCTAssertEqual(URLScrub.scrubPath("/a/b;\u{301}jsessionid=1", queryPolicy: .drop), "/a/b")
    }

    /// `@` followed by a combining mark is one grapheme that `contains("@")` would miss.
    func testAtSignWithACombiningMarkIsStillMasked() {
        XCTAssertEqual(URLScrub.scrubPath("/u/a@\u{301}b.co", queryPolicy: .drop), "/u/:id")
    }

    func testLenientDecodeNeverFailsAndRepairsInvalidUTF8() {
        XCTAssertEqual(URLScrub.decodeLenient("100%"), "100%")
        XCTAssertEqual(URLScrub.decodeLenient("%zz%41"), "%zzA")
        XCTAssertEqual(URLScrub.decodeLenient("%E9%3D"), "\u{FFFD}=")
    }
}
