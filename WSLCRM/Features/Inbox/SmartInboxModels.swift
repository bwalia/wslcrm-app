import Foundation

// Smart Inbox models, from opsapi lapis/queries/InboxQueries.lua (routes/inbox.lua, docs/SMART_INBOX.md).
// - Everything is `{ success, data, meta? }`.
// - An empty list inside a JSON map can arrive as `{}` (`details.wants.products`), and a missing value is left out,
//   so lists and maps decode leniently and every field is optional.
// - `flags` mixes true/false markers with one text warning (`lookalike`).

/// Where an email belongs. The server's six routes.
enum SmartInboxRoute: String, CaseIterable, Sendable, Identifiable, Hashable {
    case enquiry, customer, supplier, bill, other, spam

    var id: String { rawValue }

    var label: String {
        switch self {
        case .enquiry: "Enquiry"
        case .customer: "Customer"
        case .supplier: "Supplier"
        case .bill: "Bill"
        case .other: "Other"
        case .spam: "Spam"
        }
    }

    /// One line for "File as…".
    var help: String {
        switch self {
        case .enquiry: "Someone who might buy from you."
        case .customer: "Someone who already buys from you."
        case .supplier: "A business you buy from."
        case .bill: "An invoice or bill for you to pay."
        case .other: "Anything else: newsletters, notices, receipts."
        case .spam: "Junk, or a scam."
        }
    }

    var systemImage: String {
        switch self {
        case .enquiry: "bubble.left.and.text.bubble.right"
        case .customer: "person.crop.circle.badge.checkmark"
        case .supplier: "shippingbox"
        case .bill: "doc.text"
        case .other: "archivebox"
        case .spam: "nosign"
        }
    }

    var tone: Tone {
        switch self {
        case .enquiry: .success
        case .customer: .info
        case .supplier: .progress
        case .bill: .warning
        case .other: .neutral
        case .spam: .danger
        }
    }
}

/// The folders at the top of the Inbox (the server's `tab`).
enum SmartInboxFolder: String, CaseIterable, Sendable, Identifiable, Hashable {
    case needsYou = "needs_you", waiting, mine, enquiry, customer, supplier, bill, other, spam, snoozed, done

    var id: String { rawValue }

    var label: String {
        switch self {
        case .needsYou: "Needs you"
        case .waiting: "Waiting on you"
        case .mine: "Mine"
        case .enquiry: "Enquiries"
        case .customer: "Customers"
        case .supplier: "Suppliers"
        case .bill: "Bills"
        case .other: "Other"
        case .spam: "Possible spam"
        case .snoozed: "Snoozed"
        case .done: "Done"
        }
    }

    var systemImage: String {
        switch self {
        case .needsYou: "tray"
        case .waiting: "clock.badge.exclamationmark"
        case .mine: "person.crop.circle"
        case .snoozed: "moon.zzz"
        case .done: "checkmark.circle"
        default: SmartInboxRoute(rawValue: rawValue)?.systemImage ?? "tray"
        }
    }

    var empty: String {
        switch self {
        case .needsYou: "Nothing needs you right now. New emails that need a decision show here."
        case .waiting: "Nobody is waiting for a reply from you. When someone emails and it’s your turn to answer, it shows "
            + "here, the most overdue first."
        case .mine: "Nothing is given to you. When someone gives you a conversation, it shows here."
        case .enquiry: "No enquiries waiting. When someone asks about buying from you, it shows here."
        case .customer: "No open emails from customers."
        case .supplier: "No open emails from suppliers."
        case .bill: "No bills waiting. Invoices you receive by email show here."
        case .other: "Nothing else here. Newsletters, notices and receipts go here."
        case .spam: "No possible spam. Anything that looks like junk or a scam goes here for you to check."
        case .snoozed: "Nothing snoozed. Snooze a conversation to hide it until later; it comes back by itself."
        case .done: "Nothing marked done yet. Tap Done on a conversation when you have dealt with it."
        }
    }

    /// How many are in it (Done has no count).
    func count(in counts: SmartInboxCounts?) -> Int? {
        guard let counts else { return nil }
        switch self {
        case .needsYou: return counts.needsYou
        case .waiting: return counts.waiting
        case .mine: return counts.mine
        case .enquiry: return counts.enquiry
        case .customer: return counts.customer
        case .supplier: return counts.supplier
        case .bill: return counts.bill
        case .other: return counts.other
        case .spam: return counts.spam
        case .snoozed: return counts.snoozed
        case .done: return nil
        }
    }
}

/// The warnings that make a person look (`lookalike` is shown on its own: it's the serious one).
enum SmartInboxWarning: String, CaseIterable, Sendable {
    case complaint, legal, refund, dataRequest = "data_request", vulnerable, injection, needsHuman = "needs_human"

    var label: String {
        switch self {
        case .complaint: "Complaint"
        case .legal: "Legal"
        case .refund: "Refund"
        case .dataRequest: "Data request"
        case .vulnerable: "Needs care"
        case .injection: "Suspicious wording"
        case .needsHuman: "Needs a person"
        }
    }

    var text: String {
        switch self {
        case .complaint: "This looks like a complaint. Reply with care."
        case .legal: "This mentions legal matters. A person should decide what to do."
        case .refund: "This asks for a refund or money back."
        case .dataRequest: "This asks about personal data (for example, a copy of their data or to delete it). "
            + "There are time limits on these."
        case .vulnerable: "The sender may be in a difficult situation. Reply with care."
        case .injection: "This email contains wording that tries to instruct the AI. It was ignored, but treat the "
            + "email with care."
        case .needsHuman: "The AI thinks a person should look at this one."
        }
    }
}

