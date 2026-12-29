import Foundation

// Leads: every lead on one screen (OpsAPI lib/crm/lead-desk.lua, lib/crm/lead-now.lua, lib/crm/lead-price.lua).
// The server decides the one next step and words it; the app shows it as given. Money is never worked out here:
// a price's lines and totals come from the server's preview.

// MARK: - What to do now

/// The one next step for a lead (`now`, and `lead.next` on a Smart Inbox conversation).
struct LeadNow: Decodable, Sendable, Hashable {
    /// answer | send_price | first_contact | follow_up | order | … (lib/crm/lead-now.lua).
    var key: String
    /// todo | waiting | won | closed.
    var group: String
    var title: String
    var detail: String?
    /// reply | price | supplier | pass | call | order, or nil when there is nothing to press.
    var action: String?
    var button: String?
    var late: Bool
    /// The customer's own words, when the step is answering them.
    var quote: String?

    /// The lead page's tab this step opens.
    var tab: LeadDeskTab? { action.flatMap(LeadDeskTab.init(action:)) }

    enum CodingKeys: String, CodingKey { case key, group, title, detail, action, button, late, quote }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.text(.key) ?? ""
        group = c.text(.group) ?? "todo"
        title = c.text(.title) ?? ""
        detail = c.text(.detail)
        action = c.text(.action)
        button = c.text(.button)
        late = c.decodeFlexibleBool(forKey: .late) ?? false
        quote = c.text(.quote)
    }
}

/// The tabs of "Do it here" on a lead. `action` is the server's word for the tab a step opens.
enum LeadDeskTab: String, Sendable, Hashable, CaseIterable, Identifiable {
    case reply, price, suppliers, passOn, call, order
    var id: String { rawValue }

    init?(action: String) {
        switch action {
        case "reply": self = .reply
        case "price": self = .price
        case "supplier": self = .suppliers
        case "pass": self = .passOn
        case "call": self = .call
        case "order": self = .order
        default: return nil
        }
    }

    var label: String {
        switch self {
        case .reply: "Reply"
        case .price: "Price"
        case .suppliers: "Suppliers"
        case .passOn: "Pass on"
        case .call: "Call"
        case .order: "Order"
        }
    }

    var systemImage: String {
        switch self {
        case .reply: "arrowshape.turn.up.left"
        case .price: "sterlingsign.circle"
        case .suppliers: "building.2"
        case .passOn: "arrowshape.turn.up.right"
        case .call: "phone"
        case .order: "shippingbox"
        }
    }
}

// MARK: - Today (GET /api/v2/crm/leads/today)

struct LeadToday: Decodable, Sendable {
    struct Row: Decodable, Sendable, Identifiable, Hashable {
        var id: String { uuid }
        var uuid: String
        var name: String
        var companyName: String?
        var stage: String?
        var stageLabel: String?
        var sourceLabel: String?
        var ownerName: String?
        var ownerUserUuid: String?
        var estimatedValue: Decimal?
        var aiScore: Int?
        var phone: String?
        var email: String?
        var now: LeadNow?
        var since: Date?

        enum CodingKeys: String, CodingKey {
            case uuid, name, companyName, stage, stageLabel, sourceLabel, ownerName, ownerUserUuid, estimatedValue, aiScore
            case phone, email, now, since
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = try c.decode(String.self, forKey: .uuid)
            name = c.text(.name) ?? c.text(.companyName) ?? "Someone"
            companyName = c.text(.companyName)
            stage = c.text(.stage)
            stageLabel = c.text(.stageLabel)
            sourceLabel = c.text(.sourceLabel)
            ownerName = c.text(.ownerName)
            ownerUserUuid = c.text(.ownerUserUuid)
            estimatedValue = c.decodeFlexibleDecimal(forKey: .estimatedValue)
            aiScore = c.decodeFlexibleInt(forKey: .aiScore)
            phone = c.text(.phone)
            email = c.text(.email)
            now = try? c.decodeIfPresent(LeadNow.self, forKey: .now)
            since = c.decodeDate(forKey: .since)
        }
    }

