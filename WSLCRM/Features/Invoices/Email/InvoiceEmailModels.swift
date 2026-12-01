import Foundation

// Emailing an invoice (opsapi `routes/invoice-emails.lua`, `queries/InvoiceEmailQueries.lua`, `lib/invoice-email.lua`,
// `lib/invoice-email-check.lua`). Every list can come back as `{}` when empty (lua-cjson), so lists are `LenientList`.

/// What the compose sheet opens with (`GET /api/v2/invoices/:uuid/email/draft`): the template filled in for this
/// invoice (a paid one reads as a receipt, a part-paid one says what's still due), who it goes to, the signature that
/// applies, and how it will be sent.
struct InvoiceEmailDraft: Decodable, Sendable, Equatable {
    struct InvoiceInfo: Decodable, Sendable, Equatable {
        let uuid: String?
        let number: String?
        let status: String?
        let customerName: String?
        let customerEmail: String?
    }

    struct TemplateRef: Decodable, Sendable, Equatable {
        let uuid: String?
        let name: String?
        let builtin: Bool?
    }

    struct Template: Decodable, Sendable, Hashable {
        let uuid: String?
        let name: String
        let isDefault: Bool?
        let builtin: Bool?

        /// What the draft route takes as `template`: "builtin" for the built-in one, else its uuid.
        var key: String { builtin == true ? "builtin" : (uuid ?? "builtin") }
        var title: String { isDefault == true ? "\(name) (default)" : name }
    }

    struct Placeholder: Decodable, Sendable, Hashable {
        let name: String
        let label: String
        /// What it fills in for this invoice ("" when it has nothing, e.g. no PO number).
        let value: String?
    }

    struct Signature: Decodable, Sendable, Equatable {
        let body: String?
        /// "user" (yours), "namespace" (the workspace's) or "none".
        let source: String?
    }

    struct Sender: Decodable, Sendable, Equatable {
        let name: String?
        let email: String?
    }

    struct Attachment: Decodable, Sendable, Equatable {
        let filename: String?
        /// The workspace's design is an HTML template: the server makes the PDF itself when it sends.
        let serverPdf: Bool?
        let maxBytes: Int?
    }

    let invoice: InvoiceInfo
    let to: String?
    let cc: String?
    let bcc: String?
    let subject: String?
    let message: String?
    let template: TemplateRef?
    @LenientList var templates: [Template]
    @LenientList var placeholders: [Placeholder]
    let signature: Signature?
    let sender: Sender?
    let attachment: Attachment?
    /// An email account (or the shared server) can send invoices.
    let canSend: Bool?
    /// No email account of its own: it goes from the shared server, to the customer only (no Cc/Bcc).
    let platformMail: Bool?
    let platformMaxTo: Int?
    /// Who it goes out as and through what; nil when nothing can send.
    let sending: InvoiceEmailSending?
    let onlineLink: String?
    @LenientList var warnings: [String]
    let sentCount: Int?
    /// invoices.update: may send.
    let canEmail: Bool?
    let canEditWorkspaceSignature: Bool?

    /// The template key the sheet shows as chosen.
    var templateKey: String { template?.builtin == true ? "builtin" : (template?.uuid ?? "builtin") }
    var serverPDF: Bool { attachment?.serverPdf == true }
    var maxPDFBytes: Int { attachment?.maxBytes ?? InvoiceEmailWords.defaultMaxPDF }
    var sharedServer: Bool { platformMail == true }
    var number: String { invoice.number ?? "" }
}

/// How an invoice email is sent (`InvoiceEmailQueries.sending`): the workspace's own account, its Microsoft 365 account,
/// or the shared server.
struct InvoiceEmailSending: Decodable, Sendable, Equatable {
    /// "account" | "microsoft" | "platform"
    let via: String?
    let fromName: String?
    let fromEmail: String?
    /// The account's server, "Microsoft 365", or nil for the shared server (its host isn't shown).
    let server: String?
    let accountName: String?
    let platformName: String?
    let readsBounces: Bool?
    /// "Sends from Accounts <accounts@…> using your Microsoft 365 account “Office”"
    let summary: String?
    /// What we can know about bounces, in plain words.
    let bounceNote: String?
}

