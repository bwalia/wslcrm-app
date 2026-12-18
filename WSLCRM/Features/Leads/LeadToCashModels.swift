import Foundation

// From a lead to the money (opsapi lib/crm/lead-email.lua, lead-templates.lua, lead-order.lua): the email window for
// the customer or a supplier, the ready templates and signatures, the suppliers who have the lead, and the order's
// steps from won to paid.

enum LeadAudience: String, Codable, Sendable, CaseIterable, Identifiable {
    case customer, supplier
    var id: String { rawValue }
}

/// An order step the person marks (`POST /leads/:uuid/progress`).
enum LeadOrderStep: String, Codable, Sendable, CaseIterable {
    case won, ordered, shipped, delivered
}

/// A ready email (`builtin:<audience>:<key>` for the built-in ones). `step`: the order step it tells the customer about.
struct LeadEmailTemplate: Decodable, Sendable, Hashable, Identifiable {
    var id: String { uuid }
    let uuid: String
    var audience: LeadAudience
    var name: String
    var subject: String
    var body: String
    var builtin: Bool
    var isDefault: Bool
    var step: String?

    enum CodingKeys: String, CodingKey { case uuid, audience, name, subject, body, builtin, isDefault, step }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        audience = LeadAudience(rawValue: c.text(.audience) ?? "") ?? .customer
        name = c.text(.name) ?? "Template"
        subject = c.text(.subject) ?? ""
        body = c.text(.body) ?? ""
        builtin = c.decodeFlexibleBool(forKey: .builtin) ?? false
        isDefault = c.decodeFlexibleBool(forKey: .isDefault) ?? false
        step = c.text(.step)
    }
}

/// A saved signature: the person's own (`mine`) or the company's. Each has one default.
struct LeadSignature: Decodable, Sendable, Hashable, Identifiable {
    var id: String { uuid }
    let uuid: String
    var name: String
    var body: String
    var scope: String
    var isDefault: Bool

    var isMine: Bool { scope == "mine" }

    enum CodingKeys: String, CodingKey { case uuid, name, body, scope, isDefault }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        name = c.text(.name) ?? "Signature"
        body = c.text(.body) ?? ""
        scope = c.text(.scope) ?? "mine"
        isDefault = c.decodeFlexibleBool(forKey: .isDefault) ?? false
    }
}

/// `GET /api/v2/email-signatures` (and what saving one answers).
struct LeadSignatureList: Decodable, Sendable {
    var list: [LeadSignature]
    var canEditNamespace: Bool

    enum CodingKeys: String, CodingKey { case list, canEditNamespace }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        list = c.decodeLossyArray(LeadSignature.self, forKey: .list)
        canEditNamespace = c.decodeFlexibleBool(forKey: .canEditNamespace) ?? false
    }
}

/// `GET /api/v2/crm/leads/:uuid/compose`: the email ready to read and change.
struct LeadCompose: Decodable, Sendable {
    struct Supplier: Decodable, Sendable, Hashable, Identifiable {
        var id: String { uuid }
        let uuid: String
        var name: String
        var contactName: String?
        var email: String?
        /// The supplier of something on this lead.
        var onLead: Bool

        enum CodingKeys: String, CodingKey { case uuid, name, contactName, email, onLead }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = try c.decode(String.self, forKey: .uuid)
            name = c.text(.name) ?? "Supplier"
            contactName = c.text(.contactName)
            email = c.text(.email)
            onLead = c.decodeFlexibleBool(forKey: .onLead) ?? false
        }
    }

    struct Picked: Decodable, Sendable { let uuid: String? }

    var audience: LeadAudience
    var supplierUuid: String?
    var suppliers: [Supplier]
    var templateUuid: String?
    var templates: [LeadEmailTemplate]
    var subject: String
    var message: String
    var signatures: [LeadSignature]
    var signatureUuid: String?
    /// With no saved signature, the sender's name and the company stand in.
    var fallbackSignature: String
    /// The filled-in email names the customer (name, email or phone): a supplier would learn who they are.
    var sharesCustomer: Bool

    /// The signature the email starts with: the chosen saved one, else the sender's name and company.
    var defaultSignature: String {
        signatures.first { $0.uuid == signatureUuid }?.body ?? fallbackSignature
    }

    enum CodingKeys: String, CodingKey {
        case audience, supplier, suppliers, template, templates, subject, message, signatures, signatureUuid, fallbackSignature
        case sharesCustomer
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        audience = LeadAudience(rawValue: c.text(.audience) ?? "") ?? .customer
        supplierUuid = (try? c.decodeIfPresent(Picked.self, forKey: .supplier))?.uuid
        suppliers = c.decodeLossyArray(Supplier.self, forKey: .suppliers)
        templateUuid = (try? c.decodeIfPresent(Picked.self, forKey: .template))?.uuid
        templates = c.decodeLossyArray(LeadEmailTemplate.self, forKey: .templates)
        subject = c.text(.subject) ?? ""
        message = c.text(.message) ?? ""
        signatures = c.decodeLossyArray(LeadSignature.self, forKey: .signatures)
        signatureUuid = c.text(.signatureUuid)
        fallbackSignature = c.text(.fallbackSignature) ?? ""
        sharesCustomer = c.decodeFlexibleBool(forKey: .sharesCustomer) ?? false
    }
}

