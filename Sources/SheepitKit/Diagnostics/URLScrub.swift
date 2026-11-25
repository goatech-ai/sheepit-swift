import Foundation

/// The cross-SDK URL-scrub rule: masks identifier-like path segments, drops origin, fragment and
/// (by policy) query before a path or URL the SDK built from ambient app state enters an event.
/// Source of the rule: `packages/conformance/privacy` (README = the algorithm, `url-scrub.json` =
/// the oracle, run by `ConformanceTests`); reference implementation:
/// `packages/sdk-server/src/request-name.ts`. Scope is accidental capture only: error text the
/// host app's code wrote is bounded elsewhere and never rewritten here.
enum URLScrub {
    enum QueryPolicy { case drop, allowlist }

    /// A scrubbed path over this many UTF-16 units is replaced by `/:id`, never cut.
    static let maxPathUnits = 256
    /// The scrubbed path + query over this many UTF-16 units loses its query, never its path.
    static let maxOutputUnits = 1024
    /// A campaign value is cut to this many UTF-16 units, before a surrogate pair.
    static let maxValueUnits = 200

    private static let allowedQueryNames: Set<String> = [
        "utm_source", "utm_medium", "utm_campaign", "utm_content", "utm_term", "gclid", "fbclid", "ref", "campaign",
    ]

    // `try!` is justified: each pattern is a constant literal, so compilation cannot fail at
    // runtime; a typo would fail every test run (the conformance vectors) the first time this type
    // loads. `\z`, not `$`: ICU's `$` also matches before a final newline, and U+0085 / U+2028 /
    // U+2029 must not act as line ends. No case-insensitive flag: it would let non-ASCII case
    // folds (U+212A KELVIN SIGN) into the ASCII classes.
    private static let numeric = try! NSRegularExpression(pattern: "^\\+?\\d+\\z")
    private static let uuid = try! NSRegularExpression(
        pattern: "^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}\\z")
    private static let longHex = try! NSRegularExpression(pattern: "^[0-9A-Fa-f]{16,}\\z")
    private static let longToken = try! NSRegularExpression(pattern: "^(?=.*\\d)[A-Za-z0-9_\\-.~%=+]{20,}\\z")
    private static let idRules = [numeric, uuid, longHex, longToken]

