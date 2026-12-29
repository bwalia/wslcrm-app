import Foundation

/// `/api/v2/crm/leads` — the lead pipeline (opsapi #849). RBAC module `crm_leads`: members see their own
/// and unassigned leads, managers (`crm_leads` manage) see everyone's. Writes need a connection; they are
/// not queued offline (stage moves and calls are contended, and replaying them later would invent history).
struct LeadsAPI: Sendable {
    let client: APIClient
    static let base = "/api/v2/crm/leads"

    enum Owner: String, Sendable, CaseIterable, Identifiable {
        case mine = "me", unassigned, everyone = ""
        var id: String { rawValue }
        var label: String {
            switch self {
            case .mine: "Mine"
            case .unassigned: "Unassigned"
            case .everyone: "Everyone"
            }
        }
    }

    // MARK: Reads

    func board(owner: Owner) async throws -> LeadBoard {
        var q = QueryBuilder()
        q.add("owner", owner == .mine ? "me" : nil)
        q.add("per_stage", 50)
        return try await data(.get("\(Self.base)/board", query: q.items))
    }

    /// `due`: "overdue" or "today" (the next step's date).
    func search(_ text: String, owner: Owner, due: String? = nil, page: Int = 1, perPage: Int = 50) async throws -> Page<LeadCard> {
        var q = QueryBuilder()
        q.add("search", text.trimmingCharacters(in: .whitespaces))
        q.add("owner", owner.rawValue)
        q.add("due", due)
        q.add("page", page)
        q.add("per_page", perPage)
        let envelope: Envelope.Standard<LossyArray<LeadCard>> = try await client.send(.get(Self.base, query: q.items))
        return Page(items: envelope.data.elements, page: envelope.meta?.page ?? page,
                    perPage: envelope.meta?.perPage ?? perPage, total: envelope.meta?.total ?? envelope.data.elements.count)
    }

    func mySteps() async throws -> LeadMySteps { try await data(.get("\(Self.base)/my-steps")) }

    /// The full lead. Maps keyed by data (`metadata`, `qualification`) are read from the raw JSON too.
    func lead(_ uuid: String) async throws -> Lead {
        let endpoint = Endpoint.get("\(Self.base)/\(uuid)")
        let (data, _) = try await client.sendRaw(endpoint)
        do {
            var lead = try JSONDecoder.opsAPI().decode(Envelope.Standard<Lead>.self, from: data).data
            lead.withRawMaps((try? JSONDecoder().decode(JSONValue.self, from: data))?["data"])
            return lead
        } catch {
            throw APIError.decoding(endpoint: endpoint.path, description: String(describing: error),
                                    body: String(decoding: data.prefix(500), as: UTF8.self))
        }
    }

    /// Every lead the person can see, filtered and sorted.
    func list(_ query: LeadListQuery, page: Int, perPage: Int = 25) async throws -> Page<LeadCard> {
        var items = query.items
        items.append(URLQueryItem(name: "page", value: String(page)))
        items.append(URLQueryItem(name: "per_page", value: String(perPage)))
        let envelope: Envelope.Standard<LossyArray<LeadCard>> = try await client.send(.get(Self.base, query: items))
        return Page(items: envelope.data.elements, page: envelope.meta?.page ?? page,
                    perPage: envelope.meta?.perPage ?? perPage, total: envelope.meta?.total ?? envelope.data.elements.count)
    }

    func stats() async throws -> LeadStats { try await data(.get("\(Self.base)/stats")) }

    /// `from` and `to` are days (YYYY-MM-DD).
    func funnel(from: String, to: String) async throws -> LeadFunnel {
        try await data(.get("\(Self.base)/funnel", query: [URLQueryItem(name: "from", value: from),
                                                          URLQueryItem(name: "to", value: to)]))
    }

    func settings() async throws -> LeadSettingsBundle { try await data(.get("\(Self.base)/settings")) }

    /// Managers only (`crm_leads` manage).
    func saveSettings(_ settings: LeadSettings) async throws -> LeadSettings {
        try await data(.put("\(Self.base)/settings", json: settings))
    }

