// Hand-maintained. scripts/generate-swift-models.ts writes this file, but does
// NOT derive it — that script never reads api-contracts.ts (its only import is
// SDK_ENDPOINTS). Re-running it will never pick up an API contract change.
// To change these structs, edit SDK_TYPES in that script, then re-run it.

import Foundation

// MARK: - Device Management

/// POST /v1/devices/register — request body
struct DeviceRegisterRequest: Encodable, Sendable {
    let deviceId: String?
    let anonymousId: String
    let platform: String?
    let deviceModel: String?
    let osName: String?
    let osVersion: String?
    let appVersion: String?
    let buildNumber: String?
    let locale: String?
    let country: String?
    let timezone: String?

    enum CodingKeys: String, CodingKey {
        case platform, locale, country, timezone
        case deviceId = "device_id"
        case anonymousId = "anonymous_id"
        case deviceModel = "device_model"
        case osName = "os_name"
        case osVersion = "os_version"
        case appVersion = "app_version"
        case buildNumber = "build_number"
    }
}

/// POST /v1/devices/register — response
struct DeviceRegisterResponse: Decodable, Sendable {
    let deviceId: String
    let anonymousId: String
    let flagAssignments: [String: AnyCodable]
    let experimentAssignments: [String: AnyCodable]
    let config: DeviceConfig

    enum CodingKeys: String, CodingKey {
        case config
        case deviceId = "device_id"
        case anonymousId = "anonymous_id"
        case flagAssignments = "flag_assignments"
        case experimentAssignments = "experiment_assignments"
    }
}

struct DeviceConfig: Decodable, Sendable {
    let flushIntervalMs: Int
    let flushSize: Int

    enum CodingKeys: String, CodingKey {
        case flushIntervalMs = "flush_interval_ms"
        case flushSize = "flush_size"
    }
}

/// POST /v1/devices/:deviceId/identify — request body
struct DeviceIdentifyRequest: Encodable, Sendable {
    let userId: String
    let attributes: [String: AnyCodable]?

    enum CodingKeys: String, CodingKey {
        case attributes
        case userId = "user_id"
    }
}

/// POST /v1/devices/:deviceId/identify — response
struct DeviceIdentifyResponse: Decodable, Sendable {
    let deviceId: String
    let userId: String
    let anonymousId: String
    let mergeId: String?
    let mergeStatus: String?
    let flagAssignments: [String: AnyCodable]
    let experimentAssignments: [String: AnyCodable]
    /// Optional: servers that predate it omit the key (treat nil as true).
    let configCacheInvalidated: Bool?

    enum CodingKeys: String, CodingKey {
        case deviceId = "device_id"
        case userId = "user_id"
        case anonymousId = "anonymous_id"
        case mergeId = "merge_id"
        case mergeStatus = "merge_status"
        case flagAssignments = "flag_assignments"
        case experimentAssignments = "experiment_assignments"
        case configCacheInvalidated = "config_cache_invalidated"
    }
}

// MARK: - SDK Config

/// GET /v1/config — response
struct SDKConfigResponse: Decodable, Sendable {
    let configVersion: String
    let rawAssignmentToken: AnyCodable?
    var assignmentToken: String? { rawAssignmentToken?.value as? String }
    let etag: String?
    let flags: [String: AnyCodable]
    let experiments: [String: SDKExperimentAssignment]

    enum CodingKeys: String, CodingKey {
        case etag, flags, experiments
        case configVersion = "config_version"
        case rawAssignmentToken = "assignment_token"
    }
}

struct SDKExperimentAssignment: Decodable, Sendable, Equatable {
    let variantKey: String
    let payload: [String: AnyCodable]

    // Attribution metadata (PILOT_CORRECTNESS_DESIGN.md section 2.3). Snapshotted
    // onto events emitted while this assignment is active, so a readout attributes
    // an outcome to the arm that produced it rather than to current state.
    //
    // OPTIONAL on purpose, and they must stay that way. ConfigSync caches the RAW
    // response bytes under StorageKeys.sdkConfig, so the first launch after an app
    // update decodes a body written by the PREVIOUS contract version. Non-optional
    // here would throw on that decode and drop the cached config wholesale - flags
    // would fall back to caller defaults until a network fetch succeeded, which is
    // exactly the offline case the cache exists for.
    //
    // Absent means "delivered before the server vended these": unattributed, which
    // is not the same as control.
    let experimentId: String?
    /// WHICH unit was randomized - "user" or "device" - never the unit itself.
    /// The value is the customer's own end-user identifier and this endpoint is
    /// opened by a publishable key, so it is resolved server-side at ingest.
    let subjectKind: String?
    let bucketingVersion: Int?
    /// Canonical decimal string - the config_version that delivered this assignment.
    let assignmentRevision: String?

    enum CodingKeys: String, CodingKey {
        case payload
        case variantKey = "variant_key"
        case experimentId = "experiment_id"
        case subjectKind = "subject_kind"
        case bucketingVersion = "bucketing_version"
        case assignmentRevision = "assignment_revision"
    }
}

// MARK: - Event Ingestion

