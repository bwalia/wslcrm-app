import Foundation

// Invoices — `lapis/routes/invoices.lua`, `queries/InvoiceQueries.lua`.
// - `{ success, data, meta: { total, page, perPage, totalPages } }`; lists paged with `perPage`.
// - `id` is the uuid string, `internal_id` the number. List rows and embedded items/payments have no `uuid` key.
// - The server only ever sets draft / sent / paid / void; partially-paid and overdue are derived here.

enum InvoiceStatus: String, Sendable, CaseIterable {
    case draft, sent, paid, void
    case partiallyPaid = "partially_paid"
    case overdue, cancelled
    case unknown

    init(api raw: String?) { self = InvoiceStatus(rawValue: raw ?? "") ?? .unknown }
}

struct InvoiceLineItem: Identifiable, Hashable, Sendable {
    let id: String
    var description: String
    var quantity: Decimal
    var unitPrice: Decimal
    var taxRate: Decimal
    var taxAmount: Decimal
    var discountPercent: Decimal
    var lineTotal: Decimal
    var sortOrder: Int
}

extension InvoiceLineItem: Decodable {
    enum CodingKeys: String, CodingKey {
        case id, uuid, description, quantity, unitPrice, taxRate, taxAmount, discountPercent, lineTotal, sortOrder
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = c.decodeFlexibleString(forKey: .uuid) ?? c.decodeFlexibleString(forKey: .id) else {
            throw DecodingError.keyNotFound(CodingKeys.id, .init(codingPath: c.codingPath, debugDescription: "Line item without id"))
        }
        self.id = id
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        quantity = c.decodeFlexibleDecimal(forKey: .quantity) ?? 1
        unitPrice = c.decodeFlexibleDecimal(forKey: .unitPrice) ?? 0
        taxRate = c.decodeFlexibleDecimal(forKey: .taxRate) ?? 0
        taxAmount = c.decodeFlexibleDecimal(forKey: .taxAmount) ?? 0
        discountPercent = c.decodeFlexibleDecimal(forKey: .discountPercent) ?? 0
        lineTotal = c.decodeFlexibleDecimal(forKey: .lineTotal) ?? 0
        sortOrder = c.decodeFlexibleInt(forKey: .sortOrder) ?? 0
    }
}

struct InvoicePayment: Identifiable, Hashable, Sendable {
    let id: String
    var amount: Decimal
    var paymentMethod: String?
    var referenceNumber: String?
    var paymentDate: CalendarDay?
    var notes: String?
    /// Who paid (`payer_name`); newer servers only.
    var payerName: String?
    /// The Stripe payment (`pi_…`) when it was paid through Stripe.
    var stripePaymentIntentId: String?
    /// Where it was recorded: api, staff, agent or shop.
    var source: String?

    /// The bank reference, else the Stripe payment's id.
    var displayReference: String? { referenceNumber?.trimmedOrNil ?? stripePaymentIntentId?.trimmedOrNil }
}

extension InvoicePayment: Decodable {
    enum CodingKeys: String, CodingKey {
        case id, uuid, amount, paymentMethod, referenceNumber, paymentDate, notes, payerName, stripePaymentIntentId, source
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = c.decodeFlexibleString(forKey: .uuid) ?? c.decodeFlexibleString(forKey: .id) else {
            throw DecodingError.keyNotFound(CodingKeys.id, .init(codingPath: c.codingPath, debugDescription: "Payment without id"))
        }
        self.id = id
        amount = c.decodeFlexibleDecimal(forKey: .amount) ?? 0
        paymentMethod = try? c.decodeIfPresent(String.self, forKey: .paymentMethod)
        referenceNumber = c.decodeFlexibleString(forKey: .referenceNumber)
        paymentDate = c.decodeDay(forKey: .paymentDate)
        notes = try? c.decodeIfPresent(String.self, forKey: .notes)
        payerName = (try? c.decodeIfPresent(String.self, forKey: .payerName))?.trimmedOrNil
        stripePaymentIntentId = (try? c.decodeIfPresent(String.self, forKey: .stripePaymentIntentId))?.trimmedOrNil
        source = (try? c.decodeIfPresent(String.self, forKey: .source))?.trimmedOrNil
    }
}