/// `GET /api/v2/crm/email-templates`.
struct LeadTemplatesBundle: Decodable, Sendable {
    struct Placeholder: Decodable, Sendable, Hashable, Identifiable {
        var id: String { name }
        let name: String
        let description: String?
    }

    var customer: [LeadEmailTemplate]
    var supplier: [LeadEmailTemplate]
    var placeholders: [LeadAudience: [Placeholder]]
    var canEdit: Bool

    func templates(_ audience: LeadAudience) -> [LeadEmailTemplate] { audience == .customer ? customer : supplier }

    enum CodingKeys: String, CodingKey { case customer, supplier, placeholders, canEdit }
    struct Fills: Decodable, Sendable {
        var customer: LossyArray<Placeholder>?
        var supplier: LossyArray<Placeholder>?
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        customer = c.decodeLossyArray(LeadEmailTemplate.self, forKey: .customer)
        supplier = c.decodeLossyArray(LeadEmailTemplate.self, forKey: .supplier)
        let fills = try? c.decodeIfPresent(Fills.self, forKey: .placeholders)
        placeholders = [.customer: fills?.customer?.elements ?? [], .supplier: fills?.supplier?.elements ?? []]
        canEdit = c.decodeFlexibleBool(forKey: .canEdit) ?? false
    }
}

/// A supplier the lead went to, and whether they answered.
struct LeadSupplierContact: Decodable, Sendable, Hashable, Identifiable {
    var id: String { email }
    var supplierUuid: String?
    var name: String
    var email: String
    var sent: Int
    var replies: Int
    var lastSentAt: Date?
    var lastReplyAt: Date?

    enum CodingKeys: String, CodingKey { case supplierUuid, name, email, sent, replies, lastSentAt, lastReplyAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        email = c.text(.email) ?? ""
        supplierUuid = c.text(.supplierUuid)
        name = c.text(.name) ?? email
        sent = c.decodeFlexibleInt(forKey: .sent) ?? 0
        replies = c.decodeFlexibleInt(forKey: .replies) ?? 0
        lastSentAt = c.decodeDate(forKey: .lastSentAt)
        lastReplyAt = c.decodeDate(forKey: .lastReplyAt)
    }
}

/// The lead's order, once it's a deal: won → ordered → on its way → delivered → invoiced → paid.
struct LeadOrder: Decodable, Sendable, Hashable {
    struct Invoice: Decodable, Sendable, Hashable, Identifiable {
        var id: String { uuid }
        let uuid: String
        var number: String
        var status: String
        var total: Decimal
        var balanceDue: Decimal
        var currency: String?
        var sentAt: Date?
        var paidAt: Date?

        var isDraft: Bool { status == "draft" }
        var isPaid: Bool { status == "paid" }

        enum CodingKeys: String, CodingKey { case uuid, number, status, total, balanceDue, currency, sentAt, paidAt }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = try c.decode(String.self, forKey: .uuid)
            number = c.text(.number) ?? ""
            status = c.text(.status) ?? "draft"
            total = c.decodeFlexibleDecimal(forKey: .total) ?? 0
            balanceDue = c.decodeFlexibleDecimal(forKey: .balanceDue) ?? 0
            currency = c.text(.currency)
            sentAt = c.decodeDate(forKey: .sentAt)
            paidAt = c.decodeDate(forKey: .paidAt)
        }
    }

    var dealUuid: String?
    var dealName: String?
    var currency: String?
    var won: Bool
    var wonAt: Date?
    var orderedAt: Date?
    var shippedAt: Date?
    var deliveredAt: Date?
    var trackingRef: String?
    var invoices: [Invoice]
    /// won | ordered | shipped | delivered | invoice | send_invoice | paid | done.
    var next: String

    func at(_ step: LeadOrderStep) -> Date? {
        switch step {
        case .won: wonAt
        case .ordered: orderedAt
        case .shipped: shippedAt
        case .delivered: deliveredAt
        }
    }

    enum CodingKeys: String, CodingKey {
        case dealUuid, dealName, currency, won, wonAt, orderedAt, shippedAt, deliveredAt, trackingRef, invoices, next
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dealUuid = c.text(.dealUuid)
        dealName = c.text(.dealName)
        currency = c.text(.currency)
        won = c.decodeFlexibleBool(forKey: .won) ?? false
        wonAt = c.decodeDate(forKey: .wonAt)
        orderedAt = c.decodeDate(forKey: .orderedAt)
        shippedAt = c.decodeDate(forKey: .shippedAt)
        deliveredAt = c.decodeDate(forKey: .deliveredAt)
        trackingRef = c.text(.trackingRef)
        invoices = c.decodeLossyArray(Invoice.self, forKey: .invoices)
        next = c.text(.next) ?? "won"
    }
}

