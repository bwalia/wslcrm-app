import Foundation
import Observation
import UIKit

/// The invoice email sheet's state and its send flow, as the web dashboard's Email invoice dialog
/// (`components/invoices/EmailInvoiceDialog.tsx`):
///
/// Send to customer → (no test of this version yet) "send yourself a test first?" → the check (exact checks, the PDF,
/// the AI review) → anything found: Review or Send anyway → "Send invoice … to …?" → sent, or a plain reason why not.
/// Every step ends in a notice or a question; a second tap while one is under way is told so.
@MainActor
@Observable
final class InvoiceEmailModel {
    enum Tab: String, CaseIterable, Identifiable {
        case write, preview, check, history
        var id: String { rawValue }
    }

    /// A question the flow is waiting on (shown in the sheet, above the send buttons).
    enum Prompt: Equatable {
        /// No test of this version has been sent.
        case testFirst
        /// The check found something; `hasError`: a mistake, not just something to look at.
        case findings([InvoiceEmailIssue], hasError: Bool, aiProblem: Bool)
        /// The last question before it goes.
        case confirm
    }

    enum Choice {
        case sendTestFirst, skipTest, review, sendAnyway, send, cancel
    }

    enum Activity: Equatable {
        case idle, checking, sending(test: Bool)
    }

    struct Notice: Equatable {
        enum Kind { case success, info, failure }
        let kind: Kind
        let text: String
    }

    let invoice: Invoice
    private let api: InvoicesAPI
    /// After a real send (and a try-again that went to the customer), with what to tell the person.
    var onSent: @MainActor (String) -> Void

    private(set) var draft: InvoiceEmailDraft?
    private(set) var loadError: APIError?

    // What the person is writing.
    var templateKey = "builtin"
    var to = ""
    var cc = ""
    var bcc = ""
    var showCopies = false
    var ccMe = false
    var subject = ""
    var message = ""
    var includeSignature = true
    var signature = ""
    private(set) var signatureSource: String?
    /// The template's words as loaded: anything else is the person's edit.
    private var loaded = (subject: "", message: "", signature: "")

    // The attached PDF.
    private(set) var pdf: Data?
    /// Its first page, small.
    private(set) var pdfPage: UIImage?
    private(set) var pdfMadeWith: String?
    private(set) var pdfNotice: String?
    private(set) var pdfFailed = false

    private(set) var preview: InvoiceEmailPreview?
    private(set) var previewError: String?
    private(set) var check: InvoiceEmailCheck?
    private var checkedKey: String?
    /// When the running check started (nil when none is running): the sheet counts the seconds.
    private(set) var checkStarted: Date?
    private(set) var history: [InvoiceEmailHistoryItem]?
    private var testedVersion: String?

    /// The invoice has no customer email: the sheet puts To first and the cursor in it.
    private(set) var asksForRecipient = false
    private(set) var prompt: Prompt?
    private(set) var activity: Activity = .idle
    var notice: Notice?
    var tab: Tab = .write
    /// A real send went: the sheet closes.
    private(set) var finished = false

    /// Opened from a lead's "Check and send": no "send yourself a test first?" (the check and the last "Send it?" stay).
    let quickSend: Bool

    init(invoice: Invoice, api: InvoicesAPI, quickSend: Bool = false, onSent: @escaping @MainActor (String) -> Void = { _ in }) {
        self.invoice = invoice
        self.api = api
        self.quickSend = quickSend
        self.onSent = onSent
    }

    // MARK: - Derived

    var isDirty: Bool { subject != loaded.subject || message != loaded.message }
    var signatureEdited: Bool { signature != loaded.signature }
    var sharedServer: Bool { draft?.sharedServer == true }
    var maxPDF: Int { draft?.maxPDFBytes ?? InvoiceEmailWords.defaultMaxPDF }
    var pdfTooBig: Bool { (pdf?.count ?? 0) > maxPDF }
    /// A template design is made by the server, so a big PDF simply isn't posted; a design drawn here must fit.
    var blockedByPDF: Bool { pdfTooBig && draft?.serverPDF != true }
    /// Busy, checking, or waiting on a question: neither send button can be pressed.
    var isBusy: Bool { activity != .idle || prompt != nil || checkStarted != nil }
    var canEmail: Bool { draft?.canEmail != false }
    /// The sheet says why when it can't (no email account, or the role can't send).
    var canSendToCustomer: Bool { canEmail && draft?.canSend != false }

