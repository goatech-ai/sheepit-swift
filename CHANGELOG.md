# Changelog

All notable changes to `SheepitKit` (the Sheepit Swift SDK).

Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/); the
package uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

> Published to the SPM mirror
> [`goatech-ai/sheepit-swift`](https://github.com/goatech-ai/sheepit-swift) by
> `.github/workflows/publish-sdk-swift.yml` when a `swift-v<version>` tag is
> pushed.
>
> The version here must always equal `SDKDefaults.sdkVersion` — it is stamped
> on every ingested event, so a mismatch misattributes release-health data to
> a version that does not exist. The mirror workflow enforces this before it
> tags.

> **🔴 Version policy: this package stays on `0.x` until the API is stable.**
> `1.0.0` and `1.0.1` were cut too early — they claimed stability the surface
> did not have, and breaking changes kept coming. Those two tags stay on the
> mirror (deleting a published tag breaks whoever pinned it) but the `1.x`
> line is **abandoned; it will receive no further releases**. Development
> continues on `0.x`, where SemVer permits breaking changes in a minor bump,
> and **`2.0.0` is reserved for the first genuinely stable release.**
>
> Consequence to state plainly when anyone integrates: SPM's `from: "1.0.0"`
> resolves `>=1.0.0 <2.0.0`, so **a consumer pinned to `1.0.x` will never
> receive a `0.x` release.** They are frozen until they re-pin to `0.x`.

## [Unreleased]

## [0.13.2] - 2026-11-27

### Upgrading from 0.13.1

- **Pin `exact: "0.13.2"`.** No public API is added, removed or renamed.
- The SDK now sends one `$config_applied` event per newly applied config version (below). It reaches
  `onEvent` and counts as an event like the other `$`-prefixed events.

### Added

- **`$config_applied` event.** When a new config version reaches memory, the SDK queues one
  `$config_applied` event with two properties:
  - `config_version`: the digits `/v1/config` returns;
  - `source`: `network` for a fetched body, or `launch_cache` for the cache applied at launch.

  It is stamped with the moment the config was applied, not the flush, so the dashboard can show how long
  a published config takes to reach devices.

  It is sent once per version and per device:
  - A 304, an unchanged poll, a repeat of the version the launch cache already applied, and a relaunch on
    the same cached version send nothing.
  - The last reported version is recorded only once its event is queued, so a client destroyed in
    between reports it on the next launch.
  - That version is cleared when `reset()` switches to a new device, or when a replacement device is
    swapped in after the server erased the old one, so the new device reports its own first apply.
    A `reset()` that keeps the device keeps it.
  - The write is skipped if any reset happened since the apply began.
  - A config applied before the client finished starting is reported once the client is ready.

  An unresolved (memory-only) body does not report, and a version that is not 1 to 18 digits is never
  sent.

## [0.13.1] - 2026-11-26

### Upgrading from 0.13.0

- **Pin `exact: "0.13.1"`.** No public API is added, removed or renamed.
- **Behavior change for apps whose own unit or snapshot tests start SheepitKit:** queued crash reports and feedback are no longer redirected to a per-run temp directory when XCTest is loaded. A host app's own unit or snapshot tests now use the production queue: they can upload and clear real pending reports, and adopt a crash left over from before the run. Before, that queue was a temp directory discarded between runs, so queued items were lost. SheepitKit's own tests isolate through an internal seam, and the runtime XCTest detection is gone from the shipped binary. To leave the real queues untouched, do not start SheepitKit in that test run. `crashes: CrashConfig(enabled: false)` stops crash capture and upload, but launch still prunes expired crash reports (the same ones a normal launch drops) and drains the feedback queue. A test API URL does not isolate the crash queue: it is local, not scoped by URL, and a test server's response can delete a real report. The feedback queue is scoped by API URL.
- Events captured by 0.13.1 from an app whose `CFBundleVersion` is empty omit `app.build` instead of sending `""`. Events already queued by 0.13.0 and flushed after the upgrade still carry `""`.

### Fixed

- The crash handler no longer calls dyld (`_dyld_image_count`, `_dyld_get_image_name`, `_dyld_get_image_header`) from inside the signal handler, where it could take a lock a crash during an image load already holds. The loaded-image list is now captured at install time and kept current by dyld's add/remove-image callbacks, in a fixed-capacity array the handler only reads. The on-disk crash report format is unchanged.
- A user switch landing between a performance summary's sample and its lock could ship the previous user's assignment receipt on the new user's frames (frame summary) or cold start. The window check now runs under the lock, with one read of the identity epoch. A window with no usable sample (overtaken by a switch, or no device id) ships an explicitly anonymized context (no user, device, session or receipt), so the monitor's backfill cannot attach the live identity to it; a frame window is sampled again at the next report.
- **`app.build` is no longer `""` on events.** The event snapshot stamped `CFBundleVersion` raw, so an empty
  one shipped `app.build: ""` on every event while crashes, performance, feedback and registration already
  treated it as absent. It now goes through the same rule: empty is absent, a long value is bounded. This
  closes the follow-up the 0.13.0 notes left open.
- **`$app_update` build detection survives a host `appVersion` containing U+001F.** The stored build marker
  was split on its first separator, so such a version made the stored build read as nil (a legacy marker) and
  a build-only `$app_update` was never emitted for that install. It splits on the last one.
- **An Info.plist `SheepitLogLevel` problem no longer warns when `logLevel` is set in code.** The plist value
  is moot then; the warning only misled.
- **The inert-client reason for a rejected API key is readable in the Xcode console.** `os_log` redacted it
  as `<private>`. Only the three fixed API-key reasons are repeated unredacted; the `apiUrl` and
  `environment` reasons echo host input and stay private.
- README: an unrecognised `SheepitLogLevel` leaves the level unset (so `debug: true` still means `.debug`)
  rather than forcing `warning`.

## [0.13.0] - 2026-11-26

### Upgrading from 0.12.0

- **Pin `exact: "0.13.0"`.** No public API is removed or renamed. Added: `SheepitConfig.logLevel` and the
  `SheepitLogLevel` enum (also the Info.plist key `SheepitLogLevel`).
- **Console output changes without any config change.** The os_log subsystem is now `ai.sheepit.sdk`
  (update Console / `log stream` filters). `notice` lines need `.info`, so at the unset default (`.warning`)
  they are now silent; set `logLevel = .info` or `debug: true` to keep them.
- **`flagChanges()` is no longer a per-poll heartbeat.** It now fires only when a flag value, an experiment
  assignment or the applied identity changes. Code that used it to detect that a refresh ran should use
  `diagnostics()` / `getRecentDiagnostics()` (`config.applied_unchanged` / `config.applied_changed`) instead.
- The first launch on 0.13.0 has no stored build, so it records one and emits no build-triggered
  `$app_update` (a version change still fires as before). Build-only updates count from the next build.

### Added

- `SheepitConfig.logLevel` (`SheepitLogLevel`: `.off`, `.error`, `.warning`, `.info`, `.debug`; `nil` by default, which runs as `.warning`), also settable from Info.plist as `SheepitLogLevel` (case-insensitive; `none` is an alias of `off`; an invalid value or a near-miss key name warns in every environment and leaves it unset). An explicit level (code or Info.plist) always wins over `debug: true`; `debug: true` only raises the unset default to `.debug`. `.off` silences everything, including the missing-`SheepitAPIURL` `.fault`, which stays visible as the `config.hosted_default_api_url` diagnostic.

### Changed

- The os_log subsystem is now `ai.sheepit.sdk` (was `ai.goatech.sdk`). Update any Console or `log stream` filter. The storage suite name is unchanged.
- `.off` also suppresses the `.fault` for a missing `SheepitAPIURL`; the diagnostic bus (`getRecentDiagnostics()` / `onDiagnostic`, code `config.hosted_default_api_url`) still carries it.
- `warn` and `notice` lines are now gated by `logLevel`; before, they always logged.

### Fixed

- `flagChanges()` no longer fires, and the cached config body is no longer rewritten, on every `/v1/config` poll. The API answers a full 200 each interval, each with a fresh `assignment_token` and `etag`, and SheepitKit read every one as a change. A poll whose flag values and experiment assignments match the applied ones now publishes nothing and only refreshes the cache's freshness stamp; the live token is still taken from every response. A changed flag value, assignment, or applied identity publishes and writes as before. `diagnostics()` / `getRecentDiagnostics()` report `config.applied_unchanged` / `config.applied_changed` (debug) for each applied response that reaches the cache (a body held back after `identify()` emits neither; an oversize one emits `config.cache_too_large`). `flagChanges()` is therefore no longer a per-poll heartbeat: do not use it to detect that a refresh ran.

- `$app_update` now fires when only the build (`CFBundleVersion`) changes, not just the version. It carries `previous_build` / `current_build` (omitted when unknown) and `trigger` (`"version"` or `"build"`). The build is recorded in a new `gt_installed_app_build` key beside the unchanged version key; an install with only the old version marker backfills it silently on its first launch, with no event. Builds shipped before the host app takes this SDK are never backfilled.
- `$app_update` no longer fires one spurious `trigger=build` after a downgrade and re-upgrade. The stored build (`gt_installed_app_build`) is now bound to the version it was recorded for (`"<version>\u{1F}<build>"`); a build recorded for another version, or a bare value from an earlier SheepitKit, reads as unknown and is migrated silently. The version key is unchanged, so an older SDK reads it as before. For `$app_update`, device registration, performance and feedback payloads, an empty `CFBundleVersion` is now treated as unknown: never stored, and no `current_build: ""` on the wire. (Tracked events still stamp `app.build` from the raw value; that is a separate follow-up.)
- The config cache skip (an unchanged poll no longer rewrites the body) now also requires the stored label to decode and equal the applied one, as the 304 path does, instead of only checking that a label exists.
- The `captureError` and `recordRequest` burst limiters now time their 60-second window on `CLOCK_MONOTONIC`, which keeps running while the device sleeps. They used `ProcessInfo.systemUptime`, which stops during sleep, so a window opened before a night asleep could still read as open on wake and suppress the first errors of the new session.

## [0.12.0] - 2026-11-24

### Upgrading from 0.11.0

- **Pin `exact: "0.12.0"`.** No public API is removed or renamed. Added: `refreshConfig()`, `screen(_:path:properties:)` and
  `SheepitConfig.maxOfflineQueueSize` (100...2,000, default 500). A function reference such as
  `let f = client.screen` now needs a type annotation, because `screen` has a second overload.

### Added

- Public `refreshConfig() async` and `refreshConfig(completion:)` revalidate and apply current flags without a relaunch. Explicit calls bypass the foreground throttle and share compatible in-flight configuration requests. App foreground transitions request a refresh at most once per 30 seconds, measured on a clock that keeps running while the device sleeps; network failures retain the last configuration. The automatic foreground refresh is UIKit-only (iOS, iPadOS, tvOS, Mac Catalyst); macOS and watchOS apps call `refreshConfig()` themselves.

- `screen(_:path:properties:)` accepts a bare path or full HTTP(S) URL, masks identifier-like path segments and drops the origin, fragment and every query parameter.
- `SheepitConfig.maxOfflineQueueSize` configures persisted failed-event capacity (default 500, clamped to 100...2,000), with oldest-first eviction and startup backlog trimming. Healthy live delivery is independent of offline capacity. A retryable failed flush writes to disk only what fits; the rest stays in the in-memory queue (`maxQueueSize`), as in 0.11.0, so one failure never evicts events past the offline capacity.

### Changed

- `recordRequest`'s `error_message` is now a fixed text (`Network request failed` / `HTTP request failed`) and never embeds the error's own text or a URL. `error_name`, `error_domain` and `error_code` are unchanged.
- A `track` crash breadcrumb now reads the event name plus at most two values from a fixed allowlist, e.g. `$flag_exposure flag_key=checkout flag_value=true`: `$flag_exposure` copies `flag_key` and `flag_value`, `$experiment_exposure` copies `experiment_key` and `variant`, and every other event, `$screen` included, copies `path` only. `$screen` still reads `$screen: <your screen label>` (unchanged), then its path. No other property is ever copied. `path` goes through the URL scrub, control characters and `=` are removed, each value is cut to 64 bytes, and the message to 255 bytes on a character boundary. `captureError` and `recordRequest` keep their `error` / `http` breadcrumbs and add no second one for their `$error` / `$http_error` events; the SDK's internal-failure `$error` keeps its single `sdk` breadcrumb. Events whose name starts with `$` get category `sdk`; the rest stay `track`.
- A crash report whose last sampled free memory was 0 MB, captured by this build or later, from an app, now sends `free_memory_mb: 0` instead of omitting it. A process that cannot report memory (macOS, Mac Catalyst, an iOS app on a Mac, an app extension), a host that never sampled, a report captured by an older build, and a corrupt value above `Int32.max` still send nothing.

### Fixed

- For a non-http(s) scheme (ws, wss, file, custom) `recordRequest`'s `url` and `path` are just `scheme:` (e.g. `wss:`), per the shared rule; the `http` breadcrumb reads `GET wss: network_failure` instead of gluing the host to it.
- `recordRequest` scrubs the `path` and `url` of `$http_error` with the cross-SDK URL-scrub rule (source: `packages/conformance/privacy`; reference implementation: `packages/sdk-server/src/request-name.ts`) and the `drop` query policy: id-like path segments become `:id`, matrix parameters are dropped, a path over 256 UTF-16 units becomes `/:id`. Repeat suppression keys on the unmasked path, held in memory only.
- `captureError`'s `error_description` and other host-app error text are unchanged: the SDK sends error text as your code produced it, bounded and never rewritten. There is no free-text scrubbing.

## [0.11.0] - 2026-11-17

### Changed — coordinated receipt cutover

- **Requires a server with the assignment-token contract active before upgrading to 0.11.0.** Upgrade the target server/BYOC first.

- Events and exposures carry one opaque assignment receipt captured with their applied config; legacy experiment maps and their byte-budget machinery are removed. Queued events retain their captured receipt across refreshes and restarts. An event re-stamped to a replacement device (C5, registration adoption) ships no token: a receipt is bound to the device row it was issued for.
- Native crash uploads use the full identity and receipt saved together in N1's v3 cohort. Older tokenless crash/queue artifacts remain unattributed; uploading never borrows the current user's receipt.
- Performance intervals and spans capture their receipt and identity when they start or are observed. Public `startSpan()` freezes that context before its actor task is queued, so a delayed actor cannot borrow a later identity or config; uploads retain the captured values.
- Performance data follows the identity it was measured under. `reset()` ends it: a span still open across a logout, an ANR detected or recovered after one (including a logout during the main-thread ping wait), and a pending warm start ship without the logged-out user's identity or receipt (spans and ANRs keep their duration), and the cumulative frame summary restarts for the next user. A different user identifying on the same device restarts the frame summary and warm start too, while a span started under the first user stays theirs. A device-id change ends receipts before the new id is visible. A summary or warm start whose live user or device no longer matches (or is unknown) ships with no receipt, and a mixed frame window ships its counts with no identity. A contended sampling gate now ships the identity without a receipt instead of dropping the whole context, and the batch envelope names nobody (each metric carries its own context).
- Invalid config receipts, including strings containing NUL, emit a structured diagnostic without their value and cannot replace valid flags or erase the saved full crash identity. Unknown or malformed persisted receipt status becomes unattributed without discarding unrelated queued events.
- Pending exposure reads are released only by an eligible receipt for the current identity. Alias-only refresh preserves deduplication. Ordinary flags and the existing hosted 8,192-byte context limit remain unchanged; 500 experiment memberships are supported when ordinary context fits, while large ordinary flag snapshots can still be rejected.

While the server's assignment-token contract is inactive, this version loses attribution it used to carry: events, exposures and performance metrics ship no assignment (they are counted but not tied to an experiment arm), and crash reports no longer carry `active_experiments` (always nil; the native cohort carries the receipt instead). Events already queued by 0.10.x when the app upgrades lose their experiment assignments once, because the legacy maps are not migrated; they send as tokenless events. Events re-stamped to a replacement device carry no token.

Upgrade the target server/BYOC (assignment-token contract active) and verify durable key custody before adopting this minor. Existing older SDK events remain accepted without experiment attribution; release and activation gates remain separate.

### Fixed

- Crash snapshots retain full valid user, device and session identifiers in a versioned supplement, together with their optional capture-time receipt. Frozen report/v1 layouts and older readers remain supported.
- Identity changes refresh the native crash identity synchronously. Interrupted or corrupt snapshots are unavailable instead of pairing a receipt with partial or repaired identity.
- Unstarted and failed-install reporters cannot overwrite another reporter's live context. Structured diagnostics name unavailable capture/read outcomes without identifiers or receipt contents.
- Malformed saved image counts are bounded before conversion on 32-bit targets.
- Unreadable, unknown or mismatched saved sidecars cannot restore truncated legacy identity; valid old layouts and missing-sidecar compatibility remain supported.

The merged N1 prerequisite retained its event wire contract; the receipt-only Swift port above is a separate coordinated cutover, with publication and activation still gated. The founder approved compiler IR evidence for only the two arm64_32 bound-before-conversion lines; watchOS runtime validation remains unexecuted, and 64-bit test success does not establish that target's overflow behavior. An existing watchOS `FrameTracker` typecheck limitation remains separately tracked in `PENDING_WORK.md`; this change does not certify watchOS or waive release gates.

## [0.10.2] - 2026-11-09

A device that cannot reach the server keeps the flags it last had, from the first line after
`create`. Founder decision, 2026-11-09: the pilot's app reaches Sheepit only inside its VPN, and off
it every launch read every flag at its default.

### Upgrading from 0.10.1

- **Pin `exact: "0.10.2"`.** No public API is removed or renamed. Added: `View.sheepitScreen(_:properties:client:)`
  and `SheepitConfig.isUsingDefaultHost`; new event `$session_end`.
- **`configOfflineMaxAge` now defaults to `.infinity` (no limit).** The cached config is applied at
  launch whatever its age. To keep the previous behaviour set `configOfflineMaxAge: 604_800`
  (7 days, 0.9.0 to 0.10.1) or `86_400` (24 hours, 0.8.0 and earlier).
- **The launch cache is applied before `create(config:)` / `initialize(config:)` return.** If your
  app waited (`awaitConfig`) only to get past the launch race, it no longer has to.
- **`configOfflineMaxAge` reads `.infinity` by default, so `Int(config.configOfflineMaxAge)` in your
  code traps.** Check `isFinite` before converting it, or compare it as a `TimeInterval`.
- **`identify(userId:timeout:)` is never settled by the launch cache.** The cache is applied inside
  `create`, before the server has confirmed any user this session, so the wait ends only when a
  config fetched for that user lands. Offline it returns `.timedOut`, with the cached values in place.

### Added (go-live)

- **`$session_end` with `duration_ms`.** One per finished session, carrying the ended session's own
  id and timestamped at its last activity. Queued when the idle window is found elapsed (next event,
  foreground, or the next launch if the process died); not sent on every background, since a return
  within 30 minutes continues the session. No background task is held. The server accepts any
  `$`-prefixed event name, so no server change is needed.
- **`.sheepitScreen("Checkout")` SwiftUI modifier**: `$screen` once per appearance, deduplicated
  against repeated `onAppear`. Automatic UIKit tracking is not shipped.
- **`SheepitConfig.isUsingDefaultHost`** (read-only; true for `api.sheepit.ai` and `api.goatech.ai`),
  and a `.fault`-level unified-log line at `create(config:)` when `SheepitAPIURL` is absent from
  Info.plist and events go to the hosted default. The default host is unchanged and `create` never
  fails on it.
- **The cached `/v1/config` body is capped at 512 KiB**, on write (applied in memory only; the older
  cache is removed; `config.cache_too_large` diagnostic) and on read at launch (`oversize` drop
  reason), since it is decoded on the launch thread and no longer expires.
- `$session_end` is stamped with the app version and build its session began under, so an update
  between the session and its end does not move it into the new release.
- `reset()` queues the outgoing session's `$session_end` (no orphaned `$session_start` per logout).
- New storage keys `gt_session_started_at`, `gt_session_ended_id`, `gt_session_app_version`,
  `gt_session_app_build`.

### Fixed

- **A flag read on the line after `create` answers with the cached value.** The cache used to be
  applied from a `Task` after the client was handed back, so a read on the next line raced it, and an
  app that read its flags once at launch kept the compiled-in defaults for the whole session when the
  server was unreachable. The cache (flags and experiment assignments) is now applied synchronously,
  inside the same reset gate as before, so a `reset()` racing the launch still applies nothing. A
  fetch that lands later, and its 304, behave exactly as before.
- **An old cache is no longer deleted at launch.** A failed fetch (no network, a 5xx, a 403) never
  deleted it; the 7-day launch limit did. The cache now goes only when a successful fetch replaces it,
  when `reset()` runs, or past a finite `configOfflineMaxAge` the host sets.
- **An identity change no longer puts one person in both arms of an experiment.** After an
  `identify(userId:)` that switches users, every experiment entry on an event is sent as
  `subject_status: "identity_changed"` and left out of `context.experiments`, whatever its
  `subject_kind`. This lasts until the config for the new user lands. Before, only user-kind entries
  were marked. But `/v1/config` reports the kind of the subject it bucketed, so a user-unit
  experiment on an anonymous device arrives as `"device"`. Its events were credited to the device's
  arm until the refetch re-bucketed the person by user (measured 2026-10-28). Ingest already sets
  marked entries aside as unattributed claims, so nothing changes on the wire. Three bounds:
  - Only a real switch arms this. A launch that re-sends the same user does not.
  - A bind that fails, goes unanswered or is never sent ends the switch at the first server config
    whose fetch started after the bind ended. The SDK starts that fetch right away, because a poll
    answered 304 applies nothing, and if it fails every later poll skips the ETag until one
    succeeds. After that only user-kind entries are marked, so a failed bind leaves every claim
    unattributed only until a config fetch that the server resolves for this device succeeds. If
    the server cannot resolve the device (for example its row was erased), the switch stays armed
    and claims stay unattributed, never mis-attributed. The launch cache never ends a switch.
  - An exposure (`$experiment_exposure` or `$flag_exposure`) sent while its claims are marked no
    longer uses up the exposure dedup. The SDK releases it when the wait ends: the switch ends, or,
    with no switch pending, a config lands under a different confirmed label (a user, or a
    confirmed anonymous row, as after a device replacement). It also releases it right away if a
    config landed between the read and the exposure. The next read then sends it again, marked
    again if the new label still does not match the event's user. Each release allows one more
    send, so a subject can send the same arm or flag more than twice. A re-sent
    `$experiment_exposure` always carries `exposure_reason: "first"`. A re-sent `$flag_exposure`
    carries `"first"`, or `"value_changed"` when the config that ended the wait also changed the
    value. A dedup-regression query on repeated `first` exposures should not count a `first`
    whose earlier copy was sent `identity_changed`.

  A device-unit experiment also loses attribution during a switch, because the SDK cannot tell
  unit from kind. The armed switch lives in memory: an app killed mid-switch relaunches without it,
  and its device-kind entries are credited from the cache until the next config.

- **`$flag_exposure` and `$experiment_exposure` carry the assignments their decision was made
  under.** A config applied between `flag()` / `experiment()` and the exposure's `track` could
  send an exposure that reported one arm and carried the next config's arm in
  `context.experiments`. `flag()` now reads the value and the assignments under one lock, which the
  config apply also holds. `experiment()` reads the variant and the assignments in one
  `ExperimentManager` lock acquisition.
- **An `unknown_device` answer clears the resolved record; nothing else does** (contract § 7).
  The rule listed under 0.10.0 cleared it on any unresolved answer: a `lookup_error` (a server
  failure) or an unrecognized value now leaves it. Only an answer to a request that started after that body
  applied, with no `reset()` since, clears it: a stale one landing after a newer resolved body
  leaves the record.
- **A device whose server row was erased or purged now re-registers under a fresh id** (contract
  § 7, C5). Before, a device that had a resolved config and was then answered `unknown_device` kept
  its last real body, so a kill switch reached it only after its next re-registration, which also
  re-created the erased id. Now it is replaced the way an identify 404 already was: a fresh
  lowercase UUIDv4 is registered under the same backoff and launch budget, swapped in (queued
  events re-stamped), and its config fetched at once. It fires only on `unknown_device` (never
  `lookup_error` or an unrecognized value), only for the device a resolved body was recorded for
  since the last `reset()`, and only for a response newer than the body applied; the record is
  cleared as it fires, so it cannot loop, and it mints at most one device per launch and
  `reset()` generation (a later trigger reports `reason: "capped"`); only a registration C5 itself
  started and the server answered spends that cap, and a logout releases it. The replacement is
  single-flight per device id: when the launch identify's 404 and C5 race for the same erased
  device, one registration goes out, not two (C5 reports `reason: "joined"` and leaves the bind to
  the identify). When nothing replaces the device (capped, failed or deferred), it keeps the
  erased id but drops that row's values: the server's defaults, kill switches included, apply in
  memory, and the stamp stays so the next launch retries. An anonymous install's flag and
  experiment exposures fire again for the fresh id once its config is in (the subject was the
  device; a read before that exposes nothing, never the erased device's arm). A stale answer
  for an id the client already left (an identify 404 replaced it) reports and keeps nothing. An unknown resolution value, like
  `lookup_error`, neither fires nor clears the record. An identified app re-sends its identify for the fresh
  device right after the swap, as sdk-js does (a joined replacement leaves that to its identify). **Across launches too:** the config cache now carries a
  resolved stamp (`gt_config_resolved_for`, the device id its body was answered `resolved` for),
  so an erasure while the app was not running is caught by the first launch fetch. A cache written
  by an earlier SDK has no stamp and is treated as not resolved: such an install is covered from
  its first resolved fetch on this release.
- **A second `reset()` during a logout rotation's registration no longer loses its device.** When
  the server replaced the rotation's id, the replaced id was written over whatever device was
  current by then, including the newer reset's. It is now a compare-and-set, as at launch.

### Diagnostics

- New: `config.device_replaced_unknown` (warn; `reason` `resolved_then_unknown`, `joined` when it
  joined a replacement already registering, or `capped` when C5 already minted one since launch or
  the last `reset()`) when a device the server resolved before is answered
  `unknown_device`; the replacement itself
  reports through the existing `identity.device_replaced_unknown` /
  `identity.device_replacement_deferred` / `identity.device_replacement_failed`.

### Changed

- **`identify()` to a different known user deletes the cached config on disk.** With no age limit it
  would otherwise outlive the user it was evaluated for: an offline relaunch showed user A's flags to
  user B. Memory keeps answering until B's config lands; anonymous to known keeps the cache. Until a
  config fetched for a row known to hold B lands, nothing is written to disk: a response already in
  flight, or one fetched for any other user (an earlier identify can leave the row on a third user),
  is applied to memory only. The disk copy goes before the new user id is saved, so an app killed in
  between relaunches on defaults, not on the previous user's config.
- **A device replaced because the server no longer knows it deletes the cached config on disk.**
  After a successful replacement (C5 above, or an identify 404) the cached body belonged to the
  erased row; with no age limit every offline launch on the fresh id applied it. Memory keeps
  answering until the fresh device's config lands. A `/v1/config` answer still on the wire for the
  replaced id is discarded when it lands, neither applied nor cached, so it cannot write the erased
  row's body back. A failed or deferred replacement keeps the cache and its resolved stamp, so the
  next launch retries.
- **A 304 no longer re-stamps a cache after the server answered this device unresolved.** The server
  answers 304 before it looks the device up, so the re-stamp kept a body it can no longer evaluate
  for this device reported fresh. The stamp now stays until a body is applied again, and
  `status().configFreshness.isStale` is `true` from that answer until a body is applied again.
- **A cache stamped later than the device clock is applied, and reported stale** (its age is
  unknown) under the default. Under a finite `configOfflineMaxAge` it is still deleted at launch.
- **An exposure under a cache of unknown age carries no `config_age_ms`.** It sent `0`, the
  clamped age, which reads as a config fetched that instant. `config_source` is still sent.
- `configOfflineMaxAge`: `.infinity` is valid (no limit); NaN, zero and negative still fall back to
  the default, with the `config.cache_limit_invalid` warning. `configStaleAfter` (24 hours by
  default) now also accepts `.infinity`, meaning never stale by age; it still deletes nothing.

### Added

- Diagnostics `config.launch_cache_applied` (`config_age_ms`, `stale`, `age_unknown`,
  `config_version`; info when stale) and `config.launch_cache_dropped` (warn, `reason` ∈
  `unreadable` / `unstamped` / `past_max_age` / `future_dated`, and `offline_max_age_s`: the limit
  as a `Double`, or `"none"`), so a device running on an old cache is visible to `onDiagnostic`.
  Exposures keep `config_source` and `config_age_ms`.

## [0.10.1] - 2026-11-09

Crash reports name what crashed. Plan:
[`Docs/Technical/CRASH_SYMBOLICATION_PLAN.md`](../../Docs/Technical/CRASH_SYMBOLICATION_PLAN.md) (M1).

### Upgrading from 0.10.0

- **Pin `exact: "0.10.1"`.** No public API is removed or renamed.
- **Pending crash reports survive the upgrade and a downgrade.** The on-disk crash report is
  unchanged; everything new is in a sidecar file (`current.supplement`, own magic and format
  version) that an older build never opens. A report captured by 0.10.0 or earlier uploads as
  before, without the new fields.
- **A crash group's frames change.** Frame 0 is now the crashing code instead of the crash
  handler, so new crashes group apart from the same crash captured by earlier versions.

### Fixed

- **The crashed thread is read from the signal's register state.** Before, it was read while it
  was running the crash handler, so its top frames were the handler's own; the Mach port that read
  took was also leaked. Frame-pointer records are read without dereferencing them, so a corrupt
  stack ends the walk instead of faulting inside the handler and losing the report. Pointer-auth
  bits are stripped, and a frame that matches no loaded image is dropped and counted
  (`frames_dropped`). Frame 1 is the link register only while it still holds the caller (a
  frameless leaf such as `objc_msgSend`), read from the image's compact unwind info.
- **Swift runtime failures carry their message.** `fatalError`, `preconditionFailure` and
  force-unwraps in debug builds reached the server as a bare `SIGTRAP`; `exception_message` now
  holds the runtime's text (up to 1023 bytes; abort() reasons too). An optimized-build trap with
  no text is titled `Swift runtime failure (brk #1)`. `exception_type` stays the signal name.
  The text is read only from your app's executable and the system's shared-cache copies of the
  Swift runtime, Swift concurrency, `libsystem`, `libc++abi`, `libobjc` and `libdispatch`, never
  from another library. It is uploaded with the report: keep
  secrets out of `fatalError` / `precondition` messages.
- **A report from an app with more than 50 threads was dropped for good**: the server refuses
  more than 50 `thread_info` entries with a 400, which the SDK treats as permanent. The payload
  now carries at most 50, always including the crashed thread.
- **`active_flags` and `active_experiments` were always empty** (nothing wrote them). They now hold
  the flag values in force and each experiment's variant, kept current on every config, override
  and logout, bounded to the 4 KB on-disk buffer by dropping whole entries.
- **`free_memory_mb` was always empty.** It is sampled every 30 s and on every memory warning
  (`os_proc_available_memory()`; iOS, tvOS, watchOS).
- **`CrashConfig.breadcrumbCapacity` was ignored.** A report carries the newest that many
  breadcrumbs (at most 32, the on-disk ring).
- **A report whose body exceeded the server's 512 KiB limit was dropped for good** (a 413 is
  permanent). Other threads' frames, then other threads, are trimmed until it fits 448 KiB; the
  crashed thread and the exception are never trimmed. A corrupt `battery_level` is clamped to 100
  instead of costing the report a 400.
- **`$screen` breadcrumbs name the screen** (`$screen: Checkout`), not just the event.
- **`is_app_frame` comes from the image's path** inside the app bundle, not a guess from its name
  (an app framework called `libFoo` was a system frame). Reports from earlier versions keep the
  name heuristic.
- **An image's `size` is its `__TEXT` segment.** It was the largest segment: the main
  executable's 4 GiB `__PAGEZERO`, which attributed system frames to the app. `dyld` is listed too,
  so the last main-thread frame (`start`) is no longer dropped.

### Added

- Crash payload fields (optional; an API that does not know them ignores them): `sdk_version`
  (the version that captured the crash), `os_build`, `arch`, `mach_exception_type`,
  `crashed_thread_registers` (`pc`, `lr`, `fp`, `sp`), `frames_dropped`, `images_truncated` (more than 512 images were loaded, so frames were kept unchecked), and per image `cpu_type`,
  `cpu_subtype`, `vmaddr_slide`, `is_app_image`.

## [0.10.0] - 2026-11-05

Device registration now follows the one contract every Sheepit SDK implements:
[`Docs/Technical/SDK_DEVICE_REGISTRATION_CONTRACT.md`](../../Docs/Technical/SDK_DEVICE_REGISTRATION_CONTRACT.md).

### Upgrading from 0.9.0

- **Pin `exact: "0.10.0"`.** On `0.x` a minor may break you.
- **No public API is removed or renamed.**
- **`awaitConfig(timeout:)` on a fresh install now waits for the config fetched after
  registration**, not the launch answer (which the server sends before the device has a row). Give
  it a timeout that covers a registration round trip plus a config fetch: the README's example
  uses 3 s. A server-side lookup failure on the fetch after `identify(userId:timeout:)` now ends
  in `.timedOut`.
- **The API key must have the exact minted shape** `{vendor}_pub_{slug}_{secret}`: a 3-character
  lowercase alphanumeric slug and a 64-character lowercase hex secret. The vendor prefix (`lp`
  today, `si` after the rename) is shape-checked only (`[A-Za-z0-9][A-Za-z0-9-]{0,15}`), the same
  rule as sdk-js. Every key the server mints has that shape. Anything else (a 4-character slug, a
  short or upper-case secret) makes the client inert, where 0.9.0 admitted it. **The slug and
  secret alphabets are frozen from 0.10.0:** a published SheepitKit refuses any key whose slug is not
  `[a-z0-9]{3}` or whose secret is not `[a-f0-9]{64}`, so the server must never mint another shape.
- **`apiUrl` with credentials, a query string, a fragment or an out-of-range port makes the client
  inert** (`status().rejectionReason`). Plain `http`, `localhost`, IP literals, Compose-style names
  and path prefixes still work.
- **Every existing install registers once more on its first launch of 0.10.0**, and again after
  each app update, proposing the id it already has (the device row is updated, not duplicated).
- **`retryAttempts` no longer applies to device registration**, which now sends one request per
  attempt under its own policy.
- **The device id is scoped per `apiUrl`, environment and key** (`gt_device_id:<scope>`, as in
  sdk-js). An existing install's unscoped `gt_device_id` is carried into the first scope that
  launches, byte-for-byte, and the unscoped key is then deleted, so an app on one host keeps its
  device. A second scope on the same install (another key, environment or host, such as a Debug
  build on a staging key) now mints and registers its own device instead of sharing one. The scope
  hash uses the raw `apiUrl` string (byte-identical to sdk-js), so **editing `apiUrl` even by a
  trailing slash moves the app to a new scope, and so to a new device id**. Keep the configured
  value stable.

### Changed

- **The device id is proposed, never left for the server to mint.** A fresh install mints a
  lowercase UUIDv4, persists it, uses it immediately for events, crashes and `/v1/config`, and
  sends it as `device_id` on every registration attempt. 0.9.0 sent no id on a fresh install, so
  the server minted `dev_…` and everything the app did before registration answered named an id
  the server never issued. When the server keeps the proposal the id does not change: no
  re-stamp, no change callback, and the held validator and cached body are kept. Config is still
  refetched once, unconditionally, unless a body the server resolved for that device is already
  applied (see Fixed). Only a replaced id runs the swap (persist, re-stamp the queues, refetch
  config). The identify 404 replacement and the logout rotation propose a fresh id the same way. A stored id the server would refuse is replaced before the first send.
- **Bounded, persisted registration backoff.** At most 6 consecutive failed attempts per launch
  (a success resets the count), the first at once, each a single request (0.9.0 also retried
  inside the HTTP client). Full jitter with a 1 s floor
  in `[1 s, min(cap, 2 s · 2^failures)]` (so the first retry is 1–2 s, jittered): cap 60 s for
  network errors, 5xx and malformed answers, 1 hour for 402/422/429. On every non-terminal answer,
  5xx included, a longer `Retry-After` wins, clamped to 1 hour (0.9.0 dropped it for 402/422 and
  persisted nothing for 429; an infinite or unparseable `Retry-After` is now ignored). **A 4xx is
  classified by the API's own `{error: {code, message}}` envelope, not the status alone:**
  `VALIDATION_ERROR` on any 4xx, or 401/403 with the envelope, is a flat 24 hours; 402/422 with the
  envelope is the 1-hour cap class; 429 is rate limited either way; every other 4xx, including any
  without the envelope (a WAF, proxy or captive portal), is transient, so fixing such a rule does
  not leave every device waiting a day. Every
  failure writes one record (`gt_device_registration_backoff`), so a relaunch inside the window
  sends nothing and waits it out, and the failure count escalates launch over launch. A window
  further out than 24 hours (a clock moved back) is clamped and rewritten, no longer ignored.
- **`identify()` while registration is backed off (IDENTIFY_WAIT_BUDGET, 11 s).** On a device not
  yet registered, a remaining window of at most 11 s is waited out (the identify goes out after the
  registration); a longer one settles `identify(userId:timeout:)` with `.failed` at once and sends
  nothing (`identity.identify_deferred`, `reason` `not_registered`). The app's user id is kept, so
  events carry it and the SDK's periodic retry binds the row once the device registers. A shorter
  caller timeout still wins.
- **An answer whose `device_id` is unusable** (empty, over 256 characters, anything outside
  printable ASCII, `.` or `..`) is retried, never adopted. A usable id of any other shape, such as
  a legacy `legacy:odd`, is kept, sent and adopted verbatim; only the ids the SDK mints are strict.
- **Path-interpolated device ids are percent-encoded** (`SDKEndpoints.deviceIdentify`), and the
  joined URL is no longer encoded twice.
- **The device id is flushed to disk** (`UserDefaults.synchronize()`) after it is minted or adopted.

### Fixed

- **A `/v1/config` 2xx the server could not resolve the device for is no longer treated as the
  device's config.** The server answers with targeting skipped and every flag on its default when
  `X-Sheepit-Device-Resolution` is anything but `resolved` (`unknown_device` before the device
  registers, `lookup_error` on a server-side lookup failure). 0.9.0 and earlier applied that body
  over the values already in memory and wrote it over a good cache, which an offline launch then
  served for up to `configOfflineMaxAge`. Now such a body is never cached and its ETag is never
  kept, nothing applied or on disk is touched, and an owed unconditional fetch stays owed. It is
  applied to memory only when nothing is applied since launch or the last `reset()` (no cache
  loaded, no resolved body), or when what is applied is itself memory-only, so a device that never registers still gets the server's
  defaults, killed flags included; otherwise it is refused. Exposures read from such a body carry
  `config_source: "unresolved"` (no `config_age_ms`). (Keeping its ETag could also 304-latch
  the defaults, but only against servers older than the suffixed unresolved ETag.) The header is
  split on commas and compared case-insensitively; it is resolved only when every value is
  `resolved`. A response with no such header (a server older than the header) is applied as before.
- **A fresh install no longer reads defaults until the next poll.** Config sync starts alongside
  registration, so the first fetch names a device with no row yet. A registration the server
  accepts (the proposed id kept) now refetches config once, at once and unconditionally, unless a
  body the server answered `resolved` for that device, since the last `reset()`, is already
  applied; an app-update re-registration with a resolved body applied sends no extra request. The
  same applies to the logout rotation. Before, only a server-replaced id refetched, and the app
  waited `configRefreshInterval` (300 s by default). Against a server that sends no resolution
  header, every accepted registration refetches once. The refetch is one-shot: if it fails, later
  polls stay conditional. It is dropped if the id it names is no longer the device's (a logout
  that rotates) or the client was destroyed, so a logout racing it never applies or caches the
  logged-out user's body for the abandoned device (a request already sent may still reach the
  server); a `reset()` that keeps the device
  does not drop it. An unresolved answer for the device a resolved body was recorded for (an
  erased row) clears that record, so the next registration refetches.