/// True/false markers and the text warnings: `lookalike` ("acme-suppl1es.co.uk (looks like acme-supplies.co.uk)")
/// and `unverifiedSender`, the address of someone you know the email claims to be from when their mail server didn't
/// confirm it (opsapi lib/mail-auth.lua): a possible forgery.
struct SmartInboxFlags: Decodable, Sendable, Equatable {
    var on: Set<String> = []
    var lookalike: String?
    var unverifiedSender: String?

    init(on: Set<String> = [], lookalike: String? = nil, unverifiedSender: String? = nil) {
        self.on = on
        self.lookalike = lookalike
        self.unverifiedSender = unverifiedSender
    }

    init(from decoder: Decoder) throws {
        guard let map = try? decoder.singleValueContainer().decode([String: JSONValue].self) else { return }
        for (key, value) in map {
            if case .bool(true) = value { on.insert(key) }
            if key == "lookalike", let text = value.stringValue?.trimmingCharacters(in: .whitespaces), !text.isEmpty {
                lookalike = text
            }
            if key == "unverified_sender", let text = value.stringValue?.trimmingCharacters(in: .whitespaces), !text.isEmpty {
                unverifiedSender = text
            }
        }
    }

    var warnings: [SmartInboxWarning] { SmartInboxWarning.allCases.filter { on.contains($0.rawValue) } }
    var bulk: Bool { on.contains("bulk") }
    var budgetOut: Bool { on.contains("budget_out") }
}

struct SmartInboxNextStep: Decodable, Sendable, Equatable {
    var action: String?
    var text: String?
    /// The sentence from the email that justifies the step (kept only when the email really contains it).
    var why: String?
}

struct SmartInboxDetails: Decodable, Sendable, Equatable {
    struct Contact: Decodable, Sendable, Equatable {
        var name: String?
        var company: String?
        var phone: String?

        var isEmpty: Bool { name == nil && company == nil && phone == nil }
    }

    struct Wants: Decodable, Sendable, Equatable {
        var products: [String] = []
        var quantity: String?
        var date: String?
        var postcode: String?
        var budget: String?

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            products = c.decodeLossyArray(String.self, forKey: .products).filter { !$0.isEmpty }
            quantity = c.decodeFlexibleString(forKey: .quantity)
            date = c.decodeFlexibleString(forKey: .date)
            postcode = c.decodeFlexibleString(forKey: .postcode)
            budget = c.decodeFlexibleString(forKey: .budget)
        }

        enum CodingKeys: String, CodingKey { case products, quantity, date, postcode, budget }

        var isEmpty: Bool { products.isEmpty && quantity == nil && date == nil && postcode == nil && budget == nil }
    }

    var intent: String?
    var urgency: String?
    var sentiment: String?
    var contact: Contact?
    var wants: Wants?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        intent = c.decodeFlexibleString(forKey: .intent)
        urgency = c.decodeFlexibleString(forKey: .urgency)
        sentiment = c.decodeFlexibleString(forKey: .sentiment)
        contact = try? c.decodeIfPresent(Contact.self, forKey: .contact)
        wants = try? c.decodeIfPresent(Wants.self, forKey: .wants)
    }

    enum CodingKeys: String, CodingKey { case intent, urgency, sentiment, contact, wants }
}

/// Why the mode stepped down for this conversation ("Sensitive (complaint): a person decides.").
struct SmartInboxModeReason: Decodable, Sendable, Equatable {
    var key: String?
    var cap: String?
    var message: String?
}

struct SmartInboxLeadRef: Decodable, Sendable, Equatable {
    var uuid: String
    var name: String?
    var status: String?
    /// The workspace's word for the lead's stage ("New", "Talking").
    var stageLabel: String?
    /// The lead's one next step (leads one screen); nil from an older server.
    var next: LeadNow?

    init(uuid: String, name: String? = nil, status: String? = nil, stageLabel: String? = nil, next: LeadNow? = nil) {
        self.uuid = uuid
        self.name = name
        self.status = status
        self.stageLabel = stageLabel
        self.next = next
    }

    enum CodingKeys: String, CodingKey { case uuid, name, status, stageLabel, next }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        name = c.decodeFlexibleString(forKey: .name)
        status = c.decodeFlexibleString(forKey: .status)
        stageLabel = c.decodeFlexibleString(forKey: .stageLabel)
        next = try? c.decodeIfPresent(LeadNow.self, forKey: .next)
    }
}

struct SmartInboxMailboxRef: Decodable, Sendable, Equatable {
    var name: String?
    var email: String?
}