    /// What the customer would get, recipients aside: a test of exactly this is a test of what goes out.
    private var version: String { [subject, message, includeSignature ? signature : "\u{0}"].joined(separator: "\u{1}") }
    var tested: Bool { testedVersion == version }
    /// A check covers the recipients too (is it going to the invoice's customer?).
    private var checkKey: String { [version, to, cc].joined(separator: "\u{2}") }
    var checkIsStale: Bool { check != nil && checkedKey != checkKey }
    /// Changes whenever the preview would.
    var previewKey: String { [checkKey, bcc, includeSignature ? "1" : "0"].joined(separator: "\u{3}") }

    var compose: InvoiceEmailRequest {
        InvoiceEmailRequest(to: to, cc: sharedServer ? "" : cc, bcc: sharedServer ? "" : bcc, subject: subject, message: message,
                            signature: includeSignature ? signature : nil, includeSignature: includeSignature)
    }

    /// The PDF to post: what Download gives, unless it's over the limit (the web's `postedPdf`).
    private var postedPDF: String? { pdf.flatMap { pdfTooBig ? nil : $0.base64EncodedString() } }

    var sentCount: Int { history?.filter(\.reachedCustomer).count ?? 0 }

    // MARK: - Loading

    func load() async {
        loadError = nil
        async let history: Void = refreshHistory()
        do {
            let d = try await api.emailDraft(invoice.id)
            apply(d, keepRecipients: false)
            asksForRecipient = to.trimmedOrNil == nil
            message = InvoiceEmailWords.withReminder(message, InvoiceEmailWords.reminderNote(invoice))
            loaded.message = message
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError {} else { loadError = apiError }
        }
        await history
    }

    /// The draft again (back from the email settings: the sending account may have changed); the edits stay.
    func reloadSending() async {
        guard draft != nil, let d = try? await api.emailDraft(invoice.id, template: templateKey) else { return }
        draft = d
    }

    private func apply(_ d: InvoiceEmailDraft, keepRecipients: Bool) {
        draft = d
        templateKey = d.templateKey
        subject = d.subject ?? ""
        message = d.message ?? ""
        if !keepRecipients {
            to = d.to ?? ""
            cc = d.cc ?? ""
            bcc = d.bcc ?? ""
            signature = d.signature?.body ?? ""
            signatureSource = d.signature?.source
            includeSignature = true
            loaded.signature = signature
        }
        loaded.subject = subject
        loaded.message = message
    }

    /// Start again from another template (the sheet asks first when there are edits).
    func useTemplate(_ key: String) async {
        do {
            apply(try await api.emailDraft(invoice.id, template: key), keepRecipients: true)
        } catch {
            notice = Notice(kind: .failure, text: InvoiceEmailWords.failure(error, maxPDF: maxPDF, doing: "That template couldn't be loaded"))
        }
    }

    func refreshHistory() async {
        if let list = try? await api.emailHistory(invoice.id) { history = list } else if history == nil { history = [] }
    }

    /// The PDF Download gives (the template's from the server, else drawn here); nil while it is being made again.
    func setPDF(_ made: WorkspacePDF.Result?) {
        guard let made else {
            pdf = nil
            pdfPage = nil
            pdfFailed = false
            return
        }
        pdf = made.url.flatMap { try? Data(contentsOf: $0) }
        pdfPage = pdf.flatMap { PDFThumbnail.image($0, width: 180) }
        pdfMadeWith = made.madeWith
        pdfNotice = made.notice
        pdfFailed = pdf == nil
    }

    // MARK: - Preview

