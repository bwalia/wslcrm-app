import Foundation

/// The Smart Inbox (opsapi `lapis/routes/inbox.lua`, docs/SMART_INBOX.md): every email the business receives, kept
/// as conversations and sorted into enquiries, customers, suppliers, bills, other and possible spam. RBAC module
/// `inbox`: read to look, update for the actions, manage for the settings, learned rules and bringing in older mail.
/// Making a lead also needs `crm_leads` create.
///
/// Nothing here sends an email: the AI only sorts, and CoPilot only makes leads. Writes need a connection; they are
/// never queued offline, because replaying a filing later would act behind the person's back.
struct SmartInboxAPI: Sendable {
    let client: APIClient
    static let base = "/api/v2/inbox"
    /// The server's menu key (`menu_items.key`), and the screen it opens (`ModuleGroup.inbox`).
    static let menuKey = "inbox"
    static let module = "inbox"
    static let screen = "inbox.home"
    static let perPage = 30

    /// One conversation, pushed by value (`NativeScreenRoute(SmartInboxAPI.threadScreen(uuid))`).
    static func threadScreen(_ uuid: String) -> String { "\(screen)?t=\(uuid)" }

    /// The conversation a screen id names, if it names one.
    static func thread(inScreen id: String) -> String? {
        guard id.hasPrefix("\(screen)?t=") else { return nil }
        let uuid = String(id.dropFirst("\(screen)?t=".count))
        return uuid.isEmpty ? nil : uuid
    }

    // MARK: Reads

    func summary() async throws -> SmartInboxSummary { try await data(.get("\(Self.base)/summary")) }

    /// A folder, or every folder when searching (a match is never hidden behind the wrong folder).
    func threads(folder: SmartInboxFolder, search: String, page: Int) async throws -> Page<SmartInboxThread> {
        let text = search.trimmingCharacters(in: .whitespacesAndNewlines)
        var q = QueryBuilder()
        q.add("tab", text.isEmpty ? folder.rawValue : "all")
        q.add("q", text.isEmpty ? nil : text)
        q.add("page", page)
        q.add("perPage", Self.perPage)
        let envelope: Envelope.Standard<LossyArray<SmartInboxThread>> = try await client.send(.get("\(Self.base)/threads",
                                                                                                    query: q.items))
        return Page(items: envelope.data.elements, page: envelope.meta?.page ?? page,
                    perPage: envelope.meta?.perPage ?? Self.perPage, total: envelope.meta?.total ?? envelope.data.elements.count)
    }

    /// Opening it marks it read.
    func thread(_ uuid: String) async throws -> SmartInboxThreadDetail { try await data(.get(Self.path(uuid))) }

    func settings() async throws -> SmartInboxSettingsBundle { try await data(.get("\(Self.base)/settings")) }

    func memory() async throws -> [SmartInboxMemoryRule] {
        let list: LossyArray<SmartInboxMemoryRule> = try await data(.get("\(Self.base)/memory"))
        return list.elements
    }

    // MARK: Actions on a conversation (each answers with the conversation as it is now)

    /// File it as `route`; `remember` teaches it: "sender" or "domain" (never a free mail domain).
    func file(_ uuid: String, as route: SmartInboxRoute, remember: SmartInboxRemember? = nil) async throws -> SmartInboxThreadDetail {
        try await data(.post("\(Self.path(uuid))/route", json: SmartInboxRouteBody(route: route.rawValue, remember: remember?.rawValue)))
    }

    /// "That's right": the sorting was right (it learns from this).
    func confirm(_ uuid: String) async throws -> SmartInboxThreadDetail { try await action(uuid, "confirm") }

    /// Make a lead from the sender (needs `crm_leads` create). The answer carries `lead_uuid`.
    func makeLead(_ uuid: String) async throws -> SmartInboxThreadDetail { try await action(uuid, "lead") }

    /// Remove a lead CoPilot made by itself, while nobody has worked on it.
    func undoLead(_ uuid: String) async throws -> SmartInboxThreadDetail { try await action(uuid, "undo-lead") }

    func done(_ uuid: String) async throws -> SmartInboxThreadDetail { try await action(uuid, "done") }
    func reopen(_ uuid: String) async throws -> SmartInboxThreadDetail { try await action(uuid, "reopen") }
    func markUnread(_ uuid: String) async throws -> SmartInboxThreadDetail { try await action(uuid, "unread") }

    // MARK: Settings (`inbox` manage)

    func saveSettings(_ settings: SmartInboxSettings) async throws -> SmartInboxSettings {
        struct Saved: Decodable, Sendable { let settings: SmartInboxSettings }
        let saved: Saved = try await data(.put("\(Self.base)/settings", json: SmartInboxSettingsBody(settings: settings)))
        return saved.settings
    }

    func forget(_ rule: String) async throws {
        try await client.sendDiscardingBody(.delete("\(Self.base)/memory/\(rule)"))
    }

    /// Bring in up to 30 days of older mail for a mailbox that keeps every email. It is sorted, never acted on.
    func importOlder(mailbox: String, days: Int = 30) async throws {
        try await client.sendDiscardingBody(.post("\(Self.base)/mailboxes/\(mailbox)/import", json: SmartInboxImportBody(days: days)))
    }

    // MARK: Plumbing

    static func path(_ uuid: String) -> String { "\(base)/threads/\(uuid)" }

    private func action(_ uuid: String, _ name: String) async throws -> SmartInboxThreadDetail {
        try await data(.post("\(Self.path(uuid))/\(name)", json: EmptyBody()))
    }

    private func data<T: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> T {
        let envelope: Envelope.Standard<T> = try await client.send(endpoint)
        return envelope.data
    }
}

enum SmartInboxRemember: String, Sendable {
    case sender, domain
}

struct SmartInboxRouteBody: Encodable, Sendable {
    let route: String
    let remember: String?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(route, forKey: .route)
        try c.encodeIfPresent(remember, forKey: .remember)
    }

    enum CodingKeys: String, CodingKey { case route, remember }
}

struct SmartInboxSettingsBody: Encodable, Sendable {
    let settings: SmartInboxSettings
}

struct SmartInboxImportBody: Encodable, Sendable {
    let days: Int
}

extension Services {
    func inboxAPI() -> SmartInboxAPI { SmartInboxAPI(client: client) }
}
