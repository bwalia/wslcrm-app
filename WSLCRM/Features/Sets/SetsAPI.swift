import Foundation

/// A supplier's Sets in the portal. As the rest of the portal, nothing here waits in the offline queue: a price or a claim must never be
/// sent later behind the person's back.
extension SupplierPortalAPI {
    private static func set(_ id: String, _ action: String = "") -> String { "/api/v2/supplier-portal/sets/\(id)\(action)" }

    private func data<T: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> T {
        try await client.send(endpoint, as: Envelope.Standard<T>.self).data
    }

    func sets() async throws -> [PortalSetRow] { try await data(.get("/api/v2/supplier-portal/sets")) }
    func set(_ id: String) async throws -> PortalSet { try await data(.get(Self.set(id))) }

    func priceSet(_ id: String, _ prices: [PortalPriceBody]) async throws -> PortalSet {
        try await data(.put(Self.set(id, "/prices"), json: ["prices": prices]))
    }

    func commentOnSet(_ id: String, kind: SetSuggestionKind, body: String, line: String?) async throws -> PortalSet {
        struct Body: Encodable, Sendable { let kind: String, body: String, lineUuid: String? }
        return try await data(.post(Self.set(id, "/comments"), json: Body(kind: kind.rawValue, body: body, lineUuid: line)))
    }

    func claimSet(_ id: String) async throws -> PortalSet { try await data(.post(Self.set(id, "/claim"), json: EmptyBody())) }
    func declineSet(_ id: String) async throws -> PortalSet { try await data(.post(Self.set(id, "/decline"), json: EmptyBody())) }

    /// Products on sale in the shop, for a Set of their own. No prices.
    func productsForSet(_ id: String, search: String) async throws -> [PortalSetProduct] {
        try await data(.get(Self.set(id, "/products"), query: [URLQueryItem(name: "q", value: search)]))
    }

    func offerSet(_ id: String, _ body: PortalOfferBody) async throws -> PortalSet { try await data(.post(Self.set(id, "/offers"), json: body)) }
    func takeBackSet(_ id: String, offer: String) async throws -> PortalSet { try await data(.delete(Self.set(id, "/offers/\(offer)"))) }

    /// A form the customer signed. The server keeps who opened it.
    func setForm(_ id: String, code: String) async throws -> Data { try await client.sendRaw(.get(Self.set(id, "/forms/\(code)"))).0 }
}

/// Customers' projects and their Sets, staff side (RBAC `shop`).
extension ShopAPI {
    private static let sets = "/api/v2/shop/admin"

    private func setData<T: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> T {
        try await client.send(endpoint, as: Envelope.Standard<T>.self).data
    }

    /// What's sent keeps its own key names: a product's option codes must arrive as they are.
    private func setBody(_ method: HTTPMethod, _ path: String, _ body: [String: JSONValue]) throws -> Endpoint {
        Endpoint(method, path).withRawBody(try JSONEncoder.sorted.encode(JSONValue.object(body)))
    }

    private func setPage<T: Decodable & Sendable>(_ path: String, _ items: [(String, String?)], page: Int, limit: Int) async throws -> Page<T> {
        var q = QueryBuilder()
        for (name, value) in items { q.add(name, value?.trimmedOrNil) }
        q.add("limit", limit)
        q.add("offset", (page - 1) * limit)
        let answer: Envelope.Standard<[T]> = try await client.send(.get(Self.sets + path, query: q.items))
        return Page(items: answer.data, page: page, perPage: limit, total: answer.meta?.total ?? answer.data.count)
    }

    struct SetsSettings: Decodable, Sendable { var enabled: Bool }
    func setsSettings() async throws -> SetsSettings { try await setData(.get(Self.sets + "/project-settings")) }
    /// Needs shop.manage.
    func turnOnSets() async throws -> SetsSettings { try await setData(setBody(.put, Self.sets + "/project-settings", ["enabled": .bool(true)])) }

    func setProjects(search: String, page: Int) async throws -> Page<SetProjectRow> {
        try await setPage("/projects", [("q", search), ("status", "active")], page: page, limit: 25)
    }

    func setProject(_ uuid: String) async throws -> SetProject { try await setData(.get(Self.sets + "/projects/\(uuid)")) }
    func setActivity(_ project: String) async throws -> SetActivity { try await setData(.get(Self.sets + "/projects/\(project)/activity")) }

    func setCustomers(search: String, page: Int) async throws -> Page<SetCustomerAccount> {
        try await setPage("/business-accounts", [("q", search)], page: page, limit: 25)
    }

    func setPeople(account: String) async throws -> [SetCustomerPeople.Person] {
        let people: SetCustomerPeople = try await setData(.get(Self.sets + "/business-accounts/\(account)"))
        return people.members.filter { $0.status == "active" }
    }

    func createSetProject(account: String, name: String, location: String?, firstSet: String) async throws -> SetProject {
        var body: [String: JSONValue] = ["account_uuid": .string(account), "name": .string(name), "lists": .array([.object(["name": .string(firstSet)])])]
        if let location { body["location"] = .string(location) }
        return try await setData(setBody(.post, Self.sets + "/projects", body))
    }

