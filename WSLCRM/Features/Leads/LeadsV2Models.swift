import Foundation

// Leads v2 (OpsAPI leads plan phases 1-3): the health bar, every message from a lead's person, the front door's
// settings and report, and the stage engine's suggestions. Field names follow OpsAPI's routes
// (`lapis/routes/crm-leads.lua`) and the dashboard's `services/leads.service.ts`.

// MARK: - Health (phase 1: GET /api/v2/crm/leads/health)

enum LeadHealthStatus: String, Sendable, Hashable {
    case ok, warn, bad

    var tone: Tone {
        switch self {
        case .ok: .success
        case .warn: .warning
        case .bad: .danger
        }
    }

    var systemImage: String {
        switch self {
        case .ok: "checkmark.circle.fill"
        case .warn: "exclamationmark.triangle.fill"
        case .bad: "xmark.octagon.fill"
        }
    }
}

struct LeadHealthCheck: Decodable, Sendable, Identifiable, Hashable {
    var id: String { key }
    var key: String
    var status: LeadHealthStatus
    var title: String
    var detail: String?
    /// Where to fix it, as the web's path (`/dashboard/namespace/ai`); the app maps it to a native screen.
    var fixLabel: String?
    var fixHref: String?

    enum CodingKeys: String, CodingKey { case key, status, title, detail, fix }
    struct Fix: Decodable, Sendable { var label: String?; var href: String? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.text(.key) ?? UUID().uuidString
        status = LeadHealthStatus(rawValue: c.text(.status) ?? "ok") ?? .ok
        title = c.text(.title) ?? ""
        detail = c.text(.detail)
        let fix = try? c.decodeIfPresent(Fix.self, forKey: .fix)
        fixLabel = fix?.label
        fixHref = fix?.href
    }

    init(key: String, status: LeadHealthStatus, title: String, detail: String? = nil, fixLabel: String? = nil,
         fixHref: String? = nil) {
        self.key = key; self.status = status; self.title = title; self.detail = detail
        self.fixLabel = fixLabel; self.fixHref = fixHref
    }
}

struct LeadHealth: Decodable, Sendable {
    var status: LeadHealthStatus
    var checks: [LeadHealthCheck]

    /// The first check that isn't fine: the one sentence the bar shows.
    var worst: LeadHealthCheck? {
        checks.first { $0.status == .bad } ?? checks.first { $0.status == .warn }
    }

    enum CodingKeys: String, CodingKey { case status, checks }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = LeadHealthStatus(rawValue: c.text(.status) ?? "ok") ?? .ok
        checks = c.decodeLossyArray(LeadHealthCheck.self, forKey: .checks)
    }
}

// MARK: - Messages from the lead's person (phase 2: GET /leads/:uuid/enquiries)

enum LeadTrust: String, Sendable, Hashable {
    case verified, unverified, staff

    var label: String {
        switch self {
        case .verified: "Verified sender"
        case .staff: "Added by staff"
        case .unverified: "Not verified"
        }
    }

    var tone: Tone {
        switch self {
        case .verified: .success
        case .staff: .neutral
        case .unverified: .warning
        }
    }

    var systemImage: String {
        switch self {
        case .verified: "checkmark.seal.fill"
        case .staff: "person.fill"
        case .unverified: "questionmark.circle"
        }
    }
}

struct LeadEnquiry: Decodable, Sendable, Identifiable, Hashable {
    var id: String { uuid }
    var uuid: String
    var channel: String
    var channelLabel: String
    var trust: LeadTrust
    var body: String?
    var receivedAt: Date?
    var leadUuid: String?
    /// False: it's on another of this person's leads (managers only see those).
    var thisLead: Bool

    enum CodingKeys: String, CodingKey { case uuid, channel, channelLabel, trust, body, receivedAt, leadUuid, thisLead }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        channel = c.text(.channel) ?? "unknown"
        channelLabel = c.text(.channelLabel) ?? channel.replacingOccurrences(of: "_", with: " ").capitalized
        trust = LeadTrust(rawValue: c.text(.trust) ?? "unverified") ?? .unverified
        body = c.text(.body)
        receivedAt = c.decodeDate(forKey: .receivedAt)
        leadUuid = c.text(.leadUuid)
        thisLead = c.decodeFlexibleBool(forKey: .thisLead) ?? true
    }
}

