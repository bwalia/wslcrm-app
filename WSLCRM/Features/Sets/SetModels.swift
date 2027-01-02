import Foundation

// Sets: a customer's products side by side in a project, as the web shop and dashboard have them (opsapi lapis/routes/shop-projects.lua,
// routes/supplier-portal.lua, queries/ShopSetSupplierQueries.lua). Staff price them, ask suppliers, and give them to the customer; a
// supplier prices them in the portal and may make a Set of their own. Prices are for one, ex VAT, in the currency's smallest unit.

// MARK: - Shared by staff and suppliers

struct SetOption: Decodable, Sendable, Hashable {
    var name: String
    var qty: Int?

    static func summary(_ options: [SetOption]) -> String? {
        options.map { ($0.qty ?? 1) > 1 ? "\($0.qty ?? 1) × \($0.name)" : $0.name }.joined(separator: ", ").trimmedOrNil
    }
}

/// What a supplier charges us for one.
struct SetSupplierPrice: Decodable, Sendable, Equatable {
    var unitPriceMinor: Int
    var leadDays: Int?
    var note: String?
    /// The product, its options or how many changed after they gave it.
    var changed: Bool
}

enum SetSuggestionKind: String, CaseIterable, Identifiable, Sendable, Decodable {
    case comment, swap, add, remove

    var id: String { rawValue }
    init(from decoder: Decoder) throws {
        self = SetSuggestionKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .comment
    }

    var title: String {
        switch self {
        case .comment: "Comment"
        case .swap: "Swap something"
        case .add: "Add something"
        case .remove: "Leave something out"
        }
    }

    var needsProduct: Bool { self == .swap || self == .remove }
}

struct SetComment: Decodable, Sendable, Identifiable, Equatable {
    var uuid: String
    var product: String?
    var kind: SetSuggestionKind
    var body: String
    var bySupplier: Bool
    var by: String?
    var at: Date?
    /// Staff only: what the customer was shown, and their yes or no.
    var shownText: String?
    var answer: String?

    var id: String { uuid }
}

/// A Set a supplier made themselves for the same customer.
struct SetOffer: Decodable, Sendable, Identifiable, Equatable {
    struct Line: Decodable, Sendable, Equatable {
        var name: String
        var qty: Int
        var options: [SetOption]
        var unitPriceMinor: Int
        var leadDays: Int?
    }

    enum Status: String, Decodable, Sendable {
        case sent, approved, declined, other
        init(from decoder: Decoder) throws { self = Status(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other }

        var title: String {
            switch self {
            case .sent: "Waiting for an answer"
            case .approved: "With the customer"
            case .declined: "Not used"
            case .other: "Answered"
            }
        }

        var tone: Tone { self == .approved ? .success : self == .sent ? .warning : .neutral }
        var systemImage: String { self == .approved ? "checkmark.circle" : self == .sent ? "clock" : "minus.circle" }
    }

    var uuid: String
    var title: String
    var note: String?
    var lines: [Line]
    var currency: String
    var totalMinor: Int
    var status: Status
    var at: Date?
    /// Where the customer opens it, for staff, and for a supplier who may know who the customer is.
    var url: String?

    var id: String { uuid }
    func customerPays(adding percent: Double) -> Int {
        lines.reduce(0) { $0 + SetPricing.sell($1.unitPriceMinor, adding: percent) * $1.qty }
    }
}

enum SetPricing {
    /// Our cost plus a percentage, rounded as the server rounds it.
    static func sell(_ minor: Int, adding percent: Double) -> Int { Int((Double(minor) * (1 + percent / 100) + 0.5).rounded(.down)) }

    /// "10" or "12.5" → 0 to 500. Nil for anything else.
    static func percent(_ text: String) -> Double? {
        guard let value = Double(text.replacingOccurrences(of: "%", with: "").replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)), (0...500).contains(value) else { return nil }
        return value
    }

    /// Days typed by a person: nil inside is none given; nil outside isn't a number of days.
    static func days(_ text: String) -> Int?? {
        guard let text = text.trimmedOrNil else { return .some(nil) }
        guard let value = Int(text), (0...730).contains(value) else { return nil }
        return .some(value)
    }

    /// A price above zero.
    static func price(_ text: String) -> Int? { ShopMoney.minor(from: text).flatMap { $0 > 0 ? $0 : nil } }
}

enum SetSentStatus: String, Decodable, Sendable {
    case sent, claimed, declined, withdrawn, other
    init(from decoder: Decoder) throws { self = SetSentStatus(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other }

    var title: String {
        switch self {
        case .sent, .other: "Asked"
        case .claimed: "Claimed"
        case .declined: "Passed on it"
        case .withdrawn: "Taken back"
        }
    }

    var tone: Tone { self == .claimed ? .success : .neutral }
    var systemImage: String { self == .claimed ? "hand.raised.fill" : self == .declined ? "minus.circle" : "paperplane" }
}

// MARK: - The supplier's side

struct PortalSetRow: Decodable, Sendable, Identifiable, Equatable {
    var uuid: String
    var title: String
    var status: SetSentStatus
    var sentAt: Date?
    var new: Bool?
    var products: Int
    var toPrice: Int

