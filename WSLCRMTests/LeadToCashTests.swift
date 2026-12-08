import XCTest
@testable import WSLCRM

/// From a lead to the money (opsapi #1121). The fixtures are real responses from a throwaway OpsAPI
/// (lapis/spec/lead-to-cash-e2e, e2e.invalid people): a lead won, delivered, invoiced and paid; the email window
/// for a supplier; the templates; the signatures.
final class LeadToCashTests: XCTestCase {

    func testWonLeadDecodesItsOrderItemsAndSuppliers() throws {
        let lead = try Fixture.decode(Envelope.Standard<Lead>.self, from: "lead_won_order").data
        let order = try XCTUnwrap(lead.order)
        XCTAssertTrue(order.won)
        XCTAssertEqual(order.next, "done")
        XCTAssertEqual(order.trackingRef, "DPD 1234 5678")
        XCTAssertNotNil(order.at(.won))
        XCTAssertNotNil(order.at(.delivered))
        let invoice = try XCTUnwrap(order.invoices.first)
        XCTAssertEqual(invoice.number, "INV-0001")
        XCTAssertTrue(invoice.isPaid)
        XCTAssertEqual(invoice.total, Decimal(string: "9897.6"))
        XCTAssertEqual(invoice.balanceDue, 0)
        XCTAssertNotNil(invoice.paidAt)

        XCTAssertEqual(lead.suppliersContacted.count, 2)
        let answered = try XCTUnwrap(lead.suppliersContacted.first { $0.replies > 0 })
        XCTAssertEqual(answered.sent, 1)
        XCTAssertNotNil(answered.supplierUuid)
        XCTAssertNotNil(answered.lastReplyAt)

        let items = try XCTUnwrap(lead.items)
        XCTAssertEqual(items.lines.map(\.name), ["NVIDIA DGX Spark", "Rack kit"])
        XCTAssertEqual(items.lines.first?.quantity, 2)
        XCTAssertEqual(items.lines.first?.unitPrice, 3999)
        XCTAssertEqual(items.totalValue, 8248)
        XCTAssertEqual(items.missingPrices, 0)
        XCTAssertTrue(items.suppliers.count >= 2)

        XCTAssertEqual(lead.permissions?.canInvoice, true)
        XCTAssertEqual(lead.permissions?.canMarkPaid, true)
    }

    func testAServerWithoutTheNewFlagsStillGivesThePermissions() throws {
        let json = #"{"uuid":"l-1","status":"new","permissions":{"can_work":true,"can_convert":true}}"#
        let lead = try JSONDecoder.opsAPI().decode(Lead.self, from: Data(json.utf8))
        XCTAssertEqual(lead.permissions?.canWork, true, "older server: no can_invoice, the rest still read")
        XCTAssertEqual(lead.permissions?.canInvoice, false)
        XCTAssertNil(lead.order)
        XCTAssertTrue(lead.suppliersContacted.isEmpty)
        XCTAssertNil(lead.items)
    }

    func testComposeForASupplier() throws {
        let compose = try Fixture.decode(Envelope.Standard<LeadCompose>.self, from: "lead_compose_supplier").data
        XCTAssertEqual(compose.audience, .supplier)
        XCTAssertNil(compose.supplierUuid, "two suppliers have an email: none is picked for them")
        XCTAssertEqual(compose.suppliers.count, 3)
        XCTAssertEqual(compose.suppliers.filter { $0.email == nil }.count, 1, "one without an email address")
        XCTAssertEqual(compose.templateUuid, compose.templates.first?.uuid)
        XCTAssertEqual(compose.subject, "Lead for: Bob Other")
        XCTAssertFalse(compose.message.isEmpty)
        XCTAssertEqual(compose.signatures.count, 1)
        XCTAssertEqual(compose.signatureUuid, compose.signatures.first?.uuid)
        XCTAssertFalse(compose.signatures[0].isMine)
        XCTAssertEqual(compose.fallbackSignature, "Olivia Owner\nHarbour Studio Ltd")
        XCTAssertTrue(compose.templates.contains { $0.builtin && $0.uuid.hasPrefix("builtin:supplier:") })
    }

    func testTemplatesAndSignatures() throws {
        let bundle = try Fixture.decode(Envelope.Standard<LeadTemplatesBundle>.self, from: "lead_email_templates").data
        XCTAssertEqual(bundle.customer.count, 4)
        XCTAssertEqual(bundle.supplier.count, 4)
        XCTAssertTrue(bundle.canEdit)
        XCTAssertTrue(bundle.customer.allSatisfy { $0.audience == .customer })
        XCTAssertTrue(bundle.customer.contains { $0.step == "ordered" }, "the step's own template")
        let fills = bundle.placeholders[.supplier] ?? []
        XCTAssertTrue(fills.contains { $0.name == "supplier.name" })
        XCTAssertTrue(fills.contains { $0.name == "customer.first_name" })
        XCTAssertFalse((bundle.placeholders[.customer] ?? []).contains { $0.name == "supplier.name" })

        let signatures = try Fixture.decode(Envelope.Standard<LeadSignatureList>.self, from: "email_signatures").data
        XCTAssertTrue(signatures.canEditNamespace)
        XCTAssertEqual(signatures.list.first?.isDefault, true)
        XCTAssertEqual(signatures.list.first?.scope, "company")
    }