struct Invoice: Identifiable, Hashable, Sendable {
    /// The invoice uuid (the API's `id` field).
    let id: String
    var invoiceNumber: String
    var status: InvoiceStatus
    var customerName: String?
    var customerEmail: String?
    var issueDate: CalendarDay?
    var dueDate: CalendarDay?
    var currency: String
    var subtotal: Decimal
    var taxAmount: Decimal
    var totalAmount: Decimal
    var amountPaid: Decimal
    var balanceDue: Decimal
    var notes: String?
    var paymentTermsDays: Int?
    var sentAt: Date?
    var paidAt: Date?
    var voidedAt: Date?
    var createdAt: Date?
    /// Detail only.
    var lineItems: [InvoiceLineItem]
    var payments: [InvoicePayment]
    /// The number the customer sees (PDF, email); the internal `invoice_number` when not set.
    var customerInvoiceNumber: String?
    /// The customer's purchase order number.
    var poNumber: String?
    var paymentMethodUuid: String?
    /// "How to pay" as printed: the invoice's own method, else the workspace's default bank account.
    var paymentMethod: PaymentMethodInfo?
    var customerAddress: String?
    /// The invoice's own copy of the customer's VAT number (editing the customer doesn't change it).
    var customerVatNumber: String?
    /// The template this invoice prints with ("Work order" …); nil = the workspace's design. Detail only.
    var documentTemplateUuid: String?
    /// "Project" and "Order by", printed on the PDF when filled in (kept in the invoice's `metadata`).
    var project: String?
    var orderedBy: String?

    /// What the customer sees as the invoice's number.
    var displayNumber: String { customerInvoiceNumber?.trimmedOrNil ?? invoiceNumber }

    /// `discount_amount` from the API is always 0; the real discount is derived from the totals.
    var discountAmount: Decimal { max(0, subtotal + taxAmount - totalAmount) }

    /// What to show the user, including states the server never stores.
    var displayStatus: InvoiceStatus {
        switch status {
        case .sent:
            if amountPaid > 0 && balanceDue > 0 { return .partiallyPaid }
            if let dueDate, dueDate < CalendarDay(date: Date()), balanceDue > 0 { return .overdue }
            return .sent
        default:
            return status
        }
    }

    var canEditHeader: Bool { status == .draft || status == .sent }
    var canEditItems: Bool { status == .draft || status == .sent }
    var canSend: Bool { status == .draft }
    /// Emailing works in any state but void: a draft is marked sent, later ones are sent again.
    var canEmail: Bool { status != .void && status != .cancelled }
    /// The email button, as the web's: "Send" on a draft, "Email invoice" after. "Email again" only once History shows
    /// one reached the customer (`emailedBefore`): being issued isn't being emailed. An overdue one is a reminder.
    func emailActionTitle(emailedBefore: Bool = false) -> String {
        switch displayStatus {
        case .draft: "Send"
        case .overdue: "Send a reminder"
        default: emailedBefore ? "Email again" : "Email invoice"
        }
    }
    var canVoid: Bool { status != .void }
    var canDelete: Bool { status == .draft }
    /// `POST /invoices/:uuid/mark-paid` also takes a draft: the server issues it (nothing is emailed), then records it.
    var canRecordPayment: Bool {
        status != .paid && status != .void && status != .cancelled && status != .unknown && balanceDue > 0
    }
    var paymentActionTitle: String { status == .draft ? "Mark as paid" : "Record payment" }
}