/// `POST /api/v2/crm/leads/:uuid/progress`.
struct LeadProgressBody: Encodable, Sendable, Equatable {
    var step: String
    var undo: Bool?
    var trackingRef: String?
}

/// `POST /api/v2/crm/leads/:uuid/invoice`.
struct LeadInvoiceBody: Encodable, Sendable, Equatable {
    var taxRate: Decimal
}

/// `POST /api/v2/crm/leads/:uuid/invoice` answers the invoice (the same one again on a second tap).
struct LeadInvoiceResult: Decodable, Sendable {
    let invoiceUuid: String
    let existing: Bool?
}

/// Saving a template (`POST`/`PUT /api/v2/crm/email-templates`).
struct LeadTemplateBody: Encodable, Sendable, Equatable {
    var audience: String?
    var name: String
    var subject: String
    var body: String
    var isDefault: Bool?
}

/// Saving a signature (`POST /api/v2/email-signatures`, `PUT …/saved/:uuid`).
struct LeadSignatureBody: Encodable, Sendable, Equatable {
    var name: String
    var body: String
    var scope: String?
    var isDefault: Bool?
}

/// What they want, item by item (the lead's `commission`; opsapi lib/crm/lead-items.lua).
struct LeadItems: Decodable, Sendable, Hashable {
    struct Line: Decodable, Sendable, Hashable {
        var uuid: String?
        var name: String
        var quantity: Decimal
        var unitPrice: Decimal?
        var lineTotal: Decimal?
        var supplierUuid: String?
        var supplierName: String?

        enum CodingKeys: String, CodingKey { case uuid, name, quantity, unitPrice, lineTotal, supplierUuid, supplierName }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = c.text(.uuid)
            name = c.text(.name) ?? "Item"
            quantity = c.decodeFlexibleDecimal(forKey: .quantity) ?? 1
            unitPrice = c.decodeFlexibleDecimal(forKey: .unitPrice)
            lineTotal = c.decodeFlexibleDecimal(forKey: .lineTotal)
            supplierUuid = c.text(.supplierUuid)
            supplierName = c.text(.supplierName)
        }
    }

    struct Supplier: Decodable, Sendable, Hashable, Identifiable {
        var id: String { uuid }
        let uuid: String
        var name: String
        var isActive: Bool

        enum CodingKeys: String, CodingKey { case uuid, name, isActive }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = try c.decode(String.self, forKey: .uuid)
            name = c.text(.name) ?? "Supplier"
            isActive = c.decodeFlexibleBool(forKey: .isActive) ?? true
        }
    }

    var lines: [Line]
    var totalValue: Decimal
    var suppliers: [Supplier]

    var missingPrices: Int { lines.filter { $0.unitPrice == nil }.count }

    enum CodingKeys: String, CodingKey { case lines, totalValue, suppliers }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        lines = c.decodeLossyArray(Line.self, forKey: .lines)
        totalValue = c.decodeFlexibleDecimal(forKey: .totalValue) ?? 0
        suppliers = c.decodeLossyArray(Supplier.self, forKey: .suppliers)
    }
}

/// One line of `PUT /api/v2/crm/leads/:uuid/items` (the whole list is sent; a missing price is left out).
struct LeadItemBody: Encodable, Sendable, Equatable {
    var uuid: String?
    var name: String
    var quantity: Decimal
    var unitPrice: Decimal?
    var supplierUuid: String?
}

/// How the email window opens: who it's for, and a template, an order step's or the AI's words to start from.
struct LeadComposeStart: Hashable, Sendable {
    var audience: LeadAudience = .customer
    var supplierUuid: String?
    var template: String?
    var step: String?
    var subject: String?
    var body: String?
    /// Once it's sent, tick this order step too, if it's still the next one ("Email the order" → ordered).
    var markOnSend: String?
}

enum LeadConsent {
    /// The customer's email, phone (last 9 digits) or full name in the text: a supplier would learn who they are,
    /// so the person confirms the customer agreed (as the server checks).
    static func sharesCustomer(_ text: String, email: String?, phone: String?, firstName: String, lastName: String?) -> Bool {
        let low = text.lowercased()
        if let email = email?.lowercased(), !email.isEmpty, low.contains(email) { return true }
        let digits = { (s: String) in s.filter(\.isNumber) }
        if let phone, digits(phone).count >= 7, digits(text).contains(String(digits(phone).suffix(9))) { return true }
        if let last = lastName, !firstName.isEmpty, !last.isEmpty, low.contains("\(firstName) \(last)".lowercased()) { return true }
        return false
    }
}

private extension KeyedDecodingContainer {
    /// The string as sent (numbers stringified); nil when missing or blank.
    func text(_ key: Key) -> String? {
        guard let value = decodeFlexibleString(forKey: key),
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return value
    }
}
