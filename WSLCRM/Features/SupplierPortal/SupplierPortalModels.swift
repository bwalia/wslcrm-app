import Foundation

// The supplier portal for a supplier's or partner's own login (opsapi docs/SUPPLIER_PORTAL_LEADS.md,
// lapis/routes/supplier-portal-leads.lua, lib/crm/lead-offers.lua, lib/crm/portal-leads.lua). The server decides
// what a login sees and may do (`can`); the customer's details arrive only once the lead is theirs and the
// customer agreed to be introduced.

/// `GET /api/v2/supplier-portal/whoami`.
struct SupplierIdentity: Codable, Sendable, Equatable {
    struct Person: Codable, Sendable, Equatable {
        var name: String?
        var email: String?
    }

    struct Buyer: Codable, Sendable, Equatable { var name: String? }

    struct Features: Codable, Sendable, Equatable {
        var leads: Bool?
        var purchaseOrders: Bool?
    }

    var user: Person
    var company: String?
    var buyer: Buyer?
    var features: Features

    var hasLeads: Bool { features.leads == true }
    /// Who passes them the leads, for sentences ("Emails with Workstation AI").
    var buyerName: String { buyer?.name?.trimmedOrNil ?? "us" }
}

enum SupplierLeadTab: String, CaseIterable, Identifiable, Sendable {
    case available, mine, closed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .available: "New"
        case .mine: "Mine"
        case .closed: "Closed"
        }
    }

    var emptyTitle: String {
        switch self {
        case .available: "No new leads"
        case .mine: "Nothing here yet"
        case .closed: "No closed leads"
        }
    }

    var emptyText: String {
        switch self {
        case .available: "When a customer enquiry is offered to you, it appears here and you get an email."
        case .mine: "Leads you take on appear here."
        case .closed: "Leads you won, lost or passed on are kept here."
        }
    }
}

enum SupplierLeadState: String, Sendable, Equatable, Decodable {
    case available
    case beingClaimed = "being_claimed"
    case signAgreement = "sign_agreement"
    case toAccept = "to_accept"
    case sentToYou = "sent_to_you"
    case yours, won, lost, declined, unavailable
    /// A state this version doesn't know: the server's own label is shown and nothing is assumed.
    case other

    init(from decoder: Decoder) throws {
        self = SupplierLeadState(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }

    var isMine: Bool { [.yours, .won, .lost, .sentToYou].contains(self) }

    var tone: Tone {
        switch self {
        case .available, .toAccept: .success
        case .beingClaimed: .warning
        case .signAgreement: .progress
        case .sentToYou, .yours: .info
        case .won: .success
        case .lost, .declined, .unavailable, .other: .neutral
        }
    }

    var systemImage: String {
        switch self {
        case .available: "hand.raised"
        case .beingClaimed: "clock"
        case .signAgreement: "signature"
        case .toAccept: "questionmark.circle"
        case .sentToYou: "envelope"
        case .yours: "person.crop.circle.badge.checkmark"
        case .won: "trophy"
        case .lost, .declined: "minus.circle"
        case .unavailable: "lock"
        case .other: "circle"
        }
    }
}

/// How the lead reached them: offered (claim and sign), passed (accept or decline), or emailed (answer us).
enum SupplierLeadKind: String, Sendable, Equatable, Decodable {
    case offer, referral, emailed, other

    init(from decoder: Decoder) throws {
        self = SupplierLeadKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
    }

    var receivedWord: String {
        switch self {
        case .offer: "offered"
        case .referral: "passed to you"
        case .emailed, .other: "sent to you"
        }
    }
}

struct SupplierLeadCustomer: Decodable, Sendable, Equatable {
    var name: String?
    var company: String?
    var email: String?
    var phone: String?
    var jobTitle: String?

    /// "Taylor Brooks, Buyer at Example Design Studio Ltd".
    var headline: String {
        let person = [name?.trimmedOrNil, jobTitle?.trimmedOrNil].compactMap { $0 }.joined(separator: ", ")
        switch (person.trimmedOrNil, company?.trimmedOrNil) {
        case (let person?, let company?): return "\(person) at \(company)"
        case (let person?, nil): return person
        case (nil, let company?): return company
        default: return "Name not given"
        }
    }
}

/// A row of the Leads list.
struct SupplierLeadItem: Decodable, Sendable, Identifiable, Equatable {
    let id: String
    var kind: SupplierLeadKind
    var reference: String
    var title: String
    var region: String?
    var dealValue: Decimal?
    var currency: String?
    var commission: String?
    var state: SupplierLeadState
    var stateLabel: String
    var offeredAt: Date?
    var closesAt: Date?
    var claimExpiresAt: Date?
    var customer: SupplierLeadCustomer?
    var closeReason: String?
    var withdrawnReason: String?

    var valueText: String { Formatters.money(dealValue, currency: currency) ?? "Value not known" }
}

struct SupplierLeadList: Decodable, Sendable {
    struct Counts: Decodable, Sendable, Equatable {
        var available: Int?
        var mine: Int?
        var closed: Int?