    /// The email as it will go. The first one at once, later ones after a pause in typing (the sheet cancels a
    /// pending one when the email changes). A failure says so; the last good preview stays.
    func refreshPreview() async {
        guard draft != nil else { return }
        if preview != nil || previewError != nil {
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
        }
        do {
            let p = try await api.emailPreview(invoice.id, compose)
            guard !Task.isCancelled else { return }
            preview = p
            previewError = nil
        } catch {
            if Task.isCancelled { return }
            if case .cancelled = error.asAPIError { return }
            previewError = InvoiceEmailWords.failure(error, maxPDF: maxPDF, doing: "The preview couldn't be made just now")
        }
    }

    // MARK: - Check

    /// Checks this version: the exact checks, the attached PDF and the AI review. The failure, in plain words, on error.
    @discardableResult
    func runCheck() async -> Result<InvoiceEmailCheck, Failure> {
        guard checkStarted == nil else { return .failure(Failure(text: "The check is already running.")) }
        checkStarted = Date()
        let key = checkKey
        defer { checkStarted = nil }
        var body = compose
        body.pdfBase64 = postedPDF
        do {
            let result = try await api.emailCheck(invoice.id, body)
            check = result
            checkedKey = key
            return .success(result)
        } catch {
            return .failure(Failure(text: InvoiceEmailWords.failure(error, maxPDF: maxPDF, doing: "The email couldn't be checked")))
        }
    }

    struct Failure: Error { let text: String }

    /// The Check section's own button.
    func checkNow() async {
        if case .failure(let failure) = await runCheck() { notice = Notice(kind: .failure, text: failure.text) }
    }

    /// "Use this version": the AI's rewrite (kept only when it gets no fact wrong).
    func useImproved(_ improved: InvoiceEmailCheck.AIReview.Improved) {
        subject = improved.subject
        message = improved.message
        tab = .write
        notice = Notice(kind: .success, text: "Suggested version used. Check the preview, then send yourself a test.")
    }

    // MARK: - Signature

    func saveSignature(forWorkspace: Bool) async {
        do {
            let saved = try await api.saveEmailSignature(signature, forWorkspace: forWorkspace)
            signatureSource = forWorkspace ? saved.effective?.source : "user"
            loaded.signature = signature
            notice = Notice(kind: .success, text: forWorkspace ? "Saved as the workspace signature." : "Saved as your signature.")
        } catch {
            notice = Notice(kind: .failure, text: error.asAPIError.plainMessage)
        }
    }

    // MARK: - Sending

    /// "Send test to me" and "Send to customer".
    func send(test: Bool) async {
        guard !isBusy else {
            notice = Notice(kind: .info, text: "Already on its way. One moment…")
            return
        }
        guard let draft else {
            notice = Notice(kind: .failure, text: "The email isn't ready yet. Wait a moment, or close it and open it again.")
            return
        }
        if let blocked = blockedReason(draft, test: test) {
            notice = Notice(kind: .failure, text: blocked)
            return
        }
        notice = nil
        if test {
            await deliver(test: true)
        } else if !tested && !quickSend {
            prompt = .testFirst
        } else {
            await checkThenConfirm()
        }
    }

    /// Why sending can't start, in plain words with the fix; nil when it can.
    func blockedReason(_ draft: InvoiceEmailDraft, test: Bool) -> String? {
        if draft.canEmail == false { return "Your role can't email invoices. Ask the workspace owner if you need it." }
        if !test && draft.canSend == false {
            return "No email account can send invoices yet. A workspace admin can set one up in Workspace → Email."
        }
        if !test && to.trimmedOrNil == nil { return "Add the customer's email address in To." }
        // Before the test question: the server refuses a wrong address for a test too.
        if let problem = InvoiceEmailWords.recipientProblem(to: to, cc: compose.cc, bcc: compose.bcc,
                                                            sharedServer: draft.sharedServer, maxTo: draft.platformMaxTo ?? 2) {
            return problem
        }
        if pdf == nil && !draft.serverPDF {
            return pdfFailed ? "The invoice PDF couldn't be made. Use “Make the PDF again”, then send."
                : "The PDF is still being made. Try again in a moment."
        }
        if blockedByPDF { return InvoiceEmailWords.tooBig(size: pdf?.count, max: maxPDF) }
        return nil
    }

