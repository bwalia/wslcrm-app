import Foundation

/// What each person should do now, and their morning briefing (opsapi lib/inbox/steps.lua, briefing.lua;
/// docs/plans/SMART_INBOX_P3.md). Steps are for any signed-in member (each part only with its permission); the
/// briefing needs `inbox` read. Every tap on a step is kept by the server as feedback.
struct SmartInboxDayAPI: Sendable {
    let client: APIClient
    static let base = "/api/v2/me"
    /// The briefing screen, pushed by value (`NativeScreenRoute(SmartInboxDayAPI.briefingScreen(uuid))`).
    static let briefingScreenPrefix = "inbox.briefing"
    /// Every next step on one screen.
    static let stepsScreen = "inbox.steps"

    static func briefingScreen(_ uuid: String?) -> String {
        uuid.map { "\(briefingScreenPrefix)?b=\($0)" } ?? briefingScreenPrefix
    }

    /// The briefing a screen id names: `.some(nil)` for today's, `.some(uuid)` for one, nil when it isn't the briefing.
    static func briefing(inScreen id: String) -> String?? {
        if id == briefingScreenPrefix { return .some(nil) }
        guard id.hasPrefix("\(briefingScreenPrefix)?b=") else { return nil }
        let uuid = String(id.dropFirst("\(briefingScreenPrefix)?b=".count))
        return uuid.isEmpty ? .some(nil) : .some(uuid)
    }

    func steps() async throws -> SmartInboxMySteps { try await data(.get("\(Self.base)/steps")) }

    /// One tap on a step. `done`, `not_relevant` and `snooze` hide it for everyone in the workspace.
    func feedback(_ key: String, _ action: SmartInboxStepAction, preset: SmartInboxSnoozePreset? = nil) async throws {
        try await client.sendDiscardingBody(.post("\(Self.base)/steps/feedback",
                                                  json: SmartInboxStepFeedbackBody(key: key, action: action.rawValue,
                                                                                    preset: preset?.rawValue)))
    }

    /// My latest briefing and settings; `preview` also works today's facts out now (nothing is stored or sent).
    func briefing(preview: Bool = true) async throws -> SmartInboxBriefingAnswer {
        var q = QueryBuilder()
        q.add("preview", preview ? "1" : nil)
        return try await data(.get("\(Self.base)/briefing", query: q.items))
    }

    /// One of my briefings (a push opens it). Opening it marks it read.
    func briefing(_ uuid: String) async throws -> SmartInboxBriefing { try await data(.get("\(Self.base)/briefings/\(uuid)")) }

    func briefingSettings() async throws -> SmartInboxBriefingPrefs { try await data(.get("\(Self.base)/briefing/settings")) }

    func saveBriefingSettings(_ prefs: SmartInboxBriefingPrefs) async throws -> SmartInboxBriefingPrefs {
        try await data(.put("\(Self.base)/briefing/settings", json: prefs))
    }

    private func data<T: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> T {
        let envelope: Envelope.Standard<T> = try await client.send(endpoint)
        return envelope.data
    }
}

extension Services {
    func dayAPI() -> SmartInboxDayAPI { SmartInboxDayAPI(client: client) }
}