    func testTheEmailBodyUsesTheServersNames() throws {
        let body = LeadEmailBody(subject: "Order", message: "Hi", ccMe: false, audience: "supplier", supplierUuid: "s-1",
                                 signature: "Olivia", ccCustomer: true, consentConfirmed: true, templateUuid: nil)
        let json = try XCTUnwrap(String(data: try JSONEncoder.opsAPI().encode(body), encoding: .utf8))
        for key in ["\"supplier_uuid\"", "\"cc_customer\"", "\"consent_confirmed\"", "\"cc_me\""] {
            XCTAssertTrue(json.contains(key), key)
        }
        XCTAssertFalse(json.contains("template_uuid"), "a nil template is left out")
        let progress = try JSONEncoder.opsAPI().encode(LeadProgressBody(step: "shipped", undo: nil, trackingRef: "DPD 1"))
        XCTAssertTrue(String(decoding: progress, as: UTF8.self).contains("\"tracking_ref\""))
    }

    /// "Check and send": the same body with preview = true, and the finished email back as the server builds it.
    func testThePreviewAsksForTheFinishedEmail() throws {
        var body = LeadEmailBody(subject: "Order", message: "Hi", ccMe: true)
        XCTAssertFalse(String(decoding: try JSONEncoder.opsAPI().encode(body), as: UTF8.self).contains("preview"),
                       "a real send doesn't mention it")
        body.preview = true
        XCTAssertTrue(String(decoding: try JSONEncoder.opsAPI().encode(body), as: UTF8.self).contains("\"preview\":true"))
        let json = """
        {"preview": true, "from": "Harbour Studio <sales@harbour.invalid>", "reply_to": "sales@harbour.invalid",
         "to": "orders@dell.invalid", "to_name": "Dell Partners", "cc": ["me@harbour.invalid"], "subject": "Order",
         "text": "Hi", "html": "<p>Hi</p>", "account": "sales", "audience": "supplier"}
        """
        let p = try JSONDecoder.opsAPI().decode(LeadEmailPreview.self, from: Data(json.utf8))
        XCTAssertEqual(p.toName, "Dell Partners")
        XCTAssertEqual(p.replyTo, "sales@harbour.invalid")
        XCTAssertEqual(p.cc, ["me@harbour.invalid"])
        XCTAssertEqual(p.html, "<p>Hi</p>")
    }

    /// The same rule as the server's (lib/crm/lead-email.lua customer_details_in).
    func testConsentIsNeededWhenTheSupplierWouldLearnWhoTheyAre() {
        func shares(_ text: String) -> Bool {
            LeadConsent.sharesCustomer(text, email: "jane@acme.e2e.invalid", phone: "07700 900123", firstName: "Jane",
                                       lastName: "Doe")
        }
        XCTAssertTrue(shares("Contact: JANE@acme.e2e.invalid"))
        XCTAssertTrue(shares("Call +44 7700 900123"), "the last 9 digits, whatever the format")
        XCTAssertTrue(shares("For Jane Doe"))
        XCTAssertFalse(shares("For Jane, two servers"), "a first name alone doesn't say who")
        XCTAssertFalse(shares("Two servers, delivery next week"))
    }

    func testItemRowsBecomeTheListToSave() {
        typealias Row = LeadItemsSheet.Row
        var rows = [Row(uuid: "i-1", name: " Server ", quantity: "2", price: "1,250.50", supplierUuid: "s-1"),
                    Row(name: "Cables", quantity: "1", price: ""),
                    Row()]
        rows[2].quantity = "1"
        let list = LeadItemsSheet.bodies(rows)
        XCTAssertEqual(list?.count, 2, "a blank row is left out")
        XCTAssertEqual(list?.first, LeadItemBody(uuid: "i-1", name: "Server", quantity: 2, unitPrice: Decimal(string: "1250.50"),
                                                 supplierUuid: "s-1"))
        XCTAssertNil(list?.last?.unitPrice, "no price yet is allowed")
        XCTAssertNil(LeadItemsSheet.bodies([Row(name: "Server", quantity: "0", price: "")]), "nothing of something")
        XCTAssertNil(LeadItemsSheet.bodies([Row(name: "Server", quantity: "1", price: "abc")]))
        XCTAssertNil(LeadItemsSheet.bodies([Row(name: "", quantity: "1", price: "10")]), "a price needs a name")
    }
}