extension Invoice: Decodable {
    enum CodingKeys: String, CodingKey {
        case id, uuid, invoiceNumber, status, customerName, customerEmail, issueDate, dueDate, currency, subtotal
        case taxAmount, totalAmount, amountPaid, balanceDue, notes, paymentTermsDays, sentAt, paidAt, voidedAt
        case createdAt, lineItems, payments, customerInvoiceNumber, poNumber, paymentMethodUuid, paymentMethod
        case customerAddress, customerVatNumber, documentTemplateUuid, metadata
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = c.decodeFlexibleString(forKey: .uuid) ?? c.decodeFlexibleString(forKey: .id) else {
            throw DecodingError.keyNotFound(CodingKeys.id, .init(codingPath: c.codingPath, debugDescription: "Invoice without id"))
        }
        self.id = id
        invoiceNumber = c.decodeFlexibleString(forKey: .invoiceNumber) ?? ""
        status = InvoiceStatus(api: try? c.decodeIfPresent(String.self, forKey: .status))
        customerName = try? c.decodeIfPresent(String.self, forKey: .customerName)
        customerEmail = try? c.decodeIfPresent(String.self, forKey: .customerEmail)
        issueDate = c.decodeDay(forKey: .issueDate)
        dueDate = c.decodeDay(forKey: .dueDate)
        currency = (try? c.decodeIfPresent(String.self, forKey: .currency)) ?? Formatters.defaultCurrency
        subtotal = c.decodeFlexibleDecimal(forKey: .subtotal) ?? 0
        taxAmount = c.decodeFlexibleDecimal(forKey: .taxAmount) ?? 0
        totalAmount = c.decodeFlexibleDecimal(forKey: .totalAmount) ?? 0
        amountPaid = c.decodeFlexibleDecimal(forKey: .amountPaid) ?? 0
        balanceDue = c.decodeFlexibleDecimal(forKey: .balanceDue) ?? (totalAmount - amountPaid)
        notes = try? c.decodeIfPresent(String.self, forKey: .notes)
        paymentTermsDays = c.decodeFlexibleInt(forKey: .paymentTermsDays)
        sentAt = c.decodeDate(forKey: .sentAt)
        paidAt = c.decodeDate(forKey: .paidAt)
        voidedAt = c.decodeDate(forKey: .voidedAt)
        createdAt = c.decodeDate(forKey: .createdAt)
        lineItems = c.decodeLossyArray(InvoiceLineItem.self, forKey: .lineItems).sorted { $0.sortOrder < $1.sortOrder }
        payments = c.decodeLossyArray(InvoicePayment.self, forKey: .payments)
        customerInvoiceNumber = c.decodeFlexibleString(forKey: .customerInvoiceNumber)?.trimmedOrNil
        poNumber = c.decodeFlexibleString(forKey: .poNumber)?.trimmedOrNil
        paymentMethodUuid = (try? c.decodeIfPresent(String.self, forKey: .paymentMethodUuid))?.trimmedOrNil
        paymentMethod = try? c.decodeIfPresent(PaymentMethodInfo.self, forKey: .paymentMethod)
        // Text, or the object the server keeps (`InvoiceAddress`): either is shown as lines.
        customerAddress = InvoiceAddress.text(try? c.decodeIfPresent(JSONValue.self, forKey: .customerAddress))
        customerVatNumber = c.decodeFlexibleString(forKey: .customerVatNumber)?.trimmedOrNil
        let meta = InvoiceDocMeta.read(c)
        documentTemplateUuid = (try? c.decodeIfPresent(String.self, forKey: .documentTemplateUuid))?.trimmedOrNil
            ?? meta?.documentTemplateUuid
        project = meta?.project
        orderedBy = meta?.orderedBy
    }
}

/// "Project", "Order by" and the template, as kept in the invoice's `metadata` (`InvoiceQueries.docMeta`): an object,
/// or JSON text (the web's `invoiceDocMeta` reads both).
struct InvoiceDocMeta: Decodable, Sendable {
    var project: String?
    var orderedBy: String?
    var documentTemplateUuid: String?

    /// The server's limit for each, after trimming (`#val > 200`: bytes, so an accented letter counts twice).
    static let limit = 200

    enum CodingKeys: String, CodingKey { case project, orderedBy, documentTemplateUuid }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        project = (try? c.decodeIfPresent(String.self, forKey: .project))?.trimmedOrNil
        orderedBy = (try? c.decodeIfPresent(String.self, forKey: .orderedBy))?.trimmedOrNil
        documentTemplateUuid = (try? c.decodeIfPresent(String.self, forKey: .documentTemplateUuid))?.trimmedOrNil
    }

    static func read(_ c: KeyedDecodingContainer<Invoice.CodingKeys>) -> InvoiceDocMeta? {
        if let meta = try? c.decodeIfPresent(InvoiceDocMeta.self, forKey: .metadata) { return meta }
        guard let text = try? c.decodeIfPresent(String.self, forKey: .metadata) else { return nil }
        return try? JSONDecoder.opsAPI().decode(InvoiceDocMeta.self, from: Data(text.utf8))
    }

    /// What's wrong with a typed "Project" or "Order by", in plain words; nil when it can be saved.
    static func problem(_ label: String, _ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.utf8.count > limit ? "\(label) is too long: \(limit) characters at most." : nil
    }
}