/// One problem a check found. `source` is "ai" when the AI review raised it.
struct InvoiceEmailIssue: Decodable, Sendable, Hashable {
    let code: String?
    /// "error" | "warning" | "info"
    let severity: String
    /// "to" | "subject" | "message" | "pdf"
    let field: String?
    let message: String
    let source: String?

    var isBlocking: Bool { severity != "info" }
    var fieldLabel: String {
        switch field ?? "" {
        case "to": "To"
        case "subject": "Subject"
        case "message": "Message"
        case "pdf": "PDF"
        default: field?.capitalized ?? ""
        }
    }

    private var rank: Int { severity == "error" ? 0 : severity == "warning" ? 1 : 2 }

    /// Errors first, then warnings, then notes (the web's `sortIssues`).
    static func sorted(_ list: [InvoiceEmailIssue]) -> [InvoiceEmailIssue] {
        list.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
    }
}

/// The email as it will go (`POST …/email/preview`), and the exact checks on it.
struct InvoiceEmailPreview: Decodable, Sendable, Equatable {
    struct From: Decodable, Sendable, Equatable {
        let name: String?
        let email: String?
    }

    let subject: String
    let html: String
    let signature: String?
    @LenientList var to: [String]
    @LenientList var cc: [String]
    @LenientList var bcc: [String]
    let from: From?
    @LenientList var issues: [InvoiceEmailIssue]
}

/// The check before sending (`POST …/email/check`): the exact checks, the attached PDF and the AI review.
struct InvoiceEmailCheck: Decodable, Sendable, Equatable {
    struct AIReview: Decodable, Sendable, Equatable {
        struct Improved: Decodable, Sendable, Equatable {
            let subject: String
            let message: String
        }

        /// "done" | "unavailable" | "failed" | "skipped"
        let status: String
        /// Why it didn't run, in plain words ("The AI review took too long, so only the exact checks ran…").
        let error: String?
        /// "good" | "improve" | "problem"
        let verdict: String?
        let summary: String?
        @LenientList var issues: [InvoiceEmailIssue]
        @LenientList var suggestions: [String]
        let improved: Improved?
        let droppedImproved: String?
        let model: String?
    }

    struct Facts: Decodable, Sendable, Equatable {
        let billToName: String?
        let billToCompany: String?
        @LenientList var billToAddress: [String]
        let customerEmail: String?
        let number: String?
        let total: String?
        let balanceDue: String?
        let dueDate: String?
    }

    @LenientList var issues: [InvoiceEmailIssue]
    let pdfChecked: Bool?
    let ai: AIReview
    let facts: Facts?

    /// Worth stopping for before sending: errors and warnings, from the exact checks and the AI (the web's `blockingIssues`).
    var blocking: [InvoiceEmailIssue] { InvoiceEmailIssue.sorted((issues + ai.issues).filter(\.isBlocking)) }
    var aiFoundAProblem: Bool { ai.status == "done" && ai.verdict == "problem" }
}

/// What a send (or a try-again) answers (`InvoiceEmailQueries.send`).
struct InvoiceEmailSent: Decodable, Sendable, Equatable {
    struct Email: Decodable, Sendable, Equatable {
        let uuid: String?
    }

    struct Delivery: Decodable, Sendable, Equatable {
        let via: String?
        let server: String?
        let fromEmail: String?
        let fromName: String?
    }

    @LenientList var to: [String]
    @LenientList var cc: [String]
    let subject: String?
    let status: String?
    let test: Bool?
    let email: Email?
    let delivery: Delivery?
}

/// One email in the invoice's log (`GET …/emails`, newest first).
struct InvoiceEmailHistoryItem: Decodable, Sendable, Hashable, Identifiable {
    enum Status: String, Sendable {
        case pending, sent, failed, bounced

        var label: String {
            switch self {
            case .pending: "Sending"
            case .sent: "Sent"
            case .failed: "Not sent"
            case .bounced: "Bounced"
            }
        }
    }