    /// An empty Set, or a copy of another one's products without their prices.
    func addSet(to project: String, name: String, copyOf: String? = nil) async throws -> CustomerSet {
        var body: [String: JSONValue] = ["name": .string(name)]
        if let copyOf { body["copy_of"] = .string(copyOf) }
        return try await setData(setBody(.post, Self.sets + "/projects/\(project)/lists", body))
    }

    /// The whole Set as it should be. Refused (409) when somebody else saved first.
    func saveSet(_ set: CustomerSet, name: String? = nil, lines: [SetLineDraft]? = nil) async throws -> CustomerSet {
        var body: [String: JSONValue] = ["version": .number(Double(set.version))]
        if let name { body["name"] = .string(name) }
        if let lines { body["lines"] = .array(lines.map(\.json)) }
        return try await setData(setBody(.put, Self.sets + "/project-lists/\(set.uuid)", body))
    }

    /// Lets the customer see these Sets. email: each person gets one email with the link; else nothing is sent and the link comes back.
    func giveSets(project: String, sets: [String], people: [String], message: String?, email: Bool) async throws -> SetSent {
        var body: [String: JSONValue] = ["member_uuids": .array(people.map(JSONValue.string)), "list_uuids": .array(sets.map(JSONValue.string))]
        if let message { body["message"] = .string(message) }
        if !email { body["email"] = .bool(false) }
        return try await setData(setBody(.post, Self.sets + "/projects/\(project)/send", body))
    }

    /// A read-only link for the people named, or anybody who has it, once they confirm an email address. nil: anybody.
    func shareSet(_ uuid: String, emails: [String]?) async throws -> SetLink {
        try await setData(setBody(.post, Self.sets + "/project-lists/\(uuid)/share",
                                  emails.map { ["emails": .array($0.map(JSONValue.string))] } ?? ["anyone": .bool(true)]))
    }

    func stopSharingSet(_ uuid: String) async throws { try await client.sendDiscardingBody(.delete(Self.sets + "/project-lists/\(uuid)/share")) }

    // MARK: Suppliers

    func setSuppliers(_ set: String) async throws -> SetSuppliers { try await setData(.get(Self.sets + "/project-lists/\(set)/suppliers")) }

    func askSuppliers(_ set: String, suppliers: [String], title: String, brief: String?) async throws -> SetSuppliers {
        var body: [String: JSONValue] = ["supplier_uuids": .array(suppliers.map(JSONValue.string)), "title": .string(title)]
        if let brief { body["brief"] = .string(brief) }
        return try await setData(setBody(.post, Self.sets + "/project-lists/\(set)/suppliers", body))
    }

    private func sent(_ sent: String, _ action: String, _ body: [String: JSONValue] = [:], _ method: HTTPMethod = .post) async throws -> SetSuppliers {
        try await setData(setBody(method, Self.sets + "/set-suppliers/\(sent)/\(action)", body))
    }

    func takeBackFromSupplier(_ id: String) async throws -> SetSuppliers { try await sent(id, "withdraw") }
    func writeToSetSupplier(_ id: String, _ text: String) async throws -> SetSuppliers { try await sent(id, "comments", ["body": .string(text)]) }

    /// What the customer reads; nil hides it again.
    func showSuggestion(_ id: String, comment: String, text: String?) async throws -> SetSuppliers {
        try await sent(id, "comments/\(comment)", text.map { ["show": .bool(true), "text": .string($0)] } ?? ["show": .bool(false)], .put)
    }

    func useSupplierPrices(_ id: String, version: Int, adding percent: Double) async throws -> SetUsedPrices {
        try await setData(setBody(.post, Self.sets + "/set-suppliers/\(id)/use", ["version": .number(Double(version)), "add_pct": .number(percent)]))
    }

    func approveOffer(_ id: String, offer: String, adding percent: Double, title: String, note: String) async throws -> SetSuppliers {
        try await sent(id, "offers/\(offer)/approve", ["add_pct": .number(percent), "title": .string(title), "note": .string(note)])
    }

    func refuseOffer(_ id: String, offer: String) async throws -> SetSuppliers { try await sent(id, "offers/\(offer)/decline") }
}

/// One product on a Set as it's saved. A price is left out (kept as it was), null (the shop's) or this customer's own.
struct SetLineDraft: Sendable, Equatable {
    enum Price: Sendable, Equatable { case keep, shop, own(Int) }
    var uuid: String?
    var productUuid: String
    var qty: Int
    var selections: JSONValue?
    var note: String?
    var price: Price = .keep

    init(productUuid: String, qty: Int = 1, selections: JSONValue? = nil) {
        self.productUuid = productUuid
        self.qty = qty
        self.selections = selections
    }

    init(_ line: CustomerSetLine) {
        uuid = line.uuid
        productUuid = line.productUuid
        qty = line.qty
        selections = line.selections
        note = line.note
    }

    var json: JSONValue {
        var out: [String: JSONValue] = ["product_uuid": .string(productUuid), "qty": .number(Double(qty)), "note": note.map(JSONValue.string) ?? .null]
        if let uuid { out["uuid"] = .string(uuid) }
        // No options arrive as an empty list or object: either is the product as it comes.
        if case .object(let groups)? = selections, !groups.isEmpty { out["selections"] = .object(groups) }
        switch price {
        case .keep: break
        case .shop: out["price_minor"] = .null
        case .own(let minor): out["price_minor"] = .number(Double(minor))
        }
        return .object(out)
    }
}