    func rules() async throws -> [LeadAssignmentRule] {
        let list: LossyArray<LeadAssignmentRule> = try await data(.get("\(Self.base)/assignment-rules"))
        return list.elements
    }

    func createRule(_ body: LeadAssignmentRuleBody) async throws {
        try await client.sendDiscardingBody(.post("\(Self.base)/assignment-rules", json: body))
    }

    func deleteRule(_ uuid: String) async throws {
        try await client.sendDiscardingBody(.delete("\(Self.base)/assignment-rules/\(uuid)"))
    }

    /// The AI's PDF report for the lead (the latest finished analysis).
    func report(_ uuid: String) async throws -> Data {
        let (data, _) = try await client.sendRaw(.get("\(Self.base)/\(uuid)/report"))
        return data
    }

    func timeline(_ uuid: String) async throws -> [LeadTimelineItem] {
        let list: LossyArray<LeadTimelineItem> = try await data(.get("\(Self.base)/\(uuid)/timeline"))
        return list.elements
    }

    func team() async throws -> [LeadTeamMember] {
        let list: LossyArray<LeadTeamMember> = try await data(.get("\(Self.base)/team"))
        return list.elements
    }

    // MARK: Writes

    func create(_ body: LeadBody) async throws -> Lead { try await data(.post(Self.base, json: body)) }

    func update(_ uuid: String, _ body: LeadBody) async throws -> Lead {
        try await data(.put("\(Self.base)/\(uuid)", json: body))
    }

    func delete(_ uuid: String) async throws {
        try await client.sendDiscardingBody(.delete("\(Self.base)/\(uuid)"))
    }

    func move(_ uuid: String, _ body: LeadStageBody) async throws -> Lead {
        try await data(.post("\(Self.base)/\(uuid)/stage", json: body))
    }

    func assign(_ uuid: String, to ownerUuid: String?) async throws -> Lead {
        try await data(.post("\(Self.base)/\(uuid)/assign", json: LeadAssignBody(ownerUserUuid: ownerUuid)))
    }

    /// Logs a call; the server plans the next step itself (or moves the lead) from the outcome.
    func logCall(_ uuid: String, _ body: LeadCallBody) async throws -> Lead {
        struct Result: Decodable, Sendable { let lead: Lead }
        let result: Result = try await data(.post("\(Self.base)/\(uuid)/calls", json: body))
        return result.lead
    }

    func planStep(_ uuid: String, _ body: LeadStepBody) async throws -> Lead {
        try await data(.post("\(Self.base)/\(uuid)/steps", json: body))
    }

    /// Queues the AI; answers in words ("The AI is analysing the lead…" or "already running").
    @discardableResult
    func analyse(_ uuid: String) async throws -> String? {
        struct Result: Decodable, Sendable { let message: String? }
        let result: Result = try await data(.post("\(Self.base)/\(uuid)/analyse", json: EmptyBody()))
        return result.message
    }

    /// Asks the AI for a (new) draft answer to their latest email; answers in words. Nothing is sent.
    @discardableResult
    func replyDraft(_ uuid: String) async throws -> String? {
        struct Result: Decodable, Sendable { let message: String? }
        let result: Result = try await data(.post("\(Self.base)/\(uuid)/reply-draft", json: EmptyBody()))
        return result.message
    }

    /// Emails the lead from the workspace's "Questions and follow-up" account; saved on the timeline.
    func email(_ uuid: String, _ body: LeadEmailBody) async throws -> String? {
        struct Result: Decodable, Sendable { let to: String? }
        let result: Result = try await data(.post("\(Self.base)/\(uuid)/email", json: body))
        return result.to
    }

    /// What `email` would send, checked and laid out by the server; nothing is sent or saved.
    func previewEmail(_ uuid: String, _ body: LeadEmailBody) async throws -> LeadEmailPreview {
        var body = body
        body.preview = true
        return try await data(.post("\(Self.base)/\(uuid)/email", json: body))
    }

    func qualify(_ uuid: String, _ body: LeadQualifyBody) async throws -> Lead {
        try await data(.post("\(Self.base)/\(uuid)/qualify", json: body))
    }