    var id: String { uuid }
}

struct PortalSet: Decodable, Sendable, Equatable {
    struct Line: Decodable, Sendable, Identifiable, Equatable {
        var uuid: String
        var name: String
        var sku: String?
        var qty: Int
        var options: [SetOption]
        var price: SetSupplierPrice?
        var id: String { uuid }
    }

    struct Customer: Decodable, Sendable, Equatable {
        struct Form: Decodable, Sendable, Identifiable, Equatable {
            var code: String
            var title: String
            var signed: Bool
            var checked: Bool
            var id: String { code }
        }

        var company: String
        var name: String?
        var email: String?
        var address: String?
        var endUser: String?
        var forms: [Form]
    }

    var uuid: String
    var title: String
    var brief: String?
    var status: SetSentStatus
    var claimable: Bool
    var country: String?
    var currency: String
    var lines: [Line]
    var totalMinor: Int
    var toPrice: Int
    var comments: [SetComment]
    /// Nil until they've claimed it and the customer has agreed to share who they are.
    var customer: Customer?
    var offers: [SetOffer]?
}

struct PortalSetProduct: Decodable, Sendable, Identifiable, Equatable {
    var uuid: String
    var name: String
    var sku: String?
    var id: String { uuid }
}

struct PortalPriceBody: Encodable, Sendable {
    var lineUuid: String
    /// Nil takes a price back: sent as null, because the server needs the key.
    var unitPriceMinor: Int?
    var leadDays: Int?
    var note: String?

    enum CodingKeys: String, CodingKey { case lineUuid, unitPriceMinor, leadDays, note }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(lineUuid, forKey: .lineUuid)
        try c.encode(unitPriceMinor, forKey: .unitPriceMinor)
        try c.encodeIfPresent(leadDays, forKey: .leadDays)
        try c.encodeIfPresent(note, forKey: .note)
    }
}

struct PortalOfferBody: Encodable, Sendable {
    struct Line: Encodable, Sendable {
        /// One of these: a product as it was asked for, or one from the shop.
        var lineUuid: String?
        var productUuid: String?
        var qty: Int
        var unitPriceMinor: Int
        var leadDays: Int?
    }

    var title: String
    var note: String?
    var lines: [Line]
}

// MARK: - Staff

struct SetProjectRow: Decodable, Sendable, Identifiable, Hashable {
    struct Account: Decodable, Sendable, Hashable { var uuid: String, name: String }
    var uuid: String
    var name: String
    var location: String?
    var status: String
    var account: Account
    var lists: Int
    var products: Int
    var updatedAt: Date?
    var id: String { uuid }
}

struct CustomerSetLine: Decodable, Sendable, Identifiable, Equatable {
    var uuid: String
    var productUuid: String
    var name: String
    var sku: String?
    var qty: Int
    var selections: JSONValue?
    var options: [SetOption]
    var note: String?
    /// agreed: this customer's own price. shop: the shop's. confirm: waiting for one.
    var priceStatus: String
    var unitPriceMinor: Int?
    var lineTotalMinor: Int?
    var shopPriceMinor: Int?
    var problems: [String]
    var hasOptions: Bool?
    var id: String { uuid }
}

struct CustomerSet: Decodable, Sendable, Identifiable, Equatable {
    struct Quote: Decodable, Sendable, Equatable { var uuid: String, quoteNumber: String }
    var uuid: String
    var kind: String?
    var name: String
    var note: String?
    var status: String
    var version: Int
    var currency: String
    var subtotalMinor: Int
    var toConfirm: Int
    var lines: [CustomerSetLine]
    /// The customer can see it.
    var sharedAt: Date?
    /// The customer made it.
    var madeBy: String?
    var quote: Quote?

    var id: String { uuid }
    var customerSees: Bool { sharedAt != nil || madeBy != nil }
}

struct SetProject: Decodable, Sendable, Equatable {
    struct Answers: Decodable, Sendable, Equatable { var country: String? }
    var uuid: String
    var name: String
    var location: String?
    var status: String
    var account: SetProjectRow.Account
    var lists: [CustomerSet]
    var answers: Answers?
    var active: [CustomerSet] { lists.filter { $0.status == "active" } }