/// One conversation, as the list shows it.
struct SmartInboxThread: Decodable, Sendable, Identifiable, Equatable {
    var uuid: String
    var subject: String?
    var contactEmail: String?
    var contactName: String?
    /// nil while it is being sorted.
    var route: SmartInboxRoute?
    var routeReason: String?
    /// 0–1.
    var routeConfidence: Double?
    var decidedBy: String?
    var state: String
    var needsReview: Bool
    var priority: Int
    var summary: String?
    var nextStep: SmartInboxNextStep?
    var details: SmartInboxDetails?
    var flags: SmartInboxFlags
    var mode: String?
    var modeReasons: [SmartInboxModeReason]
    var messageCount: Int
    var unread: Bool
    /// Brought in from before the mailbox was connected: sorted, never acted on.
    var imported: Bool
    var lastInAt: Date?
    var snippet: String?
    var lead: SmartInboxLeadRef?
    /// The AI is still reading it.
    var sorting: Bool
    var mailbox: SmartInboxMailboxRef?
    var createdAt: Date?
    /// When a reply is due (working hours); only while it waits on you.
    var replyDueAt: Date?
    /// The reply is late.
    var overdue: Bool
    var assignee: SmartInboxPerson?
    /// While snoozed: when it comes back.
    var snoozedUntil: Date?
    /// You have replied since their last email.
    var answered: Bool
    /// The AI's reply draft: queued | running | ready | failed (nil: none asked for).
    var draftStatus: String?

    var id: String { uuid }
    var isDone: Bool { state == "done" }
    var isSnoozed: Bool { state == "snoozed" }
    var waitingOnUs: Bool { state == "waiting_us" }

    /// "Sarah Jones", else the address.
    var senderName: String {
        contactName?.trimmedOrNil ?? contactEmail?.trimmedOrNil ?? "Unknown sender"
    }

    var title: String { subject?.trimmedOrNil ?? "(no subject)" }

    /// The AI's line, else the start of the newest email.
    var preview: String? { summary?.trimmedOrNil ?? snippet?.trimmedOrNil }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        subject = c.decodeFlexibleString(forKey: .subject)
        contactEmail = c.decodeFlexibleString(forKey: .contactEmail)
        contactName = c.decodeFlexibleString(forKey: .contactName)
        route = c.decodeFlexibleString(forKey: .route).flatMap(SmartInboxRoute.init(rawValue:))
        routeReason = c.decodeFlexibleString(forKey: .routeReason)
        routeConfidence = c.decodeFlexibleDecimal(forKey: .routeConfidence).map { NSDecimalNumber(decimal: $0).doubleValue }
        decidedBy = c.decodeFlexibleString(forKey: .decidedBy)
        state = c.decodeFlexibleString(forKey: .state) ?? "open"
        needsReview = c.decodeFlexibleBool(forKey: .needsReview) ?? false
        priority = c.decodeFlexibleInt(forKey: .priority) ?? 0
        summary = c.decodeFlexibleString(forKey: .summary)
        nextStep = try? c.decodeIfPresent(SmartInboxNextStep.self, forKey: .nextStep)
        details = try? c.decodeIfPresent(SmartInboxDetails.self, forKey: .details)
        flags = (try? c.decodeIfPresent(SmartInboxFlags.self, forKey: .flags)) ?? SmartInboxFlags()
        mode = c.decodeFlexibleString(forKey: .mode)
        modeReasons = c.decodeLossyArray(SmartInboxModeReason.self, forKey: .modeReasons)
        messageCount = c.decodeFlexibleInt(forKey: .messageCount) ?? 0
        unread = c.decodeFlexibleBool(forKey: .unread) ?? false
        imported = c.decodeFlexibleBool(forKey: .imported) ?? false
        lastInAt = try? c.decodeIfPresent(Date.self, forKey: .lastInAt)
        snippet = c.decodeFlexibleString(forKey: .snippet)
        lead = try? c.decodeIfPresent(SmartInboxLeadRef.self, forKey: .lead)
        sorting = c.decodeFlexibleBool(forKey: .sorting) ?? false
        mailbox = try? c.decodeIfPresent(SmartInboxMailboxRef.self, forKey: .mailbox)
        createdAt = try? c.decodeIfPresent(Date.self, forKey: .createdAt)
        replyDueAt = try? c.decodeIfPresent(Date.self, forKey: .replyDueAt)
        overdue = c.decodeFlexibleBool(forKey: .overdue) ?? false
        assignee = try? c.decodeIfPresent(SmartInboxPerson.self, forKey: .assignee)
        snoozedUntil = try? c.decodeIfPresent(Date.self, forKey: .snoozedUntil)
        answered = c.decodeFlexibleBool(forKey: .answered) ?? false
        draftStatus = c.decodeFlexibleString(forKey: .draftStatus)
    }

    enum CodingKeys: String, CodingKey {
        case uuid, subject, contactEmail, contactName, route, routeReason, routeConfidence, decidedBy, state, needsReview
        case priority, summary, nextStep, details, flags, mode, modeReasons, messageCount, unread, imported, lastInAt
        case snippet, lead, sorting, mailbox, createdAt, replyDueAt, overdue, assignee, snoozedUntil, answered, draftStatus
    }
}

struct SmartInboxAttachment: Decodable, Sendable, Equatable {
    /// Its place in the email (0-based): `GET /api/v2/inbox/messages/:uuid/attachments/:index`.
    var index: Int?
    var name: String?
    var type: String?
    var size: Int?

    init(index: Int? = nil, name: String? = nil, type: String? = nil, size: Int? = nil) {
        self.index = index
        self.name = name
        self.type = type
        self.size = size
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = c.decodeFlexibleInt(forKey: .index)
        name = c.decodeFlexibleString(forKey: .name)
        type = c.decodeFlexibleString(forKey: .type)
        size = c.decodeFlexibleInt(forKey: .size)
    }

    enum CodingKeys: String, CodingKey { case index, name, type, size }