/// POST /v1/ingest — request body
struct IngestRequest: Encodable, Sendable {
    let batch: [IngestEvent]
    let context: IngestContext?
    let sentAt: String

    enum CodingKeys: String, CodingKey {
        case batch, context
        case sentAt = "sent_at"
    }
}

struct IngestEvent: Encodable, Sendable {
    let type: String // "track"
    let event: String
    let properties: [String: AnyCodable]?
    let timestamp: String?
    // Minted once at track time and persisted with the event, so a resend of an
    // ambiguous request (timeout, lost response, restored offline queue) carries the
    // SAME id and the server stores one row (PILOT_CORRECTNESS_DESIGN.md section 2.2).
    // The server rejects an event_id without a timestamp: the retry identity is
    // (project, environment, event_id, timestamp).
    let eventId: String?
    // The COMPLETE context for this event, built only from its own track-time snapshot.
    // Server-side it REPLACES the batch context rather than merging into it, so a batch
    // mixing users, devices or sessions keeps each event's own identity.
    let context: IngestContext?

    enum CodingKeys: String, CodingKey {
        case type, event, properties, timestamp, context
        case eventId = "event_id"
    }
}

struct IngestContext: Encodable, Sendable {
    var assignmentToken: String? = nil
    var assignmentStatus: String? = nil
    let app: IngestApp?
    // Which SDK sent this batch — matches ingestContextSchema's top-level `sdk` group
    // (packages/shared/src/schemas/platform.ts). Purely descriptive (dashboard
    // filtering / support triage).
    let sdk: IngestSDK?
    let user: IngestUser?
    let device: IngestDevice?
    let session: IngestSession?
    let flags: [String: AnyCodable]?
    // Experiment key -> variant key (persisted server-side as active_experiments). The
    // SDK writes only strings here, and leaves out identity_changed entries: the legacy
    // readout cannot see a status and would credit the new user to the old user's arm.
    let experiments: [String: AnyCodable]?
    // Assignment metadata for the same keys (ingest correctness design, section 2.3).
    // Complete entries only. Where a key is also in `experiments`, the variant keys must
    // match: the server rejects the event when they disagree.
    let experimentAssignments: [String: IngestExperimentAssignment]?
    let account: IngestAccount?
    let revenue: IngestRevenue?
    let releaseId: String?

    enum CodingKeys: String, CodingKey {
        case app, sdk, user, device, session, flags, experiments, account, revenue
        case assignmentToken = "assignment_token"
        case assignmentStatus = "assignment_status"
        case experimentAssignments = "experiment_assignments"
        case releaseId = "release_id"
    }
}

struct IngestExperimentAssignment: Encodable, Sendable {
    let experimentId: String
    let variantKey: String
    // "user" or "device". Never the subject VALUE: the server resolves u:/d: from this
    // event's own context.user.id / context.device.id, and records a missing identity
    // itself rather than falling back to the other kind.
    let subjectKind: String
    // nil, or "identity_changed" - the only value a client may send; any other rejects
    // the whole event. Omitted from the JSON when nil.
    let subjectStatus: String?
    let bucketingVersion: Int
    let assignmentRevision: String

    enum CodingKeys: String, CodingKey {
        case experimentId = "experiment_id"
        case variantKey = "variant_key"
        case subjectKind = "subject_kind"
        case subjectStatus = "subject_status"
        case bucketingVersion = "bucketing_version"
        case assignmentRevision = "assignment_revision"
    }
}

struct IngestApp: Encodable, Sendable {
    let version: String?
    let build: String?
    let namespace: String?
    // Bounded string, matching ingestContextSchema.app.build_channel (max 32) — not a
    // Swift enum, since a schema mismatch on a future value would 400 the whole batch.
    // Canonical set (informational): "appstore" | "testflight" | "simulator" | "debug".
    let buildChannel: String?

    enum CodingKeys: String, CodingKey {
        case version, build, namespace
        case buildChannel = "build_channel"
    }
}

struct IngestSDK: Encodable, Sendable {
    let name: String?
    let version: String?
}

struct IngestUser: Encodable, Sendable {
    let id: String?
    let anonymousId: String?

    enum CodingKeys: String, CodingKey {
        case id
        case anonymousId = "anonymous_id"
    }
}

struct IngestDevice: Encodable, Sendable {
    let id: String?
    let platform: String?
    let model: String?
    let osVersion: String?
    // Bounded string, matching ingestContextSchema.device.os_name (max 128).
    let osName: String?
    // IANA identifier (e.g. "America/Argentina/Buenos_Aires"), matching
    // ingestContextSchema.device.timezone (max 64).
    let timezone: String?
    let locale: String?
    let country: String?
    // Bounded string, matching ingestContextSchema.device.type (max 32) — not a Swift
    // enum, for the same batch-wide-rejection reason as IngestApp.buildChannel.
    // Canonical set (informational): "phone" | "tablet" | "desktop" | "tv" | "watch".
    let type: String?

    enum CodingKeys: String, CodingKey {
        case id, platform, model, locale, country, type
        case osVersion = "os_version"
        case osName = "os_name"
        case timezone
    }
}

struct IngestSession: Encodable, Sendable {
    let id: String?
}

