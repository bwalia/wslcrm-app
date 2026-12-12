import Foundation

// Smart Inbox phase 3 (opsapi docs/plans/SMART_INBOX_P3.md): bills read from PDFs and recorded on purchase orders,
// next steps, the morning briefing, earned AutoPilot and the measures. Models from lapis/lib/inbox/bills.lua,
// steps.lua, briefing.lua, measures.lua and autopilot.lua. Every field is optional and lists decode leniently: a
// part the person can't see is missing or null, and an empty list can arrive as `{}`.

// MARK: - Bills

/// A supplier's bill read from a PDF attachment. `queued` → `reading` → `ready` | `failed`; then a person records it
/// on a purchase order or dismisses it. Nothing is ever recorded by itself.
struct SmartInboxBill: Decodable, Sendable, Equatable, Identifiable {
    var uuid: String
    /// queued | reading | ready | failed | recorded | dismissed
    var status: String
    var filename: String?
    var messageUuid: String?
    var attachmentIndex: Int?
    /// Plain words, when it couldn't be read.
    var error: String?
    /// What was read (each only when it is written in the PDF).
    var fields: SmartInboxBillFields?
    /// `code`, or `code+ai` when the AI filled a gap.
    var readBy: String?
    /// The purchase order it matched.
    var purchaseOrder: SmartInboxBillPO?
    /// number | only_open | total
    var matchHow: String?
    /// The sender's open purchase orders, to pick from.
    var candidates: [SmartInboxBillPO]
    var warnings: [SmartInboxBillWarning]
    /// "Record INV-77 (£1,488.00) on PO-000123?"
    var suggestion: String?
    /// A serious warning: recording needs "I've checked this with the supplier".
    var needsConfirm: Bool
    var recordedPoUuid: String?
    var decidedAt: Date?

    var id: String { uuid }
    var isWorking: Bool { status == "queued" || status == "reading" }
    var isReady: Bool { status == "ready" }
    var isFailed: Bool { status == "failed" }
    var isRecorded: Bool { status == "recorded" }
    var isDismissed: Bool { status == "dismissed" }
    var aiHelped: Bool { readBy == "code+ai" }

    var serious: [SmartInboxBillWarning] { warnings.filter(\.serious) }
    var others: [SmartInboxBillWarning] { warnings.filter { !$0.serious } }

    /// The purchase orders it can go on: the sender's open ones, with the one it matched first.
    var choices: [SmartInboxBillPO] {
        guard let matched = purchaseOrder else { return candidates }
        let first = candidates.first { $0.uuid == matched.uuid } ?? matched
        return [first] + candidates.filter { $0.uuid != matched.uuid }
    }

    var title: String { filename?.trimmedOrNil ?? "The attached PDF" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        status = c.decodeFlexibleString(forKey: .status) ?? "queued"
        filename = c.decodeFlexibleString(forKey: .filename)
        messageUuid = c.decodeFlexibleString(forKey: .messageUuid)
        attachmentIndex = c.decodeFlexibleInt(forKey: .attachmentIndex)
        error = c.decodeFlexibleString(forKey: .error)
        fields = try? c.decodeIfPresent(SmartInboxBillFields.self, forKey: .fields)
        readBy = c.decodeFlexibleString(forKey: .readBy)
        purchaseOrder = try? c.decodeIfPresent(SmartInboxBillPO.self, forKey: .purchaseOrder)
        matchHow = c.decodeFlexibleString(forKey: .matchHow)
        candidates = c.decodeLossyArray(SmartInboxBillPO.self, forKey: .candidates)
        warnings = c.decodeLossyArray(SmartInboxBillWarning.self, forKey: .warnings)
        suggestion = c.decodeFlexibleString(forKey: .suggestion)
        needsConfirm = c.decodeFlexibleBool(forKey: .needsConfirm) ?? false
        recordedPoUuid = c.decodeFlexibleString(forKey: .recordedPoUuid)
        decidedAt = c.decodeDate(forKey: .decidedAt)
    }

    enum CodingKeys: String, CodingKey {
        case uuid, status, filename, messageUuid, attachmentIndex, error, fields, readBy, purchaseOrder, matchHow
        case candidates, warnings, suggestion, needsConfirm, recordedPoUuid, decidedAt
    }
}

/// What was read from a bill. Amounts are in pounds (not pence); dates are YYYY-MM-DD.
struct SmartInboxBillFields: Decodable, Sendable, Equatable {
    /// invoice | credit_note | proforma
    var kind: String?
    var number: String?
    var invoiceDate: String?
    var dueDate: String?
    var net: Decimal?
    var vat: Decimal?
    var total: Decimal?
    var currency: String?
    var bankDetails: String?