    var title: String { name?.trimmedOrNil ?? "Attachment" }
}

/// One email. The text is plain text: the app never shows an email's HTML.
struct SmartInboxMessage: Decodable, Sendable, Identifiable, Equatable {
    var uuid: String
    var direction: String
    var fromAddress: String?
    var fromName: String?
    var replyTo: String?
    var to: String?
    var cc: String?
    var subject: String?
    var receivedAt: Date?
    var bodyText: String?
    /// The text was removed after the retention period.
    var bodyRemoved: Bool
    var attachments: [SmartInboxAttachment]
    var senderVerified: Bool
    var aiStatus: String?
    /// Already in plain words (lib/ai-error-text).
    var aiError: String?
    var imported: Bool
    /// Who sent it from OpsAPI (outgoing mail only).
    var sentBy: SmartInboxPerson?

    var id: String { uuid }
    var isOutgoing: Bool { direction == "out" }
    var sender: String { fromName?.trimmedOrNil ?? fromAddress?.trimmedOrNil ?? "Unknown sender" }
    /// Phase 3: AutoPilot's thank-you email (the inbox sent it, not a person).
    var sentByAutoPilot: Bool { sentBy?.uuid == "autopilot" }

    /// The name shows an address on another domain ("accounts@bank.co.uk" <x@elsewhere.com>), a common trick.
    /// The same check as the web (ThreadPane nameShowsOtherDomain) and the server (parse.lua P.name_spoof).
    var nameShowsOtherAddress: Bool { Self.nameShowsOtherDomain(fromName, fromAddress) }

    static func nameShowsOtherDomain(_ name: String?, _ address: String?) -> Bool {
        guard let name, let address,
              let match = name.range(of: #"[^\s<>"'(),;:]+@([A-Za-z0-9.-]+\.[A-Za-z]{2,})"#, options: .regularExpression)
        else { return false }
        let found = name[match]
        guard let at = found.lastIndex(of: "@") else { return false }
        let shown = found[found.index(after: at)...].lowercased()
        guard let realAt = address.lastIndex(of: "@") else { return false }
        let real = address[address.index(after: realAt)...].lowercased()
        if shown.isEmpty || real.isEmpty { return false }
        return !(shown == real || shown.hasSuffix("." + real) || real.hasSuffix("." + shown))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        direction = c.decodeFlexibleString(forKey: .direction) ?? "in"
        fromAddress = c.decodeFlexibleString(forKey: .fromAddress)
        fromName = c.decodeFlexibleString(forKey: .fromName)
        replyTo = c.decodeFlexibleString(forKey: .replyTo)
        to = c.decodeFlexibleString(forKey: .to)
        cc = c.decodeFlexibleString(forKey: .cc)
        subject = c.decodeFlexibleString(forKey: .subject)
        receivedAt = try? c.decodeIfPresent(Date.self, forKey: .receivedAt)
        bodyText = c.decodeFlexibleString(forKey: .bodyText)
        bodyRemoved = c.decodeFlexibleBool(forKey: .bodyRemoved) ?? false
        attachments = c.decodeLossyArray(SmartInboxAttachment.self, forKey: .attachments)
        senderVerified = c.decodeFlexibleBool(forKey: .senderVerified) ?? false
        aiStatus = c.decodeFlexibleString(forKey: .aiStatus)
        aiError = c.decodeFlexibleString(forKey: .aiError)
        imported = c.decodeFlexibleBool(forKey: .imported) ?? false
        // An object ({uuid, name}), or (older answers) just a name.
        if let person = try? c.decodeIfPresent(SmartInboxPerson.self, forKey: .sentBy) {
            sentBy = person
        } else if let name = c.decodeFlexibleString(forKey: .sentBy) {
            sentBy = SmartInboxPerson(uuid: "", name: name)
        }
    }

    enum CodingKeys: String, CodingKey {
        case uuid, direction, fromAddress, fromName, replyTo, to, cc, subject, receivedAt, bodyText, bodyRemoved
        case attachments, senderVerified, aiStatus, aiError, imported, sentBy
    }
}

/// A record the conversation is filed on.
struct SmartInboxLink: Decodable, Sendable, Equatable, Identifiable {
    var type: String
    var uuid: String
    var label: String?

    var id: String { "\(type):\(uuid)" }

    var typeLabel: String {
        switch type {
        case "lead": "Lead"
        case "account": "Company"
        case "contact": "Contact"
        case "order": "Order"
        case "supplier": "Supplier"
        case "purchase_order": "Purchase order"
        default: Formatters.humanize(type)
        }
    }
}

/// What was suggested and what a person did (newest first).
struct SmartInboxDecision: Decodable, Sendable, Equatable {
    var action: String?
    var suggested: String?
    var suggestedBy: String?
    var final: String?
    var decidedBy: String?
    /// accept | change | decline | reverse | auto
    var outcome: String?
    var at: Date?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        action = c.decodeFlexibleString(forKey: .action)
        suggested = c.decodeFlexibleString(forKey: .suggested)
        suggestedBy = c.decodeFlexibleString(forKey: .suggestedBy)
        final = c.decodeFlexibleString(forKey: .final)
        decidedBy = c.decodeFlexibleString(forKey: .decidedBy)
        outcome = c.decodeFlexibleString(forKey: .outcome)
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
    }

