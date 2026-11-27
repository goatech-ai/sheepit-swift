<div align="center">

# SheepitKit

_Feature flags, experiments, and event tracking for iOS, macOS, tvOS, and watchOS._

[![license](https://img.shields.io/badge/license-MIT-blue)](./LICENSE)
[![platforms](https://img.shields.io/badge/platforms-iOS%2016%20%7C%20macOS%2013%20%7C%20tvOS%2016%20%7C%20watchOS%209-blue)](./Package.swift)

</div>

Native Swift SDK for the [Sheepit](https://www.sheepit.ai) platform. Evaluate feature flags, assign experiment variants, and track events from Apple platforms, against the same project as the JavaScript and server SDKs.

## Why it exists

Web and backend get flags and experiments from the Sheepit SDKs, and native apps need the same surface without a JavaScript bridge. SheepitKit is a Swift-native client built for SwiftUI: a `Sendable` reference type you inject through the environment, with crash and performance capture built in.

## Install

Sheepit is developed in the Sheepit monorepo (`packages/sdk-swift`) and published to the public mirror repository [`goatech-ai/sheepit-swift`](https://github.com/goatech-ai/sheepit-swift), which is what Swift Package Manager resolves against. Every release tag on the mirror is a bare semver version (`0.13.2`), mirrored from the monorepo by CI.

### Xcode

**File → Add Package Dependencies…** → enter `https://github.com/goatech-ai/sheepit-swift.git` → choose **Exact Version** and enter `0.13.2`.

> 🔴 **Choose "Exact Version" `0.13.2`. Do not accept Xcode's default "Up to Next Major", and do not use `from:`.**
> The mirror also carries tags `1.0.0` and `1.0.1`. They are **older** code than `0.13.2` and
> export a different product name (`SheepitSDK`, not `SheepitKit`). Semver ranks them higher,
> so Xcode pre-fills its default rule from `1.0.1` and resolves the wrong release. Pin
> `exact: "0.13.2"` and upgrade deliberately. See the CHANGELOG's "Version policy".

> 🔴 **Set `apiUrl` (or `SheepitAPIURL`) and the publishable key once, and never edit them.**
> Device ids are stored per `[apiUrl, environment, apiKey]`, hashed over the raw strings
> (`StorageScope`). Any edit (a trailing slash, `http` to `https`, a new hostname, a key rotation)
> moves the whole installed fleet to new device ids at once, so device counts double. Daily active
> users survive, because the anonymous id is not scoped. If a rotation is unavoidable, do it in a
> planned release, expect the one-time device-count step, and annotate it on your dashboards.

> 🔴 **`SheepitAPIURL` in Info.plist is required for self-hosted installs.** Without it every event
> goes to the hosted API (`api.sheepit.ai`). The client logs a `.fault` line in the unified log
> (subsystem `ai.sheepit.sdk`; silenced by `logLevel: .off`, which leaves the `config.hosted_default_api_url` diagnostic in `getRecentDiagnostics()`) at `create(config:)` (also when `SheepitConfig(apiKey:)` is created without `apiUrl`), and `config.isUsingDefaultHost` is `true`.
> (An app that names the hosted API itself, in code or in the plist, chose it and gets no fault;
> `isUsingDefaultHost` is still `true` for it.)

### Pre-submission smoke test

A bad key or URL is otherwise silent: the client goes inert and sends nothing. Before every App Store
submission, run this with the release configuration (production key and URL). Creating a client
registers a device and queues `$app_install` and `$session_start` in that project, so run it from a
throwaway simulator or device, not from every CI run:

```swift
let config = SheepitConfig(bundle: .main)           // or SheepitConfig(apiKey: …, apiUrl: …)
let client = SheepitClient.create(config: config)
let status = client.status()
XCTAssertTrue(status.initialized)
XCTAssertNil(status.rejectionReason)
XCTAssertFalse(config.isUsingDefaultHost)           // self-hosted installs only
```

### Package.swift

```swift
dependencies: [
  .package(url: "https://github.com/goatech-ai/sheepit-swift.git", exact: "0.13.2"),
]
```

```swift
.target(
  name: "MyApp",
  dependencies: [.product(name: "SheepitKit", package: "sheepit-swift")]
)
```

Supported platforms (from `Package.swift`): iOS 16+, macOS 13+, tvOS 16+, watchOS 9+. Swift tools 5.9+.

## Key type

Use a **publishable** key (`lp_pub_…`). It is the only type the SDK accepts; a secret or developer key produces an inert client (see the FAQ). Never ship a secret key (`lp_sec_…`) in an app binary.

## Usage

```swift
import SheepitKit
import SwiftUI

// SheepitClient is a plain reference type, not `Observable`, so it travels
// through a custom EnvironmentKey rather than SwiftUI's `.environment(_:)`
// single-argument form — that overload requires `Observable` and iOS 17,
// and this package supports iOS 16.
private struct SheepitClientKey: EnvironmentKey {
  static let defaultValue: SheepitClient? = nil
}

extension EnvironmentValues {
  var sheepit: SheepitClient? {
    get { self[SheepitClientKey.self] }
    set { self[SheepitClientKey.self] = newValue }
  }
}

@main
struct MyApp: App {
  @State private var sheepit: SheepitClient?

  var body: some Scene {
    WindowGroup {
      ContentView()
        .environment(\.sheepit, sheepit)
        .task {
          sheepit = SheepitClient.create(config: .init(apiKey: "lp_pub_..."))
        }
    }
  }
}

struct ContentView: View {
  @Environment(\.sheepit) private var sheepit

  var body: some View {
    Button("Start trial") { sheepit?.track("cta_clicked") }
  }
}
```

```swift
import SheepitKit

func example(sheepit: SheepitClient) async {
    // track an event
    sheepit.track("checkout_started", properties: ["cart_value": 42])

    // identity: after login. Traits stay on the device — they are NOT uploaded and cannot be
    // targeted on. Send anything the server needs as event properties instead.
    sheepit.identify(userId: "user_abc")

    // or, from 0.9.0: identify and wait (at most 2 s) until flags answer for that user
    let outcome = await sheepit.identify(userId: "user_abc", timeout: .seconds(2))
    if outcome != .ready { /* flags still answer anonymously (or with defaults) */ }

    // from 0.9.0: on a fresh install, wait for the first config before reading a flag
    // (from 0.10.0 that is the one fetched after the device registers: allow ~3 s)
    await sheepit.awaitConfig(timeout: .seconds(3))

    // evaluate a flag (synchronous; returns the default until config has loaded)
    let showBeta = sheepit.flag("show_beta_ui", default: .bool(false))
    if showBeta.boolValue == true { /* ... */ }

    // experiment variant; "control" when there is no assignment
    let result = sheepit.experiment("checkout_redesign")
    print(result.variant, result.payload ?? [:])

    // send queued events now
    await sheepit.flush()

    // logout: clears identity, cached config, evaluated flags and assignments
    sheepit.reset()

    // teardown: stops timers and handlers; final flush is fire-and-forget
    sheepit.destroy()
}
```

### How flags and experiments resolve

SheepitKit evaluates nothing locally. It fetches `GET /v1/config`, which returns values the API has already evaluated for this device, and caches them. `flag(_:default:)` and `experiment(_:)` read that cache synchronously.

- Configuration is polled every `configRefreshInterval`, **300 seconds by default**. A flag change or kill switch can therefore take up to about five minutes to reach a running app; lower `configRefreshInterval` if you need faster propagation.
- The last config fetched is kept on the device, so a launch that cannot reach the server (airplane mode, no signal, off a VPN) keeps the flags and experiment arms the device last had, **whatever their age**, and they are in memory before `create(config:)` / `initialize(config:)` return: a flag read on the next line answers with the cached value. Past `configStaleAfter` (**24 hours**, counted from when the server last sent or confirmed the config) it is reported stale, and still applied (`.infinity` turns that off). A failed fetch never deletes the cache; a successful one replaces it; `reset()` deletes it; `identify()` to a different user deletes the copy on disk (memory keeps answering until that user's config lands). `status().configFreshness` reports where the applied config came from (`.server` or `.cache`), when it was fetched, its `age` and `isStale`, so you can show "cached, 30 h old". To bound how long a device that stops fetching serves old targeting, set a finite `configOfflineMaxAge`: checked at launch, an older cache is deleted and flags read their defaults until a fetch lands. `604_800` (7 days) is the behaviour of 0.9.0 to 0.10.1; `86_400` that of 0.8.0 and earlier. The default reads `.infinity`, so check `isFinite` before converting it with `Int(...)`, which traps on it. The diagnostics `config.launch_cache_applied` (with `config_age_ms`) and `config.launch_cache_dropped` (with `reason`) report each launch. At debug level, `config.applied_unchanged` and `config.applied_changed` say, for each applied server response that reaches the cache (a body held back after an `identify()` emits neither, an oversize one emits `config.cache_too_large`), whether its flag values and assignments differed from the applied ones (unchanged: nothing published, cached body not rewritten).
- The first `flag` read per flag and the first `experiment` read per experiment emit `$flag_exposure` / `$experiment_exposure`, each with `config_source` (`server` or `cache`) and `config_age_ms` (absent when the cache's stamp is later than the device clock), so an analysis can separate evaluations made from an old cache. `inspect(_:default:)` never emits exposure.
- Every payload reports the device the app runs on as `platform`: `ios` (iPhone), `ipados` (iPad, and Vision Pro), `macos` (a Mac app, a Catalyst app, or an iPhone/iPad app running on an Apple-silicon Mac), `tvos` or `watchos`. A flag targeted at `ios` also reaches `ipados` devices; `macos`, `tvos` and `watchos` receive only flags targeted at them or at every platform.

## Configuration

`SheepitConfig.init(apiKey:…)`; every parameter except `apiKey` has a default.

| Parameter                | Type                                            | Default                                      |
| ------------------------ | ----------------------------------------------- | -------------------------------------------- |
| `apiKey`                 | `String` (required)                             | —                                            |
| `environment`            | `String`                                        | `"production"`                               |
| `apiUrl`                 | `String`                                        | `"https://api.sheepit.ai"`                   |
| `flushInterval`          | `TimeInterval` (s)                              | `5.0`                                        |
| `flushSize`              | `Int`                                           | `20`                                         |
| `configRefreshInterval`  | `TimeInterval` (s)                              | `300`                                        |
| `configStaleAfter`       | `TimeInterval` (s)                              | `86_400` (24 hours)                          |
| `configOfflineMaxAge`    | `TimeInterval` (s)                              | `.infinity` (no limit)                       |
| `maxQueueSize`           | `Int`                                           | `1000`                                       |
| `maxOfflineQueueSize`    | `Int`                                           | `500`                                        |
| `retryAttempts`          | `Int`                                           | `3`                                          |
| `debug`                  | `Bool`                                          | `false`                                      |
| `logLevel`               | `SheepitLogLevel?`                              | `nil` → `.debug` if `debug`, else `.warning` |
| `onEvent`                | `(@Sendable (String, [String: Any]?) -> Void)?` | `nil`                                        |
| `performance`            | `PerformanceConfig`                             | `.init()`: **off** (`enabled: false`)        |
| `crashes`                | `CrashConfig`                                   | `.init()`: **on** (`enabled: true`)          |
| `appVersion`             | `String?`                                       | `nil` → `CFBundleShortVersionString`         |
| `onDiagnostic`           | `DiagnosticListener?`                           | `nil`                                        |
| `diagnosticBufferSize`   | `Int`                                           | `100`                                        |
| `allowFlagOverrides`     | `Bool?`                                         | `nil` (follows `debug`)                      |
| `allowSecretKeyInClient` | `Bool`                                          | `false` (tests only)                         |
| `requestTelemetryHosts`  | `[String]`                                      | `[]` (records no requests)                   |

`maxQueueSize` bounds the in-memory event queue; `maxOfflineQueueSize` bounds failed events retained on disk. It defaults to 500 and is clamped to `100...2_000` in configuration and again at consumption (including later config mutations), with `offline_queue.capacity_clamped` reporting the requested and effective sizes. Healthy live delivery is independent of this limit and uses normal request chunking. On a retryable failure the SDK writes to disk only what fits, oldest first behind any existing backlog, and keeps the rest in the in-memory queue (`maxQueueSize`), so a failure never evicts persisted events. Events held only in memory are lost if the process is killed before the next successful flush; raise `maxOfflineQueueSize` (up to 2,000) to persist more. A lower limit trims an existing backlog during accepted-client creation, emits `offline_queue.trimmed`, and persists the trimmed queue before startup delivery begins. Rejected clients and unpublished initialization candidates remain read-only. Both `maxOfflineQueueSize` and `screen(_:path:properties:)` are available from 0.12.0.

Leave `appVersion` unset unless your CI registers releases with a different version string. Whatever you choose, it must equal the `--version` your pipeline passes to `sheepit ci release`, because events, crash reports, performance metrics and device registration all send it, and a release matches on platform, version and build together. Register each build under every platform it runs on: a universal app is `--platform ios` and `--platform ipados`.

### Configure with xcconfig

Keep the key and URL out of Swift source: set them per build configuration in `.xcconfig` files, expose them through Info.plist, and build the config with `SheepitConfig(bundle:)`.

**1. Create one xcconfig per build configuration.** Values take **no quotes**. Write `SHEEPIT_API_URL` as a **bare host**, optionally with a path. An xcconfig treats `//` as the start of a comment, so `https://sheepit.example.com` would reach the app as `https:`. SheepitKit prepends `https://` itself.

```
// Debug.xcconfig
SHEEPIT_API_KEY = lp_pub_dev_...
SHEEPIT_API_URL = sheepit-staging.example.com
SHEEPIT_ENVIRONMENT = development
```

```
// Release.xcconfig
SHEEPIT_API_KEY = lp_pub_prd_...
SHEEPIT_API_URL = sheepit.example.com/_sheepit
SHEEPIT_ENVIRONMENT = production
```

A bare host always becomes `https://`. To reach a plain-HTTP server during local development, write the full URL with an empty build setting between the slashes, so the xcconfig does not see `//`:

```
// Debug.xcconfig, local server without TLS
SHEEPIT_API_URL = http:/$()/localhost:3001
```

No path segment may contain `//` either: everything after it is cut off, and SheepitKit cannot detect a cut in the middle of a path.

**2. Assign the files under Project → Info → Configurations.** Pick `Debug.xcconfig` for Debug and `Release.xcconfig` for Release on your app target. Until a file is assigned there, its settings are not applied.

**3. Add the keys in the target's Info tab** (Custom iOS Target Properties). New Xcode projects have no Info.plist file (`GENERATE_INFOPLIST_FILE = YES`). Xcode creates one at build time and merges these entries into it:

| Key                  | Type   | Value                    |
| -------------------- | ------ | ------------------------ |
| `SheepitAPIKey`      | String | `$(SHEEPIT_API_KEY)`     |
| `SheepitAPIURL`      | String | `$(SHEEPIT_API_URL)`     |
| `SheepitEnvironment` | String | `$(SHEEPIT_ENVIRONMENT)` |

Optional: `SheepitLogLevel` (String: `off`, `error`, `warning`, `info` or `debug`, case-insensitive; `none` is an alias of `off`) sets `logLevel` from Info.plist; an unrecognised value, or a variant key name such as `SheepitLoglevel`, warns (in every environment) and leaves `logLevel` unset (`warning`, or `debug` if `debug` is on).

Key names are case-sensitive. A variant that differs only in case, spaces or punctuation (`SheepitAPIUrl`, `SHEEPIT_API_URL`) is reported rather than ignored: for `SheepitAPIKey` and `SheepitAPIURL` the client is inert, for `SheepitEnvironment` it warns and uses `"production"`, and for `SheepitLogLevel` it warns and leaves the level unset, so the `debug`-derived default applies. If your project already has an Info.plist file, add the same entries to it instead:

```xml
<key>SheepitAPIKey</key>
<string>$(SHEEPIT_API_KEY)</string>
<key>SheepitAPIURL</key>
<string>$(SHEEPIT_API_URL)</string>
<key>SheepitEnvironment</key>
<string>$(SHEEPIT_ENVIRONMENT)</string>
```

App extensions and widgets read their own bundle, not the app's. Each extension target that uses SheepitKit needs these keys in its own Info tab.

**4. Build the config from the bundle:**

```swift
var config = SheepitConfig(bundle: .main)
config.debug = true // any other property can still be set here
let sheepit = SheepitClient.create(config: config)
```

| Key                  | Absent                            | Present but empty, an unexpanded `$(…)`, or cut off at `//` | Spelled with different case or punctuation |
| -------------------- | --------------------------------- | ----------------------------------------------------------- | ------------------------------------------ |
| `SheepitAPIKey`      | inert client                      | inert client                                                | inert client                               |
| `SheepitAPIURL`      | `https://api.sheepit.ai` (hosted) | inert client — **never** the hosted default                 | inert client                               |
| `SheepitEnvironment` | `"production"`                    | inert client                                                | warning, `"production"`                    |

A misconfigured plist never crashes the app. The client is inert, like one with a rejected key, and `status().rejectionReason` names the key and the fix. The same message is printed to the Xcode console as a `[Sheepit]` warning. No message repeats a configured `SheepitAPIURL` or `SheepitAPIKey` value, since a URL can carry credentials. When `SheepitAPIURL` is absent, the started client logs the hosted host it is using, so you can confirm it is not pointed at the wrong install. If you self-host, define `SHEEPIT_API_URL` in **every** configuration: an empty value does not fall back to the hosted API, because that would send your users' events to Sheepit's cloud. If you use the hosted API, leave `SheepitAPIURL` out.

Setting `config.apiUrl` or `config.environment` yourself after `SheepitConfig(bundle:)` replaces the Info.plist value, including a broken one. `apiKey` is a `let` and cannot be replaced: fix the plist, or use `SheepitConfig(apiKey:…)`.

TestFlight and the App Store ship the same binary, so the URL compiled into the build you test in TestFlight is the one App Store users get. Archive with the configuration you mean to release.

## Console logging

`SheepitConfig.logLevel` (`.off`, `.error`, `.warning`, `.info`, `.debug`; unset by default, which means `.warning`) controls what SheepitKit writes to the unified log under subsystem `ai.sheepit.sdk` (`.off` writes nothing). `debug: true` raises only the default to `.debug`; an explicit `logLevel` always wins, so `.off` with `debug: true` is silent and `.error` with `debug: true` stays `.error`. An `SheepitLogLevel` Info.plist value counts as explicit. `.off` also silences the one `.fault` the SDK raises for a missing `SheepitAPIURL`; the same text stays in `getRecentDiagnostics()` / `onDiagnostic`. Logs stay on the device and are never sent anywhere.

`debug: true` also turns on `allowFlagOverrides` when that is left unset. Migrating to `logLevel: .debug` alone therefore loses `overrideFlag`; set `allowFlagOverrides = true` as well.

```swift
var config = SheepitConfig(apiKey: key)
config.logLevel = .off
```

## API reference

| Symbol                                                              | Purpose                                                                                                                               |
| ------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| `SheepitClient.create(config:)`                                     | Create an instance (preferred for SwiftUI)                                                                                            |
| `SheepitClient.initialize(config:)` / `SheepitClient.shared`        | Singleton create and accessor                                                                                                         |
| `track(_:properties:)`                                              | Send an event                                                                                                                         |
| `flag(_:default:)`                                                  | Evaluate a flag; returns a `FlagValue`                                                                                                |
| `experiment(_:)`                                                    | Get a `SheepitExperimentResult` (with `.variant`)                                                                                     |
| `identify(userId:)` / `reset()`                                     | Set or clear user identity (no traits — see below)                                                                                    |
| `identify(userId:timeout:) async`                                   | Identify, then wait until flags answer for the user (0.9.0)                                                                           |
| `awaitConfig(timeout:) async`                                       | Wait until a real config is applied: the launch cache, or a server body resolved for this device or with no resolution header (0.9.0) |
| `flush() async` / `destroy()`                                       | Send queued events / tear down                                                                                                        |
| `screen(_:path:properties:)`                                        | 0.12.0+: track a `$screen` with an optional scrubbed path (bare path or full HTTP(S) URL; all query parameters dropped)               |
| `screen(_:properties:)`                                             | Track a `$screen` event and set the crash context's screen                                                                            |
| `refreshConfig() async` / `refreshConfig(completion:)`              | Revalidate and apply flags, sharing compatible in-flight fetches; explicit calls bypass the foreground throttle                       |
| `captureError(_:error:attributes:)`                                 | Report a handled (non-fatal) error as a `$error` event                                                                                |
| `recordRequest(method:url:status:durationMs:responseBytes:error:)`  | Report a failed first-party HTTP request as a `$http_error` event                                                                     |
| `addBreadcrumb(category:message:)` / `setScreen(_:)`                | Context attached to crash reports                                                                                                     |
| `submitFeedback(message:type:email:attributes:screenshots:) async`  | Send in-app feedback with up to 3 screenshots (see below)                                                                             |
| `startSpan(_:attributes:)` / `endSpan(_:)` / `markFirstFrame()`     | Performance spans (when `performance.enabled`)                                                                                        |
| `FlagValue`                                                         | Enum: `.bool`, `.string`, `.int`, `.double`, `.json`                                                                                  |
| `overrideFlag(_:value:)` / `clearOverride(_:)` / `clearOverrides()` | Set/clear debug flag overrides                                                                                                        |
| `getOverrides()`                                                    | Read the debug flag overrides currently set                                                                                           |
| `inspect(_:default:)`                                               | Non-exposing diagnostic read — `SheepitFlagInspection` (dev menu)                                                                     |
| `knownFlagKeys()`                                                   | Sorted union of remote-valued + overridden flag keys                                                                                  |
| `flagChanges()`                                                     | `AsyncStream<Void>` — fires when a refresh changes flag values or assignments / override set / clear                                  |
| `status()`                                                          | Queues, `lastFlushAt`, device / user id, `identity` (server side), `configFreshness`                                                  |
| `diagnostics()` / `getRecentDiagnostics()`                          | Live and buffered internal SDK events                                                                                                 |
| `SheepitConfig`                                                     | Configuration, including optional `crashes` and `performance`                                                                         |

**`identify()` takes no traits.** 🔴 The `traits` parameter was **removed in 0.7.0** — `identify(userId:traits:)` no longer exists, so a call site passing them is a compile error. It is a deliberate break rather than a silent no-op: the values used to be merged into a server-side column that survived both `reset()` and a GDPR erase, and they could never be targeted on again. Send what you need as event properties for dashboards and experiment/release metrics instead: `track("plan_selected", properties: ["plan": "pro"])` — event properties are not evaluable by flag/experiment rules, so this does not restore targeting. To keep targeting the value, add the user to a group (`POST /v1/groups/:id/members`, target `user_group`) or call `POST /v1/devices/:deviceId/identify` directly with `attributes` (same retention trade-off: survives `reset()`, not cleared by GDPR end-user erase). The web SDK has always behaved this way. ⚠️ **Upgrading from 0.6.0? This is about new traits only** — whatever 0.6.0 already uploaded stays on the device row and keeps matching targeting rules. See the [CHANGELOG](CHANGELOG.md).

**Crash capture is ON by default**; performance monitoring is OFF by default. Both are configured through `SheepitConfig` (`crashes:` / `performance:`).

A crash is uploaded on the next launch. If that upload fails for a reason a retry can fix, the report is kept and retried on each later launch. Only a 5xx counts as an attempt, and 5 counted attempts drop it; offline, timeouts, the daily cap's 402, a 429 and a 401/403/404 from a key, proxy or firewall do not count and are bounded by age alone (7 days), so a crash waits out a misconfigured proxy. Each launch makes one HTTP attempt per report. A 400, 413 or 422 drops it at once. At most 5 reports wait at a time. A host app's own test run (unit tests hosted in your app, snapshot tests) uses the same production queue as a real launch: it can upload and clear real pending reports, and a crash left over from before it is adopted and sent by that run. SheepitKit's own tests isolate their storage through an internal seam, not by detecting XCTest. To leave the real queues untouched, don't start SheepitKit in that test run. Disabling crash capture (`crashes: CrashConfig(enabled: false)`) stops capture and upload, but launch still prunes expired crash reports (the same ones a normal launch drops) and drains the feedback queue. A test API URL does not isolate the crash queue: it is a local directory not scoped by URL, and a test server's 200, 400, 413 or 422 deletes the real report. The feedback queue is scoped by API URL. Every decision emits a `transport.crash_upload` diagnostic whose `data["outcome"]` is `uploaded`, `retained_for_retry`, `dropped_non_retryable`, `dropped_retry_exhausted`, `dropped_queue_full`, `dropped_unreadable` or `dropped_unretainable`.

A crash report carries, besides the stack: the flag values your app was running with (remote values with any allowed debug override), the variant of each experiment the device was in, and the crash's own message text — for a Swift runtime failure, the runtime's `Fatal error: …` line (which interpolates whatever your `fatalError`, `precondition` or `assert` message contains), and for `abort()`, the reason libsystem recorded. That text is read only from your app's executable and from Apple's own copies (in the system's shared cache) of the Swift runtime, Swift concurrency, `libsystem`, `libc++abi`, `libobjc` and `libdispatch` — never from another library, including a bundled library with one of those names. Treat what you put in those messages and flag values as crash content: it is uploaded with the report. Breadcrumbs (`CrashConfig.breadcrumbCapacity`, at most 32), available memory and the screen name ride along as well. A `track` breadcrumb is the event name plus at most two values: a flag's key and value, an experiment's key and variant, or the scrubbed path (origin, query and identifier-like segments removed); a screen reads `$screen: <your screen label>` then the path. No other event property is copied (a custom event carries its path only), and each value is cut to 64 bytes (the `$screen` label is verbatim, bounded only by the 255-byte message). Available memory is sent as measured, including 0 MB from a current build, and is left out where the process cannot report it (macOS, Mac Catalyst, an iOS app on a Mac, app extensions) or when the crash was captured by an older build.

**Upload your dSYMs so crashes are readable.** Without them a crash report shows addresses instead of function names, file and line. Upload the dSYMs of every build you ship with `sheepit symbols upload`: from CI, an Xcode Run Script phase, fastlane or Xcode Cloud, as the CLI README describes ([Upload dSYMs so crashes symbolicate](https://www.npmjs.com/package/@sheepit-ai/cli#upload-dsyms-so-crashes-symbolicate)). On a self-hosted install, Docker Compose stores symbol files from 0.7.0 on; on ECS, the operator sets the symbol storage bucket first.

Because crash capture is on by default, the package ships a privacy manifest (`Sources/SheepitKit/PrivacyInfo.xcprivacy`) declaring the data it collects and the required-reason APIs it calls. Xcode aggregates it into your app's privacy report automatically — you do not need to copy anything into your target.

### Flags with JSON values

A flag whose value type is `json` resolves to `.json`:

```swift
struct Theme: Decodable { let accent: String; let compact: Bool }

let value = sheepit?.flag("home_theme", default: .json(AnyCodable(["accent": "purple"])))
let theme = value?.decodeJSON(Theme.self)      // typed
let dict = value?.jsonObject                    // [String: Any]?
let items = value?.jsonArray                    // [Any]?
```

### Diagnostics

Subscribe to the SDK's internal event stream without turning on `debug` logging:

```swift
let cancel = sheepit?.diagnostics().subscribe(
  { event in print(event.code, event.message) },
  options: .init(minSeverity: .warn, categories: [.transport])
)

// or read the bounded buffer
let recent = sheepit?.getRecentDiagnostics()
```

`SheepitConfig.onDiagnostic` wires a subscriber at init; `diagnosticBufferSize` sizes the buffer (default 100).

**SDK-internal errors are tracked as an `$error` event** (renamed from `$sdk_error` in `0.4.0`, to converge on the one name the web and server SDKs already use for their own error events). If you have a saved dashboard chart or segment filtering `$sdk_error`, it goes flat at the `0.4.0` release — historical rows stay under the old name, but nothing new is written there. Point it at `$error` instead. This matters for BYOC customers pinning an image who may not read the CHANGELOG.

### Developer menu

The SDK links **no SwiftUI/AppKit** — it ships the flag-override _store_
and a non-exposing _inspection_ surface, not a screen. Building the
screen (a DEBUG-only flag override menu) is on you. Gate it with
`#if DEBUG` explicitly rather than relying on `SheepitConfig` alone — the
SDK has no way to keep a screen you build out of a release binary:

```swift
#if DEBUG
import SwiftUI
import SheepitKit

/// The full key list is the UNION of two sources, deduped:
/// - `Flag.allCases` (from `sheepit codegen` with `codegen.outputs.swift`
///   set in sheepit.config.json) — works on a fresh
///   install even with the API down.
/// - `sheepit.knownFlagKeys()` — server keys your local codegen doesn't
///   know about yet (a stale-codegen detector). Skipping this half is
///   the difference between a menu that shows every flag and one that
///   silently hides any flag added after your last `sheepit codegen` run.
struct FlagOverrideMenu: View {
    let sheepit: SheepitClient
    @State private var inspections: [SheepitFlagInspection] = []

    var body: some View {
        List(inspections, id: \.key) { row in
            HStack {
                VStack(alignment: .leading) {
                    Text(row.key).font(.headline)
                    Text("\(row.source.rawValue) · remote: \(String(describing: row.remoteValue))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("", isOn: Binding(
                    get: { row.effectiveValue.boolValue ?? false },
                    set: { sheepit.overrideFlag(row.key, value: .bool($0)) }
                ))
                if row.overrideValue != nil {
                    Button("Reset") { sheepit.clearOverride(row.key) }
                }
            }
        }
        .task { await refresh() }
        .task {
            // No Combine/Observation surface exists — poll the stream to
            // re-render on config apply / override set / override clear.
            for await _ in sheepit.flagChanges() { await refresh() }
        }
    }

    private func refresh() async {
        let codegenKeys = Flag.allCases.map(\.rawValue)
        let allKeys = Set(codegenKeys).union(sheepit.knownFlagKeys()).sorted()
        inspections = allKeys.map { sheepit.inspect($0) }
    }
}
#endif
```

`inspect(_:default:)` **never fires `$flag_exposure`** — sweeping every
known flag to render this list does not pollute experiment/flag exposure
data the way calling `flag(_:default:)` in a loop would.
`SheepitConfig.allowFlagOverrides` gates whether `overrideFlag` takes
effect (defaults to following `debug`) — `clearOverride`/`clearOverrides`
always work, so the "Reset" button above is never a silent no-op even in
a build where overrides are disabled. The full precedence table is `override` > `remote` (live or cached
`/v1/config`) > the `default:` you pass in, which is exactly what
`SheepitFlagInspection.source` reports.

### Background flush

On UIKit platforms the SDK observes `UIApplication.didEnterBackgroundNotification` and flushes queued events inside a `beginBackgroundTask` window, so events queued just before the app is backgrounded are not lost when the process is later killed. Nothing to configure.

### Sessions

The SDK maintains a session automatically. You do not need to call `track()` at launch to be counted — **an app that launches and does nothing still registers a session.**

- A session ends after **30 minutes of inactivity**, where activity means an event. This matches the JS SDK.
- **`$session_end`** (0.10.2) is emitted once per finished session, with `duration_ms`: the time from the session's start to its last activity (its last event, or the moment the app left the foreground). It carries the ended session's own `session_id` and is timestamped at that last activity. It is queued when the idle window is found to have elapsed: on the next event or foreground, or at the next launch if the process died first. It is _not_ sent when the app merely goes to the background, because coming back within 30 minutes continues the same session (as Amplitude and Mixpanel do); nothing waits on a background task, and an app that is never opened again reports its last session at its next launch. The event is stamped with the app version and build the session began under, not the running build. A session with no event reports the time to its last backgrounding; on macOS and watchOS (no background signal) it reports the time to its last event. `reset()` ends the outgoing session the same way; the session `reset()` opens has no `$session_start` and so no `$session_end`. An end older than the ingest retention window is rejected by the server.
- `$config_applied` (0.13.2) is emitted once when a new config version is applied: `config_version` and `source` (`network` or `launch_cache`), timestamped at the apply. It measures how long a published config takes to reach a device. A 304, an unchanged poll or a relaunch on the same cached version emits nothing.
- `$session_start` is emitted automatically when a launch opens a new session, and again when the app returns to the foreground after the idle window elapsed while it was suspended. It carries one property, `is_first_session` — `true` only for the device's very first session ever, so the install cohort is queryable without joining back to `$app_install`. Everything else (session id, device context) already rides on every event.
- The session id is persisted, so relaunching within the window continues the same session rather than starting a new one.
- `reset()` rotates the session id (as on web) but does **not** emit `$session_start` — a logout is not a new session.
- **Sessions start only in the foreground** (UIKit platforms: iPhone, iPad, Apple TV, Vision Pro, Mac Catalyst; since 0.8.0). When iOS launches your app with no UI — a silent push, a background refresh task — no session begins. An event tracked in the background joins the current session only while it is live, does not extend it, and otherwise carries no session id. The first time the app comes to the foreground, the session opens and `$session_start` fires once.
- Every event carries **`app_state`**: `"foreground"` or `"background"` (UIKit platforms). If you pass your own `app_state` property, yours is kept.

Nothing to configure, and nothing to call.

The cached `/v1/config` body is capped at 512 KiB, on write and at launch. A larger body is applied for the running process but not cached (a `config.cache_too_large` diagnostic), and a larger one already on disk is deleted at launch, so an offline launch then reads the compiled-in defaults.

### Refresh configuration

Call `refreshConfig()` after an app action that should see updated flags immediately:

```swift
await sheepit.refreshConfig()
let showNative = sheepit.flag("native_home", default: .bool(false))
```

A completion-handler form is available for callback-based code:

```swift
sheepit.refreshConfig {
  // The attempt has finished. Dispatch to the main actor before updating UI.
}
```

An explicit call bypasses the automatic foreground throttle. Compatible requests already in flight are shared, including periodic and post-identification fetches; identity-settlement requests still start after settlement so an earlier poll cannot satisfy them. Returning/completing means the attempt finished and any accepted response was applied; it does not guarantee network success. Offline or rejected responses keep the last flags and disk cache. Unavailable/destroyed clients do nothing and still invoke completion. Completion runs on an unspecified executor, outside SDK locks.

On app foreground transitions, SheepitKit automatically requests configuration at most once per **30 seconds**, measured on a clock that keeps running while the device sleeps. Repeated transitions inside that window do not issue another automatic refresh. This is independent of the periodic `configRefreshInterval`; explicit calls are not throttled. No foreground network response delays the existing session rollover path. Available from 0.12.0; iOS 16 remains supported. The automatic foreground refresh is UIKit-only (iOS, iPadOS, tvOS, Mac Catalyst); other platforms rely on the periodic poll or call `refreshConfig()`.

### Screens

In SwiftUI, add the modifier. It tracks `$screen` once per appearance (a repeated `onAppear` from a re-render does not count twice; leaving and returning does) and uses `SheepitClient.shared`, or the `client:` you pass:

```swift
CheckoutView().sheepitScreen("Checkout", properties: ["cart_items": 3])
```

There is no automatic UIKit `UIViewController` tracking: swizzling `viewDidAppear` is not shipped, so UIKit apps call `screen(_:properties:)` from `viewDidAppear`. The rest of this section applies to both.

Call `screen(_:properties:)` when the user arrives on a screen. It tracks a `$screen` event with a `screen` property and sets the screen that a crash report carries — one call for both:

```swift
struct CheckoutView: View {
  @Environment(\.sheepit) private var sheepit

  var body: some View {
    CheckoutForm()
      .onAppear { sheepit?.screen("Checkout", properties: ["cart_items": 3]) }
  }
}
```

For a web page shown inside your app, pass the page path or full HTTP(S) URL from your navigation bridge:

```swift
sheepit.screen("Orders", path: "https://example.com/orders/123?utm_source=news")
// $screen properties: screen = "Orders", path = "/orders/:id"
```

Prefer the `path:` argument for page locations. If it is nil or empty, a caller-supplied `properties["path"]` passes through **unscrubbed**; do not use that property as a substitute for `path:`.

`screen(_:path:properties:)` uses the shared URL scrubber to mask identifier-like segments and remove the origin, fragment and **all** query parameters (including allowlisted campaign parameters). A non-empty path overwrites any `path` in `properties`; nil or empty adds or replaces nothing. The original `screen(_:properties:)` keeps caller properties unchanged, apart from the `screen` key.

- **Nothing is automatic.** The SDK does not swizzle UIKit or observe SwiftUI navigation (the modifier is explicit); you decide what a "screen" is and when it counts.
- The name is trimmed, stripped of U+0000 and capped at 255 UTF-8 bytes (the crash context's buffer), cut on a character boundary. A name that ends up empty is dropped with a `transport.invalid_screen_name` diagnostic.
- `screen` is always the name you passed: a `screen` key in `properties` is overwritten.
- `setScreen(_:)` still exists and sets only the crash context, with no event.

Chart screens by filtering `$screen` and breaking down by the `screen` property.

### Errors

Call `captureError(_:error:attributes:)` for an error your app handled — one it caught and recovered from, so no crash report will ever tell you about it:

```swift
do {
  try await checkout.submit(order)
} catch {
  sheepit?.captureError("Checkout submit failed", error: error, attributes: ["step": "payment"])
}
```

It sends a `$error` event through the same path as `track()`, so it carries the same session, device, user, app version and experiment assignments as every other event — the platform and OS included, in the event context; there is no separate `platform` property, so a `platform` key in your `attributes` is kept as it is — and it adds an `error` breadcrumb with the message, so a crash later in the session shows it.

| Property               | Value                                                                                                                                                                             |
| ---------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `message`              | The message you passed                                                                                                                                                            |
| `type`                 | `"handled"`                                                                                                                                                                       |
| `origin`               | `"app"`                                                                                                                                                                           |
| `error_type`           | With `error:` only. The module-qualified type, e.g. `MyApp.CheckoutError`. Foundation's errors (`URLError`, `CocoaError`, …) all report `NSError` — group those by `error_domain` |
| `error_description`    | With `error:` only. See below — for a Swift enum it includes the associated values, e.g. `declined(code: 51)`                                                                     |
| `error_domain`         | With `error:` only. `(error as NSError).domain` — the type name for a Swift error                                                                                                 |
| `error_code`           | With `error:` only. `(error as NSError).code` — the case index for a Swift enum                                                                                                   |
| `suppressed_count`     | Only when non-zero: repeats of this same error that were suppressed before this one                                                                                               |
| `dropped_count`        | Only when non-zero: errors of any kind dropped by the global rate limit before this one                                                                                           |
| `attributes_truncated` | `true` only when some of your attributes were dropped for a size limit (below)                                                                                                    |
| your `attributes`      | Under their own keys. A key that collides with one above (or with `source`) is stored as `attr_<key>`; if that is taken too, it is dropped                                        |

**The SDK sends exactly what it is given — redact URLs, tokens and PII before calling.** That includes an error's description string, which can name the host or file it failed on. Foundation's own file errors usually carry the path in `userInfo` (for example `Data(contentsOf:)` → `NSCocoaErrorDomain 260` with a `userInfo`), so their `NSLocalizedDescriptionKey` text — e.g. `"The file “report.pdf” couldn’t be opened…"` — is sent as given; and for an error with an empty `userInfo`, the text Foundation composes can still name a file or host you never passed in.

How `error_description` is built:

- **An `NSError`** (or one of Foundation's error structs, such as `URLError`, `CocoaError` and `POSIXError`): `"<domain> <code>: <text>"`. `userInfo` is only ever read through CoreFoundation and never printed.
  - **Empty `userInfo`, `NSPOSIXErrorDomain`**: the text is the C library's `strerror_r` message (`"NSPOSIXErrorDomain 2: No such file or directory"`); Foundation is never asked.
  - **Empty `userInfo`, any other domain**: Foundation's own `localizedDescription` (e.g. `"NSCocoaErrorDomain 4: The file doesn’t exist."`), but only when the error's class does not override `localizedDescription` or `localizedFailureReason`, AND the domain is `NSCocoaErrorDomain` or has no `NSError.setUserInfoValueProvider(forDomain:)` provider registered. A provider runs inside `localizedDescription`, and one that returns a non-string or a self-containing value, or raises, can crash your app; registration is process-wide, so any library can register one, and Foundation accepts a replacement on every one of its domains except `NSCocoaErrorDomain` (measured on macOS; not verified on an iOS 16 runtime). So with a provider registered — including Foundation's own on `NSOSStatusErrorDomain` and `NSMachErrorDomain` — the text is just `"<domain> <code>"`, and a provider's text is never sent, even a well-formed one. Residuals: a process-wide swizzle of `-[NSError localizedDescription]` (what APM libraries do) runs on the Cocoa and provider-free paths and can crash the host if it misbehaves — and provider-free (`URLError`, CFNetwork, your own domains) is the common case, so a broken swizzle would reach most real errors; a provider registered at the very moment of the call is a race.
  - **Non-empty `userInfo`**: Foundation is never asked, because composing its text reads `userInfo` — a value there that contains itself overflows the stack, a non-string under the description key raises an exception Swift cannot catch, and even a non-string KEY aborts a Swift read of `userInfo`; each can crash your app. The text is the `NSLocalizedDescriptionKey` value, or else the `NSLocalizedFailureReasonErrorKey` value, used only when it is a string; otherwise just `"<domain> <code>"`.
- **A Swift error with its own `description`** (its type conforms to `CustomStringConvertible` / `CustomDebugStringConvertible`): that description, used verbatim — it is your code, so keeping it safe and free of PII is your responsibility.
- **An error class** (other than `NSError`): an `NSObject` subclass always reports its type name — its `description` is never called, since `NSObject`'s prints a per-launch address (`<MyError: 0x…>`), Foundation subclasses such as `NSData` or `NSNumber` raise, and an override can recurse. A Swift class uses its own description only when it conforms to `CustomStringConvertible` / `CustomDebugStringConvertible`; otherwise its type name.
- **Any other Swift error:** Swift's default shape — `declined(code: 51, reason: "insufficient_funds")`, `Failure(field: 1)` — built by a bounded walk: 3 levels deep, 50 values per level, `Optional`s unwrapped. A class instance or Foundation collection inside it prints as `<TypeName>`, never as its contents.

Limits:

- Every string value — the message, the error fields and your attribute strings — is cut to **500 characters and 2 KB**, on a character boundary.
- Attribute keys are cut to **64 characters and 256 bytes**. A key that, once cut, matches one already kept is dropped (the first in sorted order wins).
- At most **50 attributes**, and across all of them at most **200 values and about 8 KB** (keys and values as JSON, nested ones included). Attributes are taken in sorted key order; the first one that does not fit is dropped whole, with every one after it, and the event carries `attributes_truncated: true`. Together these keep one event well under the server's 32 KB per-event limit: the largest event the caps allow measures about 18 KB.
- Nested containers go at most 3 levels deep; a deeper one is sent as `"<array of N>"` / `"<dictionary of N>"`. A nested array keeps its first 50 elements and a nested dictionary its 50 smallest string keys (a key that is not a string is skipped); losing any sets `attributes_truncated`.
- A value JSON cannot carry (`Date`, `URL`, `UUID`, `Float`, `Int64`, a `NaN` or infinite `Double`, …) is sent as text, never as `null`. A class instance or Foundation collection that is not plain JSON is sent as a `<TypeName>` placeholder, never described. A dictionary whose keys are not all typed `String` — such as `[AnyHashable: Any]`, e.g. a `Notification.userInfo` — is sent as text.
- **Rate limit.** The same error — same message, `error_type`, `error_domain` and `error_code`, compared after each is cut to its limit (so two messages that share their first 500 characters count as the same error) — is sent at most once per **60 seconds**; repeats are counted and reported as `suppressed_count` on the next one sent after the window. Across all errors, at most **30 are sent per rolling 60 seconds**; the excess is counted into `dropped_count` on the next one sent. Suppression emits an `error_capture.suppressed` diagnostic, at most once a minute. Both windows run on the device's uptime clock, which counts awake time only — a window that spans the device sleeping lasts longer in wall time — and which changing the date cannot move. The counts are taken when the event is handed to `track()`: if the client is destroyed at that instant, or the event is later evicted from a full queue, its counts go with it.
- Two `private` error types with the **same name in the same module** report the same `error_type` and `error_domain`, and so share a rate-limit signature when the message and code match too. That is the price of a type name that stays the same from launch to launch; their `error_description` still tells them apart.
- It never throws and never blocks beyond `track()`; it is safe from any thread. A `captureError` call made from inside your `onEvent` callback while another `captureError` is running on that thread is dropped with an `error_capture.reentrant_dropped` diagnostic instead of recursing.

To chart your app's handled errors, filter `$error` by `origin = app` (or `type = handled`). The SDK's own internal failures are also `$error` events, with `origin = sdk` and `type = sdk_internal`. Handled errors do not affect release health (error rate, health score, alerts); they are reported separately as `handled_errors` on `GET /v1/releases/:id/health` (and the MCP `release_health` tool).

### Network request failures

Call `recordRequest(method:url:status:durationMs:responseBytes:error:)` after each request your app makes to its own backend. It records only **failures** — a status of 400 or above, or `status: nil` when no response arrived at all (pass the reason as `error`); a status of `0` or below is treated the same as `nil`. A successful call returns at once and sends nothing, so it is cheap to call for every request. It is **opt-in**: nothing is recorded until you list your API hosts in `SheepitConfig.requestTelemetryHosts`.

```swift
var config = SheepitConfig(apiKey: "lp_pub_...")
config.requestTelemetryHosts = ["api.example.com", "*.cdn.example.com"]
let sheepit = SheepitClient.create(config: config)

guard let url = request.url else { throw URLError(.badURL) }
let method = request.httpMethod ?? "GET"
let start = Date()
do {
  let (data, response) = try await URLSession.shared.data(for: request)
  sheepit.recordRequest(
    method: method,
    url: url,
    status: (response as? HTTPURLResponse)?.statusCode,
    durationMs: Date().timeIntervalSince(start) * 1000,
    responseBytes: data.count
  )
} catch {
  sheepit.recordRequest(method: method, url: url, status: nil,
                        durationMs: Date().timeIntervalSince(start) * 1000, error: error)
  throw error
}
```

It sends a `$http_error` event — the same event the web SDK's `autoCaptureHttpErrors` sends — through the same path as `track()`, so it carries the same session, device, user, app version and experiment assignments as every other event. It also adds an `http` breadcrumb (`"GET api.example.com/v1/feed 503"`), so a crash later in the session shows it.

| Property           | Value                                                                                                                                                                                                             |
| ------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `url`              | Scheme, host, port (only when not the scheme's default) and path, e.g. `https://api.example.com/v1/orders/:id` — **no query**. For a non-http(s) scheme (ws, wss, file, custom) it is just `scheme:`, e.g. `wss:` |
| `host`             | The lowercased host, as Foundation decodes it (an IDN's `xn--` form arrives as Unicode — see Allowlist)                                                                                                           |
| `path`             | The URL path, percent-encoded, with id-like segments masked as `:id`; `/` when empty; just `scheme:` (e.g. `wss:`) for a non-http(s) scheme                                                                       |
| `method`           | Uppercased, cut to 32 characters; an empty method is sent as `GET`                                                                                                                                                |
| `status`           | The HTTP status, or `0` when no response arrived (as on the web) — also when you passed `0` or a negative value                                                                                                   |
| `latency_ms`       | `durationMs` rounded to a whole number; a negative, `NaN` or infinite value is sent as `0`                                                                                                                        |
| `kind`             | `"http_error"` for a status, `"network_failure"` when no response arrived (the web SDK's values)                                                                                                                  |
| `origin`           | `"app"`                                                                                                                                                                                                           |
| `response_bytes`   | Only when you passed it and it is not negative (`URLResponse.expectedContentLength` is `-1` when unknown)                                                                                                         |
| `error_name`       | With `error:` only. The module-qualified type, as `error_type` in `captureError` — `URLError` and other Foundation errors report `NSError`                                                                        |
| `error_message`    | With `error:` only. A fixed text, `"Network request failed"` or `"HTTP request failed"`; never the error's own text. `error_name`, `error_domain`, `error_code` and `status` say what failed                      |
| `error_domain`     | With `error:` only. `(error as NSError).domain`                                                                                                                                                                   |
| `error_code`       | With `error:` only. `(error as NSError).code`                                                                                                                                                                     |
| `aborted`          | Network failures with an `error:` only. `true` when it is `URLError.cancelled`                                                                                                                                    |
| `suppressed_count` | Only when non-zero: repeats of this same failure that were suppressed before this one                                                                                                                             |
| `dropped_count`    | Only when non-zero: failures of any kind dropped by the global rate limit before this one                                                                                                                         |

**Privacy.** The SDK never sends the query string, the fragment, userinfo (`user:password@`), headers or bodies. A path is scrubbed by the cross-SDK rule whose source is `packages/conformance/privacy` (reference implementation: `packages/sdk-server/src/request-name.ts`): matrix parameters after `;` are dropped, and a segment (or comma-separated part) that is all digits, a UUID, 16+ hex characters, a 20+ character token containing a digit, or that contains `=` or `@` is sent as `:id`, also when percent-encoded once or twice. A path over 256 UTF-16 units is sent as `/:id`. That is a heuristic aimed at accidental capture, not at text built to evade it: any other segment is sent as is, so **keep tokens and personal data out of your paths** (`/reset/<token>`); do not record those requests, or call `recordRequest` with a URL you have already rewritten (`/reset/:token`). **The SDK sends error text as your code produced it.** `captureError`'s `error_description` is the error's own text, bounded and never rewritten, so redact it in your error type, or pass a sanitized error. `recordRequest` does not read the error's text at all: its `error_message` is fixed. Unlike the web SDK, there is no `request_id`, `response_headers` or `cookie_names`: those come from headers.

**Allowlist.** Each entry in `requestTelemetryHosts` is a bare host name, matched exactly and case-insensitively: `api.example.com` does not cover `v2.api.example.com`. `*.example.com` covers every subdomain of `example.com`, but not `example.com` itself — list that separately. A wildcard over a single label (`*.com`, and also `*.localhost` or `*.test` for local development) is refused — list the exact host instead (`api.localhost`); there is no public-suffix list, so a broad entry such as `*.co.uk` is still accepted — don't write one. An entry with a scheme, port or path (`https://api.example.com`, `api.example.com:8443`) matches nothing, nor does one that is only valid before percent-decoding (`exa%2Fmple.com`), has a leading dot or an empty label (`.example.com`, `example..com`), carries a control character, or still carries a `%` after percent-decoding (`exa%2541mple.com`); all unusable entries are reported together, once, as a `request_telemetry.invalid_host` diagnostic. The list is read when the client is created.

International domain names: hosts are compared as Foundation's `URLComponents` returns them, and the SDK passes each entry through the same API, so the two are canonicalized alike on the same OS. Measured on macOS 27, an `xn--` (punycode) host is decoded — `https://xn--bcher-kva.example/` is recorded with `host` `bücher.example` — and an entry written in either form (`xn--bcher-kva.example` or `bücher.example`) matches it. The `xn--` form of an entry is the safer choice; other OS releases were not measured.

**The SDK's own API is never recorded**, even if you list its host: any URL on `apiUrl`'s host at or under `apiUrl`'s path, whatever its scheme or port — so a network interceptor that also sees the SDK's own uploads cannot feed them back. 🔴 **When `apiUrl` has no path, that is every request to its host.** A self-hosted install serving the SDK from your app's own origin (`apiUrl: "https://app.example.com"`) therefore records nothing on `app.example.com`, and the client says so once with a `request_telemetry.api_host_excluded` diagnostic. The remedy is to serve the SDK under a path prefix — `apiUrl: "https://app.example.com/_sheepit"` — so only that prefix is excluded. A proxy that rewrites the SDK's requests to a different host defeats the exclusion; that loop is still bounded by the rate limit below.

Limits:

- The same failure — same method, host, path (as you passed it, before masking) and status (or `network_failure`), compared after each is cut to its limit — is sent at most once per **60 seconds**; repeats are counted as `suppressed_count` on the next one sent after the window. Different query strings are the same failure. Across all requests, at most **30 are sent per rolling 60 seconds**; the excess is counted into `dropped_count`. Suppression emits a `request_telemetry.suppressed` diagnostic, at most once a minute. The windows run on the same uptime clock as `captureError`'s, but the limits are **separate**: a burst of failing requests cannot use up `captureError`'s 30, nor the reverse.
- Every string is cut to **500 characters and 2 KB** (the method to 32 characters).
- No sampling: every failure that passes the allowlist goes to the rate limit.
- **Volumes are not comparable with the web.** The web SDK keeps a single last-failure slot: it drops a failure only when it immediately repeats the previous one (same method, URL — query included — and status) within **1 second**, so alternating failures are never deduplicated; this SDK suppresses the same method + host + path + status for **60 seconds** and caps at 30 per 60 seconds. Compare rates within a platform, not across.
- It never throws and never blocks beyond `track()`; it is safe from any thread. A `recordRequest` call made from inside your `onEvent` callback while another `recordRequest` is running on that thread is dropped with a `request_telemetry.reentrant_dropped` diagnostic instead of recursing. A no-op once the client is destroyed.

To chart them, filter `$http_error` by `origin = app` (the web SDK's rows carry no `origin`), and break down by `path` or `status`. The built-in "HTTP errors by status" widgets already include them.

### In-app feedback

`submitFeedback` sends what your app's user wrote, with up to 3 screenshots, to the dashboard's Feedback inbox. It is `async` and returns what happened:

<!-- typecheck: compiled by scripts/typecheck-ios.sh -->

```swift
import SheepitKit

func sendBugReport(sheepit: SheepitClient, pngData: Data) async {
  let screenshots = SheepitFeedbackScreenshot(data: pngData).map { [$0] } ?? []
  let result = await sheepit.submitFeedback(
    message: "The export button does nothing",
    type: .bug,                      // .bug, .feature or .general (the default)
    email: "user@example.com",       // only if your user gave it to you
    attributes: ["plan": "pro", "seats": 3, "beta": true],
    screenshots: screenshots
  )
  switch result {
  case .sent(let id): print("stored as", id)
  case .queued: print("saved on the device; the SDK retries it")
  case .rejected(let reason): print("not sent:", reason)
  }
}
```

**The SDK never captures the screen.** Pass an image your app made: encoded PNG or JPEG bytes (`SheepitFeedbackScreenshot(data:)`, checked by their first bytes), or a `UIImage` / `NSImage` (`SheepitFeedbackScreenshot(image:)`), which the SDK flattens onto white and encodes as a JPEG of at most 1 MiB, stepping quality down and then size (at most 4096 px on its longest side). The image initializers are synchronous; for a large image, call them off the main thread.

**What is attached automatically:** the device id, session id and identified user (`identify(userId:)`), app version and build, platform, OS version, device model, locale, the last screen named with `screen(_:)` / `setScreen(_:)`, and the SDK name and version. Nothing else: `email` is only what you pass.

**Checked on the device, before any request** — a failure returns `.rejected` and nothing is sent or saved: `message` 1–5000 characters after trimming (`.emptyMessage`, `.messageTooLong`), with no U+0000 (`.invalidMessage`: the server cannot store it); `email` a valid address of at most 256 characters (`.invalidEmail`); at most 20 `attributes` (`.tooManyAttributes`), keys of 1–64 `A-Z a-z 0-9 _ . -` other than the reserved tenancy keys, strings up to 256 characters without U+0000, finite numbers (`.invalidAttribute(key:)`); at most 3 screenshots (`.tooManyScreenshots`), each at most 1 MiB and 16384 px a side (`.screenshotTooLarge(index:)`, `.invalidScreenshot(index:)`); the encoded text payload at most 16 KiB (`.payloadTooLarge`).

**Delivery.** One request at a time: a call made while another request (or a retry) is out waits for it. Offline, a timeout, 408, 429 or a 5xx saves the feedback on the device and returns `.queued`; it is retried after the server's `Retry-After` (1 second to 1 hour), or with backoff from 5 seconds doubling to 5 minutes; the wait is saved, so a relaunch inside it waits too. Any other 4xx is final: `.rejected(.server(statusCode:code:))`, with the API's error code (`VALIDATION_ERROR`, `KEY_TYPE_NOT_ALLOWED`, …). The queue keeps at most 10 items (the oldest is dropped first) for at most 7 days, in Application Support, excluded from backup, with `completeUntilFirstUserAuthentication` file protection on iOS, tvOS, watchOS and visionOS, separately for each `apiUrl`, environment and key. **`reset()` deletes it under every key**, since it holds the logged-out user's words; `destroy()` keeps it for the next client. Items saved under a key, environment or `apiUrl` the app no longer uses are deleted at a later start once all of them are over 7 days old. A destroyed or rejected client returns `.rejected(.clientUnavailable)`. The server allows 5 submissions per device per hour, 20 per IP and 50 per environment; past those, feedback waits in the queue. Every outcome emits a `transport.feedback_upload` diagnostic whose `data["outcome"]` is `sent`, `sent_from_queue`, `queued`, `rejected`, `not_queued`, `retained_for_retry`, `dropped_rejected`, `dropped_expired`, `dropped_queue_full`, `dropped_unreadable` or `invalid` (with `data["reason"]` naming the rule, never the attribute key).

The package's privacy manifest declares the message (`OtherUserContent`), the email address and the screenshots (`PhotosorVideos`) as collected for app functionality, linked to the user, not used for tracking.

A feedback sheet in SwiftUI. Render the screenshot before you present the sheet, so it shows the screen the user was on:

<!-- typecheck: compiled by scripts/typecheck-ios.sh -->

```swift
import SheepitKit
import SwiftUI
import UIKit

struct FeedbackSheet: View {
  let sheepit: SheepitClient?
  /// Rendered by your app before presenting, e.g. with `UIGraphicsImageRenderer`.
  let screenshot: UIImage?

  @Environment(\.dismiss) private var dismiss
  @State private var message = ""
  @State private var type = SheepitFeedbackType.bug
  @State private var attachScreenshot = true
  @State private var sending = false
  @State private var failure: String?

  var body: some View {
    NavigationStack {
      Form {
        Picker("Type", selection: $type) {
          Text("Bug").tag(SheepitFeedbackType.bug)
          Text("Idea").tag(SheepitFeedbackType.feature)
          Text("Other").tag(SheepitFeedbackType.general)
        }
        TextField("What happened?", text: $message, axis: .vertical)
          .lineLimit(4...10)
        if screenshot != nil {
          Toggle("Attach a screenshot", isOn: $attachScreenshot)
        }
        if let failure {
          Text(failure).foregroundStyle(.red)
        }
      }
      .navigationTitle("Send feedback")
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Cancel") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Send") { Task { await send() } }
            .disabled(sending || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
      }
    }
  }

  private func send() async {
    guard let sheepit else { return }
    sending = true
    defer { sending = false }
    let image = attachScreenshot ? screenshot : nil
    let screenshots = image.flatMap { SheepitFeedbackScreenshot(image: $0) }.map { [$0] } ?? []
    switch await sheepit.submitFeedback(message: message, type: type, screenshots: screenshots) {
    case .sent, .queued:
      dismiss()
    case .rejected(let reason):
      failure = "Could not send your feedback (\(reason))."
    }
  }
}
```

### Install and update

`$app_install` fires exactly once, on a genuinely fresh install — never again, and never on an existing install merely upgrading to a version of this SDK that ships the feature. `$app_update` fires whenever the app's version changes since the last launch, carrying `previous_version` / `current_version`. Both are driven by one storage key, so an app that has been installed for months does not report a fake install the day it upgrades.

Nothing to configure, and nothing to call.

## FAQ

**Which key type should I use?** A publishable key (`lp_pub_*`, or `si_pub_*` once the server mints that prefix) — it is the only type this SDK accepts. From 0.10.0 the key must have the exact minted shape: `{vendor}_pub_{3 lowercase letters or digits}_{64 lowercase hex}`, where the vendor prefix is checked for shape only, so a renamed prefix keeps working. Secret keys (`lp_sec_*`) grant full project write access and must never ship in an app binary, where anyone can extract them from the IPA; developer keys (`lp_dev_*`) are read-only for schemas and definitions and cannot post events. Both are refused.

**Nothing is happening — no events, and every flag returns my default.** Most often the API key was refused. The SDK does not crash your app over a bad key; it returns an inert client and tells you three ways:

```swift
let sheepit = SheepitClient.create(config: .init(apiKey: key))
if let reason = sheepit.status().rejectionReason {
    assertionFailure("[Sheepit] \(reason)")   // debug builds only
}
```

An error is also logged to `os_log`, and a `lifecycle.api_key_rejected` diagnostic is emitted — subscribe with `SheepitConfig.onDiagnostic` or read `getRecentDiagnostics()`. If the key is fine, check that the device has network and that events are being flushed (`status().queueDepth`). Three config diagnostics also explain defaults: `config.unresolved_body_refused` means the server could not resolve this device (`outcome` `unknown_device` until it registers, `lookup_error` on a server-side failure), so the answer was refused or kept in memory only; `config.resolution_header_absent` means config responses carry no `X-Sheepit-Device-Resolution` header (an older server, or a proxy that strips it); `config.device_replaced_unknown` means a device the server had resolved before is now unknown to it (its row was erased or purged), so the SDK replaced it with a fresh device id (`reason` `resolved_then_unknown`, or `joined` when an identify was already replacing it) or kept it because one was already replaced since launch or the last `reset()` (`capped`, with the server's defaults applied). So `status().deviceId` can change mid-session without a logout when the server has forgotten the device.

**Which `apiUrl` values are accepted?** An absolute `http` or `https` URL with a host: `localhost`, IP literals, Compose-style names (`sheepit_api:3000`) and a path prefix (`https://app.example.com/_sheepit`) are fine. From 0.10.0 credentials (`user:pass@`), a query string, a fragment or an out-of-range port make the client inert with a `rejectionReason`; it never falls back to the default host. The rules are the same in every Sheepit SDK: [`Docs/Technical/SDK_DEVICE_REGISTRATION_CONTRACT.md`](../../Docs/Technical/SDK_DEVICE_REGISTRATION_CONTRACT.md) § 4.

**How does device registration retry?** The device id is minted on the device at first launch and used at once; registration proposes it, and the server keeps it. A failed registration is retried until it has failed 6 times in a row in one launch, with jittered backoff (the first after 1–2 s; up to 60 s for network errors and 5xx, up to 1 hour for 402/422/429; a longer `Retry-After` always wins, up to 1 hour; 24 hours after our API's own 400/401/403, while a bare 401/403 from a proxy or WAF is retried like a network error). The wait is saved, so a relaunch inside it sends nothing, and it grows from launch to launch until a registration succeeds. `retryAttempts` does not apply to registration. Each failure emits an `identity.device_registration_*` diagnostic with an `outcome`. The device registers again after an app update so its row carries the current app version. Each `apiUrl`, environment and key keeps its own device id; an install upgraded from 0.9.x keeps its id in the first one it launches. Contract: [`Docs/Technical/SDK_DEVICE_REGISTRATION_CONTRACT.md`](../../Docs/Technical/SDK_DEVICE_REGISTRATION_CONTRACT.md).

**I called `identify()` but flags still come back at their defaults, or the user looks anonymous.** `status().userId` is only the app's own label. What flags are evaluated for is `status().identity?.serverUser`: `.user(id)` once the server bound the user, `.unknown` while the SDK cannot say (a POST in flight or failed), `.anonymous` for a row known to hold nobody. `identity?.lastIdentifyRejection` names a user the server refused and its HTTP status, and `identity?.deviceRegistered` says whether this key and environment registered the current device. Each key, environment and `apiUrl` keeps its own registration, so a Debug and a release build on different keys do not share it.

**How do I get type-safe flags?** `sheepit codegen` from [@sheepit-ai/cli](https://www.npmjs.com/package/@sheepit-ai/cli) generates a Swift `Flag` enum (`String`, `CaseIterable`) when `codegen.outputs.swift` is set in `sheepit.config.json`. Reference flags by `Flag.<name>.rawValue`.

**How does experiment bucketing work?** The API assigns the variant; the SDK only caches the result. There is no on-device bucketing.

**Is the SDK concurrency-safe?** Yes, within one process. `SheepitClient` is `Sendable` and its internals are actor-isolated, so its public methods are safe to call from any thread. That guarantee does not extend across process boundaries: `create()`/`initialize()` persist device and session identity under a fixed `UserDefaults` suite that is not an App Group id, so **do not link SheepitKit into an app extension alongside a host app**, and do not run two independent processes against the same install — each process would compute its own fresh device id and independently report its own `$app_install` and `$session_start(is_first_session: true)`, double-counting a single real install.

## Links

- [`@sheepit-ai/sdk-js`](https://www.npmjs.com/package/@sheepit-ai/sdk-js) · [`@sheepit-ai/react`](https://www.npmjs.com/package/@sheepit-ai/react) · [`@sheepit-ai/server`](https://www.npmjs.com/package/@sheepit-ai/server) · [`@sheepit-ai/cli`](https://www.npmjs.com/package/@sheepit-ai/cli)
- Android and .NET SDKs: coming soon.
- [sheepit.ai](https://www.sheepit.ai)

## License

MIT. Copyright (c) 2026 GoaTech AI LLC. See [LICENSE](./LICENSE).