// MARK: - Suggestions (phase 3: GET /leads/:uuid/suggestions)

struct LeadSuggestion: Decodable, Sendable, Identifiable, Hashable {
    var id: String { uuid }
    var uuid: String
    var kind: String
    /// "ai" or "rule" (a fact held back because a person moved the lead recently, or automation is paused).
    var source: String
    var to: LeadStage?
    var confidence: Int?
    var reason: String?
    /// The customer's words the AI relied on.
    var quote: String?
    var createdAt: Date?

    var fromAI: Bool { source == "ai" }

    enum CodingKeys: String, CodingKey { case uuid, kind, source, proposal, reason, evidence, createdAt }
    struct Proposal: Decodable, Sendable { var to: String?; var confidence: Int? }
    struct Evidence: Decodable, Sendable { var quote: String? }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        kind = c.text(.kind) ?? ""
        source = c.text(.source) ?? "ai"
        let proposal = try? c.decodeIfPresent(Proposal.self, forKey: .proposal)
        to = proposal?.to.flatMap(LeadStage.init(rawValue:))
        confidence = proposal?.confidence
        reason = c.text(.reason)
        quote = (try? c.decodeIfPresent(Evidence.self, forKey: .evidence))?.quote
        createdAt = c.decodeDate(forKey: .createdAt)
    }

    /// "The AI suggests: move to Qualified, because they confirmed the budget".
    func sentence(stageLabel: String) -> String {
        let head = (fromAI ? "The AI suggests" : "Suggested") + ": move to \(stageLabel)"
        guard let reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty else { return head }
        return head + ", because " + reason.prefix(1).lowercased() + reason.dropFirst()
    }
}

// MARK: - Settings: the front door and stages that move by themselves

/// off = today's matching only; dual = record people and messages beside it and compare; shadow = also decide
/// stage moves without making them; on = one lead per person, stages move by themselves.
enum LeadIntakeEngine: String, Sendable, CaseIterable, Identifiable, Codable {
    case off, dual, shadow, on
    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Off"
        case .dual: "Trial (record and compare)"
        case .shadow: "Shadow (show what would move)"
        case .on: "On"
        }
    }

    var help: String {
        switch self {
        case .off: "Enquiries are matched to leads as they are today."
        case .dual: "Leads are matched as today. Each person and message is also recorded, with a list of where it would have done differently."
        case .shadow: "As the trial, and the stage rules and the AI decide what they would move, without moving anything."
        case .on: "One lead per person, whichever way they get in touch. Facts like a quote sent move the stage; every move says why and can be undone."
        }
    }

    var runsStages: Bool { self == .shadow || self == .on }
}

enum LeadStageAIMode: String, Sendable, CaseIterable, Identifiable, Codable {
    case pilot, copilot, autopilot
    var id: String { rawValue }

    var label: String {
        switch self {
        case .pilot: "Pilot: the AI suggests"
        case .copilot: "CoPilot: moves leads forward when sure"
        case .autopilot: "AutoPilot: also puts quiet leads on Nurture"
        }
    }

    var help: String {
        switch self {
        case .pilot: "The AI shows a suggestion on the lead. Someone taps Accept or No."
        case .copilot: "Only once that kind of move has earned it (50 checked, 98% right, none turned down or undone), and never on words a visitor could have typed."
        case .autopilot: "As CoPilot, and the AI may also move a lead to Nurture."
        }
    }
}

struct LeadIntakeSettings: Codable, Sendable, Equatable {
    var engine: LeadIntakeEngine
    var phoneCountryCode: String

    static let defaults = LeadIntakeSettings(engine: .off, phoneCountryCode: "44")

    init(engine: LeadIntakeEngine, phoneCountryCode: String) {
        self.engine = engine
        self.phoneCountryCode = phoneCountryCode
    }

    enum CodingKeys: String, CodingKey { case engine, phoneCountryCode }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engine = LeadIntakeEngine(rawValue: c.text(.engine) ?? "off") ?? .off
        phoneCountryCode = c.text(.phoneCountryCode) ?? "44"
    }
}

struct LeadStageSettings: Codable, Sendable, Equatable {
    var aiMode: LeadStageAIMode
    var paused: Bool
    var quietDays: Int
    var quietAttempts: Int

    static let defaults = LeadStageSettings(aiMode: .pilot, paused: false, quietDays: 14, quietAttempts: 3)