    enum CodingKeys: String, CodingKey { case action, suggested, suggestedBy, final, decidedBy, outcome, at }
}

/// One conversation with its emails, links and history.
struct SmartInboxThreadDetail: Decodable, Sendable, Equatable {
    var thread: SmartInboxThread
    var messages: [SmartInboxMessage]
    var links: [SmartInboxLink]
    var decisions: [SmartInboxDecision]
    /// Only on the "make a lead" answer.
    var leadUuid: String?
    /// Internal notes for the team (never sent).
    var notes: [SmartInboxNote]
    /// Emails waiting out the undo time, going, or failed (sent ones are in `messages`).
    var outbox: [SmartInboxOutboxItem]
    /// The AI's reply draft, when one was asked for.
    var draft: SmartInboxDraft?
    /// How a reply would go (from which mailbox, to whom), or why it can't.
    var reply: SmartInboxReplyInfo?
    /// Phase 3: bills read from its PDF attachments.
    var bills: [SmartInboxBill]

    init(from decoder: Decoder) throws {
        thread = try SmartInboxThread(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        messages = c.decodeLossyArray(SmartInboxMessage.self, forKey: .messages)
            .sorted { ($0.receivedAt ?? .distantPast) < ($1.receivedAt ?? .distantPast) }
        links = c.decodeLossyArray(SmartInboxLink.self, forKey: .links)
        decisions = c.decodeLossyArray(SmartInboxDecision.self, forKey: .decisions)
        leadUuid = c.decodeFlexibleString(forKey: .leadUuid)
        notes = c.decodeLossyArray(SmartInboxNote.self, forKey: .notes)
        outbox = c.decodeLossyArray(SmartInboxOutboxItem.self, forKey: .outbox)
        draft = try? c.decodeIfPresent(SmartInboxDraft.self, forKey: .draft)
        reply = try? c.decodeIfPresent(SmartInboxReplyInfo.self, forKey: .reply)
        bills = c.decodeLossyArray(SmartInboxBill.self, forKey: .bills)
    }

    enum CodingKeys: String, CodingKey { case messages, links, decisions, leadUuid, notes, outbox, draft, reply, bills }

    /// AutoPilot's thank-you email, waiting to go (anyone who can update the inbox may stop it).
    var pendingAck: SmartInboxOutboxItem? { outbox.first { $0.autopilot && $0.isQueued } }

    /// The email a reply answers or a forward sends on: the newest from them, else the newest.
    var answeredMessage: SmartInboxMessage? { messages.last { !$0.isOutgoing } ?? messages.last }

    /// CoPilot made the lead by itself (the newest "make a lead" decision is `auto`), so it can be undone while
    /// nobody has worked on it (the server checks that part).
    var leadMadeByCoPilot: Bool {
        thread.lead != nil && decisions.first { $0.action == "create_lead" }?.outcome == "auto"
    }
}

struct SmartInboxCounts: Decodable, Sendable, Equatable {
    var needsYou = 0, enquiry = 0, customer = 0, supplier = 0, bill = 0, other = 0, spam = 0, unread = 0
    /// Waiting on you; of those, past their reply deadline; given to me; snoozed.
    var waiting = 0, overdue = 0, mine = 0, snoozed = 0

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        needsYou = c.decodeFlexibleInt(forKey: .needsYou) ?? 0
        enquiry = c.decodeFlexibleInt(forKey: .enquiry) ?? 0
        customer = c.decodeFlexibleInt(forKey: .customer) ?? 0
        supplier = c.decodeFlexibleInt(forKey: .supplier) ?? 0
        bill = c.decodeFlexibleInt(forKey: .bill) ?? 0
        other = c.decodeFlexibleInt(forKey: .other) ?? 0
        spam = c.decodeFlexibleInt(forKey: .spam) ?? 0
        unread = c.decodeFlexibleInt(forKey: .unread) ?? 0
        waiting = c.decodeFlexibleInt(forKey: .waiting) ?? 0
        overdue = c.decodeFlexibleInt(forKey: .overdue) ?? 0
        mine = c.decodeFlexibleInt(forKey: .mine) ?? 0
        snoozed = c.decodeFlexibleInt(forKey: .snoozed) ?? 0
    }

    enum CodingKeys: String, CodingKey {
        case needsYou, enquiry, customer, supplier, bill, other, spam, unread, waiting, overdue, mine, snoozed
    }

    var anyMail: Bool { needsYou + enquiry + customer + supplier + bill + other + spam > 0 }
}

/// The last 7 days (accuracy: the last 30 days of people checking the sorting).
struct SmartInboxScorecard: Decodable, Sendable, Equatable {
    struct AutoPilot: Decodable, Sendable, Equatable {
        var earned = false
        var checked = 0
        var needed = 50
        var rate: Double = 0

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            earned = c.decodeFlexibleBool(forKey: .earned) ?? false
            checked = c.decodeFlexibleInt(forKey: .checked) ?? 0
            needed = c.decodeFlexibleInt(forKey: .needed) ?? 50
            rate = c.decodeFlexibleDecimal(forKey: .rate).map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
        }