    init(kind: String? = nil, number: String? = nil, invoiceDate: String? = nil, dueDate: String? = nil, net: Decimal? = nil,
         vat: Decimal? = nil, total: Decimal? = nil, currency: String? = nil, bankDetails: String? = nil) {
        self.kind = kind
        self.number = number
        self.invoiceDate = invoiceDate
        self.dueDate = dueDate
        self.net = net
        self.vat = vat
        self.total = total
        self.currency = currency
        self.bankDetails = bankDetails
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = c.decodeFlexibleString(forKey: .kind)
        number = c.decodeFlexibleString(forKey: .number)
        invoiceDate = c.decodeFlexibleString(forKey: .invoiceDate)
        dueDate = c.decodeFlexibleString(forKey: .dueDate)
        net = c.decodeFlexibleDecimal(forKey: .net)
        vat = c.decodeFlexibleDecimal(forKey: .vat)
        total = c.decodeFlexibleDecimal(forKey: .total)
        currency = c.decodeFlexibleString(forKey: .currency)
        bankDetails = c.decodeFlexibleString(forKey: .bankDetails)
    }

    enum CodingKeys: String, CodingKey { case kind, number, invoiceDate, dueDate, net, vat, total, currency, bankDetails }

    /// "Bill", "Credit note", "Pro forma".
    var kindLabel: String {
        switch kind {
        case "credit_note": "Credit note"
        case "proforma": "Pro forma"
        default: "Bill"
        }
    }

    func money(_ amount: Decimal?) -> String? { Formatters.money(amount, currency: currency ?? "GBP") }
}

struct SmartInboxBillPO: Decodable, Sendable, Equatable, Identifiable, Hashable {
    var uuid: String
    var poNumber: String?
    var total: Decimal?
    var currency: String?
    var supplierName: String?
    var issueDate: String?
    var status: String?

    var id: String { uuid }
    var number: String { poNumber?.trimmedOrNil ?? "Purchase order" }

    /// "PO-000123 · £1,488.00 · Parts Co".
    var label: String {
        [number, Formatters.money(total, currency: currency ?? "GBP"), supplierName?.trimmedOrNil].compactMap { $0 }
            .joined(separator: " · ")
    }

    init(uuid: String, poNumber: String? = nil) {
        self.uuid = uuid
        self.poNumber = poNumber
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        poNumber = c.decodeFlexibleString(forKey: .poNumber)
        total = c.decodeFlexibleDecimal(forKey: .total)
        currency = c.decodeFlexibleString(forKey: .currency)
        supplierName = c.decodeFlexibleString(forKey: .supplierName)
        issueDate = c.decodeFlexibleString(forKey: .issueDate)
        status = c.decodeFlexibleString(forKey: .status)
    }

    enum CodingKeys: String, CodingKey { case uuid, poNumber, total, currency, supplierName, issueDate, status }
}

/// A warning on a bill. `bank_changed` and `lookalike` are serious: recording needs the person to say they checked.
struct SmartInboxBillWarning: Decodable, Sendable, Equatable, Hashable {
    var code: String
    var message: String
    var serious: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = c.decodeFlexibleString(forKey: .code) ?? "warning"
        message = c.decodeFlexibleString(forKey: .message) ?? "Check this bill before you record it."
        serious = c.decodeFlexibleBool(forKey: .serious) ?? false
    }

    enum CodingKeys: String, CodingKey { case code, message, serious }
}

/// `POST /api/v2/inbox/bills/:uuid/record`. `fields` carries only what the person changed: a cleared optional field is
/// sent as null (the server then leaves it out), one left alone isn't sent at all.
struct SmartInboxRecordBillBody: Encodable, Sendable {
    var poUuid: String?
    var fields: [String: JSONValue]?
    var confirmRisk: Bool?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(poUuid, forKey: .poUuid)
        if let fields, !fields.isEmpty { try c.encode(fields, forKey: .fields) }
        if confirmRisk == true { try c.encode(true, forKey: .confirmRisk) }
    }

    enum CodingKeys: String, CodingKey { case poUuid, fields, confirmRisk }
}

/// The bill's details as a person edits them (text fields), and what changed against what was read.
struct SmartInboxBillEdit: Equatable, Sendable {
    var number = ""
    var invoiceDate = ""
    var dueDate = ""
    var net = ""
    var vat = ""
    var total = ""

    init() {}