    init(aiMode: LeadStageAIMode, paused: Bool, quietDays: Int, quietAttempts: Int) {
        self.aiMode = aiMode; self.paused = paused; self.quietDays = quietDays; self.quietAttempts = quietAttempts
    }

    enum CodingKeys: String, CodingKey { case aiMode, paused, quietDays, quietAttempts }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        aiMode = LeadStageAIMode(rawValue: c.text(.aiMode) ?? "pilot") ?? .pilot
        paused = c.decodeFlexibleBool(forKey: .paused) ?? false
        quietDays = c.decodeFlexibleInt(forKey: .quietDays) ?? 14
        quietAttempts = c.decodeFlexibleInt(forKey: .quietAttempts) ?? 3
    }
}

// MARK: - The front door's report (GET /api/v2/crm/leads/intake, lead managers)

struct LeadIntakeReport: Decodable, Sendable {
    var engine: LeadIntakeEngine
    var people: Int
    var enquiries: Int
    var leads: Int
    var backfillLeft: Int
    var differences: [Difference]
    var stages: Stages?

    struct Difference: Decodable, Sendable, Identifiable {
        var id: String { kind }
        var kind: String
        var label: String
        var n: Int
        enum CodingKeys: String, CodingKey { case kind, label, n }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            kind = c.text(.kind) ?? ""
            label = c.text(.label) ?? kind
            n = c.decodeFlexibleInt(forKey: .n) ?? 0
        }
    }

    struct Stages: Decodable, Sendable {
        var counts: [String: Int]
        var recent: [Decision]
        var autoMoves: Int
        var undone: Int
        var stoppedEverywhere: Bool

        struct Decision: Decodable, Sendable, Identifiable {
            var id: String { "\(at ?? "")-\(leadUuid ?? "")-\(outcome)" }
            var outcome: String
            var toStatus: String?
            var reason: String?
            var at: String?
            var leadUuid: String?
            var leadName: String?
            enum CodingKeys: String, CodingKey { case outcome, toStatus, reason, at, leadUuid, leadName }
            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                outcome = c.text(.outcome) ?? ""
                toStatus = c.text(.toStatus)
                reason = c.text(.reason)
                at = c.text(.at)
                leadUuid = c.text(.leadUuid)
                leadName = c.text(.leadName)
            }
        }

        enum CodingKeys: String, CodingKey { case counts, recent, autoMoves, undone, stoppedEverywhere }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // `{}` when empty, or `[]` (lua-cjson's empty table).
            let raw = (try? c.decodeIfPresent([String: JSONValue].self, forKey: .counts)) ?? [:]
            counts = raw.compactMapValues { $0.stringValue.flatMap { Int($0) } }
            recent = c.decodeLossyArray(Decision.self, forKey: .recent)
            autoMoves = c.decodeFlexibleInt(forKey: .autoMoves) ?? 0
            undone = c.decodeFlexibleInt(forKey: .undone) ?? 0
            stoppedEverywhere = c.decodeFlexibleBool(forKey: .stoppedEverywhere) ?? false
        }
    }

    /// The engine's decisions in words: "Moved", "Would move", "Left for a person".
    static let outcomeLabels = ["applied": "Moved", "would_apply": "Would move", "held": "Left for a person",
                                "stale": "Out of date", "skipped": "Skipped"]

    enum CodingKeys: String, CodingKey { case engine, people, enquiries, leads, backfillLeft, differences, stages }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engine = LeadIntakeEngine(rawValue: c.text(.engine) ?? "off") ?? .off
        people = c.decodeFlexibleInt(forKey: .people) ?? 0
        enquiries = c.decodeFlexibleInt(forKey: .enquiries) ?? 0
        leads = c.decodeFlexibleInt(forKey: .leads) ?? 0
        backfillLeft = c.decodeFlexibleInt(forKey: .backfillLeft) ?? 0
        differences = c.decodeLossyArray(Difference.self, forKey: .differences)
        stages = try? c.decodeIfPresent(Stages.self, forKey: .stages)
    }
}

struct LeadBackfillResult: Decodable, Sendable {
    var done: Int
    var left: Int
}

private extension KeyedDecodingContainer {
    /// A trimmed, non-empty string (numbers as text too); nil otherwise.
    func text(_ key: Key) -> String? {
        guard let value = decodeFlexibleString(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }
}