- **Consequence for the awaitable APIs:** an unresolved body never counts as a config applied, so
  `awaitConfig(timeout:)` on a fresh install with no cache now waits for the fetch after
  registration (a short timeout can return `false` where 0.9.0 returned `true` on a defaults
  body), and a `lookup_error` on the fetch after `identify(userId:timeout:)` ends in `.timedOut`
  rather than `.ready` on defaults.

### Diagnostics

- New: `identity.device_registered` (`outcome` `proposed` | `replaced`),
  `identity.device_registration_budget_exhausted`, `identity.device_registration_backoff_write_failed`,
  `identity.device_registration_backoff_unreadable`. `identity.device_registration_failed` now
  carries `outcome` `network_error` | `server_error` | `malformed_response` | `unusable_device_id` |
  `bad_request_unrecognized` | `auth_rejected_unrecognized` | `cap_unrecognized` |
  `unexpected_status`. `identity.device_id_replaced_unusable` (`reason` `empty` | `too_long` |
  `dot_segment` | `invalid_character`, never the id) when a stored id could not be sent and a fresh
  one was minted.
- New: `config.unresolved_body_refused` (warn; `outcome` `unknown_device` | `lookup_error` |
  `unrecognized`, never the raw value, plus `status_code`, `unconditional` and
  `applied_memory_only`) for every unresolved config 2xx, also logged at warn;
  `config.refetch_on_registration` (info; `outcome` `proposed` | `replaced`) when a registration
  answer refetches config, and `config.registration_refetch_skipped` (debug; `reason`
  `resolved_applied` | `superseded`) when it does not; `config.resolution_header_absent`
  (info, once per client) when a config 2xx carries no resolution header (a server older than the
  header, or a proxy that strips it, which turns the rules above off).