    init(_ f: SmartInboxBillFields?) {
        number = f?.number ?? ""
        invoiceDate = f?.invoiceDate ?? ""
        dueDate = f?.dueDate ?? ""
        net = f?.net.map(Self.amount) ?? ""
        vat = f?.vat.map(Self.amount) ?? ""
        total = f?.total.map(Self.amount) ?? ""
    }

    /// 1240 → "1240.00".
    static func amount(_ value: Decimal) -> String {
        value.formatted(.number.precision(.fractionLength(2)).grouping(.never).locale(Locale(identifier: "en_GB")))
    }

    /// "1,240.00" / "£1240" → 1240.
    static func parse(_ text: String) -> Decimal? {
        let cleaned = text.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "£", with: "")
            .replacingOccurrences(of: "€", with: "").replacingOccurrences(of: "$", with: "")
        guard !cleaned.isEmpty, cleaned.allSatisfy({ $0.isNumber || $0 == "." || $0 == "-" }) else { return nil }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_GB"))
    }

    static func isDay(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count == 10, CalendarDay(string: t) != nil else { return false }
        return t.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }

    /// What's wrong, in plain words (the same checks as the server and the web), or nil.
    var problem: String? {
        if number.trimmedOrNil == nil { return "Fill in the bill’s number." }
        if !Self.isDay(invoiceDate) { return "Fill in the bill’s date." }
        if dueDate.trimmedOrNil != nil, !Self.isDay(dueDate) { return "The due date needs a whole date." }
        for text in [net, vat, total] where text.trimmedOrNil != nil && Self.parse(text) == nil {
            return "Amounts are numbers, like 1240.00."
        }
        if total.trimmedOrNil == nil { return "Fill in the bill’s total." }
        return nil
    }

    /// Only the fields that differ from what was read.
    func changes(from read: SmartInboxBillFields?) -> [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        func text(_ key: String, _ value: String, _ was: String?) {
            let now = value.trimmedOrNil
            guard now != was?.trimmedOrNil else { return }
            out[key] = now.map(JSONValue.string) ?? .null
        }
        func money(_ key: String, _ value: String, _ was: Decimal?) {
            let now = Self.parse(value)
            guard now != was else { return }
            out[key] = now.map { .number(NSDecimalNumber(decimal: $0).doubleValue) } ?? .null
        }
        text("number", number, read?.number)
        text("invoice_date", invoiceDate, read?.invoiceDate)
        text("due_date", dueDate, read?.dueDate)
        money("net", net, read?.net)
        money("vat", vat, read?.vat)
        money("total", total, read?.total)
        return out
    }
}

// MARK: - Next steps

/// The one-tap actions on a step (kept by the server as feedback).
enum SmartInboxStepAction: String, Sendable, CaseIterable {
    case done, notRelevant = "not_relevant", snooze, opened, called, sentDraft = "sent_draft", madeQuote = "made_quote"
    case recordedBill = "recorded_bill"
}

/// One thing to do: a conversation waiting on me, a follow-up the rules found, or a bill.
struct SmartInboxStep: Decodable, Sendable, Equatable, Identifiable {
    struct Link: Decodable, Sendable, Equatable {
        var type: String?
        var uuid: String?
        var url: String?
    }

    struct Contact: Decodable, Sendable, Equatable {
        var name: String?
        var email: String?
        var phone: String?
    }

    /// "quote_quiet:<uuid>": sent back with feedback.
    var key: String
    /// waiting | lead_step | bill | quote_quiet | quote_expiring | hot_lead | paid_not_sent | reorder
    var kind: String
    /// Waiting conversations: the conversation's uuid.
    var uuid: String?
    var title: String?
    var why: String?
    var summary: String?
    /// "£1,240.00"
    var amount: String?
    var dueAt: Date?
    var overdue: Bool
    /// Waiting conversations: given to me (not just unassigned).
    var mine: Bool
    var draftReady: Bool
    var link: Link?
    var contact: Contact?
    var actions: [String]
    /// Bills: the bill as on a conversation.
    var suggestion: String?
    var warnings: [SmartInboxBillWarning]
    var from: String?
    var threadUuid: String?
    var status: String?
    var error: String?