        enum CodingKeys: String, CodingKey { case earned, checked, needed, rate }
    }

    var emails = 0, enquiries = 0, leadsMade = 0, enquiriesWaiting = 0, agreed = 0, changed = 0
    /// 0–1, or nil until people have checked some.
    var accuracy: Double?
    var sortedFree = 0, sortedAI = 0, failed = 0, learned = 0
    /// US dollars.
    var aiCostToday: Double = 0
    var aiCallsToday = 0
    var autopilot = AutoPilot()

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        emails = c.decodeFlexibleInt(forKey: .emails) ?? 0
        enquiries = c.decodeFlexibleInt(forKey: .enquiries) ?? 0
        leadsMade = c.decodeFlexibleInt(forKey: .leadsMade) ?? 0
        enquiriesWaiting = c.decodeFlexibleInt(forKey: .enquiriesWaiting) ?? 0
        agreed = c.decodeFlexibleInt(forKey: .agreed) ?? 0
        changed = c.decodeFlexibleInt(forKey: .changed) ?? 0
        accuracy = c.decodeFlexibleDecimal(forKey: .accuracy).map { NSDecimalNumber(decimal: $0).doubleValue }
        sortedFree = c.decodeFlexibleInt(forKey: .sortedFree) ?? 0
        sortedAI = c.decodeFlexibleInt(forKey: .sortedAi) ?? 0
        failed = c.decodeFlexibleInt(forKey: .failed) ?? 0
        learned = c.decodeFlexibleInt(forKey: .learned) ?? 0
        aiCostToday = c.decodeFlexibleDecimal(forKey: .aiCostToday).map { NSDecimalNumber(decimal: $0).doubleValue } ?? 0
        aiCallsToday = c.decodeFlexibleInt(forKey: .aiCallsToday) ?? 0
        autopilot = (try? c.decodeIfPresent(AutoPilot.self, forKey: .autopilot)) ?? AutoPilot()
    }

    enum CodingKeys: String, CodingKey {
        // `sorted_ai` becomes `sortedAi` under convertFromSnakeCase.
        case emails, enquiries, leadsMade, enquiriesWaiting, agreed, changed, accuracy, sortedFree, sortedAi, failed
        case learned, aiCostToday, aiCallsToday, autopilot
    }
}

/// Bringing in older mail: queued, running, done or failed.
struct SmartInboxImport: Decodable, Sendable, Equatable {
    var status: String?
    var days: Int?
    /// Emails kept so far.
    var count: Int?
    var error: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.decodeFlexibleString(forKey: .status)
        days = c.decodeFlexibleInt(forKey: .days)
        count = c.decodeFlexibleInt(forKey: .count)
        error = c.decodeFlexibleString(forKey: .error)
    }

    enum CodingKeys: String, CodingKey { case status, days, count, error }

    var isBusy: Bool { status == "queued" || status == "running" }
}

/// A connected mailbox, as the Inbox sees it.
struct SmartInboxMailbox: Decodable, Sendable, Identifiable, Equatable {
    var uuid: String
    var name: String?
    var email: String?
    var provider: String
    /// "Keep every email for the Inbox" is on.
    var capture: Bool
    /// Only mail sent to these (empty: all of it).
    var addresses: [String]
    var reading: Bool
    var lastReadAt: Date?
    /// Already plain words.
    var problem: String?
    var needsReconnect: Bool
    /// New mail arrives in seconds (Gmail push).
    var push: Bool
    var importState: SmartInboxImport?
    /// Added under every email sent from OpsAPI with this mailbox.
    var signature: String?
    /// Replies sent straight from Gmail or Outlook are noticed (IMAP mailboxes: not).
    var seesSent: Bool

    var id: String { uuid }
    var title: String { name?.trimmedOrNil ?? email ?? "Mailbox" }
    /// "Sales <sales@acme.co.uk>".
    var fromLine: String {
        guard let email = email?.trimmedOrNil else { return title }
        guard let name = name?.trimmedOrNil, name != email else { return email }
        return "\(name) <\(email)>"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        name = c.decodeFlexibleString(forKey: .name)
        email = c.decodeFlexibleString(forKey: .email)
        provider = c.decodeFlexibleString(forKey: .provider) ?? "smtp"
        capture = c.decodeFlexibleBool(forKey: .capture) ?? false
        addresses = c.decodeLossyArray(String.self, forKey: .addresses)
        reading = c.decodeFlexibleBool(forKey: .reading) ?? false
        lastReadAt = try? c.decodeIfPresent(Date.self, forKey: .lastReadAt)
        problem = c.decodeFlexibleString(forKey: .problem)
        needsReconnect = c.decodeFlexibleBool(forKey: .needsReconnect) ?? false
        push = c.decodeFlexibleBool(forKey: .push) ?? false
        importState = try? c.decodeIfPresent(SmartInboxImport.self, forKey: .importState)
        signature = c.decodeFlexibleString(forKey: .signature)
        seesSent = c.decodeFlexibleBool(forKey: .seesSent) ?? false
    }

    enum CodingKeys: String, CodingKey {
        case uuid, name, email, provider, capture, addresses, reading, lastReadAt, problem, needsReconnect, push
        case importState = "import"
        case signature, seesSent
    }
}

