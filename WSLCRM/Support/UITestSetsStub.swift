#if DEBUG
import Foundation

/// Sets for UI tests: one project with one Set, and the same Set as its supplier sees it. Shapes as `WSLCRMTests/Fixtures/sets_*.json`
/// and `supplier_set*.json`.
struct UITestSetsStub {
    private var qty = 8
    private var own: Int? // this customer's price for the server
    private var price: [String: Any]?
    private var status = "sent"
    private var comments: [[String: Any]] = []
    private var offers: [[String: Any]] = []
    private var version = 1
    private let now = "2027-01-02T09:13:40Z"
    private let options: [[String: Any]] = [["group": "ram", "group_name": "Memory", "name": "1 TB", "option": "r1", "qty": 1]]

    mutating func reset() { self = UITestSetsStub() }

    mutating func route(method: String, path: String, json: [String: Any]) -> (Int, Any)? {
        let portal = "/api/v2/supplier-portal/sets", staff = "/api/v2/shop/admin"
        switch (method, path) {
        // The supplier
        case ("GET", portal):
            return ok([["uuid": "sent-1", "title": "8-GPU servers for India", "status": status, "sent_at": now, "new": price == nil,
                        "products": 1, "to_price": price == nil ? 1 : 0]])
        case ("GET", "\(portal)/sent-1"): return ok(supplierSet)
        case ("PUT", "\(portal)/sent-1/prices"):
            if let sent = (json["prices"] as? [[String: Any]])?.first { price = supplierPrice(sent) }
            return ok(supplierSet)
        case ("POST", "\(portal)/sent-1/comments"):
            comment(json["body"], kind: json["kind"], bySupplier: true)
            return ok(supplierSet)
        case ("POST", "\(portal)/sent-1/claim"):
            status = "claimed"
            return ok(supplierSet)
        case ("GET", "\(portal)/sent-1/products"): return ok([["uuid": "sw64", "name": "Network switch 64-port", "sku": "SW64", "image": NSNull()]])
        case ("POST", "\(portal)/sent-1/offers"):
            let lines = (json["lines"] as? [[String: Any]] ?? []).map { line -> [String: Any] in
                ["name": line["product_uuid"] == nil ? "8-GPU server" : "Network switch 64-port", "qty": line["qty"] ?? 1, "options": [],
                 "unit_price_minor": line["unit_price_minor"] ?? 0, "lead_days": line["lead_days"] ?? NSNull()]
            }
            let total = lines.reduce(0) { $0 + ($1["qty"] as? Int ?? 0) * ($1["unit_price_minor"] as? Int ?? 0) }
            offers.append(["uuid": "offer-1", "title": json["title"] ?? "", "note": json["note"] ?? NSNull(), "lines": lines, "currency": "GBP",
                           "total_minor": total, "status": "sent", "at": now])
            return ok(supplierSet)
        // Staff
        case ("GET", "\(staff)/project-settings"): return ok(["enabled": true, "list_word": "set"])
        case ("GET", "\(staff)/projects"):
            return (200, ["success": true, "meta": ["total": 1, "enabled": true],
                          "data": [["uuid": "project-1", "name": "New lab", "location": "Pune", "status": "active", "account": account, "lists": 1,
                                    "products": 1, "updated_at": now]]])
        case ("GET", "\(staff)/business-accounts"): return (200, ["success": true, "meta": ["total": 1], "data": [account]])
        case ("POST", "\(staff)/projects"), ("GET", "\(staff)/projects/project-1"):
            return ok(["uuid": "project-1", "name": "New lab", "location": "Pune", "status": "active", "account": account, "answers": ["country": "IN"],
                       "lists": [customerSet]])
        case ("GET", "\(staff)/projects/project-1/activity"): return ok(["requests": [], "links": [], "sends": []])
        case ("PUT", "\(staff)/project-lists/set-1"):
            if let line = (json["lines"] as? [[String: Any]])?.first {
                qty = line["qty"] as? Int ?? qty
                if let minor = line["price_minor"] { own = minor as? Int }
            }
            version += 1
            return ok(customerSet)
        case ("POST", "\(staff)/project-lists/set-1/share"):
            return ok(["url": "https://shop.example/sets/uitest", "expires_at": "2027-02-01T09:13:40Z", "people": json["emails"] ?? []])
        case ("GET", "\(staff)/project-lists/set-1/suppliers"): return ok(suppliers)
        case ("POST", "\(staff)/set-suppliers/sent-1/use"):
            own = Int(1_000_000 * (1 + (json["add_pct"] as? Double ?? 0) / 100))
            version += 1
            return ok(["list": customerSet, "priced": 1, "skipped": 0])
        case ("POST", "\(staff)/set-suppliers/sent-1/comments"):
            comment(json["body"], kind: "comment", bySupplier: false)
            return ok(suppliers)
        default: return nil
        }
    }