/// A way to be paid ("Getting paid"): bank details or instructions, as printed on documents.
struct PaymentMethodInfo: Decodable, Sendable, Hashable, Identifiable {
    var id: String { uuid ?? label }
    var uuid: String?
    var kind: String
    var label: String
    var accountName: String?
    var bankName: String?
    var sortCode: String?
    var accountNumber: String?
    var iban: String?
    var swiftBic: String?
    var instructions: String?
    var isDefault: Bool
    /// "stripe" when a card method takes payments online (the workspace list only; never on an invoice's copy).
    var processor: String?
    /// The largest invoice it takes by card (nil = no limit).
    var maxAmount: Decimal?
    var currency: String?

    enum CodingKeys: String, CodingKey {
        case uuid, kind, label, accountName, bankName, sortCode, accountNumber, iban, swiftBic, instructions, isDefault
        case processor, maxAmount, currency
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try? c.decodeIfPresent(String.self, forKey: .uuid)
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "other"
        label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? Formatters.humanize(kind)
        accountName = (try? c.decodeIfPresent(String.self, forKey: .accountName))?.trimmedOrNil
        bankName = (try? c.decodeIfPresent(String.self, forKey: .bankName))?.trimmedOrNil
        sortCode = c.decodeFlexibleString(forKey: .sortCode)?.trimmedOrNil
        accountNumber = c.decodeFlexibleString(forKey: .accountNumber)?.trimmedOrNil
        iban = (try? c.decodeIfPresent(String.self, forKey: .iban))?.trimmedOrNil
        swiftBic = (try? c.decodeIfPresent(String.self, forKey: .swiftBic))?.trimmedOrNil
        instructions = (try? c.decodeIfPresent(String.self, forKey: .instructions))?.trimmedOrNil
        isDefault = c.decodeFlexibleBool(forKey: .isDefault) ?? false
        processor = (try? c.decodeIfPresent(String.self, forKey: .processor))?.trimmedOrNil
        maxAmount = c.decodeFlexibleDecimal(forKey: .maxAmount)
        currency = (try? c.decodeIfPresent(String.self, forKey: .currency))?.trimmedOrNil
    }

    /// An invoice paid this way gets a private link, a QR code and Pay by card (`lib/invoice-online.lua`).
    var takesCardsOnline: Bool { kind == "card" && processor == "stripe" }

    /// As the "How to pay" pickers list it.
    var pickerLabel: String {
        label + (takesCardsOnline ? " · card online (Stripe)" : "") + (isDefault ? " (default)" : "")
    }

    /// Said under the picker when an invoice is set to be paid this way.
    var onlineNote: String? {
        guard takesCardsOnline else { return nil }
        let limit = maxAmount.flatMap { Formatters.money($0, currency: currency) }.map { " (up to \($0))" } ?? ""
        return "The invoice gets a private link and QR code where the customer can view it and pay by card\(limit). "
            + "Your bank details still print, so they can pay by transfer too."
    }

    /// The lines printed under "How to pay".
    var rows: [(String, String)] {
        [("Account name", accountName), ("Bank", bankName), ("Sort code", sortCode), ("Account number", accountNumber),
         ("IBAN", iban), ("BIC / SWIFT", swiftBic)].compactMap { label, value in value.map { (label, $0) } }
    }

    var heading: String { kind == "bank_transfer" ? "Bank transfer — \(label)" : label }
}

/// `GET /api/v2/invoices/customer-billable`: a customer's approved, un-invoiced hours in a period.
struct CustomerBillablePreview: Decodable, Sendable {
    var currency: String
    var entries: [Entry]
    var count: Int
    var totalHours: Decimal
    var totalAmount: Decimal
    var missingRate: Bool

    struct Entry: Decodable, Sendable, Identifiable, Hashable {
        var id: String { "\(entryId)" }
        var entryId: Int
        var entryDate: CalendarDay?
        var description: String?
        var taskReference: String?
        var projectReference: String?
        var hours: Decimal
        var rate: Decimal
        var amount: Decimal
        var hasRate: Bool

        enum CodingKeys: String, CodingKey {
            case entryId, entryDate, description, taskReference, projectReference, hours, rate, amount, hasRate
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            entryId = c.decodeFlexibleInt(forKey: .entryId) ?? 0
            entryDate = c.decodeDay(forKey: .entryDate)
            description = (try? c.decodeIfPresent(String.self, forKey: .description))?.trimmedOrNil
            taskReference = (try? c.decodeIfPresent(String.self, forKey: .taskReference))?.trimmedOrNil
            projectReference = (try? c.decodeIfPresent(String.self, forKey: .projectReference))?.trimmedOrNil
            hours = c.decodeFlexibleDecimal(forKey: .hours) ?? 0
            rate = c.decodeFlexibleDecimal(forKey: .rate) ?? 0
            amount = c.decodeFlexibleDecimal(forKey: .amount) ?? 0
            hasRate = c.decodeFlexibleBool(forKey: .hasRate) ?? (rate > 0)
        }