struct SmartInboxSummary: Decodable, Sendable, Equatable {
    var counts: SmartInboxCounts
    var scorecard: SmartInboxScorecard?
    var mailboxes: [SmartInboxMailbox]
    /// Enquiries brought in from before the mailbox was connected that still have no reply.
    var unansweredImported: Int

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        counts = (try? c.decodeIfPresent(SmartInboxCounts.self, forKey: .counts)) ?? SmartInboxCounts()
        scorecard = try? c.decodeIfPresent(SmartInboxScorecard.self, forKey: .scorecard)
        mailboxes = c.decodeLossyArray(SmartInboxMailbox.self, forKey: .mailboxes)
        unansweredImported = c.decodeFlexibleInt(forKey: .unansweredImported) ?? 0
    }

    enum CodingKeys: String, CodingKey { case counts, scorecard, mailboxes, unansweredImported }

    /// Some mailbox keeps every email for the Inbox.
    var capturing: Bool { mailboxes.contains { $0.capture } }
}

/// The Inbox settings (opsapi lib/crm/lead-settings.lua `DEFAULTS.inbox`). Sent back as a patch: only what the
/// screen changes, so settings it doesn't show (who hears about enquiries, the AI's time limit) are kept.
struct SmartInboxSettings: Codable, Sendable, Equatable {
    var mode: String = "pilot"
    var allowedModes: [String] = ["pilot", "copilot"]
    var aiEnabled = true
    /// nil: automatic (the fastest one available).
    var aiProviderUuid: String?
    /// 0 = no limit.
    var aiDailyCostUsd: Double = 2
    /// 0 = no limit.
    var aiDailyMax = 300
    var notifyEnquiries = true
    var blockSenders: [String] = []
    var retentionDays = 90
    /// 0–30: how long an email waits before it goes, so it can be undone.
    var undoSeconds = 10
    /// Reply deadlines in working minutes (the workspace's working hours); 0 = one working day.
    var replyEnquiryMinutes = 120
    var replyOtherMinutes = 0
    /// The AI may draft replies.
    var draftsEnabled = true
    /// What drafts may use: opening hours, delivery areas, terms (4,000 characters).
    var businessFacts = ""
    /// Phase 3. AutoPilot may send its thank-you email (false stops it whatever the mode).
    var autosend = true
    /// 1–60: how long the thank-you email waits in the conversation, so someone can stop it.
    var ackDelayMinutes = 5
    /// The thank-you email, in the business's own words: must hold {reply_by}; {first_name} is optional. No links.
    var ackText = "Hi {first_name},\n\nThank you for your email. We've got your enquiry and will reply by {reply_by}."
    /// Read PDF bills and match them to purchase orders.
    var billsEnabled = true
    /// Each person's morning briefing (each can switch theirs off).
    var briefingEnabled = true

    static let businessFactsLimit = 4_000

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.decodeFlexibleString(forKey: .mode) ?? "pilot"
        let allowed = c.decodeLossyArray(String.self, forKey: .allowedModes)
        allowedModes = allowed.isEmpty ? ["pilot", "copilot"] : allowed
        aiEnabled = c.decodeFlexibleBool(forKey: .aiEnabled) ?? true
        aiProviderUuid = c.decodeFlexibleString(forKey: .aiProviderUuid)
        aiDailyCostUsd = c.decodeFlexibleDecimal(forKey: .aiDailyCostUsd).map { NSDecimalNumber(decimal: $0).doubleValue } ?? 2
        aiDailyMax = c.decodeFlexibleInt(forKey: .aiDailyMax) ?? 300
        notifyEnquiries = c.decodeFlexibleBool(forKey: .notifyEnquiries) ?? true
        blockSenders = c.decodeLossyArray(String.self, forKey: .blockSenders)
        retentionDays = c.decodeFlexibleInt(forKey: .retentionDays) ?? 90
        undoSeconds = c.decodeFlexibleInt(forKey: .undoSeconds) ?? 10
        if let targets = try? c.decodeIfPresent([String: JSONValue].self, forKey: .replyTargets) {
            // Map keys may or may not go through the snake_case strategy: read either spelling.
            func minutes(_ keys: String...) -> Int? {
                keys.lazy.compactMap { targets[$0]?.stringValue.flatMap(Int.init) }.first
            }
            replyEnquiryMinutes = minutes("enquiry_minutes", "enquiryMinutes") ?? 120
            replyOtherMinutes = minutes("other_minutes", "otherMinutes") ?? 0
        }
        draftsEnabled = c.decodeFlexibleBool(forKey: .draftsEnabled) ?? true
        businessFacts = c.decodeFlexibleString(forKey: .businessFacts) ?? ""
        autosend = c.decodeFlexibleBool(forKey: .autosend) ?? true
        ackDelayMinutes = c.decodeFlexibleInt(forKey: .ackDelayMinutes) ?? 5
        if let text = c.decodeFlexibleString(forKey: .ackText), !text.isEmpty { ackText = text }
        billsEnabled = c.decodeFlexibleBool(forKey: .billsEnabled) ?? true
        briefingEnabled = c.decodeFlexibleBool(forKey: .briefingEnabled) ?? true
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode, forKey: .mode)
        // Choosing a mode the workspace didn't allow yet allows it (the server only accepts allowed modes).
        try c.encode(allowedModes.contains(mode) ? allowedModes : allowedModes + [mode], forKey: .allowedModes)
        try c.encode(aiEnabled, forKey: .aiEnabled)
        // `null` = automatic, so it has to be on the wire.
        if let aiProviderUuid { try c.encode(aiProviderUuid, forKey: .aiProviderUuid) } else { try c.encodeNil(forKey: .aiProviderUuid) }
        try c.encode(aiDailyCostUsd, forKey: .aiDailyCostUsd)
        try c.encode(aiDailyMax, forKey: .aiDailyMax)
        try c.encode(notifyEnquiries, forKey: .notifyEnquiries)
        try c.encode(blockSenders, forKey: .blockSenders)
        try c.encode(retentionDays, forKey: .retentionDays)
        try c.encode(undoSeconds, forKey: .undoSeconds)
        try c.encode(ReplyTargets(enquiryMinutes: replyEnquiryMinutes, otherMinutes: replyOtherMinutes), forKey: .replyTargets)
        try c.encode(draftsEnabled, forKey: .draftsEnabled)
        try c.encode(businessFacts, forKey: .businessFacts)
        try c.encode(autosend, forKey: .autosend)
        try c.encode(ackDelayMinutes, forKey: .ackDelayMinutes)
        try c.encode(ackText.trimmingCharacters(in: .whitespacesAndNewlines), forKey: .ackText)
        try c.encode(billsEnabled, forKey: .billsEnabled)
        try c.encode(briefingEnabled, forKey: .briefingEnabled)
    }

    /// Encoded through the snake_case strategy: `enquiry_minutes`, `other_minutes`.
    private struct ReplyTargets: Encodable {
        let enquiryMinutes: Int
        let otherMinutes: Int
    }

    enum CodingKeys: String, CodingKey {
        case mode, allowedModes, aiEnabled, aiProviderUuid, aiDailyCostUsd, aiDailyMax, notifyEnquiries, blockSenders
        case retentionDays, undoSeconds, replyTargets, draftsEnabled, businessFacts
        case autosend, ackDelayMinutes, ackText, billsEnabled, briefingEnabled
    }
}

