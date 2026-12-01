import SwiftUI
import XCTest
@testable import WSLCRM

/// The weekend's invoice extras (opsapi #1063, #1069, #1072): Project and Order by, the invoice's own template, the
/// online invoice link and Stripe card methods. Shapes are the server's (`InvoiceQueries.get`, `routes/invoice-online.lua`,
/// `PaymentMethodQueries.shape`).
final class InvoiceExtrasTests: XCTestCase {
    private func invoice(_ extra: String) throws -> Invoice {
        let json = #"{"id":"inv-1","invoice_number":"INV-1","status":"sent","total_amount":"120.00","balance_due":"120.00""#
            + extra + "}"
        return try JSONDecoder.opsAPI().decode(Invoice.self, from: Data(json.utf8))
    }

    private func object(_ body: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder.opsAPI().encode(body)) as? [String: Any])
    }

    private func online(_ data: String) throws -> InvoiceOnline {
        try JSONDecoder.opsAPI().decode(Envelope.Standard<InvoiceOnline>.self,
                                        from: Data(#"{"success":true,"data":\#(data)}"#.utf8)).data
    }

    // MARK: Project and Order by (#1063)

    func testProjectAndOrderByAreReadFromTheMetadata() throws {
        // GET /api/v2/invoices/:uuid: metadata as jsonb, the template also at the top level.
        let detail = try invoice(#","metadata":{"project":"Office refit","ordered_by":" Jo Bloggs ","document_template_uuid":"tpl-1"},"document_template_uuid":"tpl-1""#)
        XCTAssertEqual(detail.project, "Office refit")
        XCTAssertEqual(detail.orderedBy, "Jo Bloggs")
        XCTAssertEqual(detail.documentTemplateUuid, "tpl-1")

        // Metadata as JSON text, a cleared key, and the template null (cjson.null): the workspace's default.
        let text = try invoice(#","metadata":"{\"project\":\"Kitchen\",\"ordered_by\":\"\"}","document_template_uuid":null"#)
        XCTAssertEqual(text.project, "Kitchen")
        XCTAssertNil(text.orderedBy)
        XCTAssertNil(text.documentTemplateUuid)

        // A list row has no top-level template: it's read from the metadata.
        XCTAssertEqual(try invoice(#","metadata":{"document_template_uuid":"tpl-2"}"#).documentTemplateUuid, "tpl-2")
        let plain = try invoice(#","metadata":null"#)
        XCTAssertNil(plain.project)
        XCTAssertNil(plain.orderedBy)
    }

    func testTheLimitIsTheServers200() {
        XCTAssertNil(InvoiceDocMeta.problem("Project", String(repeating: "a", count: 200)))
        XCTAssertNil(InvoiceDocMeta.problem("Project", "  " + String(repeating: "a", count: 200) + " "), "trimmed first")
        XCTAssertEqual(InvoiceDocMeta.problem("Project", String(repeating: "a", count: 201)),
                       "Project is too long: 200 characters at most.")
        // The server counts bytes: 101 accented letters are 202.
        XCTAssertNotNil(InvoiceDocMeta.problem("Order by", String(repeating: "é", count: 101)))
        XCTAssertNil(InvoiceDocMeta.problem("Order by", ""))
    }

    func testCreateSendsProjectAndOrderByOnlyWhenTyped() throws {
        let blank = try object(InvoiceCreateSheet.body(name: "Acme", email: "", address: "", issued: Date(), terms: 30,
                                                       currency: "GBP", notes: "", poNumber: "", methodUuid: "", items: []))
        XCTAssertNil(blank["project"])
        XCTAssertNil(blank["ordered_by"])
        let typed = try object(InvoiceCreateSheet.body(name: "Acme", email: "", address: "", issued: Date(), terms: 30,
                                                       currency: "GBP", notes: "", poNumber: "", methodUuid: "", items: [],
                                                       project: " Office refit ", orderedBy: "Jo"))
        XCTAssertEqual(typed["project"] as? String, "Office refit")
        XCTAssertEqual(typed["ordered_by"] as? String, "Jo")
        XCTAssertNil(typed["document_template_uuid"])
    }

    func testEditClearsProjectAndSendsTheTemplateOnlyWhenChanged() throws {
        let current = try invoice(#","metadata":{"project":"Old","document_template_uuid":"tpl-1"},"document_template_uuid":"tpl-1""#)
        func body(project: String, template: String?) throws -> [String: Any] {
            try object(InvoiceEditSheet.body(invoice: current, customerName: "Acme", customerEmail: "", customerAddress: "",
                                             issueDate: Date(), dueDate: Date(), currency: "GBP", terms: "30",
                                             customerNumber: "INV-1", poNumber: "", methodUuid: "", notes: "",
                                             project: project, orderedBy: " Sam ", templateUuid: template))
        }
        let cleared = try body(project: "  ", template: "tpl-1")
        XCTAssertEqual(cleared["project"] as? String, "", "\"\" removes it on the server")
        XCTAssertEqual(cleared["ordered_by"] as? String, "Sam")
        XCTAssertNil(cleared["document_template_uuid"], "unchanged: a template since deleted can't block the save")
        XCTAssertEqual(try body(project: "x", template: "tpl-2")["document_template_uuid"] as? String, "tpl-2")
        XCTAssertEqual(try body(project: "x", template: "")["document_template_uuid"] as? String, "",
                       "Workspace default")
    }

    func testEditSendsTheAddressOnlyWhenChanged() throws {
        // Live test 1 Dec 2026: every Edit › Save failed ("A value in the request has the wrong format") because the
        // address went as "" each time and the server's column is JSON.
        let current = try invoice(#","customer_address":"1 High St""#)
        func body(_ address: String) throws -> [String: Any] {
            try object(InvoiceEditSheet.body(invoice: current, customerName: "Acme", customerEmail: "", customerAddress: address,
                                             issueDate: Date(), dueDate: Date(), currency: "GBP", terms: "30",
                                             customerNumber: "INV-1", poNumber: "", methodUuid: "", notes: "",
                                             project: "Loft", orderedBy: "Sam"))
        }
        XCTAssertNil(try body(" 1 High St ")["customer_address"], "unchanged: left out")
        XCTAssertEqual(try body("2 Low St")["customer_address"] as? [String: String], ["line1": "2 Low St"],
                       "changed: as the object the server keeps")
        XCTAssertEqual(try body("")["customer_address"] as? [String: String], [:], "emptied: {} clears it")
        let none = try invoice("")
        let untouched = try object(InvoiceEditSheet.body(invoice: none, customerName: "Acme", customerEmail: "", customerAddress: "",
                                                         issueDate: Date(), dueDate: Date(), currency: "GBP", terms: "",
                                                         customerNumber: "INV-1", poNumber: "", methodUuid: "", notes: "",
                                                         project: "Loft", orderedBy: "Sam"))
        XCTAssertNil(untouched["customer_address"], "no address before or after: nothing sent")
        XCTAssertEqual(untouched["project"] as? String, "Loft")
    }

    // MARK: The address (customer_address is a JSON column)

    /// Live test 1 Dec 2026: a new invoice with an address failed on every server ("A value in the request has the wrong
    /// format"): it went as text, and InvoiceQueries stores only an object.
    func testTheAddressGoesAsTheObjectTheServerKeeps() throws {
        func sent(_ text: String) throws -> [String: String]? {
            try object(InvoiceCreateSheet.body(name: "Acme", email: "", address: text, issued: Date(), terms: 30,
                                               currency: "GBP", notes: "", poNumber: "", methodUuid: "", items: []))["customer_address"]
                as? [String: String]
        }
        XCTAssertEqual(try sent("4 Dock Street\nBristol BS2 0AA\nUnited Kingdom"),
                       ["line1": "4 Dock Street", "city": "Bristol", "postcode": "BS2 0AA", "country": "United Kingdom"])
        XCTAssertEqual(try sent("4 Dock Street, Bristol, BS2 0AA"),
                       ["line1": "4 Dock Street", "city": "Bristol", "postcode": "BS2 0AA"], "one line: split at its commas")
        XCTAssertEqual(try sent("Unit 3\nRiverside Park\nOld Road\nLeeds\nLS1 1AA"),
                       ["line1": "Unit 3", "line2": "Riverside Park, Old Road", "city": "Leeds", "postcode": "LS1 1AA"])
        XCTAssertEqual(try sent("12 Rue de Rivoli\nParis 75001\nFrance"),
                       ["line1": "12 Rue de Rivoli", "city": "Paris 75001", "country": "France"])
        XCTAssertEqual(try sent("1 High St"), ["line1": "1 High St"])
        XCTAssertNil(try sent(" \n "), "none: left out")
    }

    func testAnAddressShowsWhetherTheServerKeptAnObjectOrText() throws {
        let object = try invoice(#","customer_address":{"company":"Harbour VFX","line1":"4 Dock Street","city":"Bristol","county":"Avon","postcode":"BS2 0AA","country":"United Kingdom"}"#)
        XCTAssertEqual(object.customerAddress, "Harbour VFX\n4 Dock Street\nBristol, Avon\nBS2 0AA\nUnited Kingdom",
                       "in the order the server prints it (DocumentContext.address_lines)")
        XCTAssertEqual(try invoice(#","customer_address":" 1 High St\nLeeds ""#).customerAddress, "1 High St\nLeeds")
        XCTAssertEqual(try invoice(#","customer_address":{"address_line1":"9 Mill Lane","postal_code":"M1 1AA"}"#).customerAddress,
                       "9 Mill Lane\nM1 1AA")
        XCTAssertEqual(try invoice(#","customer_address":["1 High St","Leeds"]"#).customerAddress, "1 High St\nLeeds")
        XCTAssertNil(try invoice(#","customer_address":{}"#).customerAddress, "the column's default")
        XCTAssertNil(try invoice(#","customer_address":[]"#).customerAddress, "an empty object comes back as []")
        XCTAssertNil(try invoice(#","customer_address":null"#).customerAddress)

        // What the app sends reads back as the lines that were typed.
        let typed = "4 Dock Street\nBristol\nBS2 0AA\nUnited Kingdom"
        let stored = try JSONDecoder().decode(JSONValue.self, from: JSONEncoder.opsAPI().encode(InvoiceAddress(text: typed)))
        XCTAssertEqual(InvoiceAddress.text(stored), typed)
    }

    // MARK: A link the role can't open

    /// Live test 1 Dec 2026: a rep (no invoices permission) who tapped an invoice link was left on Home, told nothing.
    @MainActor
    func testALinkTheRoleCantOpenSaysWhy() {
        let rep = PermissionSet(isAdmin: false, isOwner: false, grants: ["crm_leads": ["read"]], menuKeys: [])
        var path = NavigationPath()
        XCTAssertFalse(RecordLinks.append(.invoice("inv-1"), to: &path, permissions: rep))
        XCTAssertEqual(RecordLinks.blockedMessage(.invoice("inv-1")),
                       "Your role doesn't include invoices. Ask your manager if you need them.")
        XCTAssertEqual(RecordLinks.blockedMessage(.quote("q-1")),
                       "Your role doesn't include quotes. Ask your manager if you need them.")
        XCTAssertTrue(RecordLinks.append(.lead("l-1"), to: &path, permissions: rep), "what the role has still opens")
    }

    // MARK: Online invoice (#1069, #1072)

    func testAnOnlineInvoiceThatTakesCards() throws {
        let data = try online(#"""
        {"online":{"url":"https://api.example.com/api/v2/public/invoices/inv-1/AbCdEfGhIjKlMnOpQrStUv",
          "qr_svg":"<svg></svg>","barcode_svg":"<svg></svg>","reference":"INV-0001","can_pay":true,
          "amount_formatted":"£120.00","pay_label":"Pay £120.00 by card","limit_formatted":"£1,000.00","test_mode":true},
         "views":3,"last_viewed_at":"2026-11-29 10:15:00.123456+00","not_set_up":null}
        """#)
        let block = try XCTUnwrap(data.online)
        XCTAssertEqual(block.url.absoluteString, "https://api.example.com/api/v2/public/invoices/inv-1/AbCdEfGhIjKlMnOpQrStUv")
        XCTAssertTrue(block.testMode)
        XCTAssertEqual(data.status, .payable("Pay £120.00 by card"))
        XCTAssertNotNil(data.lastViewedAt)
        XCTAssertTrue(data.viewsText.hasPrefix("Opened 3 times, last on "), data.viewsText)
    }

    func testWhyCardPaymentIsNotOffered() throws {
        // Over the card limit: the Lua block leaves pay_label out (nil), and the note says why.
        let over = try online(#"""
        {"online":{"url":"https://api.example.com/api/v2/public/invoices/inv-1/AbCdEfGhIjKlMnOpQrStUv","reference":"INV-1",
          "can_pay":false,"amount_formatted":"£5,000.00","limit_formatted":"£1,000.00",
          "note":"Pay by bank transfer (card payments are for invoices up to £1,000.00)","test_mode":false},
         "views":1,"last_viewed_at":null,"not_set_up":null}
        """#)
        XCTAssertEqual(over.status, .viewOnly("Pay by bank transfer (card payments are for invoices up to £1,000.00)"))
        XCTAssertEqual(over.viewsText, "Opened once")

        let notSetUp = try online(#"""
        {"online":null,"views":0,"last_viewed_at":null,
         "not_set_up":"Online invoice links aren't set up on this server yet, so this invoice has no link or QR code. Ask whoever runs your OpsAPI to set its public web address."}
        """#)
        guard case .notSetUp(let message) = notSetUp.status else { return XCTFail("\(notSetUp.status)") }
        XCTAssertTrue(message.contains("Ask whoever runs your OpsAPI"))

        let off = try online(#"{"online":null,"views":0,"last_viewed_at":null,"not_set_up":null}"#)
        XCTAssertEqual(off.status, .off)
        XCTAssertEqual(off.viewsText, "Not opened by the customer yet")
    }

    func testResetLinkAnswersWithTheNewBlock() throws {
        // POST …/online/reset: { online, views = 0 } and nothing else.
        let reset = try online(#"{"online":{"url":"https://api.example.com/api/v2/public/invoices/inv-1/ZyXwVuTsRqPoNmLkJiHgFe","can_pay":true,"pay_label":"Pay £10.00 by card"},"views":0}"#)
        XCTAssertEqual(reset.online?.url.lastPathComponent, "ZyXwVuTsRqPoNmLkJiHgFe")
        XCTAssertEqual(reset.views, 0)
        XCTAssertFalse(reset.online?.testMode ?? true)
    }

    func testTheLinksQRCodeIsDrawnNatively() throws {
        let url = "https://api.example.com/api/v2/public/invoices/7d1f2c9e-0b4a-4c1e-9a7e-5b3c2d1e0f9a/AbCdEfGhIjKlMnOpQrStUv"
        let qr = try XCTUnwrap(WebFormQRCode(text: url))
        XCTAssertGreaterThan(qr.modules.count, 21, "a link this long needs more than the smallest QR code")
        XCTAssertEqual(qr.image(size: 240).size, CGSize(width: 240, height: 240))
    }

    // MARK: Stripe card methods (#1069)

    func testAStripeCardMethodIsLabelledInTheInvoicePickers() throws {
        let json = #"""
        [{"uuid":"pm-card","kind":"card","label":"Card","currency":"GBP","is_default":false,"processor":"stripe",
          "max_amount":1000,"has_secret":true,"secret_hint":"…a1b2","secret_mode":"test","has_webhook_secret":false},
         {"uuid":"pm-bank","kind":"bank_transfer","label":"Barclays GBP account","currency":"GBP","is_default":true,
          "processor":null,"max_amount":null}]
        """#
        let methods = try JSONDecoder.opsAPI().decode([PaymentMethodInfo].self, from: Data(json.utf8))
        let card = methods[0], bank = methods[1]
        XCTAssertTrue(card.takesCardsOnline)
        XCTAssertEqual(card.pickerLabel, "Card · card online (Stripe)")
        XCTAssertTrue(card.onlineNote?.contains("pay by card (up to £1,000.00)") == true, card.onlineNote ?? "")
        XCTAssertFalse(bank.takesCardsOnline)
        XCTAssertEqual(bank.pickerLabel, "Barclays GBP account (default)")
        XCTAssertNil(bank.onlineNote)
    }

    func testTheGettingPaidFormHasTheStripeFields() throws {
        let descriptor = WorkspaceAdminCatalog.paymentMethods
        let form = try XCTUnwrap(descriptor.form)
        let stripe = try XCTUnwrap(form.sections.first { $0.title == "Card payments online" })
        XCTAssertEqual(stripe.fields.map(\.key), ["processor", "stripe_secret_key", "max_amount", "stripe_webhook_secret"])
        XCTAssertTrue(stripe.isVisible(for: nil), "a new method can be a card method")
        XCTAssertTrue(stripe.isVisible(for: Record(["kind": .string("card")])))
        XCTAssertFalse(stripe.isVisible(for: Record(["kind": .string("bank_transfer")])))

        // A key typed is sent; a blank one keeps what's saved. Switching Stripe off sends "" (processor null).
        let key = stripe.fields[1], processor = stripe.fields[0]
        XCTAssertEqual(FormCoding.json(key, .text(" sk_test_notARealKey000000 "), isNew: false), .string("sk_test_notARealKey000000"))
        XCTAssertNil(FormCoding.json(key, .text(""), isNew: false))
        XCTAssertEqual(FormCoding.json(processor, .text(""), isNew: false), .string(""))
        XCTAssertEqual(FormCoding.json(stripe.fields[2], .text("1000"), isNew: true), .number(1000))

        // The detail shows only what the server returns about the keys, and only for a Stripe method.
        let details = try XCTUnwrap(descriptor.detail.first { $0.title == "Card payments online" })
        XCTAssertFalse(details.fields.contains { $0.key.contains("stripe_") }, "keys are never shown")
        let saved = Record(["processor": .string("stripe"), "secret_hint": .string("…a1b2"), "secret_mode": .string("test")])
        XCTAssertTrue(details.isVisible(for: saved))
        XCTAssertFalse(details.isVisible(for: Record(["kind": .string("card")])))
        XCTAssertEqual(FieldFormatter.text(saved, details.fields[1]), "Test: no real money moves")
    }
}