    struct Counts: Decodable, Sendable, Hashable {
        var todo = 0, waiting = 0, won = 0, closed = 0

        enum CodingKeys: String, CodingKey { case todo, waiting, won, closed }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            todo = c.decodeFlexibleInt(forKey: .todo) ?? 0
            waiting = c.decodeFlexibleInt(forKey: .waiting) ?? 0
            won = c.decodeFlexibleInt(forKey: .won) ?? 0
            closed = c.decodeFlexibleInt(forKey: .closed) ?? 0
        }
    }

    enum Group: String, Sendable, CaseIterable, Identifiable {
        case todo, waiting, won
        var id: String { rawValue }
        var label: String {
            switch self {
            case .todo: "To do"
            case .waiting: "Waiting"
            case .won: "Won"
            }
        }
    }

    var todo: [Row]
    var waiting: [Row]
    var won: [Row]
    var counts: Counts
    var currency: String?
    /// The server stopped at its limit: there are more leads than these.
    var more: Bool

    func rows(_ group: Group) -> [Row] {
        switch group {
        case .todo: todo
        case .waiting: waiting
        case .won: won
        }
    }

    func count(_ group: Group) -> Int {
        switch group {
        case .todo: counts.todo
        case .waiting: counts.waiting
        case .won: counts.won
        }
    }

    enum CodingKeys: String, CodingKey { case todo, waiting, won, counts, currency, more }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let todo = c.decodeLossyArray(Row.self, forKey: .todo)
        let waiting = c.decodeLossyArray(Row.self, forKey: .waiting)
        let won = c.decodeLossyArray(Row.self, forKey: .won)
        self.todo = todo
        self.waiting = waiting
        self.won = won
        if let counts = try? c.decodeIfPresent(Counts.self, forKey: .counts) {
            self.counts = counts
        } else {
            var counts = Counts()
            counts.todo = todo.count
            counts.waiting = waiting.count
            counts.won = won.count
            self.counts = counts
        }
        currency = c.text(.currency)
        more = c.decodeFlexibleBool(forKey: .more) ?? false
    }
}

// MARK: - The conversation (GET /api/v2/crm/leads/:uuid/conversation)

/// Asked → Answered → Price → Won → Ordered → Delivered → Paid, each done, now or still to do.
struct LeadJourneyStep: Decodable, Sendable, Hashable, Identifiable {
    var id: String { key }
    var key: String
    var label: String
    /// done | now | todo.
    var state: String

    var isDone: Bool { state == "done" }
    var isNow: Bool { state == "now" }

    enum CodingKeys: String, CodingKey { case key, label, state }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = c.text(.key) ?? UUID().uuidString
        label = c.text(.label) ?? key.capitalized
        state = c.text(.state) ?? "todo"
    }
}

/// Prices the AI read from a supplier's answer, checked against the email's own words. Nothing changes on the lead
/// until a person taps "Use these prices".
struct LeadSupplierPrices: Decodable, Sendable, Hashable, Identifiable {
    struct Price: Decodable, Sendable, Hashable, Identifiable {
        var id: String { (itemId ?? "") + name }
        var itemId: String?
        var name: String
        var qty: Decimal?
        var unitPrice: Decimal?
        /// The supplier's own words for this price.
        var quote: String?