## [0.9.0] - 2026-11-04

### Upgrading from 0.8.0

- **Pin `exact: "0.9.0"`.** On `0.x` a minor may break you, and SPM's "Up to Next Major" does not
  stop at the next `0.x` minor.
- **No API is removed or renamed.** `SheepitConfig.init` and `SDKStatus.init` gain defaulted
  parameters at the end.
- **A device that cannot reach the server now keeps its cached flags for up to 7 days**, not 24
  hours (see Changed). Set `configOfflineMaxAge: 86_400` to keep 0.8.0's behaviour.
- **`$flag_exposure` and `$experiment_exposure` gain `config_source` and `config_age_ms`.** A strict
  event schema that declares either property with another type rejects those events.

### Changed

- **The cached config is applied for up to `configOfflineMaxAge` (default 7 days) at launch.**
  0.8.0 deleted any cache older than 24 hours when the app started, so a device launched offline a
  day after its last fetch read every flag at its compiled-in default and moved users out of their
  experiment arms until a launch reached the server. The cache is now deleted only when a fetch
  replaces it, when `reset()` runs, or when it passes `configOfflineMaxAge`. A failed fetch never
  deletes it. The existing launch guards are unchanged: a missing, infinite or future-dated stamp
  is still refused, a `reset()` racing the cache load still applies nothing, and a body whose
  stored user does not match what the server is known to hold is still applied as unknown, so its
  user-bucketed assignments are marked `identity_changed` on events.
- **A 304 now refreshes the cache's timestamp** while the server is known to hold the same user
  the body was fetched for. Without this, an app kept alive for days measured the cache's age from
  its last full response, and its next offline launch could drop a body the server had confirmed
  minutes earlier. After an `identify()` whose outcome is unknown (its answer lost, or refused),
  a 304 refreshes nothing, so another user's body still ages out.
- **A cached config that cannot be read is deleted at launch**, rather than left on disk.

### Added

- **`SheepitConfig.configStaleAfter`** (default 24 hours): the age past which a successful fetch was
  expected to have replaced the cache. An older cache is still applied and is reported stale.
- **`SheepitConfig.configOfflineMaxAge`** (default 7 days): the oldest cache applied at launch.
  Both must be finite and positive, or they fall back to their defaults. When
  `configOfflineMaxAge` is below `configStaleAfter`, `configStaleAfter` is lowered to it. They are
  checked again when the client is created, so setting the `var` after init cannot bypass it. An
  invalid value logs a warning and emits a `config.cache_limit_invalid` diagnostic.
- **`SDKStatus.configFreshness`**: where the applied config came from (`.server` or `.cache`),
  `fetchedAt`, `age` and `isStale`. nil when no config is applied. Use it to show "cached, 30 h
  old".
- **`config_source` (`server` | `cache`) and `config_age_ms` on `$flag_exposure` and
  `$experiment_exposure`**, so an analysis can separate evaluations made from an old cache.
- **`identify(userId:timeout:) async -> IdentifyOutcome`.** Does what `identify(userId:)` does, then
  waits, at most `timeout`, until the server's device row is known to hold the user AND the config
  applied in memory was evaluated while it held them (usually the fetch right after the bind; on a
  cold launch possibly the on-device cache, at most `configOfflineMaxAge` old), so `flag()` answers for them.
  `.ready`, `.timedOut` (the request and the fetch carry on in the background) or `.failed`: the
  user is not bound now and this call will not bind them (rejected, device not found, retries ran
  out, registration backed off, `reset()` / `destroy()` during the wait, another user identified,
  a `userId` over 256 UTF-16 units, or a destroyed / inert client). Only a rejection is final:
  after a backoff or exhausted retries the SDK's periodic retry may still bind the user, so call
  again later. With the user already identified it returns `.ready` without a request when their
  config is applied, and `.failed` at once when nothing would be sent. Cancelling the calling task
  ends only the wait (`.timedOut`). Compare against `.ready`; cases may be added.
  `identify(userId:)` is unchanged.
- **`awaitConfig(timeout:) async -> Bool`.** `true` once any config is applied in memory (from the
  on-device cache or a fetch); `false` on timeout, cancellation or `destroy()`. For a fresh install
  that reads a flag before its first config fetch has landed. After `reset()` it waits for the
  next fetch again.

### Not in sdk-js yet

sdk-js 0.9.1 still ignores a cached config older than 24 hours and sends no `config_source` or
`config_age_ms`. The same options and properties come to sdk-js in its next release.

## [0.8.0] - 2026-10-28

### Upgrading from 0.7.0

- **Pin `exact: "0.8.0"`.** On `0.x` a minor may break you, and SPM's "Up to Next Major" does not
  stop at the next `0.x` minor.
- 🔴 **Self-hosted installs: upgrade the server first** if you ship a tvOS or watchOS app: an older
  server refuses those platforms on every endpoint (see Changed).
- **`platform` now names the device** (`ipados`, `macos`, `tvos`, `watchos` as well as `ios`), which
  changes which flags, Rules and releases match iPad, Mac, Apple TV and Apple Watch traffic. Read
  the checklist under Changed before upgrading.
- **Sessions start only in the foreground**, and every event carries `app_state`. A strict event
  schema that declares `app_state` with another type rejects those events.
- **Exposure and identify behaviour match sdk-js 0.9.0** (see Fixed): exposure counts drop after
  the upgrade, and a failed bind is reported as `$identify_failed`.
- Rolling back to 0.7.0 or earlier drops events still queued offline (see Changed).
- **Server state is now kept per apiUrl, environment and key** (see Fixed): on the first launch
  after upgrading, every install re-registers and re-identifies once.
- **In-app feedback** (`submitFeedback`, see Added) needs a server with `POST /v1/feedback/sdk`:
  hosted Sheepit, or BYOC 0.6.0 or later. The privacy manifest gains `OtherUserContent`,
  `EmailAddress` and `PhotosorVideos`; update your App Store privacy answers.

### Added

- **`SDKStatus.identity`**: what the server this client talks to knows about the device.
  `serverUser` (`.unknown`, `.anonymous` or `.user(id)`) is the user flags are evaluated for;
  `userId` stays the app's own label, which can name a user the server never bound. `.unknown`
  means the SDK cannot say what the row holds, which is also the lasting state of an anonymous
  install whose stored device id the server accepted. `deviceRegistered` says whether this apiUrl,
  environment and key registered the current device id, and `lastIdentifyRejection` carries the
  refused user and HTTP status. `SDKStatus.init` takes it as a defaulted parameter.