        var work: String { taskReference ?? projectReference ?? description ?? "Work" }
    }

    private struct Totals: Decodable {
        var count: FlexibleInt?
        var totalHours: FlexibleDecimal?
        var totalAmount: FlexibleDecimal?
        var missingRate: FlexibleBool?
    }

    enum CodingKeys: String, CodingKey { case currency, entries, totals }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currency = (try? c.decodeIfPresent(String.self, forKey: .currency)) ?? Formatters.defaultCurrency
        entries = c.decodeLossyArray(Entry.self, forKey: .entries)
        let totals = try? c.decodeIfPresent(Totals.self, forKey: .totals)
        count = totals?.count?.value ?? entries.count
        totalHours = totals?.totalHours?.value ?? entries.reduce(0) { $0 + $1.hours }
        totalAmount = totals?.totalAmount?.value ?? entries.reduce(0) { $0 + $1.amount }
        missingRate = totals?.missingRate?.value ?? entries.contains { !$0.hasRate }
    }

    var canInvoice: Bool { count > 0 && !missingRate }
}

/// A customer to bill (`GET /api/v2/timesheets/lookups/customers`).
struct BillableCustomer: Decodable, Sendable, Identifiable, Hashable {
    var id: String { uuid }
    var uuid: String
    var firstName: String?
    var lastName: String?
    var email: String?

    var name: String {
        [firstName, lastName].compactMap { $0?.trimmedOrNil }.joined(separator: " ").trimmedOrNil ?? email ?? "Unnamed"
    }
}

/// `GET /api/v2/vat/invoices/:uuid/check`: what a valid UK VAT invoice must show and this one is missing.
struct VatInvoiceCheck: Decodable, Sendable {
    var ok: Bool
    var missing: [String]
    var simplifiedAllowed: Bool
    var reverseChargeText: String?
    var breakdown: [Rate]
    var supplierVrn: String?

    struct Rate: Decodable, Sendable, Hashable {
        var vatCode: String
        var label: String
        var net: Decimal
        var vat: Decimal

        enum CodingKeys: String, CodingKey { case vatCode, label, net, vat }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            vatCode = (try? c.decodeIfPresent(String.self, forKey: .vatCode)) ?? ""
            label = (try? c.decodeIfPresent(String.self, forKey: .label)) ?? vatCode
            net = c.decodeFlexibleDecimal(forKey: .net) ?? 0
            vat = c.decodeFlexibleDecimal(forKey: .vat) ?? 0
        }
    }

    enum CodingKeys: String, CodingKey { case ok, missing, simplifiedAllowed, reverseChargeText, breakdown, supplierVrn }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = c.decodeFlexibleBool(forKey: .ok) ?? false
        missing = c.decodeLossyArray(String.self, forKey: .missing)
        simplifiedAllowed = c.decodeFlexibleBool(forKey: .simplifiedAllowed) ?? false
        reverseChargeText = (try? c.decodeIfPresent(String.self, forKey: .reverseChargeText))?.trimmedOrNil
        breakdown = c.decodeLossyArray(Rate.self, forKey: .breakdown)
        supplierVrn = (try? c.decodeIfPresent(String.self, forKey: .supplierVrn))?.trimmedOrNil
    }
}

/// The Peppol BIS 3.0 checks of the invoice as an e-invoice.
struct EinvoiceCheck: Decodable, Sendable {
    var valid: Bool
    var errors: [Problem]
    var warnings: [String]

    struct Problem: Decodable, Sendable, Hashable {
        var rule: String
        var message: String
    }

    enum CodingKeys: String, CodingKey { case valid, errors, warnings }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        valid = c.decodeFlexibleBool(forKey: .valid) ?? false
        errors = c.decodeLossyArray(Problem.self, forKey: .errors)
        warnings = c.decodeLossyArray(String.self, forKey: .warnings)
    }
}

struct InvoiceStats: Decodable, Sendable {
    let totalInvoiced: Decimal
    let totalPaid: Decimal
    let totalOutstanding: Decimal
    let totalOverdue: Decimal
    let overdueCount: Int