        enum CodingKeys: String, CodingKey { case itemId, name, qty, unitPrice, quote }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            itemId = c.text(.itemId)
            name = c.text(.name) ?? "Item"
            qty = c.decodeFlexibleDecimal(forKey: .qty)
            unitPrice = c.decodeFlexibleDecimal(forKey: .unitPrice)
            quote = c.text(.quote)
        }
    }

    var id: String { uuid }
    var uuid: String
    var activityUuid: String?
    var supplierName: String?
    /// pending | running | ready | failed | used.
    var status: String
    var prices: [Price]
    /// Prices the AI read that couldn't be checked against the email, so were left out.
    var dropped: Int
    var error: String?
    var at: Date?
    var usedAt: Date?

    var isReady: Bool { status == "ready" && !prices.isEmpty }
    var isReading: Bool { status == "pending" || status == "running" }
    var isUsed: Bool { status == "used" }

    enum CodingKeys: String, CodingKey { case uuid, activityUuid, supplierName, status, prices, dropped, error, at, usedAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        activityUuid = c.text(.activityUuid)
        supplierName = c.text(.supplierName)
        status = c.text(.status) ?? "pending"
        prices = c.decodeLossyArray(Price.self, forKey: .prices)
        dropped = c.decodeFlexibleInt(forKey: .dropped) ?? 0
        error = c.text(.error)
        at = c.decodeDate(forKey: .at)
        usedAt = c.decodeDate(forKey: .usedAt)
    }
}

/// One thing said or done on the lead: a message, a call, a note, a price, or an event (won, not going ahead…).
struct LeadConversationItem: Decodable, Sendable, Hashable, Identifiable {
    var id: String
    /// message | call | event | note | price.
    var kind: String
    /// them | us | supplier | system.
    var side: String
    var channel: String?
    var channelLabel: String?
    var who: String?
    var at: Date?
    var subject: String?
    var text: String?
    var title: String?
    /// Only the team sees it (a supplier's email, or ours to a supplier).
    var isPrivate: Bool
    var supplierPrices: LeadSupplierPrices?
    var outcomeLabel: String?
    var toName: String?
    var viaInbox: Bool
    /// Sent by AutoPilot, not a person.
    var automatic: Bool
    /// Anyone could have typed it (a website form, a chat).
    var unverified: Bool
    /// Typed in by someone in the team on the customer's behalf.
    var typedByTeam: Bool
    /// An email waiting to go: queued | sending | failed.
    var status: String?
    var outboxUuid: String?
    var sendAfter: Date?
    var canUndo: Bool
    var error: String?
    var quoteUuid: String?

    var isEvent: Bool { kind == "event" || side == "system" }
    /// A note with no words (it only repeats an event beside it, like "Won"): not shown.
    var isEmptyNote: Bool { kind == "note" && (text?.trimmedOrNil == nil) }

    enum CodingKeys: String, CodingKey {
        case id, kind, side, channel, channelLabel, who, at, subject, text, title, supplierPrices, outcomeLabel, toName
        case viaInbox, automatic, unverified, typedByTeam, status, outboxUuid, sendAfter, canUndo, error, quoteUuid
        case isPrivate = "private"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.text(.id) ?? UUID().uuidString
        kind = c.text(.kind) ?? "message"
        side = c.text(.side) ?? "system"
        channel = c.text(.channel)
        channelLabel = c.text(.channelLabel)
        who = c.text(.who)
        at = c.decodeDate(forKey: .at)
        subject = c.text(.subject)
        text = c.text(.text)
        title = c.text(.title)
        isPrivate = c.decodeFlexibleBool(forKey: .isPrivate) ?? false
        supplierPrices = try? c.decodeIfPresent(LeadSupplierPrices.self, forKey: .supplierPrices)
        outcomeLabel = c.text(.outcomeLabel)
        toName = c.text(.toName)
        viaInbox = c.decodeFlexibleBool(forKey: .viaInbox) ?? false
        automatic = c.decodeFlexibleBool(forKey: .automatic) ?? false
        unverified = c.decodeFlexibleBool(forKey: .unverified) ?? false
        typedByTeam = c.decodeFlexibleBool(forKey: .typedByTeam) ?? false
        status = c.text(.status)
        outboxUuid = c.text(.outboxUuid)
        sendAfter = c.decodeDate(forKey: .sendAfter)
        canUndo = c.decodeFlexibleBool(forKey: .canUndo) ?? false
        error = c.text(.error)
        quoteUuid = c.text(.quoteUuid)
    }
}