- **In-app feedback: `submitFeedback(message:type:email:attributes:screenshots:) async -> SheepitFeedbackResult`**
  (`@discardableResult`), to the dashboard's Feedback inbox (`POST /v1/feedback/sdk`, which needs a
  server with that route). New public types: `SheepitFeedbackType` (`.bug`, `.feature`, `.general`),
  `SheepitFeedbackAttributeValue` (string, int, double, bool; written as literals),
  `SheepitFeedbackScreenshot` (`init?(data:)` for PNG/JPEG bytes, `init?(image: UIImage)`, and
  `init?(image: NSImage)` on macOS, which encode a JPEG of at most 1 MiB), `SheepitFeedbackResult`
  (`.sent(id:)`, `.queued`, `.rejected(_:)`) and `SheepitFeedbackRejection`. The server's limits are
  checked on the device first. Device, session, user, app version and build, OS, model, locale,
  screen and SDK version are attached automatically; the SDK never captures the screen. Feedback
  that cannot be delivered (offline, 408, 429, 5xx) is kept on disk per `apiUrl`, environment and
  key, at most 10 items for 7 days, and retried one request at a time honouring `Retry-After`, also
  across relaunches. `reset()` deletes it under every key; a queue under a key or environment no
  longer used is deleted at a later start once it is all over 7 days old. U+0000 in the message,
  email or an attribute is rejected (`.invalidMessage`, `.invalidEmail`, `.invalidAttribute(key:)`).
  Outcomes emit `transport.feedback_upload` diagnostics. The privacy manifest now declares
  `OtherUserContent`, `EmailAddress` and `PhotosorVideos` (app functionality, linked, not tracking).

### Changed

- 🔴 **`platform` now names the device the app runs on**, on every payload (events, device
  registration, crash reports, performance batches): `ios` (iPhone), `ipados` (iPad, and Vision
  Pro), `macos` (a Mac or Catalyst app, or an iPhone/iPad app on an Apple-silicon Mac), `tvos`,
  `watchos`. It was `ios` everywhere before. What to do before upgrading:
  - **Self-hosted installs: upgrade the server first.** An older server refuses `tvos` and
    `watchos` on every endpoint, so a tvOS or watchOS app on this SDK would lose every event batch
    and register no device until it is upgraded (registration retries within a day after that).
  - **Flags:** an `ios` target still reaches iPads. Mac, Apple TV and Apple Watch apps now receive
    only flags targeted at `macos` / `tvos` / `watchos` or at every platform; add those platforms
    to their flags first, or the app falls back to its compiled-in defaults.
  - **Rules** that compare `platform` match exactly: `platform = ios` no longer matches an iPad.
  - **Releases:** register each build under every platform it runs on (a universal app:
    `sheepit ci release --platform ios` and `--platform ipados`), or the iPad sessions and
    crashes attach to no release.
  - **Charts:** iPad and Mac traffic moves out of `ios` from the upgrade on. Stored rows are not
    rewritten, so a series filtered on `platform = ios` drops the iPad share at that point.
- **One app version on every stream.** `SheepitConfig.appVersion`, when set, is now sent on crash
  reports, performance metrics and device registration too, not only on events. Before this a
  host that set it had its sessions on one build and its crashes on another. All streams bound it
  to 63 bytes of UTF-8 (the crash report's limit) on whole characters, and an empty string now
  counts as unset. `$app_update` resolves its versions the same way.
- `os_name` reports `visionOS` on Vision Pro (it was `unknown`), and `macOS` / device type
  `desktop` for an iPhone/iPad app running on a Mac, matching `platform`.
- **Sessions start only in the foreground** (UIKit platforms: iPhone, iPad, Apple TV, Vision Pro, Mac Catalyst). iOS launches an app with no UI for a
  silent (`content-available`) or VoIP push and for a `BGAppRefreshTask`. Such a launch used to
  mint and announce a session, and every background `track()` extended one, so sessions began
  with nobody looking and per-session rates were biased. Now, in the background, nothing mints,
  announces or extends a session. A background event joins the stored session only while it is
  live (30 minutes), and otherwise carries **no session id**. The first foreground opens the
  session and emits `$session_start` exactly once. AppKit macOS and watchOS are unchanged. A
  foreground launch opens its session at its first foreground, as before, but a `track()` made
  between `initialize()` in `didFinishLaunching` and that foreground (about 20 ms, measured on the
  simulator) carries `app_state=background` and, on a first launch, no session id.
- **Every event carries `app_state`** (`"foreground"` or `"background"`) as an event property on
  UIKit platforms. A property of the same name passed to `track()` is kept as you passed it.
  Background events and session-less events need no API change: an event with no session is sent
  without `session.id`, which the server stores as NULL.
  - `reset()` in the background drops the session and mints none; the next foreground opens one.
  - If you call `initialize()` off the main thread, the SDK cannot read the app state and assumes
    foreground, as before.
  - If you declared a strict event schema with an `app_state` property of another type, or an
    enum without `foreground` and `background`, those events will be rejected.
  - Rolling back to 0.7.0 or earlier drops events still queued offline: older versions cannot
    read an event saved without a session.

- **`PerformanceConfig.networkTrackingEnabled` has no effect**, and the privacy manifest no longer
  mentions network timings. The collector behind it was never attached to any `URLSession`, so it
  never reported anything; it is deleted, because wiring it as written would have sent full URLs,
  query strings included. The property stays so existing code compiles.

### Fixed

- **Performance monitoring pauses uploads when the server reports a daily limit or rate limit**
  (HTTP 402 / 429) instead of retrying, and **drops the metrics collected while paused** (until
  the next 00:00 UTC for a 402, until `Retry-After` for a 429). It sends one batch at a time.
- **Crash reports carry the real `is_foreground`.** The field was reserved in the crash context
  and sent on every report, but nothing wrote it, so every crash said `is_foreground: false`. It
  now follows the app state events carry as `app_state`, and changes on each transition into and
  out of the background, so a crash after backgrounding reports `false`. Where the app state is
  not tracked (macOS, watchOS) the app counts as foreground, as the session logic already does,
  so those crashes now report `true`. Crashes from earlier versions still say `false`, so a
  comparison across this upgrade sees a step change.
- The crash context now follows the session. It was written only when the crash handler was
  installed and when the device id changed, so a crash after a session rollover was filed under
  the previous session.
- Internal capabilities decoding recognizes `ingest_body_key`; older APIs omit it and decode as nil. The Swift transport continues using header authentication.
- **`$flag_exposure` no longer re-fires on every config refresh.** Each refresh reset the dedup,
  so every flag the app read was exposed again after every `/v1/config`. It now fires once per
  flag value: again only when a refresh changes the value, when a key the server stopped sending
  comes back, or after `identify()` to another user or `reset()`. Same fix as sdk-js 0.9.0.
- **`$experiment_exposure` fires for a new arm.** The dedup was per experiment, so a subject moved
  to another arm was never exposed to it, which diluted the readout and hid the move from
  sample-ratio checks. It now fires again whenever the arm changes.
- Both events carry `exposure_reason`: `first`, or `value_changed` / `variant_changed`. A changed
  exposure also emits the `flag.exposure_value_changed` / `experiment.exposure_variant_changed`
  diagnostic.
- The SDK no longer writes the per-experiment "sticky" variant to UserDefaults
  (`gt_exp_assignments`). Nothing ever read it. The client removes what an older version left the
  first time it starts.
- **`identify()` recovers when the server does not know the device.** A 404 from
  `/v1/devices/:id/identify` (the device row was purged or erased, or the id belongs to another
  environment) was a final rejection: the user stayed unbound and flags evaluated anonymously,
  with nothing reported. The SDK now registers a fresh device once and binds the user to it. It
  keeps the old id until the new one exists, and registers nothing while registration is backing
  off. Transient failures (network, timeout, 408, 429, 5xx) now retry inside the same call after
  1 s, 2 s and 4 s, honouring the server's `Retry-After` up to 5 s, in place of the HTTP client's
  1 s and 5 s retries of a 5xx. A bind that still fails sends `$identify_failed` (`outcome`:
  `rejected`, `not_found` or `exhausted`, with `attempts` and `status`) and the
  `identity.identify_failed` diagnostic, which replaces `identity.identify_post_rejected`. A bind
  that recovers emits `identity.identify_recovered`. Same behaviour as sdk-js 0.9.0.
- 🔴 **Server state is kept per apiUrl, environment and key.** Registration, the server-held user,
  the cached config, the registration backoff and the offline queue were stored under fixed keys,
  so two builds sharing a bundle id (Debug on one key or environment, TestFlight on another) read
  each other's. In 0.7.0 the second build skipped registration, its identify POST got a 404, and
  the install stayed anonymous for good. Each scope now has its own slots, under the same
  `key:<hash>` scheme as sdk-js; the device id, anonymous id and the app's user id stay shared, so
  a new scope registers the same device and binds the stored user with no 404. A scope counts as
  registered only for the device id it registered, so after a `reset()` under another key rotates
  the shared id, this scope registers the new one. The bind marker is shared too: an identify under
  any key makes `reset()` under every key move to a fresh device, and one key's rotation no longer
  erases that marker for a client still running under another. On the first
  launch after upgrading, the unscoped server state is discarded once (the install re-registers
  and re-identifies; the same environment just upserts its row) and the unscoped offline queue is
  adopted into the current scope, skipping events already there. The `identity.scope_adopted`
  diagnostic reports both.
- `identify()` with the current user now sends a POST when the server is not known to hold that
  user (a relaunch after an unanswered POST, or a new scope). It stays a no-op while the server holds
  them, and sends nothing (`identity.identify_noop` with a `reason`) after the server rejected them
  (`rejected`), while registration is backed off (`backoff`), or after their retries ran out
  (`recently_exhausted`) until the next automatic retry: the next config refresh or the next
  offline-to-online reconnect.
- **`reset()` rotates a device any recent identify was sent for, across keys and launches.** The
  shared bind marker held one device id and every identify overwrote it, so when another key's client
  bound a replacement device, a `reset()` under the first key (in a later launch, before its own
  identify went out) kept a device that may still hold the logged-out user. The marker now keeps the
  last 32 device ids. A marker written by 0.6.0–0.7.0 is read as one of them. Downgrading to
  0.6.0–0.7.x reads the new list as a device id that matches nothing, so a logout there keeps the
  device until that version's next identify writes the marker again.
- **`reset()` no longer keeps a device an identify racing it then binds.** `reset()` decided
  whether to rotate before it fenced off identify POSTs, so an identify that marked its device and
  sent in between bound the logged-out user to the device the logout kept, and the next user was
  evaluated with that user's targeting. `reset()` now stops identify POSTs before it decides, and
  each identify attempt marks its device before its last check, so a racing POST is either never
  sent or its device rotates.

- A malformed `apiUrl` in the single-slash form (`https:/user:password@host`) no longer echoes its
  userinfo into `status().rejectionReason`, the `lifecycle.api_key_rejected` diagnostic and the log.
  Only the `//` form was redacted.

## [0.7.0] - 2026-10-05

### Added

- **`recordRequest(method:url:status:durationMs:responseBytes:error:)`** — reports a FAILED
  first-party HTTP request as a `$http_error` event, the event the web SDK's
  `autoCaptureHttpErrors` already sends. Records only a status of 400 or above, or `status: nil`
  (no response; pass the reason as `error` — a status of `0` or below means the same) — a success
  is a cheap no-op — and only for hosts
  listed in the new **`SheepitConfig.requestTelemetryHosts`** (default empty, so it is opt-in;
  exact host, case-insensitive, or `*.example.com` for subdomains — a single-label `*.com` is
  refused; unusable entries are reported once as `request_telemetry.invalid_host`). The SDK's own
  `apiUrl` is never recorded, even when listed — with no path in `apiUrl` that is its whole host,
  reported once as `request_telemetry.api_host_excluded` (serve the SDK under a path such as
  `/_sheepit` to avoid it). Sends `url` (scheme, host, non-default port and path — never the query, fragment or
  userinfo), `host`, `path`, `method`, `status` (`0` for a network failure, as on the web),
  `latency_ms`, `kind` (`http_error` | `network_failure`), `origin: "app"`, `response_bytes`, and
  for an error `error_name`, `error_message` (built as `captureError`'s `error_description`, never
  from `localizedDescription` directly), `error_domain`, `error_code` and `aborted`. Never headers or
  bodies; **the path is sent verbatim**, so keep secrets out of paths. The same method + host + path +
  status is sent at most once per 60 s (`suppressed_count`), and at most 30 per rolling 60 s
  (`dropped_count`), on a limiter separate from `captureError`'s. Adds an `http` breadcrumb. A
  call from inside `onEvent` during another `recordRequest` on the same thread is dropped
  (`request_telemetry.reentrant_dropped`). See "Network request failures" in the README.
- **`SheepitConfig(bundle:)`** — builds the configuration from a bundle's Info.plist
  (`SheepitAPIKey` required; `SheepitAPIURL` and `SheepitEnvironment` optional), so the key and
  URL can come from per-configuration `.xcconfig` files. `SheepitAPIURL` accepts a bare host
  (`sheepit.example.com/_sheepit`; `https://` is prepended), because an xcconfig reads `//` as a
  comment; a full URL is used as written. A URL cut off at `//` (`https:`) is reported as exactly
  that. A key that is missing, empty or an unexpanded `$(…)` produces an inert client whose
  `status().rejectionReason` names the key and the fix; it never crashes the app. An empty or
  unexpanded `SheepitAPIURL` does **not** fall back to the hosted API — only an absent key does.
  A key name that differs only in case, whitespace or punctuation (`SheepitAPIUrl`,
  `SHEEPIT_API_URL`) with the exact name missing is a misconfiguration for `SheepitAPIKey` and
  `SheepitAPIURL`, and a warning (`config.info_plist_warning`, environment stays `"production"`)
  for `SheepitEnvironment`. One pair of surrounding quotes is stripped from each value. The
  Info.plist problem is also printed to the Xcode console as an unredacted `[Sheepit]` warning; no
  Info.plist message repeats a configured value. When `SheepitAPIURL` is absent, the
  started client logs the hosted host it uses and emits a `config.hosted_default_api_url` info
  diagnostic. App extensions read their own bundle and need their own keys. See "Configure with
  xcconfig" in the README.
- **`screen(_:properties:)`** — tracks a `$screen` event whose `screen` property is the name you
  pass (plus your `properties`), and sets the crash context's screen in the same call, so a crash
  report names the screen the user was on. Call it from your own navigation code; nothing is
  tracked automatically. The name is trimmed and capped at 255 UTF-8 bytes on a character
  boundary; a `screen` key in `properties` is overwritten; an empty name is dropped with a
  `transport.invalid_screen_name` diagnostic — including a name that is empty only after the
  cap (one character wider than 255 bytes). U+0000 is removed, so the event and the crash
  context always agree. `setScreen(_:)` still sends no event; it now applies the same
  normalization, so it no longer cuts a multi-byte character in half. See "Screens" in the
  README.
- **`captureError(_:error:attributes:)`** — reports a handled (non-fatal) error as a `$error`
  event with `origin: "app"` and `type: "handled"`, through the same path as `track()`, so it
  carries the same session, device, user, app version and experiment assignments — the platform
  and OS too, in the event context (there is no `platform` property, so a `platform` attribute
  passes through as given). Sends `message`, and with an `error:` also `error_type` (module-qualified), `error_description`,
  `error_domain` and `error_code`. `error_description` for an `NSError` (and `URLError`,
  `CocoaError`, `POSIXError`, …) is `"<domain> <code>: <text>"`. With a non-empty `userInfo`
  Foundation is never asked — the text is the `userInfo` description or failure-reason value only
  when it is a string — since a self-containing value, a non-string value or a non-string key
  there can crash the app. With an empty one, a POSIX error's text is `strerror_r`'s; any other
  error gets Foundation's `localizedDescription` only when its class overrides neither
  `localizedDescription` nor `localizedFailureReason` AND its domain is `NSCocoaErrorDomain` or has
  no `userInfoValueProvider` registered (a provider runs inside `localizedDescription` and can
  crash the app; Foundation refuses a replacement provider only on `NSCocoaErrorDomain`, measured
  on macOS), else no text — so `NSOSStatusErrorDomain` and `NSMachErrorDomain` errors, where
  Foundation registers its own provider, report only `"<domain> <code>"`. `userInfo` is read only through CoreFoundation and never printed. An
  `NSObject`-rooted error class always reports its type name (its `description` is never
  called). For a Swift
  error it is the error's own `description` when its type has one (used verbatim), and otherwise Swift's default shape (`declined(code: 51)`) from a
  bounded walk that never describes a class instance or Foundation collection. Your `attributes`
  go under their own keys; one that collides with a reserved key is stored as `attr_<key>`. Every
  string is cut to 500 characters and 2 KB, keys to 64 characters; at most 50 attributes, 200
  values and ~8 KB of attributes in total — past that the rest are dropped and
  `attributes_truncated: true` is set, which keeps the largest possible event near 18 KB, under
  the server's 32 KB per-event limit. A value JSON cannot carry (`Date`, `URL`, a `NaN`, …) is
  sent as text instead of `null`; an opaque object as a `<TypeName>` placeholder. The same error
  is sent at most once per 60 seconds (repeats ride on the next one as `suppressed_count`) and at
  most 30 errors per rolling 60 seconds (`dropped_count`), on the device's uptime clock (awake
  time), so a date change cannot stall either window. Adds an `error` crash breadcrumb carrying the message. A call
  from inside `onEvent` during another `captureError` on the same thread is dropped
  (`error_capture.reentrant_dropped`), not recursed. The SDK sends exactly what it is given —
  redact URLs, tokens and PII first. Handled errors stay visible in error tracking but do not affect release health; the server reports them separately (#1189). See "Errors" in the README (#1173).

### Removed

- 🔴 **BREAKING: the `traits` parameter of `identify()` is gone.**
  `identify(userId:traits:)` no longer exists; the method is `identify(userId:)`. Any call site
  passing traits **will not compile** until you remove the argument.

  **Why a break and not a silent no-op.** The values were merged into the device row's
  `attributes` column on the server, where they were targetable — and where they survived both
  `reset()` and a GDPR erase, so an app passing `email` or `name` left it behind after a person
  asked to be forgotten. Accepting a parameter and discarding it would have left every existing
  call site looking correct while doing nothing; the compiler is the only channel that reaches
  every upgrader at the exact line that needs to change. `@sheepit-ai/sdk-js` has never sent
  them, so the two SDKs now agree about what goes on the wire.

  **What to do instead.** Event properties cannot be targeted — flag and experiment rules only
  resolve `user_group` membership, the built-in context fields (`user_role`, `country`,
  `user_locale`, `platform`), and device `attributes.*`; event properties never reach the rule
  evaluator. Track the value for dashboards and experiment/release metrics:

  ```swift
  - sheepit.identify(userId: "user_123", traits: ["plan": "pro"])
  + sheepit.identify(userId: "user_123")
  + sheepit.track("plan_selected", properties: ["plan": "pro"])
  ```

  To keep targeting on this value, add the user to a group instead
  (`POST /v1/groups/:id/members`, then target `user_group`), or call
  `POST /v1/devices/:deviceId/identify` directly with `attributes` — the SDK no longer does this,
  but the raw endpoint still accepts it if you accept the trade-off this whole section exists to
  avoid: the value survives `reset()` and is not cleared by GDPR end-user erase.

  The local trait store went with the parameter: `ContextManager.userTraits` and
  `updateUserTraits` are removed (both were internal — no public API change beyond `identify`),
  and the `identity.traits_not_uploaded` diagnostic that a pre-release build briefly emitted
  never ships.

  **Upgrading from 0.6.0 — read this, it is not what you would guess.** New traits stop reaching
  the server, but ⚠️ **whatever 0.6.0 already uploaded stays on the device row and keeps matching
  targeting rules.** The identify route preserves existing attributes on every path, and this SDK
  no longer sends anything that would overwrite them — so those values are now frozen rather than
  gone, on that device, including for a different user who later logs in on it. Before this
  change a repeated `identify()` at least overwrote the value with a fresh one; that
  self-correction is gone too. ⚠️ **No END-USER erase path clears them** — deleting an end user
  through `DELETE /v1/end-users/:id` revokes their sessions and tombstones the record, and does
  not touch the device row. Clearing the column is a manual server-side operation today, with no
  self-service API and no tooling that targets a live end user; if you need it done, open a
  support request and we will scope it with you.

  If you targeted a flag or experiment on a trait you passed to `identify()`, expect it to keep
  matching on devices that ran 0.6.0 and to stop matching on fresh installs — which is the worst
  of both worlds. An event property won't fix it: rule conditions never see event properties (see
  "What to do instead" above). Re-target on `user_group` or a direct `attributes` call instead.