struct SmartInboxModel: Decodable, Sendable, Equatable, Identifiable {
    var uuid: String
    var name: String?
    var type: String?
    var isLocal: Bool?

    var id: String { uuid }
}

struct SmartInboxSettingsBundle: Decodable, Sendable, Equatable {
    var settings: SmartInboxSettings
    var models: [SmartInboxModel]
    var modes: [String]
    /// Phase 3: how close the inbox is to earning AutoPilot (nil from an older server: AutoPilot isn't offered).
    var autopilot: SmartInboxAutopilotProgress?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = (try? c.decodeIfPresent(SmartInboxSettings.self, forKey: .settings)) ?? SmartInboxSettings()
        models = c.decodeLossyArray(SmartInboxModel.self, forKey: .models)
        let modes = c.decodeLossyArray(String.self, forKey: .modes)
        self.modes = modes.isEmpty ? ["pilot", "copilot"] : modes
        autopilot = try? c.decodeIfPresent(SmartInboxAutopilotProgress.self, forKey: .autopilot)
    }

    enum CodingKeys: String, CodingKey { case settings, models, modes, autopilot }

    /// The modes that can be picked: AutoPilot only once earned (or kept while it is on).
    var openModes: [String] {
        modes.filter { $0 != "autopilot" || autopilot?.earned == true || settings.mode == "autopilot" }
    }
}

/// A learned rule: mail from this sender (or everyone at this domain) is filed as `route`.
struct SmartInboxMemoryRule: Decodable, Sendable, Identifiable, Equatable {
    var uuid: String
    var kind: String?
    var pattern: String?
    var route: SmartInboxRoute?
    var hits: Int
    var lastHitAt: Date?

    var id: String { uuid }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        kind = c.decodeFlexibleString(forKey: .kind)
        pattern = c.decodeFlexibleString(forKey: .pattern)
        route = c.decodeFlexibleString(forKey: .route).flatMap(SmartInboxRoute.init(rawValue:))
        hits = c.decodeFlexibleInt(forKey: .hits) ?? 0
        lastHitAt = try? c.decodeIfPresent(Date.self, forKey: .lastHitAt)
    }

    enum CodingKeys: String, CodingKey { case uuid, kind, pattern, route, hits, lastHitAt }

    /// "Everyone at acme.co.uk" / "sarah@acme.co.uk".
    var who: String {
        let pattern = pattern ?? ""
        return kind == "domain" ? "Everyone at \(pattern)" : pattern
    }
}

/// Email providers anyone can sign up to: "everyone at gmail.com" is never one company (the server refuses it too).
enum SmartInboxDomains {
    static let freeMail: Set<String> = [
        "gmail.com", "googlemail.com", "outlook.com", "hotmail.com", "hotmail.co.uk", "live.com", "live.co.uk", "msn.com",
        "yahoo.com", "yahoo.co.uk", "ymail.com", "icloud.com", "me.com", "mac.com", "aol.com", "aol.co.uk",
        "btinternet.com", "protonmail.com", "proton.me", "gmx.com", "gmx.co.uk", "mail.com", "sky.com",
        "virginmedia.com", "talktalk.net", "zoho.com", "fastmail.com", "yopmail.com",
    ]

    /// The sender's company domain, or nil for a free mail address.
    static func business(_ email: String?) -> String? {
        guard let email, let at = email.lastIndex(of: "@") else { return nil }
        let domain = email[email.index(after: at)...].trimmingCharacters(in: .whitespaces).lowercased()
            .trimmingCharacters(in: CharacterSet(charactersIn: ">"))
        guard !domain.isEmpty, !freeMail.contains(domain) else { return nil }
        for family in ["hotmail.", "yahoo.", "outlook.", "live.", "aol.", "gmx."] where domain.hasPrefix(family) { return nil }
        return domain
    }
}