    var id: String { key }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.decodeFlexibleString(forKey: .key) ?? UUID().uuidString
        kind = c.decodeFlexibleString(forKey: .kind) ?? key.split(separator: ":").first.map(String.init) ?? "step"
        uuid = c.decodeFlexibleString(forKey: .uuid)
        title = c.decodeFlexibleString(forKey: .title)
        why = c.decodeFlexibleString(forKey: .why)
        summary = c.decodeFlexibleString(forKey: .summary)
        amount = c.decodeFlexibleString(forKey: .amount)
        dueAt = c.decodeDate(forKey: .dueAt)
        overdue = c.decodeFlexibleBool(forKey: .overdue) ?? false
        mine = c.decodeFlexibleBool(forKey: .mine) ?? false
        draftReady = c.decodeFlexibleBool(forKey: .draftReady) ?? false
        link = try? c.decodeIfPresent(Link.self, forKey: .link)
        contact = try? c.decodeIfPresent(Contact.self, forKey: .contact)
        actions = c.decodeLossyArray(String.self, forKey: .actions)
        suggestion = c.decodeFlexibleString(forKey: .suggestion)
        warnings = c.decodeLossyArray(SmartInboxBillWarning.self, forKey: .warnings)
        from = c.decodeFlexibleString(forKey: .from)
        threadUuid = c.decodeFlexibleString(forKey: .threadUuid)
        status = c.decodeFlexibleString(forKey: .status)
        error = c.decodeFlexibleString(forKey: .error)
    }

    enum CodingKeys: String, CodingKey {
        case key, kind, uuid, title, why, summary, amount, dueAt, overdue, mine, draftReady, link, contact, actions
        case suggestion, warnings, from, threadUuid, status, error
    }

    func allows(_ action: SmartInboxStepAction) -> Bool { actions.contains(action.rawValue) }

    /// What the row says.
    var headline: String {
        if kind == "bill" {
            if let suggestion = suggestion?.trimmedOrNil { return suggestion }
            return "A bill\(from.map { " from \($0)" } ?? "") couldn’t be read"
        }
        return title?.trimmedOrNil ?? "Something to do"
    }

    /// The line under it.
    var detail: String? {
        if kind == "waiting" { return summary?.trimmedOrNil }
        if kind == "bill", status == "failed" { return error?.trimmedOrNil ?? why?.trimmedOrNil }
        return why?.trimmedOrNil ?? summary?.trimmedOrNil
    }

    /// Needs doing first: late, or a bill with a warning.
    var urgent: Bool { overdue || (kind == "bill" && !warnings.isEmpty) }

    var systemImage: String {
        switch kind {
        case "waiting": "envelope"
        case "lead_step": "calendar.badge.clock"
        case "bill": "doc.text"
        case "quote_quiet": "doc.text.magnifyingglass"
        case "quote_expiring": "alarm"
        case "hot_lead": "flame"
        case "paid_not_sent": "shippingbox"
        case "reorder": "arrow.triangle.2.circlepath"
        default: "checklist"
        }
    }

    /// The conversation it is about (waiting conversations and bills).
    var conversationUuid: String? {
        if kind == "waiting" { return uuid ?? link?.uuid }
        if kind == "bill" { return threadUuid ?? link?.uuid }
        return link?.type == "inbox_thread" ? link?.uuid : nil
    }
}

/// The lead AI's next best action, from the lead's latest analysis.
struct SmartInboxNextBestAction: Decodable, Sendable, Equatable {
    var action: String?
    var label: String
    var reason: String?
    var when: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        action = c.decodeFlexibleString(forKey: .action)
        label = c.decodeFlexibleString(forKey: .label) ?? ""
        reason = c.decodeFlexibleString(forKey: .reason)
        when = c.decodeFlexibleString(forKey: .when)
    }

    enum CodingKeys: String, CodingKey { case action, label, reason, when }
}

/// A lead step for today or overdue, with the AI's next best action.
struct SmartInboxLeadStep: Decodable, Sendable, Equatable, Identifiable {
    var uuid: String
    var name: String
    var companyName: String?
    var nextActionType: String?
    var nextActionAt: Date?
    var phone: String?
    var email: String?
    var nextBestAction: SmartInboxNextBestAction?

    var id: String { uuid }
    var key: String { "lead_step:\(uuid)" }
    var overdue: Bool { nextActionAt.map { $0 < Date() } ?? false }

    /// "Call Sarah Step" / "Follow up Sarah Step".
    var headline: String {
        let verb: String = switch nextActionType {
        case "call": "Call"
        case "email": "Email"
        case "meeting": "Meet"
        case "quote": "Send a quote to"
        case "follow_up", nil: "Follow up"
        default: Formatters.humanize(nextActionType)
        }
        return "\(verb) \(name)"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        let full = [c.decodeFlexibleString(forKey: .firstName) ?? "", c.decodeFlexibleString(forKey: .lastName) ?? ""]
            .joined(separator: " ").trimmingCharacters(in: .whitespaces)
        companyName = c.decodeFlexibleString(forKey: .companyName)
        name = full.isEmpty ? (companyName ?? c.decodeFlexibleString(forKey: .email) ?? "a lead") : full
        nextActionType = c.decodeFlexibleString(forKey: .nextActionType)
        nextActionAt = c.decodeDate(forKey: .nextActionAt)
        phone = c.decodeFlexibleString(forKey: .phone)
        email = c.decodeFlexibleString(forKey: .email)
        nextBestAction = try? c.decodeIfPresent(SmartInboxNextBestAction.self, forKey: .nextBestAction)
        if nextBestAction?.label.trimmedOrNil == nil { nextBestAction = nil }
    }

