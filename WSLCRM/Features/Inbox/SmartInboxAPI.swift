import Foundation

/// The Smart Inbox (opsapi `lapis/routes/inbox.lua`, docs/SMART_INBOX.md): every email the business receives, kept
/// as conversations and sorted into enquiries, customers, suppliers, bills, other and possible spam. RBAC module
/// `inbox`: read to look, update for the actions, manage for the settings, learned rules and bringing in older mail.
/// Making a lead also needs `crm_leads` create.
///
/// Phase 2: a person answers from here (reply, reply all, forward, a new email). An email waits out the workspace's
/// undo time on the server before it goes, so it can be stopped. The AI only sorts and drafts: it never sends, and
/// nothing here sends without a person pressing Send. Writes need a connection; they are never queued offline,
/// because replaying a filing or an email later would act behind the person's back.
struct SmartInboxAPI: Sendable {
    let client: APIClient
    static let base = "/api/v2/inbox"
    /// The server's menu key (`menu_items.key`), and the screen it opens (`ModuleGroup.inbox`).
    static let menuKey = "inbox"
    static let module = "inbox"
    static let screen = "inbox.home"
    static let perPage = 30
    /// Phase 3: how the inbox is doing (coverage, first reply, enquiries lost, sorting, AI cost).
    static let measuresScreen = "inbox.measures"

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

    // MARK: Answering (phase 2)

    /// Reply, reply all or forward. It waits `undo_seconds` before it goes. The files ride in the body (up to 10 MB,
    /// a third more as base64), so a slow connection gets time.
    func send(_ uuid: String, _ body: SmartInboxSendBody) async throws -> SmartInboxQueued {
        var endpoint = Endpoint.post("\(Self.path(uuid))/send", json: body)
        endpoint.timeout = 120
        return try await data(endpoint)
    }

    /// A new email, in a conversation of its own.
    func compose(_ body: SmartInboxComposeBody) async throws -> SmartInboxQueued {
        var endpoint = Endpoint.post("\(Self.base)/compose", json: body)
        endpoint.timeout = 120
        return try await data(endpoint)
    }

    /// Stop it going. The answer is what it said, to edit again; "already gone" when too late.
    func undo(outbox uuid: String) async throws -> SmartInboxUndone {
        try await data(.post("\(Self.base)/outbox/\(uuid)/undo", json: EmptyBody()))
    }

    /// Send a failed one again.
    func retry(outbox uuid: String) async throws {
        try await client.sendDiscardingBody(.post("\(Self.base)/outbox/\(uuid)/retry", json: EmptyBody()))
    }

    /// Remove a failed one.
    func remove(outbox uuid: String) async throws {
        try await client.sendDiscardingBody(.delete("\(Self.base)/outbox/\(uuid)"))
    }

    /// One of an email's files, fetched from the mailbox now. Never shown as a web page: it is saved and opened
    /// with Quick Look.
    func attachment(message uuid: String, index: Int) async throws -> (data: Data, fileName: String?) {
        var endpoint = Endpoint.get("\(Self.base)/messages/\(uuid)/attachments/\(index)")
        endpoint.timeout = 120
        let (body, response) = try await client.sendRaw(endpoint)
        return (body, response.value(forHTTPHeaderField: "Content-Disposition").flatMap(Self.fileName(fromDisposition:)))
    }

    // MARK: Team (phase 2)

    /// Who a conversation can be given to (members who can see the inbox).
    func members() async throws -> [SmartInboxPerson] {
        let list: LossyArray<SmartInboxPerson> = try await data(.get("\(Self.base)/members"))
        return list.elements.filter { !$0.uuid.isEmpty }
    }

    /// nil: nobody. The person given it is told.
    func assign(_ uuid: String, to user: String?) async throws -> SmartInboxThreadDetail {
        try await data(.post("\(Self.path(uuid))/assign", json: SmartInboxAssignBody(userUuid: user)))
    }

    func snooze(_ uuid: String, preset: SmartInboxSnoozePreset) async throws -> SmartInboxThreadDetail {
        try await data(.post("\(Self.path(uuid))/snooze", json: SmartInboxSnoozeBody(preset: preset.rawValue)))
    }