    let uuid: String
    let to: String?
    let cc: String?
    let bcc: String?
    let subject: String?
    let message: String?
    let signature: String?
    let attachment: String?
    let sentBy: String?
    let test: Bool?
    let createdAt: String?
    private let status: String?
    let hasCopy: Bool?
    let fromEmail: String?
    let fromName: String?
    let sentVia: String?
    let server: String?
    let messageId: String?
    let sentAt: String?
    let error: String?
    let bouncedAt: String?
    let bounceReason: String?

    var id: String { uuid }
    var isTest: Bool { test == true }
    /// Went to the customer (not a test, not one that failed).
    var reachedCustomer: Bool { !isTest && state == .sent }
    /// Older rows have no status: they were sent.
    var state: Status { status.flatMap(Status.init(rawValue:)) ?? .sent }

    /// "Sent", "Sent (test)", "Not sent", "Bounced".
    var statusLabel: String {
        isTest && (state == .sent || state == .bounced) ? "\(state.label) (test)" : state.label
    }

    var tone: Tone {
        switch state {
        case .failed, .bounced: .danger
        case .pending: .neutral
        case .sent: isTest ? .neutral : .success
        }
    }

    /// One line on what happened: who it went as, the server that took it, and when (the web's `deliveryLine`).
    var deliveryLine: String {
        var parts: [String] = []
        if let email = fromEmail?.trimmedOrNil {
            parts.append("From " + (fromName?.trimmedOrNil.map { "\($0) <\(email)>" } ?? email))
        }
        let accepted = server?.trimmedOrNil ?? (sentVia == "platform" ? "the shared mail server" : nil)
        if state == .sent || state == .bounced {
            let when = Formatters.dateTime(sentAt.flatMap(APIDate.parse)).map { " at \($0)" } ?? ""
            parts.append(accepted.map { "accepted by \($0)\(when)" } ?? "sent")
        }
        if state == .bounced, let bounced = Formatters.dateTime(bouncedAt.flatMap(APIDate.parse)) { parts.append("bounced \(bounced)") }
        if state == .pending { parts.append("going out now") }
        // A failed one with nothing to say says nothing (its badge already says Not sent).
        return parts.isEmpty ? (state == .failed ? "" : "Sent") : parts.joined(separator: " · ")
    }

    var created: Date? { createdAt.flatMap(APIDate.parse) }
}

/// The signatures (`/api/v2/email-signatures`): the workspace's, yours, and the one that applies.
struct InvoiceEmailSignatures: Decodable, Sendable, Equatable {
    let namespace: String?
    let mine: String?
    let effective: InvoiceEmailDraft.Signature?
}

/// The body of preview, check and send (one shape; what a route doesn't read is left out).
struct InvoiceEmailRequest: Encodable, Sendable, Equatable {
    var to: String
    var cc: String
    var bcc: String
    var subject: String
    var message: String
    /// This email's signature; nil uses the one that applies (yours, else the workspace's).
    var signature: String?
    var includeSignature: Bool
    var pdfBase64: String?
    var ai: Bool?
    var ccMe: Bool?
    var test: Bool?
    var templateUuid: String?
    var filename: String?
}

/// The sheet's plain words, shared by the model and its tests.
enum InvoiceEmailWords {
    /// The largest PDF that can be posted (the server says in `attachment.max_bytes`; this is its default).
    static let defaultMaxPDF = 7 * 1024 * 1024

    static func size(_ bytes: Int) -> String {
        bytes < 1024 * 1024 ? "\(max(1, Int((Double(bytes) / 1024).rounded()))) KB"
            : String(format: "%.1f MB", Double(bytes) / 1024 / 1024)
    }

    /// What's wrong with the recipients, checked as the server checks them (`invoice-email.lua`: `addresses`,
    /// `platform_limits`), so a mistake is said before "send yourself a test first?" is asked. nil when they're fine.
    /// `sharedServer`: the workspace has no email account of its own, so To takes `maxTo` addresses at most.
    static func recipientProblem(to: String, cc: String, bcc: String, sharedServer: Bool, maxTo: Int) -> String? {
        for (field, value) in [("To", to), ("Cc", cc), ("Bcc", bcc)] {
            var seen = Set<String>()
            for part in value.split(whereSeparator: { $0 == "," || $0 == ";" }) {
                guard let address = String(part).trimmedOrNil else { continue }
                if address.count > 254 || address.wholeMatch(of: /[^\s@<>,;"]+@[^\s@<>,;"]+\.[^\s@<>,;"]+/) == nil {
                    return "“\(address.prefix(60))” isn’t an email address. Check it in \(field), then send again."
                }
                seen.insert(address.lowercased())
            }
            if seen.count > 10 { return "\(field) takes ten addresses at most." }
            if field == "To" && sharedServer && seen.count > maxTo {
                return "Without your own email account, an invoice can go to \(maxTo) addresses at most. Remove one from To."
            }
        }
        return nil
    }

    static func tooBig(size bytes: Int?, max: Int) -> String {
        (bytes.map { "This PDF is \(size($0)), and" } ?? "The PDF is too big:") + " an email can carry \(size(max)) at most. "
            + "Use a smaller logo or fewer pictures in the invoice design, then make the PDF again."
    }

    /// A send, check or preview that failed, in plain words (the web's `requestError`). A send that timed out may still
    /// have gone, so it says to look at History first.
    static func failure(_ error: Error, maxPDF: Int, doing: String) -> String {
        let apiError = error.asAPIError
        switch apiError {
        case .offline(let urlError) where urlError.code == .timedOut:
            return "\(doing): the server took too long to answer. Check History before trying again."
        case .offline, .transport:
            return "\(doing): we couldn't reach the server. Check your connection, then try again."
        case .cancelled:
            return "\(doing): it was stopped before it finished. Check History before trying again."
        default:
            break
        }
        switch apiError.serverError?.status {
        case 413: return tooBig(size: nil, max: maxPDF)
        case 504: return "\(doing): the server took too long to answer. Check History before trying again."
        default: return apiError.plainMessage
        }
    }

    /// "Invoice emailed from Accounts <a@b> to x@y. It was accepted by smtp.b." (the web's `sentMessage`).
    static func sent(_ sent: InvoiceEmailSent, test: Bool) -> String {
        let d = sent.delivery
        let from = d?.fromEmail?.trimmedOrNil.map { email in " from " + (d?.fromName?.trimmedOrNil.map { "\($0) <\(email)>" } ?? email) } ?? ""
        let by = d?.server?.trimmedOrNil.map { " It was accepted by \($0)." }
            ?? (d?.via == "platform" ? " It was accepted by the shared mail server." : "")
        let to = sent.to.joined(separator: ", ")
        return test ? "Test sent\(from) to \(to).\(by) Check your inbox, then send it to the customer."
            : "Invoice emailed\(from) to \(to).\(by)"
    }

    static func signatureSource(_ source: String?) -> String {
        switch source {
        case "user": "Your signature"
        case "namespace": "Workspace signature"
        default: "No signature saved yet"
        }
    }

    /// An overdue invoice's email starts with a polite reminder (kept from the app's earlier email sheet).
    static func reminderNote(_ invoice: Invoice) -> String? {
        guard invoice.displayStatus == .overdue else { return nil }
        let due = invoice.dueDate.flatMap { Formatters.day($0.date()) }.map { " on \($0)" } ?? ""
        let amount = Formatters.money(invoice.balanceDue, currency: invoice.currency) ?? ""
        return "A friendly reminder that this invoice was due\(due). \(amount) is still to pay. "
            + "If you have already paid, thank you, and please ignore this email."
    }

    /// The reminder goes in after the greeting ("Dear Dave,").
    static func withReminder(_ message: String, _ note: String?) -> String {
        guard let note else { return message }
        var paragraphs = message.components(separatedBy: "\n\n")
        paragraphs.insert(note, at: paragraphs.count > 1 ? 1 : 0)
        return paragraphs.joined(separator: "\n\n")
    }
}