    enum CodingKeys: String, CodingKey { case totalInvoiced, totalPaid, totalOutstanding, totalOverdue, overdueCount }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        totalInvoiced = c.decodeFlexibleDecimal(forKey: .totalInvoiced) ?? 0
        totalPaid = c.decodeFlexibleDecimal(forKey: .totalPaid) ?? 0
        totalOutstanding = c.decodeFlexibleDecimal(forKey: .totalOutstanding) ?? 0
        totalOverdue = c.decodeFlexibleDecimal(forKey: .totalOverdue) ?? 0
        overdueCount = c.decodeFlexibleInt(forKey: .overdueCount) ?? 0
    }
}

struct TaxRate: Identifiable, Hashable, Sendable, Decodable {
    let id: String
    let name: String
    let rate: Decimal
    let isDefault: Bool

    enum CodingKeys: String, CodingKey { case id, uuid, name, rate, isDefault }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.decodeFlexibleString(forKey: .uuid) ?? c.decodeFlexibleString(forKey: .id) ?? UUID().uuidString
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? ""
        rate = c.decodeFlexibleDecimal(forKey: .rate) ?? 0
        isDefault = c.decodeFlexibleBool(forKey: .isDefault) ?? false
    }
}

// MARK: - Request bodies (never send JSON null — omit instead)

struct InvoiceHeaderBody: Encodable, Sendable, Equatable {
    var customerName: String?
    var customerEmail: String?
    var issueDate: CalendarDay?
    var dueDate: CalendarDay?
    var currency: String?
    var notes: String?
    var paymentTermsDays: Int?
    var lineItems: [LineItemBody]?
    /// The customer's purchase order number ("" clears it).
    var poNumber: String?
    /// "How to pay" ("" = the workspace's default bank account).
    var paymentMethodUuid: String?
    /// The number the customer sees; drafts only ("" = the internal number).
    var customerInvoiceNumber: String?
    /// Always an object: the server's column is JSON and every version takes one (text is refused). `{}` clears it.
    var customerAddress: InvoiceAddress?
    /// The server tidies it ("gb 123 4567 89" → "GB123456789"); "" clears it.
    var customerVatNumber: String?
    /// New invoices only: the customer record it's for. Without `customer_vat_number` the server copies theirs.
    var customerUuid: String?
    /// "Project" and "Order by" on the PDF ("" clears them; 200 characters at most).
    var project: String?
    var orderedBy: String?
    /// The invoice template it prints with ("" = the workspace's default).
    var documentTemplateUuid: String?
}

/// An invoice's "Bill to" address, as the server keeps it (`customer_address`, a JSON column). `InvoiceQueries` stores an
/// object as JSON and refuses typed text ("A value in the request has the wrong format"), on every server version, so the
/// app always sends an object, in the keys the web and the shop send and the server prints from
/// (`DocumentContext.address_lines`, the e-invoice), empty ones left out. People type and read it as lines.
struct InvoiceAddress: Encodable, Equatable, Sendable {
    var line1: String?
    var line2: String?
    var city: String?
    var postcode: String?
    var country: String?

    /// Typed lines, in order: the first is the street, the last the town, a UK postcode and a country on the end come
    /// off into their own keys, and any lines between are joined into line2. One line is split at its commas, as the
    /// server reads one. Empty text is `{}`, which clears the address.
    init(text: String) {
        var lines = text.split(whereSeparator: \.isNewline).compactMap { String($0).trimmedOrNil }
        if lines.count == 1 { lines = lines[0].split(separator: ",").compactMap { String($0).trimmedOrNil } }
        if lines.count > 1, let last = lines.last, Self.isCountry(last) { country = lines.removeLast() }
        // A UK postcode at the end of the last line ("Leeds LS1 1AA").
        if lines.count > 1, let last = lines.last,
           let match = last.firstMatch(of: /\b([A-Z]{1,2}[0-9][A-Z0-9]? ?[0-9][A-Z]{2})$/.ignoresCase()) {
            postcode = String(match.output.1)
            let town = last[..<match.range.lowerBound].trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
            if town.isEmpty { lines.removeLast() } else { lines[lines.count - 1] = town }
        }
        line1 = lines.first
        if lines.count > 1 { city = lines.last }
        if lines.count > 2 { line2 = lines[1..<(lines.count - 1)].joined(separator: ", ") }
    }