/// How an answer to the customer goes out (the Reply tab), and the AI's answer ready to check.
struct LeadReplyInfo: Decodable, Sendable, Hashable {
    /// The AI's answer: to their newest message (`reply`) or a first email (`first`); still being written when
    /// `isRunning`.
    struct Draft: Decodable, Sendable, Hashable {
        var source: String
        var subject: String?
        var body: String?
        var uuid: String?
        var status: String?

        var isRunning: Bool { status == "running" || status == "pending" }
        var isReady: Bool { !isRunning && body?.trimmedOrNil != nil }

        enum CodingKeys: String, CodingKey { case source, subject, body, uuid, status }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            source = c.text(.source) ?? "reply"
            subject = c.text(.subject)
            body = c.text(.body)
            uuid = c.text(.uuid)
            status = c.text(.status)
        }
    }

    var to: String?
    var phone: String?
    /// inbox (joins their Smart Inbox conversation, with Undo) | email (the workspace's email) | none (no address).
    var via: String
    var from: String?
    var threadUuid: String?
    /// Why it can't be answered here (no email address), in the server's words.
    var whyNot: String?
    var undoSeconds: Int?
    /// Why the inbox conversation isn't used (it can't send), when there is one.
    var inboxNote: String?
    var subject: String?
    var draft: Draft?

    var canSend: Bool { via == "inbox" || via == "email" }

    enum CodingKeys: String, CodingKey { case to, phone, via, from, threadUuid, whyNot, undoSeconds, inboxNote, subject, draft }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        to = c.text(.to)
        phone = c.text(.phone)
        via = c.text(.via) ?? "none"
        from = c.text(.from)
        threadUuid = c.text(.threadUuid)
        whyNot = c.text(.whyNot)
        undoSeconds = c.decodeFlexibleInt(forKey: .undoSeconds)
        inboxNote = c.text(.inboxNote)
        subject = c.text(.subject)
        draft = try? c.decodeIfPresent(Draft.self, forKey: .draft)
    }
}

struct LeadConversation: Decodable, Sendable {
    struct PassOn: Decodable, Sendable, Hashable {
        /// The workspace offers leads to partners in the supplier portal.
        var portal = false
        /// Partners and referrals are set up.
        var partners = false

        enum CodingKeys: String, CodingKey { case portal, partners }

        init() {}

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            portal = c.decodeFlexibleBool(forKey: .portal) ?? false
            partners = c.decodeFlexibleBool(forKey: .partners) ?? false
        }
    }

    var items: [LeadConversationItem]
    var now: LeadNow?
    var journey: [LeadJourneyStep]
    var reply: LeadReplyInfo?
    var supplierPrices: [LeadSupplierPrices]
    var passOn: PassOn
    var canWork: Bool

    /// What the page shows: everything but notes with no words.
    var shown: [LeadConversationItem] { items.filter { !$0.isEmptyNote } }

    /// The AI is still writing an answer: the page checks back.
    var draftRunning: Bool { reply?.draft?.isRunning == true }

    /// Supplier answers whose prices are still being read.
    var pricesReading: Bool { supplierPrices.contains(where: \.isReading) }

    enum CodingKeys: String, CodingKey { case items, now, journey, reply, supplierPrices, passOn, canWork }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = c.decodeLossyArray(LeadConversationItem.self, forKey: .items)
        now = try? c.decodeIfPresent(LeadNow.self, forKey: .now)
        journey = c.decodeLossyArray(LeadJourneyStep.self, forKey: .journey)
        reply = try? c.decodeIfPresent(LeadReplyInfo.self, forKey: .reply)
        supplierPrices = c.decodeLossyArray(LeadSupplierPrices.self, forKey: .supplierPrices)
        passOn = (try? c.decodeIfPresent(PassOn.self, forKey: .passOn)) ?? PassOn()
        canWork = c.decodeFlexibleBool(forKey: .canWork) ?? false
    }
}

