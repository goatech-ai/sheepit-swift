import Foundation

/// The crash breadcrumb a `track` call leaves: the event name plus values from a FIXED allowlist
/// of keys, never an arbitrary customer property (breadcrumbs land in `crash_reports.breadcrumbs`,
/// which a GDPR erase does not reach). Cross-refs: `SheepitClient.recordTrackBreadcrumb`,
/// `SHEEPIT_BREADCRUMB_MSG_LEN` (256 incl. NUL), `URLScrub`, `DeviceProfile.boundedUTF8`.
///
/// Format: `<name>` then at most two ` <key>=<value>` pairs, e.g.
/// `$flag_exposure flag_key=checkout flag_value=true`. Keys are fixed and contain no space or `=`;
/// a value has control characters and `=` removed and may contain spaces. The message is for a
/// human reading a crash's trail; nothing parses it. `$screen` reads `$screen: <screen label>`
/// verbatim, by design: the same label already ships in the report's `screen_name`, so scrubbing
/// it here would protect nothing. It is bounded by `boundedScreenName` and the 255-byte message
/// cap, not by the 64-byte value cap, then ` path=<scrubbed path>`.
enum TrackBreadcrumb {
    /// Category of a breadcrumb for an SDK-internal (`$`-prefixed) event; every other event is `track`.
    static let internalCategory = "sdk"
    static let eventCategory = "track"

    static let maxValueBytes = 64
    /// The C slot holds 255 bytes plus a NUL, and the server cuts a message to 256 UTF-16 units
    /// (#1758). A UTF-16 string is never longer in units than its UTF-8 form is in bytes, so 255
    /// bytes stays inside both.
    static let maxMessageBytes = 255

    #if DEBUG
    /// Test-only: how many messages were built, to prove the work is skipped when no crash
    /// reporter would receive one.
    static let builtCountForTesting = LockedValue<Int>(0)
    #endif

    static func category(for name: String) -> String {
        name.hasPrefix("$") ? internalCategory : eventCategory
    }

    /// The only keys a breadcrumb may carry, in order. A customer event carries `path` only:
    /// `screen` can be free text.
    private static func allowedKeys(for name: String) -> [String] {
        switch name {
        case "$flag_exposure": return ["flag_key", "flag_value"]
        case "$experiment_exposure": return ["experiment_key", "variant"]
        default: return ["path"]
        }
    }

    private static let strippedFromValues: CharacterSet = {
        var set = CharacterSet.controlCharacters
        set.formUnion(.newlines)
        set.insert("=")
        return set
    }()

    private static let strippedFromNames: CharacterSet = {
        var set = CharacterSet.controlCharacters
        set.formUnion(.newlines)
        return set
    }()

    static func message(_ name: String, _ properties: [String: Any]?) -> String {
        #if DEBUG
        builtCountForTesting.value += 1
        #endif
        var head = removing(strippedFromNames, from: name)
        if name == SheepitClient.screenEventName, let screen = properties?[SheepitClient.screenPropertyKey] as? String,
           !screen.isEmpty {
            head = "\(head): \(screen)"
        }
        var parts = [head]
        if let properties {
            for key in allowedKeys(for: name) {
                guard let raw = properties[key], let text = scalarText(raw) else { continue }
                let scrubbed = key == "path" ? URLScrub.scrubPath(text, queryPolicy: .drop) : text
                let value = clean(scrubbed)
                guard !value.isEmpty else { continue }
                parts.append("\(key)=\(value)")
            }
        }
        return DeviceProfile.boundedUTF8(parts.joined(separator: " "), maxMessageBytes)
    }

    /// String and numeric/Bool scalars; nil for nested values, arrays, nulls and non-finite numbers.
    /// Every numeric (Int, Int64, UInt, Float, Double, Decimal) bridges to `NSNumber`, and a boxed
    /// `NSNumber` 0/1 also satisfies `is Bool`, while `Int8` shares `Bool`'s `objCType` ("c"), so a
    /// Bool is told only by being a CoreFoundation boolean.
    private static func scalarText(_ value: Any) -> String? {
        if let text = value as? String { return text }
        guard let number = value as? NSNumber else { return nil }
        if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
        guard number.doubleValue.isFinite else { return nil }
        return number.stringValue
    }

    private static func removing(_ set: CharacterSet, from value: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in value.unicodeScalars where !set.contains(scalar) {
            scalars.append(scalar)
        }
        return String(scalars)
    }

    /// Control characters, line breaks and `=` removed, trimmed, cut to `maxValueBytes` on a
    /// character boundary.
    private static func clean(_ value: String) -> String {
        let trimmed = removing(strippedFromValues, from: value).trimmingCharacters(in: .whitespaces)
        return DeviceProfile.boundedUTF8(trimmed, maxValueBytes)
    }
}