    enum CodingKeys: String, CodingKey { case uuid, name, location, status, account, lists, answers }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        name = try c.decode(String.self, forKey: .name)
        location = try c.decodeIfPresent(String.self, forKey: .location)
        status = try c.decode(String.self, forKey: .status)
        account = try c.decode(SetProjectRow.Account.self, forKey: .account)
        lists = try c.decode([CustomerSet].self, forKey: .lists)
        answers = try? c.decodeIfPresent(Answers.self, forKey: .answers) // nothing answered arrives as []
    }
}

struct SetActivity: Decodable, Sendable, Equatable {
    struct Request: Decodable, Sendable, Identifiable, Equatable {
        var uuid: String
        var listUuid: String
        var listName: String
        var email: String
        var name: String?
        var note: String?
        var createdAt: Date?
        var doneAt: Date?
        var id: String { uuid }
    }

    struct Link: Decodable, Sendable, Equatable {
        var listUuid: String
        var endsAt: Date?
        var people: [String]?
        var anyone: Bool?
        var viewers: [String]
    }

    var requests: [Request]
    var links: [Link]?
}

struct SetCustomerAccount: Decodable, Sendable, Identifiable, Hashable {
    var uuid: String
    var name: String
    var id: String { uuid }
}

struct SetCustomerPeople: Decodable, Sendable {
    struct Person: Decodable, Sendable, Identifiable, Hashable {
        var uuid: String
        var email: String
        var firstName: String?
        var lastName: String?
        var status: String
        var id: String { uuid }
        var name: String { [firstName, lastName].compactMap { $0?.trimmedOrNil }.joined(separator: " ").trimmedOrNil ?? email }
    }

    var members: [Person]
}

struct SetLink: Decodable, Sendable, Equatable {
    var url: String
    var expiresAt: Date?
}

struct SetSent: Decodable, Sendable { var sent: [String], url: String }

struct SetSuppliers: Decodable, Sendable, Equatable {
    struct Sent: Decodable, Sendable, Identifiable, Equatable {
        struct Opened: Decodable, Sendable, Equatable { var what: String, revision: Int?, by: String?, at: Date? }
        var uuid: String
        var supplierUuid: String
        var supplierName: String
        var title: String
        var status: SetSentStatus
        var openedAt: Date?
        /// By line.
        var prices: [String: SetSupplierPrice]
        var comments: [SetComment]
        var opens: [Opened]?
        var offers: [SetOffer]?
        var id: String { uuid }

        enum CodingKeys: String, CodingKey { case uuid, supplierUuid, supplierName, title, status, openedAt, prices, comments, opens, offers }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            uuid = try c.decode(String.self, forKey: .uuid)
            supplierUuid = try c.decode(String.self, forKey: .supplierUuid)
            supplierName = try c.decode(String.self, forKey: .supplierName)
            title = try c.decode(String.self, forKey: .title)
            status = try c.decode(SetSentStatus.self, forKey: .status)
            openedAt = try c.decodeIfPresent(Date.self, forKey: .openedAt)
            // No prices arrive as an empty list, not an empty object.
            if let none = try? c.decode([JSONValue].self, forKey: .prices), none.isEmpty { prices = [:] } else {
                prices = try c.decode([String: SetSupplierPrice].self, forKey: .prices)
            }
            comments = try c.decode([SetComment].self, forKey: .comments)
            opens = try c.decodeIfPresent([Opened].self, forKey: .opens)
            offers = try c.decodeIfPresent([SetOffer].self, forKey: .offers)
        }

        /// What it costs us at their prices, and how many products they haven't priced as they are now.
        func cost(of lines: [CustomerSetLine]) -> (total: Int, missing: Int) {
            lines.reduce(into: (0, 0)) { sum, line in
                if let price = prices[line.uuid], !price.changed { sum.0 += price.unitPriceMinor * line.qty } else { sum.1 += 1 }
            }
        }

        func customerPays(for lines: [CustomerSetLine], adding percent: Double) -> Int {
            lines.reduce(0) { sum, line in
                guard let price = prices[line.uuid], !price.changed else { return sum }
                return sum + SetPricing.sell(price.unitPriceMinor, adding: percent) * line.qty
            }
        }
    }

    struct Choice: Decodable, Sendable, Identifiable, Equatable {
        var uuid: String
        var name: String
        var inPortal: Bool
        var asked: Bool
        var id: String { uuid }
    }

    var sent: [Sent]
    var suppliers: [Choice]
    var customerOk: Bool?
    var emailed: Int?
    /// Still with them.
    var asked: [Sent] { sent.filter { $0.status != .withdrawn } }
}

struct SetUsedPrices: Decodable, Sendable { var list: CustomerSet, priced: Int, skipped: Int }

enum SetCountry {
    static func name(_ code: String?) -> String? {
        code?.trimmedOrNil.map { Locale(identifier: "en_GB").localizedString(forRegionCode: $0) ?? $0 }
    }
}

/// "1 product", "3 products".
func setCount(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }
