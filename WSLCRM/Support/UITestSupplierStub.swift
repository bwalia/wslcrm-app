#if DEBUG
import Foundation

/// The supplier portal for UI tests: one lead to claim, sign, write about and report, and the server's rule that a
/// supplier's login can use nothing else. Shapes as `WSLCRMTests/Fixtures/supplier_*.json`.
struct UITestSupplierStub {
    private let leadId = "d257620c-b8d2-47c0-b040-b57b49356f69"
    private var state = "available"
    private var emails: [[String: Any]] = []
    private var wonValue: Any = NSNull()
    private var wonReference: Any = NSNull()

    mutating func reset() { self = UITestSupplierStub() }

    /// Nil: a sign-in route, answered as for everyone.
    mutating func route(method: String, path: String, query: String, json: [String: Any]) -> (Int, Any)? {
        if path.hasPrefix("/auth/") { return nil }
        let lead = "/api/v2/supplier-portal/leads/\(leadId)"
        let sign = "/api/v2/public/contracts/sign/uitest-token"
        switch (method, path) {
        case ("GET", "/api/v2/supplier-portal/whoami"):
            return ok(["user": ["name": "Alex Morgan", "email": "alex@sample-supplier.example"],
                       "company": "Sample Supplier Ltd", "buyer": ["name": "DBS Limited"],
                       "features": ["leads": true, "purchase_orders": false]])
        case ("GET", "/api/v2/supplier-portal/leads"):
            let tab = ["available": "available", "declined": "closed", "won": "closed", "lost": "closed"][state] ?? "mine"
            var counts = ["available": 0, "mine": 0, "closed": 0]
            counts[tab] = 1
            return ok(["items": query.contains("tab=\(tab)") ? [detail] : [], "counts": counts])
        case ("GET", lead): return ok(detail)
        case ("POST", "\(lead)/claim"), ("POST", "\(lead)/sign-link"):
            state = "sign_agreement"
            return ok(["lead": detail, "signing_url": "https://portal.example/sign/uitest-token"])
        case ("POST", "\(lead)/decline"):
            state = "declined"
            return ok(detail)
        case ("POST", "\(lead)/email-customer"):
            emails.append(["id": "e\(emails.count)", "direction": "to_customer", "by": "You", "sender": "Alex Morgan",
                           "subject": json["subject"] ?? "", "text": json["message"] ?? "", "at": "2026-12-17 14:23:16"])
            return ok(detail)
        case ("POST", "\(lead)/outcome"):
            state = json["outcome"] as? String ?? "lost"
            wonValue = (json["deal_value"] as? String).flatMap(Double.init) ?? NSNull()
            wonReference = json["reference"] ?? NSNull()
            return ok(detail)
        case ("GET", sign): return ok(agreement)
        case ("POST", sign):
            guard json["consent"] as? Bool == true, json["typed_name"] as? String != nil else {
                return (422, ["success": false, "error": "Type your full name", "code": "VALIDATION_ERROR"])
            }
            state = "yours"
            return ok(agreement)
        default:
            return (403, ["error": "Supplier accounts can only use the supplier portal", "code": "SUPPLIER_PORTAL_ONLY"])
        }
    }

    private func ok(_ data: Any) -> (Int, Any) { (200, ["success": true, "data": data]) }

    private var detail: [String: Any] {
        let mine = ["yours", "won", "lost"].contains(state)
        let labels = ["available": "Available", "sign_agreement": "Sign the agreement", "yours": "Yours", "won": "Won",
                      "lost": "Lost", "declined": "Passed"]
        let customer: [String: Any] = ["name": "Taylor Brooks", "company": "Example Design Studio Ltd",
                                       "email": "taylor.brooks@example-customer.example", "phone": "07700 900123"]
        return ["id": leadId, "kind": "offer", "reference": "LO-00004", "title": "Render farm for a design studio",
                "region": "London", "deal_value": 64000, "currency": "GBP", "commission": "10% of the net value of each sale",
                "state": state, "state_label": labels[state] ?? state, "offered_at": "2026-12-17 13:55:21.685902+00",
                "brief": "About 12 GPU nodes for 3D rendering, delivered in the first quarter.", "claim_hours": 48,
                "terms": ["commission": "10% of the net value of each sale", "commission_months": 12, "payment_terms_days": 30],
                "agreement": ["status": mine ? "completed" : "sent", "you_signed": mine, "claimed_by_you": true],
                "can": ["claim": state == "available", "decline": ["available", "sign_agreement"].contains(state),
                        "sign": state == "sign_agreement", "report": state == "yours", "accept": false,
                        "email_customer": mine, "message_us": false],
                "contact_shared": mine, "customer": mine ? customer : NSNull(), "won_value": wonValue,
                "your_reference": wonReference, "conversation": emails]
    }

    private var agreement: [String: Any] {
        let signed = state != "sign_agreement"
        return ["contract": ["title": "Introduction agreement",
                             "body_html": "<h1>Lead Introduction and Commission Agreement</h1><h2>Parties</h2><ol>"
                                + "<li><strong>DBS Limited</strong> (the Introducer); and</li>"
                                + "<li><strong>Sample Supplier Ltd</strong> (the Partner).</li></ol>"
                                + "<p>The Partner pays 10% of the net value of each sale.</p>"],
                "signer": ["name": "Alex Morgan", "email": "alex@sample-supplier.example", "party": "counterparty"],
                "parties": [["name": "Alex Morgan", "company": "Sample Supplier Ltd", "party": "counterparty", "kind": "signer",
                             "status": signed ? "signed" : "viewed", "signed_at": signed ? "2026-12-17T14:23:16Z" as Any : NSNull()]],
                "consent_text": "I agree to sign electronically", "can_sign": !signed, "email_code_required": false,
                "state": signed ? "completed" : "ready", "message": signed ? "Everyone has signed this agreement." as Any : NSNull(),
                "download_available": false]
    }
}
#endif