// MARK: - Reply (POST /leads/:uuid/reply, …/reply/:outbox_uuid/undo)

struct LeadReplyBody: Encodable, Sendable, Equatable {
    var message: String
    var subject: String?
    /// The email path only (the inbox's own signature goes on an inbox reply).
    var signature: String?
    var ccMe: Bool?
}

/// 202 through the inbox (Undo until `sendAfter`), 201 straight from the workspace's email.
struct LeadReplyResult: Decodable, Sendable, Equatable {
    var via: String
    var to: String?
    var outboxUuid: String?
    var sendAfter: Date?
    var undoSeconds: Int?

    var isQueued: Bool { via == "inbox" && outboxUuid != nil }

    enum CodingKeys: String, CodingKey { case via, to, outboxUuid, sendAfter, undoSeconds }

    init(via: String, to: String?, outboxUuid: String?, sendAfter: Date?, undoSeconds: Int?) {
        self.via = via
        self.to = to
        self.outboxUuid = outboxUuid
        self.sendAfter = sendAfter
        self.undoSeconds = undoSeconds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        via = c.text(.via) ?? "email"
        to = c.text(.to)
        outboxUuid = c.text(.outboxUuid)
        sendAfter = c.decodeDate(forKey: .sendAfter)
        undoSeconds = c.decodeFlexibleInt(forKey: .undoSeconds)
    }
}

/// An undone email's words, back for the editor.
struct LeadReplyUndone: Decodable, Sendable, Equatable {
    var subject: String?
    var message: String?
}

// MARK: - Send a price (GET/POST /leads/:uuid/price)

/// How VAT goes on the price. The server adds it up.
enum LeadPriceVAT: String, Sendable, CaseIterable, Identifiable, Codable {
    case add, included, none
    var id: String { rawValue }
    var label: String {
        switch self {
        case .add: "Add VAT 20%"
        case .included: "VAT included"
        case .none: "No VAT"
        }
    }
}

/// What the Price tab starts with.
struct LeadPriceDefaults: Decodable, Sendable {
    struct Item: Decodable, Sendable, Hashable, Identifiable {
        var id: String { uuid ?? name }
        var uuid: String?
        var name: String
        var quantity: Decimal
        var unitPrice: Decimal?
        /// Where the price came from, in words ("From Boston Ltd's answer: …").
        var priceNote: String?

        enum CodingKeys: String, CodingKey { case uuid, name, quantity, unitPrice, priceNote }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = c.text(.uuid)
            name = c.text(.name) ?? "Item"
            quantity = c.decodeFlexibleDecimal(forKey: .quantity) ?? 1
            unitPrice = c.decodeFlexibleDecimal(forKey: .unitPrice)
            priceNote = c.text(.priceNote)
        }
    }

    /// quote (a shop quote they can accept online) | email.
    var via: String
    var quotePossible: Bool
    var quoteWhyNot: String?
    var currency: String
    var vat: LeadPriceVAT
    var validDays: Int
    var items: [Item]
    var missingPrices: Int
    var subject: String
    var message: String
    var to: String?

    enum CodingKeys: String, CodingKey {
        case via, quotePossible, quoteWhyNot, currency, vat, validDays, items, missingPrices, subject, message, to
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        via = c.text(.via) ?? "email"
        quotePossible = c.decodeFlexibleBool(forKey: .quotePossible) ?? false
        quoteWhyNot = c.text(.quoteWhyNot)
        currency = c.text(.currency) ?? Formatters.defaultCurrency
        vat = LeadPriceVAT(rawValue: c.text(.vat) ?? "add") ?? .add
        validDays = c.decodeFlexibleInt(forKey: .validDays) ?? 14
        items = c.decodeLossyArray(Item.self, forKey: .items)
        missingPrices = c.decodeFlexibleInt(forKey: .missingPrices) ?? items.filter { $0.unitPrice == nil }.count
        subject = c.text(.subject) ?? ""
        message = c.text(.message) ?? ""
        to = c.text(.to)
    }
}