    enum CodingKeys: String, CodingKey {
        case uuid, firstName, lastName, companyName, nextActionType, nextActionAt, phone, email, nextBestAction
    }
}

/// `GET /api/v2/me/steps`: everything this person should do now. Each part only with its permission.
struct SmartInboxMySteps: Decodable, Sendable, Equatable {
    struct Leads: Decodable, Sendable, Equatable {
        var overdue: [SmartInboxLeadStep]
        var today: [SmartInboxLeadStep]
        var meetings: [Meeting]

        struct Meeting: Decodable, Sendable, Equatable, Identifiable {
            var uuid: String
            var subject: String?
            var startsAt: Date?
            var leadUuid: String?

            var id: String { uuid }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                uuid = try c.decode(String.self, forKey: .uuid)
                subject = c.decodeFlexibleString(forKey: .subject)
                startsAt = c.decodeDate(forKey: .startsAt)
                leadUuid = c.decodeFlexibleString(forKey: .leadUuid)
            }

            enum CodingKeys: String, CodingKey { case uuid, subject, startsAt, leadUuid }
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            overdue = c.decodeLossyArray(SmartInboxLeadStep.self, forKey: .overdue)
            today = c.decodeLossyArray(SmartInboxLeadStep.self, forKey: .today)
            meetings = c.decodeLossyArray(Meeting.self, forKey: .meetings)
        }

        enum CodingKeys: String, CodingKey { case overdue, today, meetings }
    }

    var waiting: [SmartInboxStep]
    /// Nil without `crm_leads` read.
    var leads: Leads?
    var followups: [SmartInboxStep]
    var bills: [SmartInboxStep]

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        waiting = c.decodeLossyArray(SmartInboxStep.self, forKey: .waiting)
        leads = try? c.decodeIfPresent(Leads.self, forKey: .leads)
        followups = c.decodeLossyArray(SmartInboxStep.self, forKey: .followups)
        bills = c.decodeLossyArray(SmartInboxStep.self, forKey: .bills)
    }

    enum CodingKeys: String, CodingKey { case waiting, leads, followups, bills }

    /// One row on the list: a step or a lead step.
    enum Row: Equatable, Identifiable, Sendable {
        case step(SmartInboxStep)
        case lead(SmartInboxLeadStep)

        var id: String {
            switch self {
            case .step(let s): s.key
            case .lead(let l): l.key
            }
        }
    }

    /// In the order to do them: late replies, late lead steps, other replies, today's lead steps, follow-ups, bills.
    var rows: [Row] {
        var out: [Row] = []
        out += waiting.filter(\.overdue).map(Row.step)
        out += (leads?.overdue ?? []).map(Row.lead)
        out += waiting.filter { !$0.overdue }.map(Row.step)
        out += (leads?.today ?? []).map(Row.lead)
        out += followups.map(Row.step)
        out += bills.map(Row.step)
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    var waitingCount: Int { waiting.count }
}

/// `POST /api/v2/me/steps/feedback`.
struct SmartInboxStepFeedbackBody: Encodable, Sendable {
    let key: String
    let action: String
    var preset: String?
}

// MARK: - The morning briefing

/// One morning briefing: one per person per day, in their own time zone.
struct SmartInboxBriefing: Decodable, Sendable, Equatable, Identifiable {
    var uuid: String
    /// YYYY-MM-DD, the person's own day.
    var date: String?
    /// sent | empty | failed | building
    var status: String
    /// What was sent: the AI's wording when it passed the checks, else the plain lines.
    var lines: [String]
    /// The plain facts.
    var factsLines: [String]
    /// ai | plain
    var wordedBy: String?
    var sentAt: Date?
    var read: Bool