    /// The person's answer to the question on screen.
    func answer(_ choice: Choice) async {
        guard let asked = prompt else { return }
        prompt = nil
        switch (asked, choice) {
        case (.testFirst, .sendTestFirst):
            await deliver(test: true)
        case (.testFirst, .skipTest):
            await checkThenConfirm()
        case (.findings, .sendAnyway):
            prompt = .confirm
        case (.findings, .review):
            tab = .check
            notice = Notice(kind: .info, text: "Not sent. The Check section shows what to look at.")
        case (.confirm, .send):
            await deliver(test: false)
        default:
            notice = Notice(kind: .info, text: "Not sent.")
        }
    }

    /// The built-in check on this version (unless it already was), stopping to show anything it found.
    private func checkThenConfirm() async {
        var result = checkIsStale ? nil : check
        if result == nil {
            activity = .checking
            switch await runCheck() {
            case .success(let checked): result = checked
            case .failure(let failure):
                notice = Notice(kind: .info, text: "\(failure.text) It wasn't checked, but you can still send it.")
            }
            activity = .idle
        }
        let found = result?.blocking ?? []
        let aiProblem = result?.aiFoundAProblem == true
        if !found.isEmpty || aiProblem {
            prompt = .findings(found, hasError: found.contains { $0.severity == "error" }, aiProblem: aiProblem)
        } else {
            prompt = .confirm
        }
    }

    /// The upload and the send itself. Every outcome ends in a notice; History is refreshed either way (a failed send
    /// is listed as "Not sent" with the reason and Try again).
    private func deliver(test: Bool) async {
        guard let draft else { return }
        activity = .sending(test: test)
        defer { activity = .idle }
        var body = compose
        body.ccMe = ccMe
        body.test = test
        body.templateUuid = templateKey == "builtin" ? nil : templateKey
        body.pdfBase64 = postedPDF
        body.filename = draft.attachment?.filename
        do {
            let sent = try await api.emailSend(invoice.id, body)
            let words = InvoiceEmailWords.sent(sent, test: test)
            await refreshHistory()
            if test {
                testedVersion = version
                notice = Notice(kind: .success, text: words)
            } else {
                onSent(words)
                finished = true
            }
        } catch {
            notice = Notice(kind: .failure, text: InvoiceEmailWords.failure(error, maxPDF: maxPDF, doing: "The email wasn't sent"))
            await refreshHistory()
        }
    }

    /// "Try again" on a failed email in History: sent again as it was written, with the PDF as it is now.
    func retry(_ item: InvoiceEmailHistoryItem) async {
        guard !isBusy else {
            notice = Notice(kind: .info, text: "Already on its way. One moment…")
            return
        }
        activity = .sending(test: item.isTest)
        defer { activity = .idle }
        do {
            let sent = try await api.emailRetry(invoice.id, emailUuid: item.uuid, pdfBase64: postedPDF)
            let words = InvoiceEmailWords.sent(sent, test: sent.test == true)
            notice = Notice(kind: .success, text: words)
            if sent.test != true { onSent(words) }
        } catch {
            notice = Notice(kind: .failure, text: InvoiceEmailWords.failure(error, maxPDF: maxPDF, doing: "The email wasn't sent"))
        }
        await refreshHistory()
    }

    /// The PDF an email attached, as the customer got it.
    func keptCopy(_ item: InvoiceEmailHistoryItem) async -> Data? {
        do {
            return try await api.emailCopy(invoice.id, emailUuid: item.uuid)
        } catch {
            let apiError = error.asAPIError
            notice = Notice(kind: .failure, text: apiError.serverError == nil
                ? InvoiceEmailWords.failure(error, maxPDF: maxPDF, doing: "The PDF couldn't be opened")
                : apiError.plainMessage)
            return nil
        }
    }
}