    private func ok(_ data: Any) -> (Int, Any) { (200, ["success": true, "data": data]) }

    private func supplierPrice(_ sent: [String: Any]) -> [String: Any]? {
        guard let minor = sent["unit_price_minor"] as? Int else { return nil }
        return ["unit_price_minor": minor, "lead_days": sent["lead_days"] ?? NSNull(), "note": sent["note"] ?? NSNull(), "changed": false]
    }

    private mutating func comment(_ body: Any?, kind: Any?, bySupplier: Bool) {
        comments.append(["uuid": "c\(comments.count)", "kind": kind ?? "comment", "body": body ?? "", "by_supplier": bySupplier,
                         "by": bySupplier ? "Alex Morgan" : "Maya Collins", "at": now, "product": NSNull(), "shown_text": NSNull(), "answer": NSNull()])
    }

    private let account: [String: Any] = ["uuid": "account-1", "name": "Sample University"]

    private var supplierSet: [String: Any] {
        ["uuid": "sent-1", "title": "8-GPU servers for India", "brief": "By the end of March, please.", "status": status,
         "claimable": status == "sent", "country": "IN", "currency": "GBP",
         "lines": [["uuid": "line-1", "name": "8-GPU server", "sku": "SM8", "image": NSNull(), "qty": qty, "options": options, "price": price as Any? ?? NSNull()]],
         "total_minor": (price?["unit_price_minor"] as? Int ?? 0) * qty, "to_price": price == nil ? 1 : 0, "comments": comments,
         "customer": NSNull(), "offers": offers]
    }

    private var customerSet: [String: Any] {
        let each = own ?? 1_200_000
        return ["uuid": "set-1", "kind": "set", "name": "Option A", "note": NSNull(), "status": "active", "version": version, "currency": "GBP",
                "subtotal_minor": each * qty, "to_confirm": 0, "shared_at": NSNull(), "made_by": NSNull(), "quote": NSNull(),
                "lines": [["uuid": "line-1", "product_uuid": "product-1", "name": "8-GPU server", "sku": "SM8", "qty": qty,
                           "selections": ["ram": [["option": "r1", "qty": 1]]], "options": options, "note": NSNull(),
                           "price_status": own == nil ? "shop" : "agreed", "unit_price_minor": each, "line_total_minor": each * qty,
                           "shop_price_minor": 1_200_000, "problems": [], "has_options": true]]]
    }

    private var suppliers: [String: Any] {
        ["customer_ok": false, "suppliers": [["uuid": "supplier-1", "name": "Sample Supplier Ltd", "in_portal": true, "asked": true]],
         "sent": [["uuid": "sent-1", "supplier_uuid": "supplier-1", "supplier_name": "Sample Supplier Ltd", "title": "8-GPU servers for India",
                   "status": "sent", "opened_at": now, "prices": ["line-1": ["unit_price_minor": 1_000_000, "lead_days": 14, "note": "From stock", "changed": false]],
                   "comments": comments, "opens": [], "offers": []]]]
    }
}
#endif