### Changed

- The `identity.identify_noop` diagnostic message changed from
  `"identify() called with the current userId — traits merged only"` to
  `"identify() called with the current userId — no POST"`. If you match on that string, update
  it; the `code` is unchanged.

  🔴 **Pin `exact:` this version.** SPM's `from:` would carry you across this break without a
  decision.

- The 400-retry that re-sent an identity without its traits is gone with them, along with the
  `identity.identify_traits_rejected` diagnostic: no POST carries traits, so no 400 can be
  caused by one.
- **The SDK's own internal `$error` events now carry `origin: "sdk"` and
  `type: "sdk_internal"`**, so they can be told apart from a host app's `captureError` events
  (`origin: "app"`, `type: "handled"`). Every other property, `source` included, is unchanged
  (#1173).
- **Upgrading clears a pending device-registration backoff.** A backoff (after a 429 or 402
  from `/v1/devices/register`) is stamped with the SDK version that set it, so the first launch
  on 0.7.0 retries registration once even if the old backoff had not expired. By design: a new
  version may handle the response differently.

### Fixed

- **A crash report whose upload failed is now kept for the next launch.** It was lost every
  time: the report was uploaded from the live crash file, and installing the crash handler right
  afterwards truncates and zeroes that file, so the "keep it for retry" path kept nothing. Any
  failed upload — offline, a 5xx, a 429, the daily cap's 402, a proxy's or firewall's 403 — lost
  the crash. The report is now moved to a retry queue (Application Support, excluded from backup —
  not Caches, which iOS purges) before the handler is installed, and uploaded from there, with a
  stable `report_id` that is the same on every retry.
  - A 400, 413 or 422 drops it at once (the old code meant to drop on a 4xx, but checked for an
    error type nothing throws).
  - Only a 5xx counts as an attempt; after 5 counted attempts the report is dropped. Everything
    else retryable is bounded by age alone — 7 days from the launch that found it — and by the
    queue cap: offline and timeouts (the server never saw it), 402 (daily cap) and 429 (the
    server said "later"), and 401/403/404. The last three usually mean a key, proxy or firewall
    in front of the API is refusing every report, not this one — so a crash waits for that to be
    fixed instead of spending its budget against it.
  - One HTTP attempt per report per launch: the queue is the retry mechanism, so the client's
    in-process retry ladder (`retryAttempts`) no longer multiplies crash uploads.
  - At most 5 reports are queued; a new crash evicts the oldest (only once it is safely queued).
    A report stamped under a wrong clock is re-stamped first, so it is not always the one evicted.
  - Queued reports are uploaded even while crash-loop protection has disabled the handler. With
    `crashes: CrashConfig(enabled: false)`, each launch still drops queued reports past 7 days or
    5 counted attempts (it sends nothing); a client rejected at `create` touches nothing.
  - A crash that is retried counts once toward crash-loop protection, not once per retry.
  - A report found while the device clock is wrong — before 2026 (a boot before the clock syncs
    reads 1970) or more than a day ahead — is re-stamped at the next launch whose clock reads 2026
    or later, and a clock reading before 2026 never ages a report out. A clock running fast cannot
    be told from a correct one: a forward jump of more than 7 days ages queued reports out early.
  - When XCTest is loaded in the process (unit tests, including ones hosted in your app), the
    retry queue lives in a temporary directory unique to that run, so tests never upload or
    clean up a real queue. The live crash file is not moved: the check is "XCTest is loaded",
    not "this is a test run", and moving it would silently stop crash capture in any process
    where that check is wrong. The cost of the check being wrong is only that failed uploads are
    not retried on the next launch.
  - Each decision emits a `transport.crash_upload` diagnostic with `data["outcome"]` =
    `uploaded`, `retained_for_retry`, `dropped_non_retryable`, `dropped_retry_exhausted`,
    `dropped_queue_full`, `dropped_unreadable` or `dropped_unretainable`.

  ⚠️ **A report can reach the server more than once** — once per launch whose upload was stored
  but whose response was lost (a timeout), until one launch gets an answer or the report ages
  out. Every copy carries the same `report_id`; the API does not deduplicate on it yet. Before
  this fix that case lost the crash instead.

- **`apiUrl` with a path and trailing slashes.** An `apiUrl` that carries a path, such as a
  same-origin proxy at `https://app.example.com/_sheepit`, keeps it on every request
  (`…/_sheepit/v1/ingest`). Trailing slashes are now stripped, so `…/_sheepit//` no longer sends
  to `…/_sheepit//v1/ingest`.

- **Device registration no longer treats a 429 or a 402 the same as a network error, and no
  longer waits a flat 24h on a 422.** Previously all three fell into (or shared the backoff of)
  a generic bucket with no ceiling that matched the failure:
  - **429 (rate limited)** used to retry every ≤60s with no jitter, ignoring the server's own
    `Retry-After`. It now backs off up to an hour with full jitter, honoring `Retry-After` when
    the server asks for longer (`HTTPClient`'s existing IMF-fixdate-aware parser).
  - **402 (daily registration cap)** used to retry every ≤60s too — hammering an endpoint that
    only resets at UTC midnight. It now shares 422's up-to-an-hour, jittered backoff
    (`RegistrationOutcome.capReached`).
  - **422 (environment device cap)** kept its shorter (1h, vs. a revoked key's 24h) backoff
    window, but that window had no jitter — every device capped at the same moment retried in
    lockstep. It now jitters too.
  - **The registration retry loop no longer gives up until the next cold start** on a
    transient/402/422/429 outcome at LAUNCH — previously `case .transientFailure: break` meant
    a device with no network at launch had no device id (so no flags, no config) until the app
    was relaunched, even if connectivity returned a second later. The launch path now retries
    in-session, the same shape the logout-rotation path already had.
  - **That in-session retry no longer blocks the auto-flush queue for its own duration.**
    `registrationGate` (which `identify()` and the periodic flush both await) was fed the SAME
    `Task` the retry loop recursed inside, so a transient/402/422/429 chain — up to an hour for
    the latter two — held every flush hostage the whole time, not just for the first attempt.
    Each retry now runs as its own `Task`, so the gate settles after one attempt, exactly as it
    did before in-session retry existed; the retry chain keeps going in the background.

## [0.6.0] - 2026-09-22

### Upgrading from 0.5.0

- **Logout now switches to a fresh device.** `reset()` after `identify()` replaces the device id
  and registers a new anonymous device; until it is registered, config evaluates anonymously
  (#1105). See "Logging out" under Fixed.
- **`locale` now arrives as `en-US`, not `en_US`**, matching the web SDK — a locale breakdown
  splits at this release (#1112).
- **Pin `exact:` the new version.** The mirror's `1.0.x` tags are older code; see "Version policy"
  above.

### Added

- **`SDKEndpoints.ingestCapabilities`** (`"/v1/ingest/capabilities"`), a new public endpoint
  constant alongside the existing `SDKEndpoints` paths (#1031).

### Changed

- **Builds cleanly with Swift 6.4.** Three `Task { }` closures in `SheepitClient` now capture
  `self` explicitly (`Task { [self] in … }`), which the Swift 6.4 compiler requires; the CI lane
  that gates releases pins its Xcode version (#1062). No behaviour change.

### Fixed

- **Device registration no longer fails for users with a non-default calendar, numbering system,
  collation or a Latin-America region.** Registration sent `Locale.current.identifier` as `locale`
  and `Locale.region` as `country`; the API caps `locale` at 16 characters and requires a 2-letter
  `country`, so it answered 400 for identifiers such as `en_US@calendar=japanese` (23),
  `ja_JP@calendar=japanese` (23), `es_419@numbers=latn` (19), `de_DE@collation=phonebook` (25),
  `zh_CN@calendar=chinese` (22) and `ar_SA@calendar=gregorian;numbers=latn` (37), and for every
  `es_419` / `en_001` device (region `419` / `001`). A device that never registers gets no
  server-side flags or experiment assignments and identify has nothing to bind. `locale` is now
  the BCP-47 tag without extensions (`en-US`, `es-419`, `zh-Hant-TW`), cut on a subtag boundary
  to 16 characters; `country` is sent only when it is a 2-letter code; `app_version` and
  `build_number` are bounded to 64. Event and performance-batch contexts use the same values.
  **Behaviour change:** iOS locales now arrive as `en-US` rather than `en_US`, matching the web
  SDK, so a locale breakdown splits at this release.
- **A 400 from device registration is terminal.** `HTTPClient` throws `.badRequest` for a 400, not
  `.httpError(400)`, so registration treated it as transient: re-sent on every launch, and every
  60 s for the life of the process during a logout rotation. It now backs off like a 401/403/422
  (24 h at launch; not retried during a rotation). The `identity.device_registration_terminal_failure`
  and `identity.device_rotation_failed` diagnostics carry `outcome` (`invalid_request` at launch),
  `status_code`, the API's `reason` code and `rejected_fields` (field names only, never values).
  Only the API's own `VALIDATION_ERROR` is terminal: a 400 without its error envelope (a proxy or
  load-balancer page) is retried next launch. The backoff belongs to the SDK build that wrote it
  (a new SDK version retries at once), is ignored if it ends more than 24 h out (clock skew), is
  cleared by any successful registration, and is not written by a launch rejection answered after
  `reset()` already moved to another device.
- **Crash reports carry the device id adopted at launch.** The crash context was refreshed when a
  logout rotation changed the device id but not when the first launch registration adopted the
  server-assigned one, so a crash before the next refresh shipped the pre-registration id.

- **Logging out (`reset()`) after `identify()` now switches to a fresh device, so a shared device
  no longer receives the previous user's flag values or experiment variants from the server.**
  `/v1/config` evaluates the server's device record, which only an identify request writes and
  nothing unbinds, so keeping the device id kept the previous user.
  - **When it rotates.** The SDK persists that an identify request was sent for the device,
    before the request goes out, so an unanswered request counts. An install upgraded from an
    earlier version also rotates if its persisted server-held label names a user. `reset()` then
    replaces the device id at once, registers a new anonymous device under the rotated anonymous
    id, re-stamps events queued since the logout, refreshes the crash-report context, and fetches
    config for the new device as soon as it is registered. A `reset()` on a device no identify was
    sent for keeps it, so anonymous logouts create no extra device records.
  - **Races.** An `identify()` made during the rotation waits for the new device and binds to it.
    A registration or identify answer that arrives for the replaced device is ignored.
  - **Failures.** A failed registration is retried with backoff (1 s doubling to 60 s) and never
    falls back to the old device. A 401, 403 or 422 is not retried.
  - **Remaining limit.** Until the new device is registered, the SDK uses a locally minted id that
    has no server record: config fetched under it evaluates anonymously. An event flushed through
    the public `flush()` in that window is sent under that id.

  The server-held label for the new device is "no user", so events tracked after such a logout
  are no longer marked `identity_changed`. New diagnostics: `identity.device_rotation_started`,
  `identity.device_rotated_on_reset`, `identity.device_rotation_failed`,
  `identity.device_kept_on_reset`, `identity.device_registration_superseded`,
  `identity.identify_answer_for_rotated_device`.

## [0.5.0] - 2026-09-14

> 🔴 **Roll out in this order.** 0.5.0 attaches `experiment_assignments` to every event
> tracked while an experiment is active. An API without per-event experiment attribution
> either rejects those events or accepts them and drops their attribution. SheepitKit does not
> retry a rejected event, so events sent before step 1 are lost or unattributed.
>
> 1. **Upgrade the API first, and verify it.** A self-hosted install must run a build with
>    per-event experiment attribution before any app ships 0.5.0. To verify, send an event
>    that carries `experiment_assignments`: the ingest response's `rejected` list must be empty
>    and the stored event must keep its attribution. An empty `rejected` list alone is not
>    enough, because an older API accepts the event and drops the attribution.
> 2. **Audit flag platforms.** SheepitKit registers devices with platform `ios`, and a current
>    API enforces platform targeting. Every flag whose platform list is non-empty and does not
>    include `ios` stops reaching the app and falls back to its compiled-in default.
> 3. **Pin exactly.** Use `exact: "0.5.0"`. SPM's `from:` does not minor-lock `0.x`, so a
>    later `0.x` would reach the app unreviewed.

### Added

- **Events carry their experiment assignments (S3d).** Each event records the experiment
  assignments active when it is tracked, and sends them in its own `context`:
  `experiments` (experiment key → variant key) and `experiment_assignments`
  (`experiment_id`, `variant_key`, `subject_kind`, `bucketing_version`,
  `assignment_revision`). `$experiment_exposure` carries them too. The SDK sends which unit
  was randomized (`user` or `device`), never the user or device id: the API resolves that
  from the event's own identity. An assignment from a config cached before the API supplied
  this metadata is left out of `experiment_assignments`, so that experiment is unattributed
  on the event rather than guessed. Before, events carried no experiment context at all.
- **Events are marked `identity_changed` when the user a config was bucketed for is not the
  event's user.** `/v1/config` buckets on the user the server's device row holds, which only an
  identify POST changes, so each config is labelled with what the SDK knows about that row.
  Calling `identify()` makes the label unknown. A successful identify POST sets it to the
  posted user, whatever the app has identified since. A failed or unanswered POST leaves it
  unknown. `reset()` does not change it, because logout does not change the row. Adopting a
  newly minted device id sets it to "no user". The label is read when a config request starts,
  and a response that lands after the label changed is applied as unknown. A user-bucketed
  assignment on an event whose user differs from the label, or whose label is unknown, is sent
  with `subject_status: "identity_changed"` and left out of `experiments`. Device-bucketed
  assignments are unaffected. Events tracked after `reset()` are therefore marked until
  another user is identified. The SDK reports this once per applied config as the
  `experiment.identity_changed` diagnostic, which carries no user ids. The label also becomes
  unknown whenever a queued identify POST is sent. One case is not covered: an identify request
  the SDK stopped waiting for (a timeout, a lost connection, or a POST already on the wire when
  `destroy()` is called) that the server still commits after a later identify POST succeeded
  leaves the server on the earlier user while the SDK labels configs with the later one, so
  that later user's user-bucketed events are credited to the earlier user's arms. It lasts
  until the next identify POST succeeds online: every identified launch now sends one, and a
  failed one is retried. Before this version it lasted until a different user was identified,
  across relaunches (identifying the same user again is a no-op). An offline relaunch does not
  extend it: the cached config is applied as unknown until a POST succeeds.
- **`identify()` no longer latches the previous user's config.** The config ETag carries no
  user and identifying does not change the config version, so every conditional fetch after
  `identify()` answered 304 and the previous user's flags and experiments stayed applied
  indefinitely. When the identify POST succeeds, the SDK now refetches with no
  `If-None-Match` (keeping the cached body until the response lands), and the
  `identity_changed` mark clears when that refetch lands. If that refetch fails, every later
  fetch stays unconditional until one is applied. A response invalidated by a label
  change keeps no ETag either. If the POST fails or its response is lost, the new user's
  user-bucketed assignments stay unattributed until a later identify POST succeeds or the next
  launch re-sends it. Identify POSTs are sent one at a time, in call order, and `destroy()`
  cancels any still queued or waiting to retry.
- **Config requests no longer use the URL cache.** A config response is sent with
  `Cache-Control: private, max-age=60`, and the SDK's default URL session cached it: a second
  request within 60 seconds was answered from the cache without reaching the server. The SDK
  now always sends config requests to the network and revalidates with its own ETag.

### Fixed

- **`reset()` can no longer be undone by a config fetch, or wipe a newer cache.** `reset()`
  cleared the cached config on disk synchronously but finished the job in a background task.
  A config response that landed before that task ran could write the logged-out user's config
  back to disk and apply it again, and the task could delete a cache written after the reset.
  `reset()` now clears everything synchronously, and a config fetch that started before it
  never writes, applies, or sends its old ETag afterwards. The same holds for the cached config
  applied at launch.
- **Retries no longer duplicate events (S3b, #1013).** Each event now sends the
  `event_id` minted at track time and its own complete `context` (user, anonymous id,
  device, session, app, OS). Before this, the id never left the device, so a resend after
  a timeout or an offline period stored a second row. A batch also used the first event's
  identity for every event in it. A retry of the same event now dedupes to one row.
  App, build, device model, OS and country are captured when the event is tracked, not
  when it is flushed.
- **Large flushes are no longer rejected whole (S3c).** A flush is split into requests of
  at most 100 events and about 900 KB. Before, a backlog after a 429 back-off or an
  offline period went out as one request; the API answered 400 and every event in it was
  dropped.
- **Failed sends are actually retried.** Events kept after a 5xx, a network error or a 429
  are re-sent, with the same `event_id` and timestamp, on the next flush. Before, they were
  re-sent only when the device went offline and came back, so a device that stayed online
  never retried them. A failure ends the flush, and the SDK then waits before sending again:
  `Retry-After` for a 429, otherwise 5 seconds doubling to 5 minutes, reset by any success.
  Events tracked during that wait are written to the offline queue on the next flush tick.
  Flushes no longer overlap: a `flush()` called while one is running waits for it.
- **Rejected events are reported.** The SDK now reads the ingest response. Events the API
  rejects one by one (too large, missing or duplicate `event_id`, invalid context, outside
  the storable window, schema) are
  reported through the `transport.events_rejected` diagnostic — at most 10 per request,
  reasons cut to 200 characters — and are not re-sent. A success response that does not
  match its request is reported as `transport.rejection_unmatched` or
  `transport.ingest_response_undecodable`; its events still count as delivered.
- **Persisted events survive the app being killed mid-flush.** Events in the offline queue
  now stay on disk until their request is answered (delivered or permanently refused). Before,
  a flush removed them from disk before sending, so a kill during the request lost up to 500
  events. A kill after the server stored a request but before the SDK recorded that is
  resent on the next launch. The API stores it only once, deduplicating by `event_id`, but
  usage metering counts accepted events, so that resend is counted and billed again.

### Behaviour changes to know before upgrading

- 🔴 **Requires an API that includes the S3d ingest change, not just S2 (#995).** An API with
  #995 but without S3d requires a client-sent `subject` in every `experiment_assignments`
  entry, so it rejects every event that carries the map: every event tracked while any
  experiment is active.
- **Events are larger while experiments are active.** Each active assignment adds about
  260 bytes with a 20-character key, and up to about 720 bytes with a 128-character key and
  variant. The API rejects an event over 32 KB and a map over 100 entries: 100 typical
  assignments (about 23 KB) fit, but about 44 at the maximum lengths reach 32 KB. The SDK
  does not truncate the map. An oversize event is rejected and reported through
  `transport.events_rejected`. Usage metering is unchanged: it counts accepted events.
- **Every identified launch sends one identify POST.** On each launch with a stored user id,
  the SDK re-sends `POST /v1/devices/:id/identify` for that user once, even when it last
  recorded the server as holding that user: one extra request per identified launch. The API
  treats a repeat for the same user as an attribute merge only (no identity-merge record, no
  merge rate limit). If that POST, or one sent by `identify()`, fails, the SDK sends it again,
  as one POST without traits (the API then leaves stored traits untouched), at most once per
  config refresh (every 5 minutes by default) and on each return from offline, while the user
  is still stored and no identify POST is in flight; nothing more is sent once one succeeds. Until then, including while offline, the
  cached config is applied as unknown and the user's user-bucketed assignments are
  unattributed. An install with no stored user sends nothing. Traits passed to an `identify()`
  whose POST fails are not re-sent: the retry carries none, and calling `identify()` again for
  the same user sends nothing. They reach the server only through a later `identify()` made after
  `reset()` or after identifying a different user.
- **The identify retry stops where it cannot succeed, and a failing one no longer costs a full
  config download on every poll.** No retry is sent while device registration is backed off
  after a terminal failure (the device is not on the server), or for a user whose POST the API
  rejected with a 400, 401, 403, 404 or other non-retryable 4xx; that user is sent again only by
  the next identified launch or by identifying a different user first (identifying the same user
  again is a no-op), and the rejection is reported once as `identity.identify_post_rejected`. A
  400 on a POST that carried traits is treated as a trait problem instead: the identity is
  re-sent once without traits (`identity.identify_traits_rejected`), so an invalid trait no
  longer leaves the device on the previous user for the rest of the session. Empty traits (`traits: [:]`) count as none. A 429, 5xx or network failure is still retried,
  but no longer discards the ETag of the config fetch in flight, which had turned every later
  poll into a full 200 and a cache rewrite for as long as the POST kept failing, across
  relaunches.
- **No identify POST is sent for a user who logged out before it went out.** An `identify()`
  POST waits for the one before it, the launch re-POST for device registration, the retry its
  turn, and `HTTPClient` backs off between attempts; a `reset()` in any of those waits used to
  bind the logged-out user to the device row. Every one of them, and the traits-less resend,
  now checks before the first attempt and before every retry attempt after a 5xx or network
  error that no `reset()` ran since it was queued (since `identify()` was called, for an
  `identify()` POST); the automatic ones and the resend also check that the app still names
  that user. An attempt already on the wire when `reset()` runs cannot be recalled; if it
  succeeds the SDK records that the row holds that user, as any later config fetch would show.
- **Do not call `reset()` from a `UserDefaults.didChangeNotification` observer.** The SDK writes
  its `UserDefaults` suite while holding the lock that serializes `reset()` against config
  writes, and `UserDefaults` posts that notification synchronously on the writing thread, inside
  the write (measured for the SDK's suite, on the main thread and a background thread). An
  observer that calls `reset()` from it deadlocks. Before this version the same observer
  re-entered `reset()` from `reset()`'s own storage writes.
- **The persisted offline queue grows with active experiments.** Each queued event stores its
  assignments in `UserDefaults`, measured at about 212 bytes per assignment: 500 queued
  events carry about 0.5 MB with 5 active assignments, about 2 MB with 20, and about 10 MB
  with 100.
- **Timestamps are the device clock, uncorrected.** The API suppresses clock-skew
  correction for any batch that carries an `event_id`, because the retry identity includes
  the timestamp (`apps/api/src/routes/v1/ingest.ts`). Every batch from this version
  carries one, so a device whose clock runs fast can store future-dated rows.
- **Events queued by an earlier SDK lose app/device fields.** Events already in the
  offline queue when the app upgrades have no track-time snapshot. They are sent without
  app version, build, device model, OS and country rather than filled in from the
  upgraded app. With no `app.version` they get no release attribution.
- **Requires an API that includes S2 (#995).** Requests no longer carry a batch-level
  `context` (S3c). An older API ignores `event_id` and per-event `context`, so events sent
  to it get no dedup and no user, device, session or app at all.
- **429s are persisted.** Rate-limited events move to the disk-backed offline queue instead
  of the in-memory queue, so they survive the app being killed during the back-off. The JS
  SDK still keeps them in memory. The offline queue holds 500 events, so one flush sends at
  most what that queue has room for; newer events wait in memory. Anything trimmed is
  reported as `offline_queue.trimmed`.
- **Events that cannot be encoded as JSON are dropped.** A property holding NaN or ±Infinity
  can never be sent. Such an event is dropped on its own and reported as
  `transport.event_unencodable` or `offline_queue.unencodable_dropped`. Before, it failed
  its whole request, and it silently stopped the offline queue from being saved at all.
- **`identify()` ignores a user id longer than 256 characters** (UTF-16 units) and emits
  `identity.identify_rejected`; the device keeps its current identity. The API rejected
  every event tracked under such an id. A queued event that already carries one is sent
  without a user id.
- **`appVersion` and the bundle build are cut to 64 characters** (UTF-16 units) when an
  event is tracked. The API rejected longer values.
- **Larger payloads.** Each event carries roughly 0.5–0.7 KB more, so the 32 KB
  per-event and 1 MB per-request limits are reached sooner.

## [0.4.0] - 2026-09-11

### Added

- **`$app_install` / `$app_update`**, both driven by one storage key
  (`gt_installed_app_version`). `$app_install` fires exactly once, on a genuinely fresh
  install — never again, and never merely because an EXISTING install upgraded to this
  version of the SDK. That suppression is the whole point: `beginWork()` already persists
  `gt_device_id` before `SheepitClient.start()` ever runs, so checking whether that key
  exists cannot tell the two cases apart (the exact dead-guard shape D-1 exists to avoid
  repeating). The real signal is `ContextManager.didMintDeviceId`, captured inside `init`
  BEFORE that write — true only when THIS launch minted a fresh device id from empty
  storage. An install with no version marker yet but a pre-existing device id backfills
  the marker silently instead of reporting a fake install the day it upgrades, which would
  otherwise corrupt install counts for every customer with an existing install base.
  `$app_update` fires whenever the stored marker differs from the version running now,
  carrying `previous_version` / `current_version`.

  The version compared is `config.appVersion ?? CFBundleShortVersionString` — the SAME
  fallback `Transport.buildPayload` (audit L-005) uses for every other event's
  `app.version` — not `CFBundleShortVersionString` alone. A release-binding customer sets
  `config.appVersion` to a commit SHA / build tag rather than the marketing version, so
  events resolve to the right `Release` row; reading a different source here would have
  made `previous_version`/`current_version` disagree with `app.version` on every other
  event in the same batch, and would mean `$app_update` never fires when only
  `config.appVersion` changes — the exact release-upgrade scenario the event exists for.

  🔴 **Durability caveat.** The one-shot marker is written to disk before its event is
  durably queued — `EventQueue` is purely in-memory, and `OfflineQueue` only persists on a
  _failed_ flush. A process crash inside the flush window on a fresh install loses
  `$app_install` permanently: the marker is already written, so no future launch retries.
  This event already "fires exactly once, ever" by design (see
  `DEVICE_CONTEXT_AND_AUDIENCE_ANALYTICS.md` § 5) — miss the narrow window and it is gone,
  same as a miss for any other reason. No durability machinery added for this; tracked in
  `PENDING_WORK.md`.

- **`is_first_session` on `$session_start`.** One property: `true` only for the device's
  very first session ever, so the install cohort is queryable without a join back to
  `$app_install`. Deliberately NOT the three-value `start_reason` (`cold | warm | resume`)
  the design doc considered — `StartupTracker` has no resume concept (a nil-check on
  `warmStartBegin`, no enum) and times `cold_start` from SDK-init rather than process
  launch, so that enum would be a lie. `is_first_session` is a one-shot for the LIFETIME of
  the device, distinct from `ContextManager.didMintDeviceId` itself (which stays `true` for
  the whole process once set): without a separate latch, a session that rolls over later in
  the SAME process would also report `is_first_session: true`, which is wrong.

- **The ingest wire now carries the device-context dimensions it always claimed
  to.** `Transport.buildPayload` hardcoded `model: nil, osVersion: nil` and
  omitted everything else, so the `device_model` and `os_version` columns have
  been empty for every iOS event ever sent, and the six columns added
  server-side in #983 (`sdk_name`, `sdk_version`, `os_name`, `timezone`,
  `device_type`, `build_channel`) had nothing populating them. Audience
  analytics — device / country / OS version / app version breakdowns — reads
  exactly these columns, so it rendered empty on iOS no matter what the
  dashboard did.

  Two of the values were also wrong at the source, not merely absent.
  `DeviceProfile.deviceModel()` returned `UIDevice.current.model`, which is the
  generic `"iPhone"` / `"iPad"` — but the server's `formatDeviceModel()` maps
  **hardware identifiers** (`iPhone16,2`), so the friendly-name lookup could
  never hit. It now reads `utsname.machine` / `hw.model`. And `osName` was a
  hardcoded `"iOS"` constant, mislabelling every macOS and tvOS event.

  🔴 This is why the published version matters: the columns stay empty until a
  release carrying this ships, and #983 must be DEPLOYED first — the ingest
  context schema is a plain `z.object` that strips unknown keys with no error,
  and BYOC customers pin an API image, so an SDK ahead of its API loses these
  dimensions silently in the field rather than failing loudly.

  ⚠️ **iPad traffic reclassifies from `iOS` to `iPadOS`.** `osName` was a hardcoded
  `"iOS"`, so every iPad event has been filed under `iOS` to date. Nothing
  server-side keys off the literal (checked), but a saved chart or segment
  filtering `os_name = "iOS"` will show a step-change at the release carrying
  this — the iPad share moves to a new bucket rather than disappearing.

  🔴 **This SDK is first, and web/server traffic will look empty until they catch
  up.** `sdk-js` builds `context.device` as `{ id, platform, locale }` and sends
  no `context.sdk` at all — it has an `SDK_VERSION` constant that never reaches
  the wire — and `sdk-server` sends only `{ platform: "server" }`. So a
  device-model or SDK-name breakdown will populate for iOS and stay empty for
  web and server. That is a real inconsistency a customer will see, tracked in
  PENDING_WORK.md; the fix is to bring those two up, never to weaken this one.

  Verified end-to-end rather than by inspection: the exact key set this encoder
  emits was run through the merged `ingestContextSchema`, and every key is
  accepted with **none** silently stripped.

  This also makes `emitSessionStartIfOwed()`'s docstring true. It already told
  readers that `timezone` and `sdk_version` "already ride the event context" —
  neither was on the wire until now.

  `build_channel` is honest about its limits: `"simulator"` and `"debug"` are
  exact (compiler-guaranteed), while `"testflight"` and `"appstore"` are inferred
  from the App Store receipt filename, so TestFlight, ad-hoc and enterprise
  builds all collapse to `"testflight"` and `"appstore"` is a default rather
  than a positive confirmation.

- **`$session_start` is now emitted automatically**, bringing launch/session
  capture to parity with the JS SDK. An app that launched and did nothing used
  to produce **zero** events and therefore zero DAU — while `$session_start` was
  already the unit that the platform's DAU/MAU rollup, retention cohorts, admin
  launch dashboard and ten dashboard-template widgets all count. An iOS-only
  project rendered zeroes everywhere while appearing to work, and every customer
  had to hand-write a `track()` in `didFinishLaunchingWithOptions` to see
  anything at all.

  It fires at two boundaries: `SheepitClient.start()` when the launch opened a
  new session, and `UIApplication.willEnterForegroundNotification` when the
  30-minute idle window elapsed while the app was suspended. The event carries
  **no properties** — the JS SDK's `utm_*` / `referrer` / `landing_page` are
  browser-only, and the event context already carries `session_id`, `device_id`,
  `anonymous_id`, `platform`, `locale`, `timezone`, `sdk_version` and
  `app.version`.

  Treating foreground as a session boundary is a deliberate adaptation, not a
  divergence: on the web a session dies with its tab, so a page load is the
  natural boundary. An iOS process is long-lived, so without the foreground
  check a single session could span weeks. `applicationWillTerminate` is
  **not** used and must not be — iOS routinely kills suspended apps without
  calling it.

### Fixed

- **🔴 Event timestamps now carry sub-second precision — a wire-format change on every
  event.** `EnrichedEvent.timestamp` used `ISO8601DateFormatter()`'s default
  (`.withInternetDateTime`) formatting, which is second granularity with no fractional
  seconds, so any two events emitted within the same wall-clock second — most commonly
  `$app_install`/`$app_update` immediately followed by `$session_start` on a fresh
  install — carried a byte-identical timestamp on the wire. `insights-funnel-query.ts`'s
  step join is strictly `ev.ts > s${i}.ts_${i}`, so a tied timestamp made that funnel
  return zero rows, permanently, for any two steps landing in the same second. Timestamps
  now use `[.withInternetDateTime, .withFractionalSeconds]`. Wire-compatible in both
  directions: `ingestEventSchema.timestamp` is `z.string().datetime()` with no
  `precision` constraint, so the added fractional digits are accepted by every already-
  deployed API version, and older SDK versions' second-granularity timestamps remain
  valid input to a server that has this fix.

- **D-1: device registration has never run in ANY published version, so `/v1/config` could
  never resolve the device — and once fixed to actually run, three more bugs it had been
  hiding became reachable.** `start()`'s guard read
  `storage.string(forKey: StorageKeys.deviceId) == nil` to decide whether to POST
  `/v1/devices/register` — but `ContextManager.init` has unconditionally persisted that key
  before `start()` ever ran since the SDK's very first commit (verified against the
  `swift-v0.3.0` tag too), so the guard was never satisfiable. `POST /v1/devices/register` has
  therefore never actually fired in the field: no `device_assignments` row exists for any iOS
  install, and every device evaluating flags has silently been falling back to defaults the
  whole time. The guard now checks a dedicated `gt_device_registered` flag, set only after a
  successful round trip, and registration fires for real.

  Because registration has never run, **every real existing install already carries a
  LOCALLY-MINTED UUID — never a server-assigned `dev_…` id — stamped on however much event
  history it has.** The registration call used to always send `existingDeviceId: nil`
  regardless, which is what the server's fresh-install path expects — but sending it
  unconditionally the moment registration starts working for real would mint a BRAND NEW
  server-assigned id for every existing install and upsert a fresh `device_assignments` row
  under it, orphaning that install's entire event history from its device profile on the very
  first launch where registration finally succeeds. `ContextManager` now tracks whether
  `gt_device_id` was restored from storage or minted fresh THIS launch
  (`didMintDeviceId`): a genuinely fresh install still gets a server-minted id, while every
  existing install sends its own locally-minted UUID and the server upserts under that SAME
  id — keeping its event history attached to the identity it already carries, rather than
  orphaning it the moment registration turns on. (`didMintDeviceId == false` also covers a
  forward-looking case with no installs in it today: a device that already holds a
  server-assigned id from a successful registration, should some later bug make it attempt
  registration a second time.) A device whose first registration attempt fails (no network at
  first launch) still retries on the next launch, unchanged.

  Making registration actually run surfaced an ordering bug of its own: `start()` emits
  `$session_start` SYNCHRONOUSLY, before the registration round trip it just kicked off has
  any chance to complete, so that event — and any host `track()` call landing in the same
  window — gets enqueued under the pre-registration id. Left alone, the periodic auto-flush
  or a queue-size-triggered one could send that batch to `/v1/ingest` before the id swap
  ever happens, orphaning it exactly like the bug above, just downstream of it.
  `EventQueue.restampDeviceId` now rewrites any already-queued event carrying the
  pre-registration id once registration adopts the real one, and every SDK-internal
  auto-flush trigger (the size threshold, the periodic timer, app background/foreground, and
  connectivity-restored) now waits for registration to settle first. The public `flush()` API
  is deliberately NOT gated — a host that calls it directly must never be made to wait on a
  network round trip it didn't ask for.

  Finally, `deviceManager.register()` used to treat every failure identically. A permanently
  rejected key (401/403) or a device-cap ceiling (422) now backs off for 24 hours instead of
  re-hitting the endpoint on every single cold start, and emits a diagnostic (with a distinct
  `outcome` value per status) so the failure is actually visible — while still leaving
  `gt_device_registered` unset, so a key that gets fixed in a later build is retried once the
  window elapses rather than stranded forever.

- **D-2: crash reports shipped an empty device profile.** `CrashReporter.updateContext()`
  wrote `user_id`/`device_id`/`session_id` into the mmap'd C crash context but never
  `app_version`/`build_number`/`os_version`/`device_model` — the C struct had reserved those
  fields since it was written, and `CrashReportReader` already read them back, so every crash
  report shipped `app_version: ""` and the other three `nil` with no signal anywhere that the
  fields were silently empty. Now filled from `DeviceProfile` through the same
  size-truncating `writeString` helper the three id fields already use.

- **MF-2/MF-3: a concurrent `initialize()` inflated DAU and could disable crash reporting.**
  The round-2 deadlock fix moved construction outside the singleton lock, so every racing
  caller built a _fully started_ client. Only one was published; the losers were
  `destroy()`ed — but `destroy()` flushes, so their auto-emitted `$session_start` reached
  the server. Measured: 50 concurrent calls returned one instance and six `$session_start`.
  A host calling `initialize()` from both an `AppDelegate` and a `SceneDelegate` inflated
  DAU every launch — the same harm this release notes as the reason an inert client must
  emit nothing, through a different door. The crash handler compounded it: the install path
  is per-instance but the C handler is a process-global, so a loser that won the install
  race tore the handlers out for the whole process on `destroy()`, leaving the surviving
  client with none. Construction and starting work are now separate: `beginWork()` runs
  only for the client that actually wins publication, so a loser emits nothing, registers
  nothing and installs nothing. `create(config:)`'s behaviour is unchanged.
- **MF3-1: a concurrent `initialize()` LOSER still wrote its identity to disk.** The
  construct/beginWork split above closed every NETWORK side effect of a losing candidate, but
  `ContextManager`'s device/session-id persistence ran unconditionally during construction —
  before `beginWork()` was ever in the picture — so a fully-constructed loser (accepted key,
  never published, `destroy()`ed without starting) still clobbered whatever the WINNER had
  already persisted with a session id nobody would ever use again. A device that hit this
  window resumed the LOSER's session on its next launch — one that never emitted
  `$session_start` and is therefore invisible to DAU, while the live client kept emitting
  under a session id disk no longer agreed with. `ContextManager` now always constructs with
  `persistOnInit: false`; `beginWork()` persists via the new `persistOnBeginWork()`, so a
  candidate that never begins work writes no per-client identity and cannot clobber the
  winner's device or session ids. It is **not** byte-identical on disk to an inert client, and
  saying so was wrong: a non-inert candidate also runs the one-shot `StorageMigration` and
  creates the crash-report cache directory. Both are process-wide, idempotent and shared by
  every client of the install, so neither can clobber another client — but both are writes.
  Deferring them behind `beginWork()` is queued rather than done here.
- **MF3-2: `beginWork()` could run on a client `destroy()` had already torn down.** It guarded
  on `inertReason` but not `destroyedFlag`, and `initialize()` publishes the singleton under
  its lock BEFORE calling `beginWork()` outside that lock — so a thread that read `shared` in
  that window and called `destroy()` could finish (one-shot) before `beginWork()` ran at all,
  which then started device registration, the config-sync loop, and a crash-handler install
  on a client nothing would ever tear down again. `beginWork()` now also guards on
  `destroyedFlag`, and re-checks it after `start()` returns — closing the deterministic
  variant where a host callback calls `destroy()` from inside `start()`'s own synchronous
  `config.onEvent?` callout — running the same (idempotent) teardown a second time if it lost
  the race in the meantime.
- **MF3-3: an `anrThresholdMs` of `0` or less SIGKILLed the host.** The MF-1 sweep clamped
  every `Task.sleep` site but missed `ANRWatchdog`, which drives a real background `Thread`
  via `Thread.sleep`. At `<= 0` the watchdog loop stopped sleeping and spun, enqueuing an
  unbounded `DispatchQueue.main.async` per iteration — measured RSS 21.5 -> 70.8 MB in 0.5s,
  process killed (exit 137) at ~0.7s. `ANRWatchdog.init` now clamps to a 100ms...600s range,
  matching the `EventQueue.init` pattern of clamping at the actual consumer rather than
  trusting `PerformanceConfig`'s (bypassable) initializer clamp. Reachable only with
  `performance.enabled: true` and a bad threshold, since the default is `5000`.
- **MF-1: a public config value could still abort the host app.** The `maxQueueSize` clamp
  sat in `SheepitConfig.init`, but the property is a `public var`, so assigning `0` after
  construction walked past it and trapped on an empty-queue `removeFirst`. Worse,
  `flushInterval: .infinity` — the obvious "never auto-flush" idiom — aborted through the
  initializer itself, as did `.nan` and out-of-range values on the config-refresh and
  performance intervals. Clamping now happens at each _consumer_ (`EventQueue`, and every
  `Task.sleep` site via `TimeInterval.sanitizedForSleep()`), which is why
  `diagnosticBufferSize` was never bypassable; the initializer clamps remain as defence in
  depth.
- **MF-4/MF-5: a malformed `apiUrl` was certified healthy.** The admission gate validated
  the _trimmed_ URL while `HTTPClient` built its base URL from the _untrimmed_ one, so
  `" https://host"` yielded `initialized == true` and then routed every event, flag fetch
  and crash report to a nonexistent domain, with no log and no diagnostic. The gate also
  accepted an empty scheme or host, because `URL` returns empty strings rather than `nil`.
  Both sides now agree on the same trimmed string, and a scheme must be `http`/`https` with
  a non-empty host.
- A malformed `environment` (empty, or containing control characters) now routes through
  the inert path instead of being sent as an `X-Environment` header that Foundation
  silently drops — which had quietly filed events under the wrong environment.
- Userinfo redaction no longer requires a colon, so a bare `https://<token>@host` credential
  is redacted rather than echoed into logs, the diagnostic bus and the public
  `status().rejectionReason`; the rejection reason is logged `%{private}@`.

- **A flush now sends one request per session.** `Transport.buildPayload` stamps a
  single batch-level `context.session.id` taken from `events[0]`, and the wire
  format carries no per-event session field — so a batch spanning two sessions
  filed its whole tail under the first event's session, unrecoverably. That
  really happened by three unrelated routes: the offline queue draining events a
  previous process persisted behind events from this one, a 429 re-queue landing
  behind newer events, and a session rollover between two `track()` calls.
  `flush()` now splits the drained batch into runs of consecutive events sharing
  a session id and sends each separately.

- **Session rollover no longer happens silently, or mid-batch.**
  `ContextManager.touchSession()` — called on every `track()` — used to rotate
  the session id whenever the idle window had elapsed. Nothing announced the
  new session, so the platform never counted it; and because
  `Transport.buildPayload` stamps one batch-level `context.session.id` taken
  from `events[0]`, a rotation inside a batch filed every later event in that
  batch under the _previous_ session. `touchSession()` is now bump-only,
  matching `packages/sdk-js/src/context.ts:175`, and rollover moved to
  `rolloverIfExpired()` which callers invoke only at flush boundaries.

- **A rejected API key no longer aborts the host app.** `SheepitClient.create(config:)`
  validated the key with `precondition`/`preconditionFailure`, which terminates the process
  — a misconfigured key crashed the customer's app at launch. It now returns an **inert**
  client: an error is logged, a `lifecycle.api_key_rejected` diagnostic is emitted,
  `status().initialized` reports `false`, and no method reaches the network, persists a flag
  override, or starts background work. `diagnostics()` and `getRecentDiagnostics()`
  deliberately keep working: they are how a host app reads _why_ the client is inert. This
  matches the JS SDK, where the same guard throws — recoverable — rather than killing the
  process. Secret keys are still refused just as firmly (audit E-002); they now produce a
  dead client instead of a dead app.

  **2026-09 security follow-up, finding E-001 — corrected above.** The first version of this
  fix still ran the one-time `UserDefaults` storage migration and device-identity persist
  step (`ContextManager`'s `deviceId`/`anonymousId`/`sessionId`/`sessionLastSeen`)
  unconditionally, before the key was judged — so constructing a rejected-key client
  silently rotated the session/device ids the _next_, correctly-keyed client in the same
  process would read, corrupting analytics session boundaries. Both calls are now gated on
  the key (and apiUrl, see E-003 below) having been judged admissible first. `OfflineQueue.init`
  still does a disk **read** on every construction (to restore any previously-queued events)
  regardless of admission — reads were never the concern, only writes.

  **An inert client makes zero writes to persistent storage** is the invariant this finding
  and finding S1 (round 2, below) jointly establish — S1 closed the last gap, in
  `clearOverrides()`/`clearOverride(_:)`, that this entry alone did not cover.

- **A `dev` key no longer takes the app down.** Admission accepted only `pub` and `sec`, so a
  `*_dev_*` key — a documented key type — hit the generic format `precondition` and aborted,
  reporting only that `pub` or `sec` was expected. Dev keys still cannot drive a client-side
  SDK (they are read-only for schemas and definitions and cannot post events), but they are
  now refused with their own message naming the actual reason.

- **A rejected key no longer poisons the singleton.** `initialize(config:)` cached whatever
  `create(config:)` returned, and an inert client's `destroy()` is an early-return (its latch
  is set at construction), so the singleton could never be cleared — `shared` and every later
  `initialize()`, including one with a corrected key, returned the dead client for the rest
  of the process lifetime. A rejected client is now never cached.

- **A rejected client no longer leaks its network monitor.** `ConnectivityMonitor` starts an
  `NWPathMonitor` in its own initializer, which runs before the key is judged, and an
  `NWPathMonitor` is not released by `dealloc` — it needs an explicit `cancel()`. Combined
  with the early-returning `destroy()` above, every rejected client left one running forever.

- **A concatenated `sec` or `dev` key is refused.** Admission reads the type segment
  positionally, so a whole second key glued onto something publishable-shaped
  (`lp_pub_env_<secret>_lp_dev_env_<secret>`) was admitted on the strength of segment 1 alone.
  Any non-publishable type segment past the environment slug now refuses. The slug itself is
  exempt — an environment named "security" legitimately slugs to `sec` — and
  `allowSecretKeyInClient`, the XCTest-only opt-out, exempts `sec` and nothing else.

- **`ConnectivityMonitor` no longer starts itself.** It began watching the network path in its
  own initializer, which runs before its owner knows whether the client should exist. That is
  what made the leak above possible, and it made every short-lived client pay for a real
  `NWPathMonitor`. It now starts from `start()` with the rest of the background work.

- **`overrideFlag()` and `getOverrides()` are guarded.** They were not, and
  `setOverridesAllowed` ran before the key was judged, so a rejected client built with
  `debug: true` wrote flag overrides into the shared `UserDefaults` — where the next healthy
  client in the same process picked them up.

- **E-002, retroactive review — a two-token vendor prefix could smuggle a secret key past
  the guard above.** The concatenated-key sweep exempted index 2 as "the environment slug",
  but `{vendor}_{type}_{slug}_{secret}` positional matching assumed the vendor prefix was a
  single token. A key shaped `my_pub_sec_abc_<secret>` slides the real `sec` type token into
  that exempted slot — `segments[1]` still reads `pub`, and the guard let it through. Keys
  must now have **exactly** four `_`-delimited segments; the vendor prefix and the secret
  must not themselves contain `_`. This is latent today (the server only ever mints `lp_`),
  but is exactly the forward-compatibility case the positional-match design exists for.

- **E-003 — a malformed or empty `apiUrl` still aborted the host app.** `HTTPClient.init`
  built its base URL with `URL(string: config.apiUrl)!`; an empty string (an unset BYOC env
  var is the common case) or one missing a scheme/host traps the process. A bad `apiUrl` now
  routes through the same inert-client path a rejected key does, with a rejection reason
  naming the value. `track(_:)`'s `precondition` on an empty event name is fixed the same
  way — it is now a dropped event plus a `transport.invalid_event_name` diagnostic, not a
  crash.

- **E-004 — a key with a trailing newline/space silently sent every request unauthenticated.**
  A key with no alphabet constraint on its secret was admitted verbatim; Foundation's
  `URLRequest` then silently drops the entire `Authorization` header rather than sending one
  containing a raw `\n` — so the request went out with NO auth header and no error anywhere.
  Keys are now trimmed before admission is judged and again where the `Authorization` header
  is built; the secret segment is constrained to printable ASCII so an embedded NUL or other
  control character in the middle of the secret (which trimming cannot reach) is refused
  outright rather than reaching the wire.

- **E-005 — `lp__pub_…`, `_lp_pub_…`, and `lp_pub_…_` were admitted.** Splitting on `_` with
  the default `omittingEmptySubsequences: true` silently collapsed a double, leading, or
  trailing underscore into a segment count that looked like a well-formed key. Splitting
  with `omittingEmptySubsequences: false` and rejecting any empty segment surfaces these
  instead of hiding them.

- **Lifecycle: `initialize()`'s singleton check was an unsynchronized race.** Two concurrent
  callers could both observe `instance == nil` and each construct (and start) a live client;
  only one ever won the final assignment, and the loser's caller got back a live, started
  client that `shared` would never point to. A lock now serializes the check-then-act (and
  `destroy()`'s clear of the same variable).

- **Lifecycle: the periodic-flush `Task` leaked any client the host dropped without calling
  `destroy()`.** It referenced `config`/`transport` with no capture list — an implicit
  strong `self` capture in an escaping closure — so `self -> flushTask -> closure -> self`
  was a genuine reference cycle. It now captures `[weak self]`.

- **`clearOverrides()`/`clearOverride(_:)` briefly gained a `guard !destroyedFlag.value`**
  that contradicted their own doc comment (deletes are never gated — only writes are, so a
  build that calls `destroy()` as part of its own teardown/reset flow can still purge an
  override it wrote earlier in the session). Removed; the guard was never released.

- **2026-09 security follow-up, round 2 (independent review of the fixes above) — M1
  (CRITICAL): `initialize()` deadlocked the host thread.** Holding `instanceLock` across the
  whole of `create(config:)` meant a host callback that ran DURING construction —
  `onDiagnostic` on the inert path, `onEvent` on the live path (fired synchronously from the
  auto-emitted `$session_start`) — and read `SheepitClient.shared` or called `destroy()` on
  that same thread self-deadlocked forever against the non-recursive lock. On the main thread
  that is an unrecoverable watchdog kill with no readable crash report — strictly worse than
  the crash this PR series exists to remove. Construction now happens OUTSIDE the lock; the
  lock guards only the short check-and-assign, and a caller that loses the race (or arrives
  after the singleton already exists) has its just-built client `destroy()`ed instead of
  leaked. `LifecycleSafetyTests` covers both deadlock shapes.

- **M2: `SheepitConfig(maxQueueSize: 0)` trapped the process inside `create()`.**
  `EventQueue.add` evicts the oldest event once `count >= maxSize`, which crashes on an empty
  array at `maxSize == 0` — and #973's auto-emitted `$session_start` enqueues an event during
  construction, so this was reachable from `create()` on a config value alone.
  `SheepitConfig.init` now clamps `maxQueueSize` to a floor of 1.

- **M3: the E-004 fix (printable-ASCII key validation) covered only the secret segment.**
  A CR/LF in the vendor prefix or the environment slug was still admitted — trimming only
  strips the ends of the whole key, not a mid-string control character in an interior segment
  — and Foundation still silently dropped the `Authorization` header for it. The printable-
  ASCII check now covers the whole trimmed key.

- **S1: an "inert" client still wrote to persistent storage.** `clearOverrides()` and
  `clearOverride(_:)` carried no guard at all — not even on `inertReason` — so a rejected-
  key/apiUrl client, documented to make zero writes to disk, could still delete an override a
  different, live client in the same process had written to the shared on-disk blob. Both are
  now gated on `inertReason` (not `destroyedFlag` — a client this call itself just
  `destroy()`ed must still be able to purge, per the entry above).

- **The malformed-`apiUrl` rejection message could leak embedded credentials.** A gateway URL
  copy-pasted with basic-auth userinfo (`https://user:password@host`) was echoed verbatim
  into `log.error`, the `lifecycle.api_key_rejected` diagnostic, and the PUBLIC
  `status().rejectionReason`. The message now strips any `user[:password]@` component before
  interpolating the URL.

### Added

- **`SDKStatus.rejectionReason`** — non-nil when the SDK refused the client's API key.
  `initialized` alone could not tell you that: a refused client and a `destroy()`ed one both
  report `false`. Assert it is nil at launch to catch a misconfigured key in development,
  which is the check that replaces the crash this release removes.

### Changed

- **The API-key prefix is no longer compiled into the SDK.** Admission matched the literal
  prefixes `lp_pub_` / `lp_sec_`. It is now positional against the key's shape,
  `{vendor}_{type}_{env}_{secret}`, and segment 0 — the vendor prefix — is the only part
  never compared to anything. So `si_pub_…` is admitted by a version published today, while
  the secret-key guard does not fail open under that rename. A published SPM version is
  immutable forever, so a literal prefix here meant that prefix had to keep being minted for
  as long as anyone had that version pinned. The key format itself does not change in this
  release; this only stops a shipped version from being what blocks a future change.

  The rest of the shape **is** checked, deliberately. An earlier draft matched any `pub`
  segment anywhere, which admitted `"pub"`, `"your_pub_key"` and a truncated key as live
  clients that then silently 401'd — trading a loud crash for a silent misconfiguration. The
  secret's length is a lower bound with no alphabet constraint, so it can grow or change
  encoding without stranding published versions the way the prefix did.

- **`$sdk_error` renamed to `$error`.** Converges on the one name web/server already use
  for their own error events, rather than iOS carrying a third name for the same concept.
  Historical rows in `events_raw` stay under `$sdk_error` — a saved chart or segment
  filtering the old name goes flat at this release rather than erroring.

- **`Flags/Targeting.swift` deleted.** A real port of a then-existing
  `sdk-js/src/targeting.ts`, wired up at `FlagManager.swift:82` — but `c72bcac7`
  (2026-04-18) deliberately removed client-side rule evaluation from BOTH SDKs ("server
  owns assignment; SDK caches + emits exposure") and only cleaned up the JS half. Leftover,
  not undone work: it also lacked `regex`, carried a phantom `exists`, and had no version
  awareness, so reviving it would silently disagree with the server. Nothing else in
  `Sources/` referenced it.

## [0.3.0]

### Changed — BREAKING

- **Module renamed `SheepitSDK` → `SheepitKit`, entry type `Sheepit` → `SheepitClient`.**
  `import SheepitSDK` becomes `import SheepitKit`, and `Sheepit.create(config:)` /
  `Sheepit.initialize(config:)` / `Sheepit.shared` become `SheepitClient.*`.
  As with the `0.x` → `1.0.0` module rename there is no shim: Swift has no
  module-alias mechanism, so the old import cannot be kept compiling.

  **Why not `SheepitSDK`.** Modern Swift SDKs do not put `SDK` in the module
  name (Firebase, Sentry, PostHog, Amplitude), and it reads dated.

  **Why not plain `Sheepit`.** It was tried and it does not build. The Mission
  Control app target in `apps/ios` is itself named `Sheepit`, so a library
  product of the same name makes Xcode emit `Multiple commands produce
Sheepit.swiftmodule` — and since that app is meant to dogfood this SDK, it
  would have been an app importing itself. `*Kit` is Apple's own idiom
  (`WidgetKit`, `StoreKit`, `ActivityKit`).

  **Why the type is not `SheepitKit` either.** A type named after its module
  collides: the first pass of this rename produced `cannot call value of
non-function type 'module<Sheepit>'`. Sentry has `SentrySDK` and Firebase has
  `FirebaseApp` for the same reason. `SheepitClient` keeps the module name free
  as a namespace.

  This leaves room for a later product split — `SheepitAnalytics`,
  `SheepitCrash`, `SheepitPerformance` as peers, with `SheepitKit` as the core
  holding the connection, the same shape as `FirebaseCore` + `FirebaseApp`.
  Not done here and not scheduled: the trigger is a customer who cannot accept
  a subsystem's side effects (a second crash reporter contending for the same
  signal handlers is the likeliest), not a size target. Note `SheepitCore` is
  **not** available as a name — `apps/ios/Packages/SheepitCore` already exists
  and the app links both.

  **Unlike the `0.x` → `1.0.0` rename, this one happens after a published
  tag** — `1.0.1` is on the SPM mirror, so anyone already pinned there keeps a
  working build but receives nothing further (see "Version policy" above).
  It rides a **minor** bump because the package is back on `0.x`, where SemVer
  allows exactly that; it is not a free pre-tag correction either.

## [1.0.1]

Published to the mirror but never recorded here — backfilled 2026-09-09 from
`git diff 1.0.0 1.0.1` on `goatech-ai/sheepit-swift`.

### Changed

- Default API host `https://api.goatech.ai` → `https://api.sheepit.ai`.
  Both remain live and co-equal on the same service, so this changed nothing
  for existing installs; `api.goatech.ai` is never retired.
- `SDKDefaults.sdkVersion` `1.0.0` → `1.0.1`.

## [1.0.0]

### Changed — BREAKING

- **Module renamed `GoaTechSDK` → `SheepitSDK`.** `import GoaTechSDK` becomes
  `import SheepitSDK`. Unlike the `Sheepit*` type-prefix renames in `0.2.0`,
  there is no deprecation shim — Swift has no module-alias mechanism, so the
  old import cannot be kept compiling. Done now, before the first tag: zero
  external consumers exist today, and after a tag a module rename breaks
  every customer's import with no migration path. The public mirror moves
  with it, from `goatech-ai/sdk-swift` to `goatech-ai/sheepit-swift`.
- **First tagged release.** Shipping directly as `1.0.0` rather than a `0.x`
  pre-release: the public API (module name, `Sheepit*` types, storage key
  prefix) was already revised in `0.2.0` specifically to be tag-ready, so
  there is nothing left to keep provisional.

### Added

- **Non-exposing flag inspection API**, for building a customer-facing debug
  menu without polluting exposure/experiment data:
  - `Sheepit.inspect(_:default:) -> SheepitFlagInspection` — a diagnostic
    read of a single flag key (`remoteValue`, `overrideValue`,
    `effectiveValue`, and a `SheepitFlagValueSource` of `.remote` /
    `.override` / `.fallback`). Does NOT fire exposure, so a dev menu can
    sweep every known key without polluting flag/experiment exposure data.
  - `Sheepit.knownFlagKeys() -> [String]` — every flag key with either a
    remote value (last-applied `/v1/config`) or a local override.
  - `Sheepit.clearOverride(_ key:)` — clears a single flag's debug override,
    leaving others in place.
  - `Sheepit.flagChanges() -> AsyncStream<Void>` — fires on config apply,
    override set, and override clear; multi-subscriber, for driving a
    SwiftUI dev-menu screen's re-render.
  - `SheepitConfig.allowFlagOverrides` gates whether `overrideFlag(_:value:)`
    can _write_ an override at all (defaults to following `debug`) — off by
    default, so a production build can't accidentally ship a debug menu that
    mutates flags.

### Fixed

- **`clearOverrides()` / `clearOverride(_:)` now always purge the on-disk
  override**, regardless of `allowFlagOverrides`. Previously, flipping
  `allowFlagOverrides` off after an override had been set left the stale
  override on disk — readable again (and silently re-applied) the next time
  the flag gate was flipped back on. Clearing is destructive-only; the gate
  now only governs _setting_ an override, not removing one.

## [0.2.0]

### Changed — BREAKING

- **Public type prefixes unified on `Sheepit*`.** `GoaTech` → `Sheepit`,
  `GoaTechConfig` → `SheepitConfig`, `GTExperimentResult` →
  `SheepitExperimentResult`, `GTPerformanceSummary` →
  `SheepitPerformanceSummary`. This matches `@sheepit-ai/sdk-js`, where the
  same types are already `Sheepit` and `SheepitConfig`. Deprecated
  typealiases keep the old names compiling with an Xcode fix-it.

  Done deliberately **before** the first public tag: afterwards every rename
  costs a customer a deprecation cycle. The internal log prefix flipped from
  `[GoaTech]` to `[Sheepit]` in the same pass, matching sdk-js 1.1.0.

  **The module stayed `GoaTechSDK`** at this point — `import GoaTechSDK` was
  unchanged. Renaming it would change every customer's import line, so that
  call was deferred to a future major. (It happened in `1.0.0`, above —
  still before the first tag, so still free.)

  Note that the shims emit deprecation warnings, so a consumer building the
  old names with `SWIFT_TREAT_WARNINGS_AS_ERRORS=YES` will fail rather than
  warn. That is the intended pressure to migrate, but it means "old code
  keeps compiling" holds only where warnings are not errors.

- **Storage keys renamed `lp_*` → `gt_*`**, matching `STORAGE_KEYS` in
  `@sheepit-ai/sdk-js`. Existing installs are migrated automatically on
  first launch by `StorageMigration`, which copies each legacy value to its
  new key before anything reads storage — no device id, identity, offline
  queue, or experiment assignment is lost. `lp_debug_overrides` is
  deliberately NOT renamed (the JS SDK keeps it on the old prefix too).
- **`LPSpan` → `SheepitSpan`**, **`LPBreadcrumb` → `SheepitBreadcrumb`**.
  Deprecated typealiases keep the old names compiling with an Xcode fix-it.
  **These shims should be deleted one minor version after the first public
  tag** — see `Sources/SheepitSDK/Types/DeprecatedAliases.swift`.

### Fixed

- **`SheepitBreadcrumb`, `SDKStatus` and `GTPerformanceSummary` gained public
  initializers.** Swift only synthesises an _internal_ memberwise init when a
  struct declares none, so these types were readable but not constructible
  outside the module — a customer could call `status()` but could not fixture
  one in their own tests.

### Known limitation — downgrade then upgrade

The migration is one-pass and guarded by a marker key. If a device runs
0.2.0+ (marker set, `gt_*` populated), then **downgrades** to a build using
`lp_*`, then upgrades again, the data written during the downgrade window is
not migrated: the marker short-circuits the second run and the pre-downgrade
`gt_*` values win. Not reachable through the App Store, which does not allow
downgrades, but it is reachable via TestFlight rollbacks and enterprise
distribution.

## [0.1.0]

Pre-release development. Notable changes shipped without a changelog:

- Feature flags with JSON (`.json`) values, background flush on app
  suspension, transport error-classing (4xx dropped / 429 re-queued with
  `Retry-After` back-off / 5xx offline-queued), and a `DiagnosticBus`.
- `PrivacyInfo.xcprivacy` declaring collected data types and required-reason
  API usage.

## Known issues

Tracked here because they are SDK-scoped and this file ships to the public
mirror, so it is where a consumer looks:

- Two ThreadSanitizer data races in the C crash handler
  (`sheepit_crash_handler.c`, `sheepit_nsexception_handler.m`) on the global
  `s_report` when `install()` runs concurrently. Pre-existing; reproduces on
  an unmodified checkout.
- `identify()` does not rotate the session id on an identity change, unlike
  the JS SDK's `resetSessionOnly()`.
- `FlagManager`'s debug overrides use `UserDefaults.standard` rather than the
  SDK's `ai.goatech.sdk` suite used everywhere else.
- `ExperimentResult` in `Types/GeneratedTypes.swift` is `public` with only an
  internal memberwise init — the same defect fixed elsewhere in 0.2.0. It is
  unreferenced by any SDK code path and lives in a generated file, so fixing
  it means changing `scripts/generate-swift-models.ts` (outside this
  package). Either give the generator a public init or stop emitting the type
  as `public`.