    var id: String { uuid }
    var wordedByAI: Bool { wordedBy == "ai" }
    var day: Date? { date.flatMap(APIDate.parse) }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        date = c.decodeFlexibleString(forKey: .date)
        status = c.decodeFlexibleString(forKey: .status) ?? "sent"
        lines = c.decodeLossyArray(String.self, forKey: .lines).filter { $0.trimmedOrNil != nil }
        factsLines = c.decodeLossyArray(String.self, forKey: .factsLines).filter { $0.trimmedOrNil != nil }
        wordedBy = c.decodeFlexibleString(forKey: .wordedBy)
        sentAt = c.decodeDate(forKey: .sentAt)
        read = c.decodeFlexibleBool(forKey: .read) ?? false
    }

    enum CodingKeys: String, CodingKey { case uuid, date, status, lines, factsLines, wordedBy, sentAt, read }

    /// Its day in its time zone ("2026-12-12") is today there.
    func isToday(in zone: String?) -> Bool {
        guard let date else { return false }
        return date == Self.today(in: zone)
    }

    /// Today's date (YYYY-MM-DD) in a time zone.
    static func today(in zone: String?, now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone.flatMap(TimeZone.init(identifier:)) ?? .current
        let d = calendar.dateComponents([.year, .month, .day], from: now)
        return String(format: "%04d-%02d-%02d", d.year ?? 2000, d.month ?? 1, d.day ?? 1)
    }
}

/// My briefing settings.
struct SmartInboxBriefingPrefs: Codable, Sendable, Equatable {
    var enabled = true
    /// HH:MM, local time.
    var time = "07:30"
    var push = true
    var email = false
    /// nil: the workspace's working-hours zone.
    var timezone: String?
    /// The zone in use (read only).
    var zone = "Europe/London"
    /// An owner or admin switched briefings off for the workspace (read only).
    var workspaceEnabled = true

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = c.decodeFlexibleBool(forKey: .enabled) ?? true
        time = c.decodeFlexibleString(forKey: .time)?.trimmedOrNil ?? "07:30"
        push = c.decodeFlexibleBool(forKey: .push) ?? true
        email = c.decodeFlexibleBool(forKey: .email) ?? false
        timezone = c.decodeFlexibleString(forKey: .timezone)?.trimmedOrNil
        zone = c.decodeFlexibleString(forKey: .zone)?.trimmedOrNil ?? timezone ?? "Europe/London"
        workspaceEnabled = c.decodeFlexibleBool(forKey: .workspaceEnabled) ?? true
    }

    /// Only what a person can change; a null time zone means the workspace's.
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(time, forKey: .time)
        try c.encode(push, forKey: .push)
        try c.encode(email, forKey: .email)
        if let timezone { try c.encode(timezone, forKey: .timezone) } else { try c.encodeNil(forKey: .timezone) }
    }

    enum CodingKeys: String, CodingKey { case enabled, time, push, email, timezone, zone, workspaceEnabled }

    /// "07:30" ↔ a date today, for the time picker.
    var timeAsDate: Date {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(bySettingHour: parts.first ?? 7, minute: parts.count > 1 ? parts[1] : 30, second: 0, of: Date()) ?? Date()
    }

    static func hhmm(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 7, c.minute ?? 30)
    }

    var isOff: Bool { !enabled || !workspaceEnabled }
}

/// `GET /api/v2/me/briefing?preview=1`.
struct SmartInboxBriefingAnswer: Decodable, Sendable, Equatable {
    struct Preview: Decodable, Sendable, Equatable {
        var lines: [String]
        var empty: Bool

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            lines = c.decodeLossyArray(String.self, forKey: .lines).filter { $0.trimmedOrNil != nil }
            empty = c.decodeFlexibleBool(forKey: .empty) ?? lines.isEmpty
        }

        enum CodingKeys: String, CodingKey { case lines, empty }
    }

    var latest: SmartInboxBriefing?
    var settings: SmartInboxBriefingPrefs
    var preview: Preview?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        latest = try? c.decodeIfPresent(SmartInboxBriefing.self, forKey: .latest)
        settings = (try? c.decodeIfPresent(SmartInboxBriefingPrefs.self, forKey: .settings)) ?? SmartInboxBriefingPrefs()
        preview = try? c.decodeIfPresent(Preview.self, forKey: .preview)
    }

    enum CodingKeys: String, CodingKey { case latest, settings, preview }

    /// This morning's briefing, when it has been sent (in the person's own time zone).
    var todays: SmartInboxBriefing? {
        guard let latest, latest.status == "sent", latest.isToday(in: settings.zone) else { return nil }
        return latest
    }

    /// What the card shows: this morning's briefing, else what it would say now.
    var lines: [String] { todays?.lines ?? preview?.lines ?? [] }
    var isEmpty: Bool { todays.map { $0.lines.isEmpty } ?? (preview?.empty ?? true) }
}