    func convert(_ uuid: String, _ body: LeadConvertBody) async throws -> LeadConvertResult {
        try await data(.post("\(Self.base)/\(uuid)/convert", json: body))
    }

    func bookMeeting(_ uuid: String, _ body: LeadMeetingBody) async throws -> LeadMeeting {
        try await data(.post("\(Self.base)/\(uuid)/meetings", json: body))
    }

    /// Moves a meeting; everyone invited gets the updated invite.
    func updateMeeting(_ meetingUuid: String, _ body: LeadMeetingBody) async throws {
        try await client.sendDiscardingBody(.put("/api/v2/crm/meetings/\(meetingUuid)", json: body))
    }

    /// The reason goes in the cancellation everyone receives.
    func cancelMeeting(_ meetingUuid: String, reason: String? = nil) async throws {
        struct Body: Encodable, Sendable { let reason: String? }
        try await client.sendDiscardingBody(.post("/api/v2/crm/meetings/\(meetingUuid)/cancel",
                                                  json: Body(reason: reason?.trimmedOrNil)))
    }

    /// A fresh host link (Zoom's start link lasts about two hours, so it is asked for when Start is pressed).
    /// For a link meeting it is the meeting link.
    func startMeeting(_ meetingUuid: String) async throws -> URL {
        struct Answer: Decodable, Sendable { let url: String? }
        let answer: Answer = try await data(.get("/api/v2/crm/meetings/\(meetingUuid)/start"))
        guard let text = answer.url?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: text), url.scheme != nil else {
            throw APIError.validation(ServerError(status: 200, message: "There is no link to start this meeting yet. "
                                                  + "Try again in a moment.", fieldErrors: [:], rawBody: ""))
        }
        return url
    }

    enum MeetingsWhen: String, Sendable { case recent, today, upcoming }

    /// The person's own meetings (`whose = all`: every meeting on leads they may see), with the lead each is on.
    func listMeetings(when: MeetingsWhen = .recent, everyone: Bool = false, limit: Int = 20) async throws -> [LeadMeetingListItem] {
        var q = QueryBuilder()
        q.add("when", when.rawValue)
        q.add("whose", everyone ? "all" : "me")
        q.add("limit", limit)
        let list: LossyArray<LeadMeetingListItem> = try await data(.get("/api/v2/crm/meetings", query: q.items))
        return list.elements
    }

    /// Notes on a meeting; sending again replaces this person's note. Answers with the meeting and its notes.
    func saveNotes(_ meetingUuid: String, _ body: LeadMeetingNotesBody) async throws -> LeadMeeting {
        try await data(.put("/api/v2/crm/meetings/\(meetingUuid)/notes", json: body))
    }

    /// One note with its transcript (the meeting's `notes` never carry it).
    func meetingNote(_ meetingUuid: String, noteUuid: String) async throws -> LeadMeetingNote {
        try await data(.get("/api/v2/crm/meetings/\(meetingUuid)/notes/\(noteUuid)"))
    }

    func meetingOutcome(_ meetingUuid: String, held: Bool, notes: String? = nil) async throws {
        struct Body: Encodable, Sendable { let outcome: String; let notes: String? }
        try await client.sendDiscardingBody(.post("/api/v2/crm/meetings/\(meetingUuid)/outcome",
                                                  json: Body(outcome: held ? "held" : "no_show", notes: notes?.trimmedOrNil)))
    }

    // MARK: From the lead to the money

    /// The email ready to read and change: to the customer or a supplier, a template filled in, the signatures.
    /// `step` (ordered|shipped|delivered) picks the template that tells the customer about it.
    func compose(_ uuid: String, audience: LeadAudience, supplierUuid: String? = nil, template: String? = nil,
                 step: String? = nil) async throws -> LeadCompose {
        var q = QueryBuilder()
        q.add("audience", audience.rawValue)
        q.add("supplier_uuid", supplierUuid)
        q.add("template", template)
        q.add("step", step)
        return try await data(.get("\(Self.base)/\(uuid)/compose", query: q.items))
    }

    /// Won → ordered → on its way → delivered (or `undo` one). Winning makes the lead a deal.
    func progress(_ uuid: String, _ body: LeadProgressBody) async throws -> Lead {
        try await data(.post("\(Self.base)/\(uuid)/progress", json: body))
    }

    /// A draft invoice from the lead's items (the same one again on a second tap).
    func invoice(_ uuid: String, taxRate: Decimal) async throws -> LeadInvoiceResult {
        try await data(.post("\(Self.base)/\(uuid)/invoice", json: LeadInvoiceBody(taxRate: taxRate)))
    }

    /// Replaces the lead's items with this list ([] clears them).
    func saveItems(_ uuid: String, _ items: [LeadItemBody]) async throws {
        struct Body: Encodable, Sendable { let items: [LeadItemBody] }
        try await client.sendDiscardingBody(.put("\(Self.base)/\(uuid)/items", json: Body(items: items)))
    }

    static let templatesBase = "/api/v2/crm/email-templates"

    func templates() async throws -> LeadTemplatesBundle { try await data(.get(Self.templatesBase)) }

    /// A new template (nil uuid) or a change to one of the workspace's. Lead managers only.
    func saveTemplate(_ uuid: String?, _ body: LeadTemplateBody) async throws {
        if let uuid {
            try await client.sendDiscardingBody(.put("\(Self.templatesBase)/\(uuid)", json: body))
        } else {
            try await client.sendDiscardingBody(.post(Self.templatesBase, json: body))
        }
    }

    func deleteTemplate(_ uuid: String) async throws {
        try await client.sendDiscardingBody(.delete("\(Self.templatesBase)/\(uuid)"))
    }

    func signatures() async throws -> LeadSignatureList { try await data(.get("/api/v2/email-signatures")) }

    /// A new signature (nil uuid; `scope` mine|company) or a change to a saved one.
    func saveSignature(_ uuid: String?, _ body: LeadSignatureBody) async throws {
        if let uuid {
            try await client.sendDiscardingBody(.put("/api/v2/email-signatures/saved/\(uuid)", json: body))
        } else {
            try await client.sendDiscardingBody(.post("/api/v2/email-signatures", json: body))
        }
    }

    func deleteSignature(_ uuid: String) async throws {
        try await client.sendDiscardingBody(.delete("/api/v2/email-signatures/saved/\(uuid)"))
    }

    // MARK: Leads v2: health, messages, the front door, the stage engine (OpsAPI leads plan phases 1-3)

    /// Is everything that feeds the Leads page working (AI, processing, first contact, Slack)?
    func health() async throws -> LeadHealth { try await data(.get("\(Self.base)/health")) }

    /// Every message from this lead's person, from any channel, newest first.
    func enquiries(_ uuid: String) async throws -> [LeadEnquiry] {
        let envelope: Envelope.Standard<LossyArray<LeadEnquiry>> = try await client.send(.get("\(Self.base)/\(uuid)/enquiries"))
        return envelope.data.elements
    }

    /// The stage moves waiting for a person (only while the workspace's front door is on).
    func suggestions(_ uuid: String) async throws -> [LeadSuggestion] {
        let envelope: Envelope.Standard<LossyArray<LeadSuggestion>> =
            try await client.send(.get("\(Self.base)/\(uuid)/suggestions"))
        return envelope.data.elements
    }

    /// Accept (moves the lead, as you) or say no to a suggestion. 409 when the lead has changed since.
    func decideSuggestion(_ suggestionUuid: String, accept: Bool) async throws {
        try await client.sendDiscardingBody(.post("\(Self.base)/suggestions/\(suggestionUuid)/\(accept ? "accept" : "dismiss")",
                                                  json: EmptyBody()))
    }

    /// Undo a rule's or the AI's stage move, while it is still the lead's latest.
    func undoMove(_ uuid: String, historyId: Int) async throws {
        try await client.sendDiscardingBody(.post("\(Self.base)/\(uuid)/stage-moves/\(historyId)/undo", json: EmptyBody()))
    }

    /// The front door's report: what it recorded, leads still to copy in, differences, the stage engine's decisions.
    func intake() async throws -> LeadIntakeReport { try await data(.get("\(Self.base)/intake")) }

    /// Copy up to 500 more existing leads into the front door now.
    func intakeBackfill() async throws -> LeadBackfillResult {
        try await data(.post("\(Self.base)/intake/backfill", json: EmptyBody()))
    }

    // MARK: Connected apps (Snazzy Pro)

    /// The apps this person has connected with a code.
    func appLinks() async throws -> [ConnectedApp] {
        let list: LossyArray<ConnectedApp> = try await data(.get("/api/v2/me/app-links"))
        return list.elements
    }

    /// A one-time code (10 minutes) the app redeems; `link` opens the app with it filled in.
    func createAppLink(app: String = "snazzy") async throws -> AppLinkCode {
        struct Body: Encodable, Sendable { let app: String }
        return try await data(.post("/api/v2/me/app-links", json: Body(app: app)))
    }

    /// Disconnects an app: its key stops working at once.
    func deleteAppLink(_ uuid: String) async throws {
        try await client.sendDiscardingBody(.delete("/api/v2/me/app-links/\(uuid)"))
    }

    // MARK: Every lead on one screen (lib/crm/lead-desk.lua)

    /// Every lead's one next step, grouped To do / Waiting / Won. `mineOnly`: only the person's own leads.
    func today(mineOnly: Bool) async throws -> LeadToday {
        var q = QueryBuilder()
        q.add("owner", mineOnly ? "me" : nil)
        return try await data(.get("\(Self.base)/today", query: q.items))
    }

    /// The conversation (customer, suppliers, events), what to do now, the journey, how a reply goes out.
    func conversation(_ uuid: String) async throws -> LeadConversation {
        try await data(.get("\(Self.base)/\(uuid)/conversation"))
    }

    /// Answer the customer: through their Smart Inbox conversation (Undo until `sendAfter`) or the workspace's email.
    func reply(_ uuid: String, _ body: LeadReplyBody) async throws -> LeadReplyResult {
        try await data(.post("\(Self.base)/\(uuid)/reply", json: body))
    }

    /// Stops a reply still waiting to go; its words come back to edit.
    func undoReply(_ uuid: String, outboxUuid: String) async throws -> LeadReplyUndone {
        try await data(.post("\(Self.base)/\(uuid)/reply/\(outboxUuid)/undo", json: EmptyBody()))
    }

    /// What the Price tab starts with: the items and their prices, VAT, how long it's good for, quote or email.
    func priceDefaults(_ uuid: String) async throws -> LeadPriceDefaults {
        try await data(.get("\(Self.base)/\(uuid)/price"))
    }

    /// The price worked out by the server (`preview`), or sent. Nothing is sent with `preview`.
    func price(_ uuid: String, _ body: LeadPriceBody) async throws -> LeadPriceResult {
        try await data(.post("\(Self.base)/\(uuid)/price", json: body))
    }

    /// The lead's items take a supplier's prices. Refused (409) once the lead is won.
    func useSupplierPrices(_ uuid: String, priceUuid: String) async throws -> LeadUsePricesResult {
        try await data(.post("\(Self.base)/\(uuid)/supplier-prices/\(priceUuid)/use", json: EmptyBody()))
    }

    /// One email for several suppliers: "{supplier}" in it becomes each one's own name.
    func composeForSuppliers(_ uuid: String, template: String? = nil) async throws -> LeadCompose {
        var q = QueryBuilder()
        q.add("audience", LeadAudience.supplier.rawValue)
        q.add("many", 1)
        q.add("template", template)
        return try await data(.get("\(Self.base)/\(uuid)/compose", query: q.items))
    }

    /// Up to 10 suppliers, each their own copy. Says who it went to and who it didn't (and why).
    func emailSuppliers(_ uuid: String, _ body: LeadEmailManyBody) async throws -> LeadEmailManyResult {
        try await data(.post("\(Self.base)/\(uuid)/email", json: body))
    }

    private func data<T: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> T {
        let envelope: Envelope.Standard<T> = try await client.send(endpoint)
        return envelope.data
    }
}