    func snooze(_ uuid: String, until: Date) async throws -> SmartInboxThreadDetail {
        try await data(.post("\(Self.path(uuid))/snooze", json: SmartInboxSnoozeBody(until: Self.iso(until))))
    }

    func unsnooze(_ uuid: String) async throws -> SmartInboxThreadDetail { try await action(uuid, "unsnooze") }

    func addNote(_ uuid: String, body: String) async throws -> SmartInboxNote {
        try await data(.post("\(Self.path(uuid))/notes", json: SmartInboxNoteBody(body: body)))
    }

    func deleteNote(_ uuid: String) async throws {
        try await client.sendDiscardingBody(.delete("\(Self.base)/notes/\(uuid)"))
    }

    /// Ask the AI for a reply draft from the business's own records. It shows on the conversation as `draft`.
    func requestDraft(_ uuid: String, instructions: String?) async throws -> SmartInboxThreadDetail {
        try await data(.post("\(Self.path(uuid))/draft", json: SmartInboxDraftRequestBody(instructions: instructions?.trimmedOrNil)))
    }

    // MARK: Bills (phase 3)

    /// Record a bill on a purchase order (also needs `purchase_orders` update). The PDF goes on the order as its
    /// invoice, never shown to the supplier. A serious warning needs `confirmRisk`. The answer is the bill as it is now.
    func recordBill(_ uuid: String, _ body: SmartInboxRecordBillBody) async throws -> SmartInboxBill {
        try await data(.post("\(Self.base)/bills/\(uuid)/record", json: body))
    }

    /// Not a bill to record (a statement, a copy).
    func dismissBill(_ uuid: String) async throws {
        try await client.sendDiscardingBody(.post("\(Self.base)/bills/\(uuid)/dismiss", json: EmptyBody()))
    }

    /// Read a bill that couldn't be read once more.
    func retryBill(_ uuid: String) async throws {
        try await client.sendDiscardingBody(.post("\(Self.base)/bills/\(uuid)/retry", json: EmptyBody()))
    }

    // MARK: AutoPilot and measures (phase 3)

    /// Stop AutoPilot's thank-you email before it goes. Nothing comes back to edit; the server logs it, and AutoPilot
    /// has to be earned again.
    func stopAck(outbox uuid: String) async throws {
        try await client.sendDiscardingBody(.post("\(Self.base)/outbox/\(uuid)/undo", json: EmptyBody()))
    }

    /// Coverage, first reply, enquiries lost, sorting accuracy and AI cost over `days` (1–90).
    func measures(days: Int = 30) async throws -> SmartInboxMeasures {
        var q = QueryBuilder()
        q.add("days", min(max(days, 1), 90))
        return try await data(.get("\(Self.base)/measures", query: q.items))
    }

    // MARK: Settings (`inbox` manage)

    /// Added under every email sent from OpsAPI with this mailbox (2,000 characters; empty removes it).
    func saveSignature(mailbox uuid: String, signature: String) async throws {
        try await client.sendDiscardingBody(.put("\(Self.base)/mailboxes/\(uuid)/signature",
                                                 json: SmartInboxSignatureBody(signature: signature)))
    }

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

    static func iso(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.string(from: date)
    }

    /// `attachment; filename="quote.pdf"` or `filename*=UTF-8''quote%20v2.pdf` → the name.
    static func fileName(fromDisposition header: String) -> String? {
        if let range = header.range(of: "filename*=", options: .caseInsensitive) {
            var value = header[range.upperBound...].split(separator: ";").first.map(String.init) ?? ""
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            if let tick = value.range(of: "''") { value = String(value[tick.upperBound...]) }
            if let decoded = value.removingPercentEncoding?.trimmedOrNil { return decoded }
        }
        guard let range = header.range(of: "filename=", options: .caseInsensitive) else { return nil }
        let name = header[range.upperBound...].split(separator: ";").first.map(String.init) ?? ""
        return name.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).trimmedOrNil
    }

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