// MARK: - AutoPilot

/// Progress towards AutoPilot: the last `needed` sorting decisions by people, at least 98% kept, none turned down.
struct SmartInboxAutopilotProgress: Decodable, Sendable, Equatable {
    var earned = false
    var checked = 0
    var needed = 50
    /// 0–1.
    var rate: Double = 0
    var declines = 0
    var reversals = 0
    /// INBOX_AUTOSEND=off on the server: nothing is sent whatever the setting.
    var switchedOff = false

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        earned = c.decodeFlexibleBool(forKey: .earned) ?? false
        checked = c.decodeFlexibleInt(forKey: .checked) ?? 0
        needed = c.decodeFlexibleInt(forKey: .needed) ?? 50
        rate = c.decodeFlexibleDecimal(forKey: .rate).map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
        declines = c.decodeFlexibleInt(forKey: .declines) ?? 0
        reversals = c.decodeFlexibleInt(forKey: .reversals) ?? 0
        switchedOff = c.decodeFlexibleBool(forKey: .switchedOff) ?? false
    }

    enum CodingKeys: String, CodingKey { case earned, checked, needed, rate, declines, reversals, switchedOff }

    /// One sentence for the settings.
    var text: String {
        if switchedOff { return "AutoPilot is switched off on this server, so nothing is sent whatever you choose." }
        if earned { return "AutoPilot is earned: the last \(needed) sorting decisions people checked were kept." }
        var line = "AutoPilot is earned after \(needed) sorting decisions checked by people, at least 98% kept and none "
            + "turned down or undone. So far: \(checked) of \(needed)"
        if checked > 0 { line += ", \(Int((rate * 100).rounded()))% kept" }
        if declines + reversals > 0 { line += ", with one turned down or undone (it starts counting again after that)" }
        return line + "."
    }
}

/// The acknowledgement AutoPilot may send (the business's own words; code fills in the two blanks).
enum SmartInboxAck {
    static let limit = 1_000
    static let sampleName = "Sarah"
    static let sampleReplyBy = "2pm today"

    /// What's wrong with the text, in plain words (the server checks the same), or nil.
    static func problem(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "The thank-you email can’t be empty." }
        if t.count > limit { return "The thank-you email can be \(limit.formatted()) characters at most." }
        if !t.contains("{reply_by}") { return "Say when you’ll reply: keep {reply_by} in the thank-you email." }
        if t.range(of: #"https?://|www\."#, options: [.regularExpression, .caseInsensitive]) != nil {
            return "No links in the thank-you email, please: it goes to people you haven’t met yet."
        }
        let blanks = (try? NSRegularExpression(pattern: #"\{[^}]*\}"#))?
            .matches(in: t, range: NSRange(t.startIndex..., in: t))
            .compactMap { Range($0.range, in: t).map { String(t[$0]) } } ?? []
        if blanks.contains(where: { $0 != "{first_name}" && $0 != "{reply_by}" }) {
            return "Only {first_name} and {reply_by} can be filled in."
        }
        return nil
    }

    /// The text as Sarah would read it.
    static func preview(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "{first_name}", with: sampleName)
            .replacingOccurrences(of: "{reply_by}", with: sampleReplyBy)
    }
}

// MARK: - Measures

/// `GET /api/v2/inbox/measures?days=30`.
struct SmartInboxMeasures: Decodable, Sendable, Equatable {
    struct Coverage: Decodable, Sendable, Equatable {
        var replies = 0, fromOpsapi = 0, fromMailbox = 0
        var rate: Double?
    }

    struct FirstReply: Decodable, Sendable, Equatable {
        var count = 0
        var medianMinutes: Double?
        var medianText: String?
        var onTime = 0
        var onTimeRate: Double?
        var targetMinutes: Int?
    }

    struct Lost: Decodable, Sendable, Equatable {
        struct Example: Decodable, Sendable, Equatable, Identifiable {
            var uuid: String
            var subject: String?
            var from: String?
            var createdAt: Date?

            var id: String { uuid }
        }

        var count = 0
        var target = 0
        var afterDays = 2
        var examples: [Example] = []
    }

    struct Accuracy: Decodable, Sendable, Equatable {
        var agreed = 0, changed = 0
        var rate: Double?
    }

    struct Cost: Decodable, Sendable, Equatable {
        struct Day: Decodable, Sendable, Equatable, Identifiable {
            var day: String
            var cost: Double
            var calls: Int

            var id: String { day }
            var date: Date? { APIDate.parse(day) }
        }

