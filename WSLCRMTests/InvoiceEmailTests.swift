import SwiftUI
import XCTest
@testable import WSLCRM

/// Emailing an invoice (opsapi routes/invoice-emails.lua). The JSON is shaped as InvoiceEmailQueries / the check lib
/// build it, lua-cjson included: an empty list arrives as `{}`, and a nil field is left out.
@MainActor
final class InvoiceEmailTests: XCTestCase {

    // MARK: - Server JSON

    /// InvoiceEmailQueries.draft for a paid invoice: the built-in template reads as a receipt, the workspace has no email
    /// account of its own (the shared server), its invoice design is a template (the server makes the PDF).
    nonisolated static let paidDraft = #"""
    {"success":true,"data":{
     "invoice":{"uuid":"inv-9","number":"INV-0009","status":"paid","customer_name":"Source Office Supplies Ltd",
                "customer_email":"dave@source.example"},
     "to":"dave@source.example","cc":"","bcc":"",
     "subject":"Invoice INV-0009 from Workstation Solutions Ltd",
     "message":"Dear Dave,\n\nHere is invoice INV-0009 for £5,400.00, dated 1 Nov 2026. It is paid in full. Thank you.\n\nView the invoice online: https://pay.example/i/abc\n\nIf you have any questions, just reply to this email.\n\nKind regards,",
     "template":{"name":"Invoice (built-in)","builtin":true},
     "templates":[{"name":"Invoice (built-in)","subject":"Invoice {{invoice.number}} from {{company.name}}","body":"Dear …",
                   "is_default":false,"builtin":true},
                  {"uuid":"t-1","name":"Friendly","subject":"Your invoice","body":"Hi {{customer.first_name}}","is_default":true,
                   "builtin":false,"updated_at":"2026-11-28 10:00:00.12"}],
     "placeholders":[{"name":"customer.name","label":"The customer's name","value":"Dave Piper"},
                     {"name":"invoice.po_number","label":"The customer's PO number","value":""}],
     "signature":{"body":"Balinder Walia\nDirector","source":"namespace"},
     "sender":{"name":"Balinder Walia","email":"bal@workstation.example"},
     "attachment":{"filename":"Invoice-INV-0009.pdf","server_pdf":true,"max_bytes":7340032},
     "can_send":true,"platform_mail":true,"platform_max_to":2,
     "sending":{"via":"platform","from_name":"Workstation Solutions Ltd","from_email":"noreply@opsapi.example",
                "platform_name":"OpsAPI","reads_bounces":false,
                "summary":"Sends from Workstation Solutions Ltd <noreply@opsapi.example> using OpsAPI's shared mail server",
                "bounce_note":"We can't see the customer's inbox, and a bounce would go to the shared server, not to you."},
     "online_link":"https://pay.example/i/abc",
     "warnings":["This invoice is already paid."],
     "sent_count":2,"can_email":true,"can_edit_workspace_signature":false}}
    """#

    /// A part-paid invoice from the workspace's own account, its design drawn on the device (the app posts the PDF).
    nonisolated static let partPaidDraft = #"""
    {"success":true,"data":{
     "invoice":{"uuid":"inv-1","number":"INV-0001","status":"partially_paid","customer_name":"Acme Ltd","customer_email":"pay@acme.test"},
     "to":"pay@acme.test","cc":"","bcc":"",
     "subject":"Invoice INV-0001 from Workstation",
     "message":"Dear Acme,\n\nPlease find attached invoice INV-0001 for £120.00, dated 1 Nov 2026.\n\n£20.00 has been paid; £100.00 is still due by 15 Nov 2026.\n\nKind regards,",
     "template":{"name":"Invoice (built-in)","builtin":true},
     "templates":[{"name":"Invoice (built-in)","subject":"s","body":"b","is_default":true,"builtin":true}],
     "placeholders":[{"name":"invoice.balance_due","label":"What is still to pay, with currency","value":"£100.00"}],
     "signature":{"body":"","source":"none"},
     "sender":{"name":"Tom","email":"tom@workstation.example"},
     "attachment":{"filename":"Invoice-INV-0001.pdf","server_pdf":false,"max_bytes":7340032},
     "can_send":true,"platform_mail":false,"platform_max_to":2,
     "sending":{"via":"account","from_name":"Accounts","from_email":"accounts@workstation.example","server":"smtp.workstation.example",
                "account_name":"Accounts","reads_bounces":true,"bounce_to":"accounts@workstation.example",
                "summary":"Sends from Accounts <accounts@workstation.example> using your email account “Accounts” (smtp.workstation.example)",
                "bounce_note":"If it bounces, the bounce comes back to accounts@workstation.example, and we'll mark it here and tell you."},
     "warnings":{},"sent_count":0,"can_email":true,"can_edit_workspace_signature":true}}
    """#

    nonisolated static let sentToCustomer = #"""
    {"success":true,"data":{"to":["pay@acme.test"],"cc":{},"bcc":{},"subject":"Invoice INV-0001 from Workstation","status":"sent",
     "test":false,"email":{"uuid":"em-2","created_at":"2026-11-29 10:00:00"},
     "attachment":{"filename":"Invoice-INV-0001.pdf","sha256":"ab","size":1234,"source":"checked","copy_kept":true},
     "delivery":{"via":"account","server":"smtp.workstation.example","message_id":"<invoice-email.em-2@workstation.example>",
                 "from_email":"accounts@workstation.example","from_name":"Accounts"}}}
    """#

    nonisolated static let sentTest = #"""
    {"success":true,"data":{"to":["tom@workstation.example"],"cc":{},"bcc":{},"subject":"Invoice INV-0001 from Workstation",
     "status":"partially_paid","test":true,"email":{"uuid":"em-1"},
     "delivery":{"via":"account","server":"smtp.workstation.example","from_email":"accounts@workstation.example","from_name":"Accounts"}}}
    """#

    nonisolated static let cleanCheck = #"""
    {"success":true,"data":{"issues":{},"pdf_checked":true,
     "ai":{"status":"failed","reason":"timeout","error":"The AI review took too long, so only the exact checks ran. You can still send, or check again."},
     "facts":{"bill_to_name":"Acme Ltd","bill_to_address":{},"customer_email":"pay@acme.test","number":"INV-0001",
              "total":"£120.00","balance_due":"£100.00","due_date":"15 Nov 2026"}}}
    """#

    nonisolated static let checkWithMistakes = #"""
    {"success":true,"data":{"issues":[
       {"code":"GREETING_NAME","severity":"error","field":"message","message":"The greeting says \"John\", but the invoice is billed to Acme Ltd."},
       {"code":"SUBJECT_NUMBER","severity":"info","field":"subject","message":"The subject doesn't name the invoice."}],
     "pdf_checked":false,
     "ai":{"status":"done","verdict":"problem","summary":"The name is wrong.","model":"llama3",
           "issues":[{"severity":"warning","field":"message","message":"Say when it's due.","source":"ai"}],
           "suggestions":["Name the due date."],
           "improved":{"subject":"Invoice INV-0001","message":"Dear Acme,\n\nPlease find attached invoice INV-0001."}},
     "facts":{"bill_to_name":"Acme Ltd","bill_to_address":["1 High St","London"],"number":"INV-0001","total":"£120.00"}}}
    """#

    // MARK: - Decoding

    func testDraftDecodesThePaidReceiptTheServerWrites() throws {
        let draft = try JSONDecoder.opsAPI().decode(Envelope.Standard<InvoiceEmailDraft>.self, from: Data(Self.paidDraft.utf8)).data
        XCTAssertEqual(draft.number, "INV-0009")
        XCTAssertEqual(draft.invoice.status, "paid")
        XCTAssertTrue(draft.message?.contains("It is paid in full. Thank you.") == true, "a paid invoice reads as a receipt")
        XCTAssertEqual(draft.warnings, ["This invoice is already paid."])
        XCTAssertEqual(draft.templateKey, "builtin")
        XCTAssertEqual(draft.templates.map(\.key), ["builtin", "t-1"])
        XCTAssertEqual(draft.templates.map(\.title), ["Invoice (built-in)", "Friendly (default)"])
        XCTAssertEqual(draft.placeholders.first?.value, "Dave Piper")
        XCTAssertEqual(draft.signature?.source, "namespace")
        XCTAssertTrue(draft.serverPDF, "a template design: the server makes the PDF")
        XCTAssertEqual(draft.maxPDFBytes, 7 * 1024 * 1024)
        XCTAssertTrue(draft.sharedServer)
        XCTAssertEqual(draft.platformMaxTo, 2)
        XCTAssertEqual(draft.sending?.via, "platform")
        XCTAssertEqual(draft.sending?.summary, "Sends from Workstation Solutions Ltd <noreply@opsapi.example> using OpsAPI's shared mail server")
        XCTAssertEqual(draft.sentCount, 2)
        XCTAssertEqual(draft.canEditWorkspaceSignature, false)
        XCTAssertEqual(InvoiceEmailWords.signatureSource(draft.signature?.source), "Workspace signature")
    }

    func testDraftReadsAnEmptyListAsNoneAndThePartPaidWording() throws {
        let draft = try JSONDecoder.opsAPI().decode(Envelope.Standard<InvoiceEmailDraft>.self, from: Data(Self.partPaidDraft.utf8)).data
        XCTAssertEqual(draft.warnings, [], "lua-cjson sends an empty list as {}")
        XCTAssertTrue(draft.message?.contains("£20.00 has been paid; £100.00 is still due by 15 Nov 2026.") == true)
        XCTAssertFalse(draft.serverPDF, "drawn on the device: the app posts it")
        XCTAssertFalse(draft.sharedServer)
        XCTAssertEqual(draft.sending?.readsBounces, true)
    }

    func testPreviewAndChecksDecode() throws {
        let preview = try JSONDecoder.opsAPI().decode(Envelope.Standard<InvoiceEmailPreview>.self, from: Data(#"""
        {"success":true,"data":{"subject":"Invoice INV-0001","html":"<p>Hi</p>","signature":"Tom","to":["pay@acme.test"],"cc":{},"bcc":{},
         "from":{"name":"Tom","email":"tom@workstation.example"},"issues":{}}}
        """#.utf8)).data
        XCTAssertEqual(preview.to, ["pay@acme.test"])
        XCTAssertEqual(preview.cc, [])
        XCTAssertEqual(preview.issues, [])

        let clean = try JSONDecoder.opsAPI().decode(Envelope.Standard<InvoiceEmailCheck>.self, from: Data(Self.cleanCheck.utf8)).data
        XCTAssertEqual(clean.blocking, [])
        XCTAssertEqual(clean.ai.status, "failed")
        XCTAssertEqual(clean.ai.error, "The AI review took too long, so only the exact checks ran. You can still send, or check again.")
        XCTAssertEqual(clean.facts?.billToAddress, [])

        let found = try JSONDecoder.opsAPI().decode(Envelope.Standard<InvoiceEmailCheck>.self, from: Data(Self.checkWithMistakes.utf8)).data
        XCTAssertEqual(found.blocking.map(\.severity), ["error", "warning"], "errors first; a note doesn't stop the send")
        XCTAssertEqual(found.blocking.last?.source, "ai")
        XCTAssertTrue(found.aiFoundAProblem)
        XCTAssertEqual(found.ai.improved?.subject, "Invoice INV-0001")
        XCTAssertEqual(found.ai.suggestions, ["Name the due date."])
        XCTAssertEqual(found.facts?.billToAddress, ["1 High St", "London"])
    }

    func testHistoryStatusesReadAsTheWebShowsThem() throws {
        let list = try JSONDecoder.opsAPI().decode(Envelope.Standard<LossyArray<InvoiceEmailHistoryItem>>.self, from: Data(#"""
        {"success":true,"data":[
         {"uuid":"e-5","to":"pay@acme.test","subject":"s","message":"m","test":false,"created_at":"2026-11-29 10:00:00","status":"pending",
          "from_email":"accounts@workstation.example","from_name":"Accounts","sent_via":"account","server":"smtp.workstation.example"},
         {"uuid":"e-4","to":"pay@acme.test","subject":"s","message":"m","test":false,"created_at":"2026-11-29 09:00:00","status":"bounced",
          "from_email":"accounts@workstation.example","sent_via":"account","server":"smtp.workstation.example",
          "sent_at":"2026-11-29 09:00:01","bounced_at":"2026-11-29 09:05:00","bounce_reason":"It bounced: the mailbox doesn't exist."},
         {"uuid":"e-3","to":"pay@acme.test","subject":"s","message":"m","test":false,"created_at":"2026-11-28 09:00:00","status":"failed",
          "error":"We couldn't reach the email server (smtp.workstation.example).","has_copy":true},
         {"uuid":"e-2","to":"tom@workstation.example","subject":"s","message":"m","test":true,"created_at":"2026-11-27 09:00:00",
          "status":"sent","from_email":"noreply@opsapi.example","sent_via":"platform"},
         {"uuid":"e-1","to":"pay@acme.test","subject":"s","message":"m","test":false,"created_at":"2026-11-26 09:00:00"}]}
        """#.utf8)).data.elements
        XCTAssertEqual(list.map(\.state), [.pending, .bounced, .failed, .sent, .sent], "an older row with no status was sent")
        XCTAssertEqual(list.map(\.statusLabel), ["Sending", "Bounced", "Not sent", "Sent (test)", "Sent"])
        XCTAssertEqual(list.map(\.tone), [.neutral, .danger, .danger, .neutral, .success])
        XCTAssertEqual(list[0].deliveryLine, "From Accounts <accounts@workstation.example> · going out now")
        XCTAssertTrue(list[1].deliveryLine.hasPrefix("From accounts@workstation.example · accepted by smtp.workstation.example at "))
        XCTAssertTrue(list[1].deliveryLine.contains(" · bounced "))
        XCTAssertEqual(list[2].deliveryLine, "", "a failed one names no server (its badge says Not sent)")
        XCTAssertEqual(list[2].hasCopy, true)
        XCTAssertEqual(list[3].deliveryLine, "From noreply@opsapi.example · accepted by the shared mail server")
        XCTAssertEqual(list[4].deliveryLine, "sent", "an old row: just sent")
        XCTAssertNotNil(list[4].created)
    }

    func testTheEmailIsDrawnFromTheServersHTMLWithoutAWebView() {
        // lib/invoice-email.lua M.html: escaped paragraphs, <br>, an https link made clickable, the signature in a <div>.
        let html = #"<!doctype html><html><head><meta charset="utf-8"></head><body style="margin:0;padding:16px;background:#ffffff">"#
            + #"<div style="max-width:640px;font-family:Arial,Helvetica,sans-serif;font-size:14px;line-height:1.5;color:#111111">"#
            + #"<p style="margin:0 0 12px">Dear Dave,</p><p style="margin:0 0 12px">Pay &amp; view: "#
            + #"<a href="https://pay.example/i/abc?x=1&amp;y=2" style="color:#1d4ed8">https://pay.example/i/abc?x=1&amp;y=2</a>.<br>Thanks</p>"#
            + #"<div style="margin-top:16px;color:#333333">Balinder &lt;Director&gt;<br>Workstation</div></div></body></html>"#
        let text = EmailBodyText.attributed(html)
        XCTAssertEqual(String(text.characters),
                       "Dear Dave,\n\nPay & view: https://pay.example/i/abc?x=1&y=2.\nThanks\n\nBalinder <Director>\nWorkstation")
        let links = text.runs.compactMap(\.link)
        XCTAssertEqual(links, [URL(string: "https://pay.example/i/abc?x=1&y=2")!])
        let greyed = text.runs.filter { $0[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] != nil }
            .map { String(text[$0.range].characters) }.joined()
        XCTAssertEqual(greyed, "Balinder <Director>Workstation", "only the signature is grey")
    }

    // MARK: - The send flow

    final class Server: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [URLRequest] = []
        /// Answers for the send route, used in turn (the last one repeats).
        var sends: [() throws -> StubURLProtocol.Response] = [{ .json(201, InvoiceEmailTests.sentToCustomer) }]
        var check: StubURLProtocol.Response = .json(200, InvoiceEmailTests.cleanCheck)
        var draft = InvoiceEmailTests.partPaidDraft
        var sendDelay: Duration = .zero
        private var sendCount = 0

        var requests: [URLRequest] { lock.withLock { stored } }
        func bodies(_ suffix: String) -> [[String: Any]] {
            requests.filter { $0.url?.path.hasSuffix(suffix) == true }.compactMap(\.jsonBody)
        }

        func respond(_ request: URLRequest) async throws -> StubURLProtocol.Response {
            let path = request.url?.path ?? ""
            lock.withLock { stored.append(request) }
            if path.hasSuffix("/email/draft") { return .json(200, draft) }
            if path.hasSuffix("/email/preview") {
                return .json(200, #"{"success":true,"data":{"subject":"s","html":"<p>Hi</p>","to":["pay@acme.test"],"cc":{},"bcc":{},"issues":{}}}"#)
            }
            if path.hasSuffix("/email/check") { return check }
            if path.hasSuffix("/emails") { return .json(200, #"{"success":true,"data":{}}"#) }
            if path.hasSuffix("/email/send") || path.hasSuffix("/retry") {
                if sendDelay != .zero { try await Task.sleep(for: sendDelay) }
                let answer = lock.withLock { () -> () throws -> StubURLProtocol.Response in
                    defer { sendCount += 1 }
                    return sends[min(sendCount, sends.count - 1)]
                }
                return try answer()
            }
            return .json(404, #"{"success":false,"error":"Not found"}"#)
        }
    }

    private func invoice(status: String = "partially_paid", due: String = "2099-01-01", paid: String = "20.00") throws -> Invoice {
        try JSONDecoder.opsAPI().decode(Invoice.self, from: Data("""
        {"id":"inv-1","invoice_number":"INV-0001","status":"\(status)","customer_name":"Acme Ltd","customer_email":"pay@acme.test",
         "issue_date":"2026-11-01","due_date":"\(due)","currency":"GBP","subtotal":"100.00","tax_amount":"20.00",
         "total_amount":"120.00","amount_paid":"\(paid)","balance_due":"100.00","line_items":[],"payments":[]}
        """.utf8))
    }

    /// A loaded sheet with the PDF made (unless `pdf` is nil).
    /// What the sheet told the invoice page after a real send.
    private var told: [String] = []

    private func model(_ server: Server, pdf: Data? = Data("%PDF-1.4 invoice".utf8), invoice: Invoice? = nil,
                       quickSend: Bool = false) async throws -> InvoiceEmailModel {
        let client = APIClient(baseURL: URL(string: "https://api.test")!,
                               session: StubURLProtocol.session { try await server.respond($0) },
                               tokenStore: InMemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")), retryPolicy: .none)
        await client.setNamespace("ns")
        let model = InvoiceEmailModel(invoice: try invoice ?? self.invoice(), api: InvoicesAPI(client: client),
                                      quickSend: quickSend) { [unowned self] in
            told.append($0)
        }
        await model.load()
        if let pdf {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("email-test-\(UUID().uuidString).pdf")
            try pdf.write(to: url)
            model.setPDF(WorkspacePDF.Result(url: url, notice: nil, madeWith: "Made with your quick layout"))
        }
        return model
    }

    func testSendToCustomerSuggestsATestThenChecksThenAsksOnceMore() async throws {
        let server = Server()
        server.sends = [{ .json(201, InvoiceEmailTests.sentTest) }, { .json(201, InvoiceEmailTests.sentToCustomer) }]
        let model = try await model(server)
        XCTAssertEqual(model.to, "pay@acme.test")
        XCTAssertFalse(model.tested)

        await model.send(test: false)
        XCTAssertEqual(model.prompt, .testFirst, "no test of this version yet: suggest one first")
        XCTAssertTrue(server.bodies("/email/send").isEmpty, "nothing is sent until they answer")

        await model.answer(.sendTestFirst)
        let test = try XCTUnwrap(server.bodies("/email/send").last)
        XCTAssertEqual(test["test"] as? Bool, true)
        XCTAssertEqual(test["pdf_base64"] as? String, Data("%PDF-1.4 invoice".utf8).base64EncodedString(), "the app's own PDF is posted")
        XCTAssertEqual(test["filename"] as? String, "Invoice-INV-0001.pdf")
        XCTAssertNil(test["template_uuid"], "the built-in template has no uuid")
        XCTAssertEqual(test["include_signature"] as? Bool, true)
        XCTAssertEqual(model.notice?.kind, .success)
        XCTAssertEqual(model.notice?.text, "Test sent from Accounts <accounts@workstation.example> to tom@workstation.example. "
                       + "It was accepted by smtp.workstation.example. Check your inbox, then send it to the customer.")
        XCTAssertTrue(model.tested)

        await model.send(test: false)
        XCTAssertEqual(server.bodies("/email/check").count, 1, "the check runs by itself before a real send")
        XCTAssertEqual(server.bodies("/email/check").first?["pdf_base64"] as? String, Data("%PDF-1.4 invoice".utf8).base64EncodedString())
        XCTAssertEqual(model.prompt, .confirm, "nothing found: one last question naming who gets it")
        XCTAssertEqual(model.activity, .idle)

        await model.answer(.send)
        let real = try XCTUnwrap(server.bodies("/email/send").last)
        XCTAssertEqual(real["test"] as? Bool, false)
        XCTAssertEqual(real["to"] as? String, "pay@acme.test")
        XCTAssertTrue(model.finished)
        XCTAssertEqual(told.last, "Invoice emailed from Accounts <accounts@workstation.example> to pay@acme.test. "
                       + "It was accepted by smtp.workstation.example.")

        model.subject += " (edited)"
        XCTAssertFalse(model.tested, "an edit needs a new test")
        XCTAssertTrue(model.checkIsStale, "and a new check")
    }

    func testFromALeadItSkipsTheTestQuestionButStillChecksAndAsks() async throws {
        let server = Server()
        server.sends = [{ .json(201, InvoiceEmailTests.sentToCustomer) }]
        let model = try await model(server, quickSend: true)
        await model.send(test: false)
        XCTAssertEqual(server.bodies("/email/check").count, 1, "the check still runs")
        XCTAssertEqual(model.prompt, .confirm, "no test question: straight to the last one naming who gets it")
        await model.answer(.send)
        XCTAssertEqual(server.bodies("/email/send").count, 1, "one email, to the customer")
        XCTAssertEqual(server.bodies("/email/send").first?["test"] as? Bool, false)
        XCTAssertTrue(model.finished)
    }

    func testWhatTheCheckFindsStopsTheSendUntilReviewedOrSentAnyway() async throws {
        let server = Server()
        server.check = .json(200, Self.checkWithMistakes)
        let model = try await model(server)

        await model.send(test: false)
        await model.answer(.skipTest)
        guard case .findings(let found, let hasError, let aiProblem)? = model.prompt else {
            return XCTFail("the findings are shown before anything is sent: \(String(describing: model.prompt))")
        }
        XCTAssertEqual(found.count, 2)
        XCTAssertTrue(hasError)
        XCTAssertTrue(aiProblem)

        await model.answer(.review)
        XCTAssertNil(model.prompt)
        XCTAssertEqual(model.tab, .check)
        XCTAssertEqual(model.notice, .init(kind: .info, text: "Not sent. The Check section shows what to look at."))

        await model.send(test: false)
        await model.answer(.skipTest)
        XCTAssertEqual(server.bodies("/email/check").count, 1, "the same version isn't checked twice")
        await model.answer(.sendAnyway)
        XCTAssertEqual(model.prompt, .confirm)
        await model.answer(.cancel)
        XCTAssertEqual(model.notice, .init(kind: .info, text: "Not sent."))
        XCTAssertTrue(server.bodies("/email/send").isEmpty, "Cancel sends nothing")

        let improved = try XCTUnwrap(model.check?.ai.improved)
        model.useImproved(improved)
        XCTAssertEqual(model.message, "Dear Acme,\n\nPlease find attached invoice INV-0001.")
        XCTAssertEqual(model.tab, .write)
        XCTAssertTrue(model.checkIsStale)
    }

    func testACheckThatCantRunStillLetsThemSendAndSaysSo() async throws {
        let server = Server()
        server.check = .json(500, #"{"success":false,"error":"Something went wrong"}"#)
        let model = try await model(server)
        await model.send(test: false)
        await model.answer(.skipTest)
        XCTAssertEqual(model.prompt, .confirm)
        XCTAssertEqual(model.notice?.kind, .info)
        XCTAssertTrue(model.notice?.text.hasSuffix("It wasn't checked, but you can still send it.") == true, model.notice?.text ?? "")
    }

    func testEveryFailedSendIsSaidInPlainWords() async throws {
        let server = Server()
        server.sends = [
            { .json(502, #"{"success":false,"code":"SEND_FAILED","error":"The email wasn't sent. We couldn't reach the email server (smtp.workstation.example). Nothing went to the customer; you can try again."}"#) },
            { .json(413, "<html><body>413 Request Entity Too Large</body></html>", headers: ["Content-Type": "text/html"]) },
            { throw URLError(.notConnectedToInternet) },
            { throw URLError(.timedOut) },
            { .json(429, #"{"success":false,"code":"TOO_MANY_EMAILS","error":"You've sent a lot of invoice emails in the last hour. Try again a little later."}"#) },
            { .json(422, #"{"success":false,"code":"PDF_MISMATCH","error":"The email wasn't sent. The attached PDF doesn't show the total (£120.00). It may be out of date: make the PDF again from this invoice."}"#) },
        ]
        let model = try await model(server)
        var said: [String] = []
        for _ in 0..<6 {
            await model.send(test: true)
            XCTAssertEqual(model.notice?.kind, .failure)
            said.append(model.notice?.text ?? "")
            XCTAssertEqual(model.activity, .idle, "never left looking busy")
        }
        XCTAssertEqual(said, [
            "The email wasn't sent. We couldn't reach the email server (smtp.workstation.example). Nothing went to the customer; you can try again.",
            "The PDF is too big: an email can carry 7.0 MB at most. Use a smaller logo or fewer pictures in the invoice design, then make the PDF again.",
            "The email wasn't sent: we couldn't reach the server. Check your connection, then try again.",
            "The email wasn't sent: the server took too long to answer. Check History before trying again.",
            "You've sent a lot of invoice emails in the last hour. Try again a little later.",
            "The email wasn't sent. The attached PDF doesn't show the total (£120.00). It may be out of date: make the PDF again from this invoice.",
        ])
        XCTAssertFalse(model.tested, "a test that didn't go isn't a test")
    }

    func testASecondTapWhileItIsGoingIsToldSo() async throws {
        let server = Server()
        server.sends = [{ .json(201, InvoiceEmailTests.sentTest) }]
        server.sendDelay = .milliseconds(400)
        let model = try await model(server)
        let first = Task { await model.send(test: true) }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.activity, .sending(test: true))
        await model.send(test: true)
        XCTAssertEqual(model.notice, .init(kind: .info, text: "Already on its way. One moment…"))
        await first.value
        XCTAssertEqual(server.bodies("/email/send").count, 1, "one tap, one email")
        XCTAssertEqual(model.notice?.kind, .success)
    }

    func testThePDFMustBeReadyAndSmallEnoughUnlessTheServerMakesIt() async throws {
        let server = Server()
        let noPDF = try await model(server, pdf: nil)
        await noPDF.send(test: true)
        XCTAssertEqual(noPDF.notice?.text, "The PDF is still being made. Try again in a moment.")
        noPDF.setPDF(WorkspacePDF.Result(url: nil, notice: nil, madeWith: nil))
        await noPDF.send(test: true)
        XCTAssertEqual(noPDF.notice?.text, "The invoice PDF couldn't be made. Use “Make the PDF again”, then send.")

        let big = Data("%PDF-".utf8) + Data(count: 7 * 1024 * 1024 + 10)
        let drawnHere = try await model(server, pdf: big)
        XCTAssertTrue(drawnHere.blockedByPDF)
        await drawnHere.send(test: true)
        XCTAssertEqual(drawnHere.notice?.text, "This PDF is 7.0 MB, and an email can carry 7.0 MB at most. "
                       + "Use a smaller logo or fewer pictures in the invoice design, then make the PDF again.")
        XCTAssertTrue(server.bodies("/email/send").isEmpty)

        // A template design: the server makes its own PDF, so a big one simply isn't posted.
        server.draft = Self.paidDraft
        server.sends = [{ .json(201, InvoiceEmailTests.sentTest) }]
        let template = try await model(server, pdf: big)
        XCTAssertFalse(template.blockedByPDF)
        await template.send(test: true)
        let body = try XCTUnwrap(server.bodies("/email/send").last)
        XCTAssertNil(body["pdf_base64"], "too big to post; the server makes it")
        XCTAssertEqual(template.notice?.kind, .success)
    }

    func testTheSharedServerSendsNoCopies() async throws {
        let server = Server()
        server.draft = Self.paidDraft
        server.sends = [{ .json(201, InvoiceEmailTests.sentTest) }]
        let model = try await model(server)
        model.cc = "boss@acme.test"
        model.bcc = "audit@acme.test"
        model.ccMe = true
        await model.send(test: true)
        let body = try XCTUnwrap(server.bodies("/email/send").last)
        XCTAssertEqual(body["cc"] as? String, "")
        XCTAssertEqual(body["bcc"] as? String, "")
        XCTAssertEqual(body["cc_me"] as? Bool, true, "a copy to yourself is still allowed")
        XCTAssertTrue(model.message.contains("It is paid in full. Thank you."), "the paid receipt wording comes through")
    }

    func testAnOverdueInvoiceStartsWithAReminderAfterTheGreeting() async throws {
        let model = try await model(Server(), invoice: invoice(status: "sent", due: "2026-10-01", paid: "0"))
        XCTAssertTrue(model.message.hasPrefix("Dear Acme,\n\nA friendly reminder that this invoice was due"), model.message)
        XCTAssertFalse(model.isDirty, "the reminder isn't an edit")
    }

    func testTryAgainResendsAFailedEmailWithThePDFAsItIsNow() async throws {
        let server = Server()
        let model = try await model(server)
        let failed = try JSONDecoder.opsAPI().decode(InvoiceEmailHistoryItem.self, from: Data(#"""
        {"uuid":"e-3","to":"pay@acme.test","subject":"s","message":"m","test":false,"status":"failed","error":"No route."}
        """#.utf8))
        await model.retry(failed)
        let body = try XCTUnwrap(server.bodies("/emails/e-3/retry").last)
        XCTAssertEqual(body["pdf_base64"] as? String, Data("%PDF-1.4 invoice".utf8).base64EncodedString())
        XCTAssertEqual(model.notice?.kind, .success)
        XCTAssertEqual(told.count, 1, "a real send refreshes the invoice")
    }

    // MARK: - Notifications

    func testAFailedOrBouncedInvoiceEmailAlertOpensTheInvoice() throws {
        // InvoiceEmailQueries.notify → lead-notify: type "invoices.email_failed", data { route = "invoice", uuid }.
        let json = """
        {"notifications":[
          {"uuid":"a-1","type":"invoices.email_failed","title":"Invoice INV-0001 wasn't sent","is_read":false,
           "message":"We couldn't reach the email server. You can try again from the invoice.","created_at":"2026-11-29 10:00:00",
           "data":"{\\"namespace_id\\":\\"ns-1\\",\\"route\\":\\"invoice\\",\\"uuid\\":\\"inv-1\\",\\"event\\":\\"email_failed\\",\\"entity_type\\":\\"invoice\\"}"},
          {"uuid":"a-2","type":"invoices.email_bounced","title":"Invoice INV-0001 bounced","is_read":false,"created_at":"2026-11-29 11:00:00",
           "data":"{\\"route\\":\\"invoice\\",\\"uuid\\":\\"inv-1\\",\\"event\\":\\"email_bounced\\"}"}
        ],"unread_count":2}
        """
        let page = NotificationsModel.alertPage(try ResourceService.decode(Data(json.utf8)))
        XCTAssertEqual(page.items.map(\.title), ["Invoice INV-0001 wasn't sent", "Invoice INV-0001 bounced"])
        XCTAssertEqual(page.items.map(\.record), [.invoice("inv-1"), .invoice("inv-1")])
        XCTAssertEqual(page.items.map(\.systemImage), ["envelope.badge", "envelope.badge"])
        // The phone push carries the same data.
        XCTAssertEqual(AppDeepLink(userInfo: ["route": "invoice", "uuid": "inv-1", "namespace_id": "ns-1"])?.target, .invoice("inv-1"))
    }

    // MARK: - Live test 1 Dec 2026

    /// "Send test first?" was asked before a wrong address was caught; the server refuses it for a test too.
    func testAWrongAddressIsSaidBeforeTheTestQuestion() async throws {
        let server = Server()
        let model = try await model(server)
        model.to = "bad@@livetest.invalid"
        await model.send(test: false)
        XCTAssertNil(model.prompt, "no test question for an address that can't work")
        XCTAssertEqual(model.notice?.kind, .failure)
        XCTAssertEqual(model.notice?.text, "“bad@@livetest.invalid” isn’t an email address. Check it in To, then send again.")
        await model.send(test: true)
        XCTAssertTrue(server.bodies("/email/send").isEmpty, "nor is a test sent")

        model.to = "a@acme.test; b@acme.test"
        model.cc = "accounts"
        await model.send(test: false)
        XCTAssertEqual(model.notice?.text, "“accounts” isn’t an email address. Check it in Cc, then send again.")
        model.cc = ""
        await model.send(test: false)
        XCTAssertEqual(model.prompt, .testFirst, "right addresses: on to the usual question")
    }

    func testRecipientsAreCheckedAsTheServerChecksThem() {
        func problem(_ to: String, cc: String = "", bcc: String = "", shared: Bool = false) -> String? {
            InvoiceEmailWords.recipientProblem(to: to, cc: cc, bcc: bcc, sharedServer: shared, maxTo: 2)
        }
        XCTAssertNil(problem("a@b.co, c@d.co;"))
        XCTAssertNotNil(problem("a@b"), "a domain needs a dot")
        XCTAssertNotNil(problem("Ann <a@b.co>"), "a name isn't taken")
        XCTAssertEqual(problem("a@b.co, c@d.co, e@f.co", shared: true),
                       "Without your own email account, an invoice can go to 2 addresses at most. Remove one from To.")
        XCTAssertNil(problem("a@b.co, A@B.CO, c@d.co", shared: true), "the same address counts once")
        XCTAssertEqual(problem("", bcc: (1...11).map { "p\($0)@b.co" }.joined(separator: ",")), "Bcc takes ten addresses at most.")
    }

    /// With no customer email the To field was below the fold: it comes first, ready to type in.
    func testAnInvoiceWithNoCustomerEmailAsksForOneFirst() async throws {
        let server = Server()
        server.draft = Self.partPaidDraft.replacingOccurrences(of: #""to":"pay@acme.test""#, with: #""to":"""#)
        let model = try await model(server)
        XCTAssertTrue(model.asksForRecipient)
        model.to = "pay@acme.test"
        XCTAssertTrue(model.asksForRecipient, "To stays first while they type")
        let usual = try await self.model(Server())
        XCTAssertFalse(usual.asksForRecipient)
    }

    func testHistoryKnowsWhetherTheCustomerWasEmailed() throws {
        func item(_ json: String) throws -> InvoiceEmailHistoryItem {
            try JSONDecoder.opsAPI().decode(InvoiceEmailHistoryItem.self, from: Data(json.utf8))
        }
        XCTAssertTrue(try item(#"{"uuid":"e1","status":"sent","test":false}"#).reachedCustomer)
        XCTAssertTrue(try item(#"{"uuid":"e2"}"#).reachedCustomer, "older rows have no status: they were sent")
        XCTAssertFalse(try item(#"{"uuid":"e3","status":"sent","test":true}"#).reachedCustomer, "a test")
        XCTAssertFalse(try item(#"{"uuid":"e4","status":"failed","test":false}"#).reachedCustomer)
    }
}