    /// All splitting is on the scalar view: a `Character` view would fuse `#`, `/`, `?` or `;`
    /// with a following combining mark and miss the delimiter.
    static func scrubPath(_ input: String, queryPolicy: QueryPolicy) -> String {
        // 1. Sanitise (Swift strings cannot hold a lone surrogate, so only controls go here).
        var rest = Array(stripControls(input).unicodeScalars)
        // 2. Fragment, then query.
        if let hash = rest.firstIndex(of: "#") { rest = Array(rest[..<hash]) }
        var query: [Unicode.Scalar]?
        if let q = rest.firstIndex(of: "?") {
            query = Array(rest[(q + 1)...])
            rest = Array(rest[..<q])
        }
        // 3. Origin.
        if rest.starts(with: ["/", "/"]) {
            rest = Array(rest.dropFirst(2).drop { $0 != "/" })
        } else if let n = schemeLength(rest) {
            let scheme = text(rest[..<n])
            let after = Array(rest[(n + 1)...])
            let lower = scheme.lowercased()
            guard lower == "http" || lower == "https", after.starts(with: ["/", "/"]) else { return scheme + ":" }
            rest = Array(after.dropFirst(2).drop { $0 != "/" })
        }
        if rest.isEmpty { rest = ["/"] }
        // 4-5. Segments.
        var path = rest.split(separator: "/", omittingEmptySubsequences: false).map { segment -> String in
            let kept = segment.prefix { $0 != ";" }
            return kept.split(separator: ",", omittingEmptySubsequences: false)
                .map { isIdLike(text($0)) ? ":id" : text($0) }
                .joined(separator: ",")
        }.joined(separator: "/")
        // 6. Cap.
        if path.utf16.count > maxPathUnits { path = "/:id" }
        // 7. Query.
        guard queryPolicy == .allowlist, let query else { return path }
        var seen = Set<String>()
        var pairs: [String] = []
        for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
            let name = text(pair.prefix { $0 != "=" })
            guard allowedQueryNames.contains(name), seen.insert(name).inserted else { continue }
            if pair.contains("=") {
                pairs.append(name + "=" + campaignValue(text(pair.dropFirst(pair.prefix { $0 != "=" }.count + 1))))
            } else {
                pairs.append(name)
            }
        }
        guard !pairs.isEmpty else { return path }
        let out = path + "?" + pairs.joined(separator: "&")
        return out.utf16.count > maxOutputUnits ? path : out
    }

    /// Rule 8: no digit, hex or UUID masking (numeric ad-platform ids must survive), only `@`.
    static func campaignValue(_ input: String) -> String {
        let clean = stripControls(input)
        if containsAt(clean) { return ":id" }
        var out = String.UnicodeScalarView()
        var units = 0
        for scalar in clean.unicodeScalars {
            let width = scalar.utf16.count
            guard units + width <= maxValueUnits else { break }
            out.append(scalar)
            units += width
        }
        return String(out)
    }

    /// Non-dropping percent-decode: every valid `%XX` becomes its byte, an invalid `%` stays
    /// literal, and bytes that are not valid UTF-8 become U+FFFD. Never returns "no candidate".
    static func decodeLenient(_ s: String) -> String {
        let bytes = Array(s.utf8)
        var out = [UInt8]()
        out.reserveCapacity(bytes.count)
        var i = 0
        while i < bytes.count {
            if bytes[i] == 0x25, i + 2 < bytes.count, let h = hex(bytes[i + 1]), let l = hex(bytes[i + 2]) {
                out.append(h << 4 | l)
                i += 3
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func hex(_ b: UInt8) -> UInt8? {
        switch b {
        case 0x30...0x39: return b - 0x30
        case 0x41...0x46: return b - 0x41 + 10
        case 0x61...0x66: return b - 0x61 + 10
        default: return nil
        }
    }

    /// The raw form, or either of two lenient decodes, matches an id class.
    private static func isIdLike(_ part: String) -> Bool {
        let once = decodeLenient(part)
        return [part, once, decodeLenient(once)].contains { s in
            if s.unicodeScalars.contains("@") || s.unicodeScalars.contains("=") { return true }
            let range = NSRange(location: 0, length: (s as NSString).length)
            return idRules.contains { $0.firstMatch(in: s, range: range) != nil }
        }
    }

    /// Whole-value `@` test on the raw form and both decodes (rule 8; also rule 5's `@`).
    private static func containsAt(_ s: String) -> Bool {
        let once = decodeLenient(s)
        return [s, once, decodeLenient(once)].contains { $0.unicodeScalars.contains("@") }
    }

    /// C0 controls and DEL. Scalar view: a grapheme-level filter would miss a control fused to a
    /// combining mark.
    private static func stripControls(_ s: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in s.unicodeScalars where scalar.value > 0x1F && scalar.value != 0x7F { out.append(scalar) }
        return String(out)
    }

    private static func text<C: Collection>(_ scalars: C) -> String where C.Element == Unicode.Scalar {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars)
        return String(view)
    }

    /// Length of `^[A-Za-z][A-Za-z0-9+.-]{0,31}` when a `:` follows it, else nil (at most 32
    /// characters before the colon; a longer scheme-shaped prefix is a path).
    private static func schemeLength(_ s: [Unicode.Scalar]) -> Int? {
        for (i, scalar) in s.enumerated() {
            let v = scalar.value
            let letter = (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
            if scalar == ":" { return i > 0 ? i : nil }
            guard i < 32 else { return nil }
            let ok = i == 0 ? letter : (letter || (0x30...0x39).contains(v) || v == 0x2B || v == 0x2D || v == 0x2E)
            if !ok { return nil }
        }
        return nil
    }
}