struct IngestAccount: Encodable, Sendable {
    let id: String?
    let plan: String?
    let segment: String?
}

struct IngestRevenue: Encodable, Sendable {
    let amount: Double?
    let currency: String?
}

/// POST /v1/ingest — response (202)
struct IngestResponse: Decodable, Sendable {
    let accepted: Int
    let rejected: [IngestRejection]?
    let validationWarnings: [IngestWarning]?

    enum CodingKeys: String, CodingKey {
        case accepted, rejected
        case validationWarnings = "validation_warnings"
    }
}

struct IngestRejection: Decodable, Sendable {
    let index: Int
    let event: String
    let reason: String
    // Echoed only when the client sent a valid UUID for this event. Optional: an API that
    // predates #995 never sends it, so `index` is the authoritative match.
    let eventId: String?

    enum CodingKeys: String, CodingKey {
        case index, event, reason
        case eventId = "event_id"
    }
}

struct IngestWarning: Decodable, Sendable {
    let index: Int
    let event: String
    let field: String
    let message: String
}

// MARK: - Flag Evaluation (server-side)

/// POST /v1/flags/evaluate — request body
struct EvaluateFlagsRequest: Encodable, Sendable {
    let flagKeys: [String]
    let context: [String: AnyCodable]

    enum CodingKeys: String, CodingKey {
        case context
        case flagKeys = "flag_keys"
    }
}

/// POST /v1/flags/evaluate — response
struct FlagEvaluationResult: Decodable, Sendable {
    let value: AnyCodable
    let reason: String
    let ruleId: String?

    enum CodingKeys: String, CodingKey {
        case value, reason
        case ruleId = "rule_id"
    }
}

// MARK: - Client-Side Config Types

/// Flag config for client-side evaluation (from GET /v1/config full mode)
struct FlagConfig: Codable, Sendable {
    let key: String
    let enabled: Bool
    let defaultValue: AnyCodable
    let flagType: String
    let rules: [FlagRule]

    enum CodingKeys: String, CodingKey {
        case key, enabled, rules
        case defaultValue = "default_value"
        case flagType = "flag_type"
    }
}

struct FlagRule: Codable, Sendable {
    let conditions: [FlagCondition]
    let value: AnyCodable
    let percentage: Int
    let enabled: Bool
}

struct FlagCondition: Codable, Sendable {
    let field: String
    let op: String // eq, neq, in, not_in, gt, gte, lt, lte, contains, exists
    let values: [AnyCodable]
}

/// Experiment config for client-side bucketing
struct ExperimentConfig: Codable, Sendable {
    let key: String
    let name: String
    let status: String // draft, running, paused, completed, archived
    let trafficPct: Int
    let variants: [ExperimentVariant]

    enum CodingKeys: String, CodingKey {
        case key, name, status, variants
        case trafficPct = "traffic_pct"
    }
}

struct ExperimentVariant: Codable, Sendable {
    let key: String
    let name: String
    let weight: Int
    let isControl: Bool
    let payload: [String: AnyCodable]?

    enum CodingKeys: String, CodingKey {
        case key, name, weight, payload
        case isControl = "is_control"
    }
}

/// Full SDK config (for client-side evaluation mode)
struct SDKFullConfig: Codable, Sendable {
    let flags: [String: FlagConfig]
    let experiments: [String: ExperimentConfig]
    let serverTime: String

    enum CodingKeys: String, CodingKey {
        case flags, experiments
        case serverTime = "server_time"
    }
}

/// Public result of experiment assignment
public struct ExperimentResult: Sendable {
    public let variant: String
    public let payload: [String: AnyCodable]?
}

// MARK: - Shared Wrappers

struct ApiDataResponse<T: Decodable & Sendable>: Decodable, Sendable {
    let data: T
}

struct ApiErrorResponse: Decodable, Sendable {
    let error: ApiErrorDetail
}

struct ApiErrorDetail: Decodable, Sendable {
    let code: String
    let message: String
}

// MARK: - Ingest capability negotiation (GET /v1/ingest/capabilities)

struct RuntimeCapabilitiesResponse: Decodable, Sendable {
    // Older APIs omit this additive capability; absence must decode as nil.
    let ingestBodyKey: Bool?
    let runtimeAttributionVersion: Int
    let maxRuntimeContextBytes: Int
    let perEventAnalyticsContext: Bool
    let perMetricPerformanceContext: Bool
    let runtimeReleaseMembership: Bool
    let runtimeCaptureDeclaration: Bool?
    let ingestValidateOnly: Bool?
    enum CodingKeys: String, CodingKey {
        case ingestBodyKey = "ingest_body_key"
        case runtimeAttributionVersion = "runtime_attribution_version"
        case maxRuntimeContextBytes = "max_runtime_context_bytes"
        case perEventAnalyticsContext = "per_event_analytics_context"
        case perMetricPerformanceContext = "per_metric_performance_context"
        case runtimeReleaseMembership = "runtime_release_membership"
        case runtimeCaptureDeclaration = "runtime_capture_declaration"
        case ingestValidateOnly = "ingest_validate_only"
    }
}