        subscript(tab: SupplierLeadTab) -> Int {
            switch tab {
            case .available: available ?? 0
            case .mine: mine ?? 0
            case .closed: closed ?? 0
            }
        }
    }

    var items: [SupplierLeadItem]
    var counts: Counts
}

struct SupplierLead: Decodable, Sendable, Identifiable {
    struct Terms: Decodable, Sendable, Equatable {
        var commission: String?
        var commissionMonths: Int?
        var paymentTermsDays: Int?
    }

    struct Agreement: Decodable, Sendable, Equatable {
        var status: String?
        var youSigned: Bool?
        var claimedByYou: Bool?
        var claimedBy: String?
    }

    /// What this login may do now. Anything the server doesn't mention is a no.
    struct Can: Decodable, Sendable, Equatable {
        var claim: Bool?
        var decline: Bool?
        var sign: Bool?
        var report: Bool?
        var accept: Bool?
        var emailCustomer: Bool?
        var messageUs: Bool?
    }

    struct Email: Decodable, Sendable, Identifiable, Equatable {
        let id: String
        var direction: String?
        var by: String?
        var sender: String?
        var subject: String?
        var text: String?
        var at: Date?

        /// Written on this side (by this company), so it's drawn on the right.
        var isOurs: Bool { direction == "to_customer" || direction == "from_you" }
    }

    struct Chat: Decodable, Sendable, Identifiable {
        struct Message: Decodable, Sendable {
            var isCustomer: Bool
            var text: String
            var at: Date?

            private enum Keys: String, CodingKey { case role, text, at }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: Keys.self)
                isCustomer = (try? c.decode(String.self, forKey: .role)) == "customer"
                text = (try? c.decode(String.self, forKey: .text)) ?? ""
                // The website's own timestamp, stored as it came: an odd one mustn't lose the whole lead.
                at = (try? c.decodeIfPresent(Date.self, forKey: .at)) ?? nil
            }
        }

        let id: String
        var startedAt: Date?
        var summary: String?
        var messages: [Message]
    }

    let id: String
    /// Missing from the answers to claiming, signing and declining an offer.
    var kind: SupplierLeadKind?
    var reference: String
    var title: String
    var region: String?
    var dealValue: Decimal?
    var currency: String?
    var commission: String?
    var state: SupplierLeadState
    var stateLabel: String
    var offeredAt: Date?
    var closesAt: Date?
    var claimExpiresAt: Date?
    var closeReason: String?
    var withdrawnReason: String?
    var brief: String?
    var message: String?
    var claimHours: Int?
    var terms: Terms?
    var agreement: Agreement?
    var can: Can
    var contactShared: Bool?
    var contactNote: String?
    var wonValue: Decimal?
    var yourReference: String?
    var customer: SupplierLeadCustomer?
    var chats: [Chat]?
    /// Emails with the customer since the lead became theirs.
    var conversation: [Email]?
    /// Our emails to the supplier about this lead, and their answers (an emailed lead).
    var emails: [Email]?

    /// What the person is told at the top of the lead.
    func notice(buyer: String) -> (text: String, tone: Tone, systemImage: String)? {
        let we = buyer == "us" ? "We" : buyer
        switch state {
        case .available:
            guard let closesAt, let when = Formatters.dateTime(closesAt) else { return nil }
            return ("Open to claim until \(when). Other partners may have been offered it too: the first to claim and "
                    + "sign gets it.", .info, "clock")
        case .beingClaimed:
            let closes = Formatters.dateTime(closesAt).map { " The offer closes \($0)." } ?? ""
            return ("Another partner is claiming this lead. If they don’t sign in time, it becomes available again."
                    + closes, .warning, "clock")
        case .toAccept:
            return ("\(we) passed this customer to you. Accept it to take it on, or pass if it isn’t for you.",
                    .info, "person.2")
        case .sentToYou:
            return ("\(we) emailed you about this customer. Answer below"
                    + (can.emailCustomer == true ? ", or write to the customer." : "."), .info, "envelope")
        case .unavailable:
            let why = withdrawnReason?.trimmedOrNil.map { " Reason: \($0)" } ?? ""
            return ((closeReason?.trimmedOrNil ?? "This lead is no longer available") + "." + why, .neutral, "info.circle")
        case .declined:
            return ("You passed on this lead.", .neutral, "info.circle")
        case .won:
            let value = Formatters.money(wonValue, currency: currency).map { " (\($0))" } ?? ""
            let ref = yourReference?.trimmedOrNil.map { ", your reference \($0)" } ?? ""
            return ("You reported this lead as won\(value)\(ref). We’ll invoice the commission.", .success, "trophy")
        case .lost:
            return ("You reported that this lead didn’t turn into a sale.", .neutral, "info.circle")
        case .signAgreement, .yours, .other:
            return nil
        }
    }

    /// Where the agreement stands while the lead waits for it.
    func agreementStatus(buyer: String) -> (title: String, text: String)? {
        guard state == .signAgreement else { return nil }
        if agreement?.youSigned == true {
            return ("You’ve signed. Waiting for \(buyer) to countersign",
                    "The lead is yours as soon as the agreement is countersigned. There’s nothing more for you to do.")
        }
        let deadline = Formatters.dateTime(claimExpiresAt).map { " It must be signed by \($0), or the lead is offered again." }
            ?? " If it isn’t signed in time, the lead is offered again."
        if agreement?.claimedByYou == false {
            let who = agreement?.claimedBy?.trimmedOrNil ?? "A colleague"
            return ("\(who) is signing the agreement",
                    "\(who) claimed this lead for your company, so the agreement went to them to sign." + deadline)
        }
        if agreement?.status == "changes_requested" {
            return ("You asked for changes", "We’re looking at the changes you asked for and will be in touch.")
        }
        return ("Waiting for your signature", "Sign the introduction agreement to make this lead yours." + deadline)
    }
}