        var total: Double = 0
        var calls = 0
        var averagePerDay: Double = 0
        var dailyCap: Double = 0
        var perDay: [Day] = []
    }

    var days = 30
    var coverage = Coverage()
    var firstReply = FirstReply()
    var lost = Lost()
    var accuracy = Accuracy()
    var cost = Cost()

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        days = c.decodeFlexibleInt(forKey: .days) ?? 30
        if let o = try? c.nestedContainer(keyedBy: AnyKey.self, forKey: .coverage) {
            coverage.replies = o.int("replies")
            coverage.fromOpsapi = o.int("from_opsapi", "fromOpsapi")
            coverage.fromMailbox = o.int("from_mailbox", "fromMailbox")
            coverage.rate = o.double("rate")
        }
        if let o = try? c.nestedContainer(keyedBy: AnyKey.self, forKey: .firstReply) {
            firstReply.count = o.int("count")
            firstReply.medianMinutes = o.double("median_minutes", "medianMinutes")
            firstReply.medianText = o.string("median_text", "medianText")
            firstReply.onTime = o.int("on_time", "onTime")
            firstReply.onTimeRate = o.double("on_time_rate", "onTimeRate")
            firstReply.targetMinutes = o.double("target_minutes", "targetMinutes").map { Int($0) }
        }
        if let o = try? c.nestedContainer(keyedBy: AnyKey.self, forKey: .lost) {
            lost.count = o.int("count")
            lost.target = o.int("target")
            lost.afterDays = o.double("after_days", "afterDays").map { Int($0) } ?? 2
            lost.examples = o.examples()
        }
        if let o = try? c.nestedContainer(keyedBy: AnyKey.self, forKey: .accuracy) {
            accuracy.agreed = o.int("agreed")
            accuracy.changed = o.int("changed")
            accuracy.rate = o.double("rate")
        }
        if let o = try? c.nestedContainer(keyedBy: AnyKey.self, forKey: .cost) {
            cost.total = o.double("total") ?? 0
            cost.calls = o.int("calls")
            cost.averagePerDay = o.double("average_per_day", "averagePerDay") ?? 0
            cost.dailyCap = o.double("daily_cap", "dailyCap") ?? 0
            cost.perDay = o.perDay()
        }
    }

    enum CodingKeys: String, CodingKey { case days, coverage, firstReply, lost, accuracy, cost }

    static func percent(_ rate: Double?) -> String? { rate.map { "\(Int(($0 * 100).rounded()))%" } }

    /// "$0.03".
    static func dollars(_ value: Double) -> String {
        value > 0 && value < 0.01 ? "under $0.01" : String(format: "$%.2f", value)
    }
}

/// Keys as they come (the nested maps above are read by their wire names, whatever the decoder's key strategy).
private struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

private extension KeyedDecodingContainer where Key == AnyKey {
    func value(_ names: [String]) -> AnyKey? {
        names.lazy.map(AnyKey.init(stringValue:)).first { contains($0) }
    }

    func int(_ names: String...) -> Int {
        guard let key = value(names) else { return 0 }
        return decodeFlexibleInt(forKey: key) ?? 0
    }

    func double(_ names: String...) -> Double? {
        guard let key = value(names) else { return nil }
        return decodeFlexibleDecimal(forKey: key).map { NSDecimalNumber(decimal: $0).doubleValue }
    }

    func string(_ names: String...) -> String? {
        guard let key = value(names) else { return nil }
        return decodeFlexibleString(forKey: key)
    }

    func examples() -> [SmartInboxMeasures.Lost.Example] {
        guard let key = value(["examples"]) else { return [] }
        return decodeLossyArray(SmartInboxMeasures.Lost.Example.self, forKey: key)
    }

    func perDay() -> [SmartInboxMeasures.Cost.Day] {
        guard let key = value(["per_day", "perDay"]) else { return [] }
        return decodeLossyArray(SmartInboxMeasures.Cost.Day.self, forKey: key)
    }
}

extension SmartInboxMeasures.Lost.Example {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        subject = c.decodeFlexibleString(forKey: .subject)
        from = c.decodeFlexibleString(forKey: .from)
        createdAt = c.decodeDate(forKey: .createdAt)
    }

    enum CodingKeys: String, CodingKey { case uuid, subject, from, createdAt }
}

extension SmartInboxMeasures.Cost.Day {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = c.decodeFlexibleString(forKey: .day) ?? ""
        cost = c.decodeFlexibleDecimal(forKey: .cost).map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
        calls = c.decodeFlexibleInt(forKey: .calls) ?? 0
    }

    enum CodingKeys: String, CodingKey { case day, cost, calls }
}