struct LeadPriceBody: Encodable, Sendable, Equatable {
    var vat: String
    var message: String
    var subject: String
    var validDays: Int
    var via: String
    var preview: Bool?
}

/// The server's sums (preview) or what went (sent). Shown as given.
struct LeadPriceResult: Decodable, Sendable, Equatable {
    struct Line: Decodable, Sendable, Hashable {
        var name: String
        var quantity: Decimal
        var each: Decimal?
        var total: Decimal?

        enum CodingKeys: String, CodingKey { case name, quantity, each, total }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = c.text(.name) ?? "Item"
            quantity = c.decodeFlexibleDecimal(forKey: .quantity) ?? 1
            each = c.decodeFlexibleDecimal(forKey: .each)
            total = c.decodeFlexibleDecimal(forKey: .total)
        }
    }

    struct Quote: Decodable, Sendable, Equatable {
        var uuid: String?
        var number: String?
    }

    var via: String
    var to: String?
    var subject: String?
    var text: String?
    var currency: String?
    var lines: [Line]
    var netText: String?
    var vatText: String?
    var totalText: String?
    /// YYYY-MM-DD.
    var validUntil: String?
    var preview: Bool
    var sent: Bool
    var quote: Quote?

    enum CodingKeys: String, CodingKey {
        case via, to, subject, text, currency, lines, netText, vatText, totalText, validUntil, preview, sent, quote
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        via = c.text(.via) ?? "email"
        to = c.text(.to)
        subject = c.text(.subject)
        text = c.text(.text)
        currency = c.text(.currency)
        lines = c.decodeLossyArray(Line.self, forKey: .lines)
        netText = c.text(.netText)
        vatText = c.text(.vatText)
        totalText = c.text(.totalText)
        validUntil = c.text(.validUntil)
        preview = c.decodeFlexibleBool(forKey: .preview) ?? false
        sent = c.decodeFlexibleBool(forKey: .sent) ?? false
        quote = try? c.decodeIfPresent(Quote.self, forKey: .quote)
    }
}

/// `POST /leads/:uuid/supplier-prices/:price_uuid/use`.
struct LeadUsePricesResult: Decodable, Sendable {
    /// How many items took a price.
    var updated: Int

    enum CodingKeys: String, CodingKey { case updated }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updated = c.decodeFlexibleInt(forKey: .updated) ?? 0
    }
}

// MARK: - Several suppliers at once (POST /leads/:uuid/email with supplier_uuids)

struct LeadEmailManyBody: Encodable, Sendable, Equatable {
    var audience = "supplier"
    var supplierUuids: [String]
    var subject: String
    var message: String
    var signature: String?
    var ccMe: Bool?
    /// The customer agreed to their details going to these suppliers (only when the email shares them).
    var consentConfirmed: Bool?
    var templateUuid: String?
}

struct LeadEmailManyResult: Decodable, Sendable, Equatable {
    struct Sent: Decodable, Sendable, Hashable, Identifiable {
        var id: String { supplierUuid ?? name }
        var supplierUuid: String?
        var name: String
        var to: String?
    }

    struct Failed: Decodable, Sendable, Hashable, Identifiable {
        var id: String { supplierUuid ?? name }
        var supplierUuid: String?
        var name: String
        var message: String?
    }

    var sent: [Sent]
    var failed: [Failed]

    enum CodingKeys: String, CodingKey { case sent, failed }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sent = c.decodeLossyArray(Sent.self, forKey: .sent)
        failed = c.decodeLossyArray(Failed.self, forKey: .failed)
    }
}

private extension KeyedDecodingContainer {
    /// A trimmed, non-empty string (numbers as text too); nil otherwise.
    func text(_ key: Key) -> String? {
        guard let value = decodeFlexibleString(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else { return nil }
        return value
    }
}