    /// The address as lines to show and edit: the server's object in the order it prints one, text (or older JSON text)
    /// as it is, a list line by line. nil when there's nothing (`{}`, `[]`, null).
    static func text(_ value: JSONValue?) -> String? {
        switch value {
        case .string(let s):
            if s.trimmingCharacters(in: .whitespaces).hasPrefix("{"),
               let decoded = try? JSONDecoder().decode(JSONValue.self, from: Data(s.utf8)) { return text(decoded) }
            return s.trimmingCharacters(in: .whitespacesAndNewlines).trimmedOrNil
        case .array(let list):
            return list.compactMap { $0.stringValue?.trimmedOrNil }.joined(separator: "\n").trimmedOrNil
        case .object(let o):
            func part(_ keys: String...) -> String? { keys.lazy.compactMap { o[$0]?.stringValue?.trimmedOrNil }.first }
            let town = [part("city", "town"), part("county"), part("state")].compactMap { $0 }.joined(separator: ", ")
            return [part("company"), part("line1", "address1", "address_line1", "addressLine1"),
                    part("line2", "address2", "address_line2", "addressLine2"), town.trimmedOrNil,
                    part("postcode", "postal_code", "postalCode"), part("country")]
                .compactMap { $0 }.joined(separator: "\n").trimmedOrNil
        default:
            return nil
        }
    }

    /// A country on the address's last line: "United Kingdom", "UK", "England", "France" (any country's English name).
    private static func isCountry(_ line: String) -> Bool {
        let name = line.lowercased()
        if ["uk", "gb", "great britain", "england", "scotland", "wales", "northern ireland"].contains(name) { return true }
        let english = Locale(identifier: "en_GB")
        return Locale.Region.isoRegions.contains { english.localizedString(forRegionCode: $0.identifier)?.lowercased() == name }
    }
}

struct LineItemBody: Encodable, Sendable, Equatable, Hashable {
    var description: String
    var quantity: Decimal
    var unitPrice: Decimal
    var taxRate: Decimal
    var discountPercent: Decimal?
}

/// `POST /api/v2/invoices/:uuid/mark-paid`. Empty optional fields are left out (nil isn't encoded).
struct PaymentBody: Encodable, Sendable, Equatable {
    var amount: Decimal
    var paymentMethod: String
    /// The bank reference or Stripe `pi_…`.
    var reference: String?
    var paymentDate: CalendarDay
    /// Who paid.
    var payerName: String?
    var notes: String?
}

// MARK: - Field-service billing (`/jobs/:uuid/invoice-preview` and `/jobs/:uuid/invoice`)

struct JobInvoicePreview: Decodable, Sendable {
    let currency: String
    let lines: [Line]
    let subtotal: Decimal
    let taxAmount: Decimal
    let total: Decimal
    let missingRate: Bool
    let canInvoice: Bool

    struct Line: Decodable, Sendable, Hashable {
        let source: String?
        let description: String
        let quantity: Decimal
        let unitPrice: Decimal
        let total: Decimal
        let missingRate: Bool

        enum CodingKeys: String, CodingKey { case source, description, quantity, unitPrice, total, missingRate }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            source = try? c.decodeIfPresent(String.self, forKey: .source)
            description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? ""
            quantity = c.decodeFlexibleDecimal(forKey: .quantity) ?? 0
            unitPrice = c.decodeFlexibleDecimal(forKey: .unitPrice) ?? 0
            total = c.decodeFlexibleDecimal(forKey: .total) ?? 0
            missingRate = c.decodeFlexibleBool(forKey: .missingRate) ?? false
        }
    }

    enum CodingKeys: String, CodingKey { case currency, lines, subtotal, taxAmount, total, missingRate, canInvoice }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currency = (try? c.decodeIfPresent(String.self, forKey: .currency)) ?? Formatters.defaultCurrency
        lines = c.decodeLossyArray(Line.self, forKey: .lines)
        subtotal = c.decodeFlexibleDecimal(forKey: .subtotal) ?? 0
        taxAmount = c.decodeFlexibleDecimal(forKey: .taxAmount) ?? 0
        total = c.decodeFlexibleDecimal(forKey: .total) ?? 0
        missingRate = c.decodeFlexibleBool(forKey: .missingRate) ?? false
        canInvoice = c.decodeFlexibleBool(forKey: .canInvoice) ?? false
    }
}

struct JobInvoiceResult: Decodable, Sendable {
    let invoiceUuid: String
    let invoiceNumber: String?
}