/// `POST …/claim` and `…/sign-link`.
struct SupplierSignLink: Decodable, Sendable {
    var lead: SupplierLead
    var signingUrl: String?

    /// The link's secret, from its address (`https://…/sign/<token>`): the app signs through the API with it.
    var token: String? { Self.token(in: signingUrl) }

    static func token(in address: String?) -> String? {
        guard let address, let path = URLComponents(string: address)?.path else { return nil }
        let parts = path.split(separator: "/")
        guard parts.count >= 2, parts[parts.count - 2] == "sign", let last = parts.last else { return nil }
        let token = String(last)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        guard token.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return token
    }
}

struct SupplierClaimBody: Encodable, Sendable, Equatable {
    var signerTitle: String?
    var companyDetails: String?
}

struct SupplierOutcomeBody: Encodable, Sendable, Equatable {
    var outcome: String
    var dealValue: String?
    var reference: String?
    var notes: String?

    /// "61,500.00" → "61500.00", or nil when it isn't clearly an amount above zero. `locale` is the person's: in
    /// Germany "61.500,00" is the same amount. One or two digits after either separator are always pence, so
    /// "61500.50" typed in Germany is never read as six million; "61.500" in the UK is refused, not guessed.
    static func amount(_ typed: String, locale: Locale = .current) -> String? {
        let decimal = locale.decimalSeparator == "," ? "," : "."
        let group = decimal == "," ? "." : ","
        var text = typed.filter { !$0.isWhitespace && !"£$€’'".contains($0) }
        let grouped = "^\\d{1,3}(\\\(group)\\d{3})+(\\\(decimal)\\d{1,2})?$"
        if text.range(of: grouped, options: .regularExpression) != nil { text = text.replacingOccurrences(of: group, with: "") }
        guard text.range(of: #"^\d{1,12}([.,]\d{1,2})?$"#, options: .regularExpression) != nil else { return nil }
        text = text.replacingOccurrences(of: ",", with: ".")
        guard let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        return text
    }
}

// MARK: - The agreement

/// The agreement to sign (`GET /api/v2/public/contracts/sign/:token`).
struct AgreementSigning: Decodable, Sendable {
    struct Contract: Decodable, Sendable {
        var title: String
        var bodyHtml: String
        var expiresAt: Date?
    }

    struct Signer: Decodable, Sendable {
        var name: String?
        var email: String?
        var title: String?
        var party: String?
    }

    struct Party: Decodable, Sendable, Equatable {
        var name: String?
        var company: String?
        var status: String?
        var party: String?
        var kind: String?
        var signedAt: Date?
    }

    var contract: Contract
    var signer: Signer
    var parties: [Party]
    var consentText: String?
    var canSign: Bool?
    var emailCodeRequired: Bool?
    var state: String?
    var message: String?
    var downloadAvailable: Bool?

    /// The company they sign for, when it isn't just themself.
    var signsFor: String? {
        let mine = parties.first { $0.party == signer.party && $0.name == signer.name } ?? parties.first { $0.party == signer.party }
        guard let company = mine?.company?.trimmedOrNil, company.lowercased() != signer.name?.lowercased() else { return nil }
        return company
    }

    var isSignedByMe: Bool { state == "signed" || state == "completed" }

    var stateText: String {
        if let message = message?.trimmedOrNil { return message }
        switch state {
        case "signed": return "Thank you, you’ve signed. We’ll email everyone the signed copy once all parties have signed."
        case "completed": return "Everyone has signed."
        case "waiting": return "The other party signs first. We’ll email you when it’s your turn."
        case "declined": return "This agreement was declined."
        case "void": return "This agreement was withdrawn and can no longer be signed."
        case "expired": return "This signing link has expired."
        case "changes_requested": return "Signing is paused while the changes someone asked for are looked at."
        default: return "This agreement can’t be signed at the moment."
        }
    }
}

struct AgreementSignBody: Encodable, Sendable, Equatable {
    var typedName: String
    var title: String?
    var consent = true
}

/// `POST …/otp`: where the code went and when another can be asked for.
struct AgreementCodeSent: Decodable, Sendable {
    var to: String?
    var resendAfter: Int?
}
