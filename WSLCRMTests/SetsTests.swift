import XCTest
@testable import WSLCRM

/// Sets, for staff and for suppliers: real answers decode, prices add up as the server adds them, and each action sends what it expects.
final class SetsTests: XCTestCase {
    private func read<T: Decodable & Sendable>(_ type: T.Type, _ fixture: String) throws -> T {
        try Fixture.decode(Envelope.Standard<T>.self, from: fixture).data
    }

    // MARK: Decoding

    func testAProjectAndItsSets() throws {
        let rows = try read([SetProjectRow].self, "sets_projects")
        XCTAssertEqual(rows.first?.account.name, "Sample University")
        let project = try read(SetProject.self, "sets_project")
        XCTAssertEqual(SetCountry.name(project.answers?.country), "India")
        XCTAssertEqual(project.active.count, 2)
        let first = try XCTUnwrap(project.active.first)
        XCTAssertEqual(first.lines.map(\.priceStatus), ["agreed", "shop"])
        XCTAssertEqual(SetOption.summary(first.lines[0].options), "1 TB")
        XCTAssertEqual(first.lines.compactMap(\.lineTotalMinor).reduce(0, +), first.subtotalMinor)
        XCTAssertTrue(first.customerSees)
        let activity = try read(SetActivity.self, "sets_activity")
        XCTAssertEqual(activity.requests.first?.note, "By March please")
        XCTAssertEqual(activity.links?.first?.people, ["finance@sample-university.example"])
        XCTAssertFalse(try read([SetCustomerAccount].self, "sets_accounts").isEmpty)
        XCTAssertFalse(try read(SetCustomerPeople.self, "sets_account").members.isEmpty)
    }

    /// Nothing answered yet, and nothing priced, arrive as empty lists where there's otherwise an object.
    func testEmptyObjectsThatArriveAsLists() throws {
        let project = #"{"uuid":"p","name":"n","status":"active","account":{"uuid":"a","name":"A"},"lists":[],"answers":[]}"#
        XCTAssertNil(try JSONDecoder.opsAPI().decode(SetProject.self, from: Data(project.utf8)).answers?.country)
        let sent = #"{"uuid":"s","supplier_uuid":"x","supplier_name":"X","title":"t","status":"sent","prices":[],"comments":[]}"#
        XCTAssertEqual(try JSONDecoder.opsAPI().decode(SetSuppliers.Sent.self, from: Data(sent.utf8)).prices, [:])
    }

    func testWhatASupplierWouldCostUs() throws {
        let set = try XCTUnwrap(read(SetProject.self, "sets_project").active.first)
        let data = try read(SetSuppliers.self, "sets_suppliers")
        XCTAssertEqual(data.customerOk, true)
        let south = try XCTUnwrap(data.asked.first { $0.supplierName == "Southgate Supply" })
        let cost = south.cost(of: set.lines)
        XCTAssertEqual(cost.total, 2 * 40_000, "a price given before the product changed doesn't count")
        XCTAssertEqual(cost.missing, 1)
        XCTAssertEqual(south.customerPays(for: set.lines, adding: 10), 2 * 44_000)
        let north = try XCTUnwrap(data.asked.first)
        XCTAssertEqual(north.comments.first?.answer, "yes")
        XCTAssertEqual(north.offers?.map(\.status), [.approved, .declined])
        XCTAssertEqual(north.offers?.first?.customerPays(adding: 10), 4_477_000, "what the customer's Set came to on the server")
    }

    func testTheSuppliersSide() throws {
        XCTAssertEqual(try read([PortalSetRow].self, "supplier_sets").map(\.title).contains("8-GPU servers for India"), true)
        let set = try read(PortalSet.self, "supplier_set")
        XCTAssertEqual(set.status, .claimed)
        XCTAssertEqual(set.customer?.company, "Sample University")
        XCTAssertEqual(set.lines.first?.price?.changed, true)
        XCTAssertNil(set.lines.last?.price)
        XCTAssertEqual(set.comments.map(\.bySupplier), [true, false])
        XCTAssertFalse(try read([PortalSetProduct].self, "supplier_set_products").isEmpty)
    }

    // MARK: What people type

    func testNumbersPeopleType() {
        XCTAssertEqual(SetPricing.sell(1_000_001, adding: 10), 1_100_001)
        XCTAssertEqual(SetPricing.percent("12.5%"), 12.5)
        XCTAssertEqual(SetPricing.percent("12,5"), 12.5)
        XCTAssertNil(SetPricing.percent("501"))
        XCTAssertNil(SetPricing.percent("-1"))
        XCTAssertNil(SetPricing.percent(""))
        XCTAssertEqual(SetPricing.price("1,250.50"), 125_050)
        XCTAssertNil(SetPricing.price("0"))
        XCTAssertEqual(SetPricing.days(""), .some(nil))
        XCTAssertEqual(SetPricing.days("14"), .some(14))
        XCTAssertNil(SetPricing.days("two weeks"))
    }

    @MainActor
    func testOnlyNewPricesAreSent() throws {
        let set = try read(PortalSet.self, "supplier_set")
        var drafts = SupplierSetView.drafts(of: set)
        let (server, network) = (set.lines[0], set.lines[1])
        // A price for how the product used to be is confirmed by sending it again.
        XCTAssertEqual(try SupplierSetView.prices(set, drafts).get().map(\.lineUuid), [server.uuid])
        drafts[network.uuid]?.price = "400"
        drafts[network.uuid]?.days = "7"
        let sent = try SupplierSetView.prices(set, drafts).get()
        XCTAssertEqual(sent.last?.unitPriceMinor, 40_000)
        XCTAssertEqual(sent.last?.leadDays, 7)
        drafts[network.uuid]?.price = "lots"
        XCTAssertThrowsError(try SupplierSetView.prices(set, drafts).get())
        // Emptying a price takes it back, and the server needs to be told so with a null.
        drafts = SupplierSetView.drafts(of: set)
        drafts[server.uuid]?.price = ""
        let back = try XCTUnwrap(SupplierSetView.prices(set, drafts).get().first)
        XCTAssertTrue(String(decoding: try JSONEncoder.opsAPI().encode(back), as: UTF8.self).contains(#""unit_price_minor":null"#))
    }

    @MainActor
    func testASuppliersOwnSet() throws {
        let set = try read(PortalSet.self, "supplier_set")
        var rows = SupplierOwnSetSheet.rows(of: set)
        XCTAssertEqual(rows[0].price, "", "a price for how it used to be isn't carried over")
        XCTAssertThrowsError(try SupplierOwnSetSheet.body(title: " ", note: "", rows: rows).get())
        XCTAssertThrowsError(try SupplierOwnSetSheet.body(title: "Mine", note: "", rows: rows).get(), "no prices yet")
        rows[0].price = "10000"
        rows[1] = .init(id: "P9", fromShop: true, name: "Bigger switch", qty: "1", price: "700")
        let body = try SupplierOwnSetSheet.body(title: "Mine", note: "", rows: rows).get()
        XCTAssertEqual(body.lines[0].lineUuid, set.lines[0].uuid)
        XCTAssertNil(body.lines[0].productUuid)
        XCTAssertEqual(body.lines[1].productUuid, "P9")
        XCTAssertNil(body.lines[1].lineUuid)
        XCTAssertNil(body.note)
    }

    // MARK: Requests

    private func client(_ seen: SetsSeen) async -> APIClient {
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session { request in
            let path = request.url!.path
            seen.add("\(request.httpMethod!) \(path)", request.jsonBody)
            let fixture = path.contains("/supplier-portal/") ? "supplier_set" : path.contains("suppliers") ? "sets_suppliers" : "sets_project"
            var body = String(decoding: try! Fixture.data(fixture), as: UTF8.self)
            if path.contains("/project-lists/"), !path.contains("suppliers"),
               let whole = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
               let first = ((whole["data"] as? [String: Any])?["lists"] as? [Any])?.first {
                body = String(decoding: try! JSONSerialization.data(withJSONObject: ["success": true, "data": first]), as: UTF8.self)
            }
            if path.hasSuffix("/share") { body = #"{"success":true,"data":{"url":"https://shop.example/s/x","expires_at":"2027-02-01T09:00:00Z"}}"# }
            if path.hasSuffix("/send") { body = #"{"success":true,"data":{"sent":["ada@sample-university.example"],"url":"https://shop.example/p"}}"# }
            return .json(200, body)
        }, tokenStore: InMemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")), retryPolicy: .none)
        await client.setNamespace("ns-1")
        return client
    }

    func testSavingASetKeepsEverythingElseAsItWas() async throws {
        let seen = SetsSeen()
        let api = ShopAPI(client: await client(seen))
        let set = try XCTUnwrap(read(SetProject.self, "sets_project").active.first)
        var lines = set.lines.map { SetLineDraft($0) }
        lines[0].price = .own(1_200_000)
        lines[1].price = .shop
        lines.append(SetLineDraft(productUuid: "P3"))
        _ = try await api.saveSet(set, lines: lines)
        XCTAssertEqual(seen.names, ["PUT /api/v2/shop/admin/project-lists/\(set.uuid)"])
        let body = seen.bodies[0]
        XCTAssertEqual(body["version"] as? Int, set.version)
        XCTAssertNil(body["name"])
        let sent = try XCTUnwrap(body["lines"] as? [[String: Any]])
        XCTAssertEqual(sent.map { $0["product_uuid"] as? String }, [set.lines[0].productUuid, set.lines[1].productUuid, "P3"])
        XCTAssertEqual(sent[0]["price_minor"] as? Int, 1_200_000)
        XCTAssertTrue(sent[1]["price_minor"] is NSNull, "null is the shop's price")
        XCTAssertNil(sent[2]["price_minor"], "left out: as it was")
        XCTAssertNil(sent[2]["uuid"])
        let chosen = try XCTUnwrap((sent[0]["selections"] as? [String: Any])?["ram"] as? [[String: Any]])
        XCTAssertEqual(chosen[0]["option"] as? String, "r1")
    }

    func testOptionCodesAreSentAsTheyAre() throws {
        var line = SetLineDraft(productUuid: "P")
        line.selections = .object(["bootDrive": .array([.object(["option": .string("nvmeM2"), "qty": .number(1)])])])
        let text = String(decoding: try JSONEncoder.sorted.encode(line.json), as: UTF8.self)
        XCTAssertTrue(text.contains(#""bootDrive""#))
    }

    func testStaffActionsSendWhatTheServerExpects() async throws {
        let seen = SetsSeen()
        let api = ShopAPI(client: await client(seen))
        _ = try await api.shareSet("S1", emails: ["finance@sample-university.example"])
        _ = try await api.shareSet("S1", emails: nil)
        _ = try await api.giveSets(project: "P1", sets: ["S1"], people: ["M1"], message: nil, email: false)
        _ = try await api.giveSets(project: "P1", sets: ["S1"], people: ["M1"], message: "Hi", email: true)
        _ = try await api.askSuppliers("S1", suppliers: ["X1"], title: "Servers", brief: nil)
        _ = try await api.showSuggestion("T1", comment: "C1", text: "A bigger switch")
        _ = try await api.showSuggestion("T1", comment: "C1", text: nil)
        _ = try await api.approveOffer("T1", offer: "O1", adding: 12.5, title: "Mine", note: "")
        let base = "/api/v2/shop/admin"
        XCTAssertEqual(seen.names, ["POST \(base)/project-lists/S1/share", "POST \(base)/project-lists/S1/share", "POST \(base)/projects/P1/send",
                                    "POST \(base)/projects/P1/send", "POST \(base)/project-lists/S1/suppliers", "PUT \(base)/set-suppliers/T1/comments/C1",
                                    "PUT \(base)/set-suppliers/T1/comments/C1", "POST \(base)/set-suppliers/T1/offers/O1/approve"])
        let b = seen.bodies
        XCTAssertEqual(b[0]["emails"] as? [String], ["finance@sample-university.example"])
        XCTAssertNil(b[0]["anyone"])
        XCTAssertEqual(b[1]["anyone"] as? Bool, true)
        XCTAssertEqual(b[2]["email"] as? Bool, false, "a link to send yourself never emails anybody")
        XCTAssertEqual(b[2]["list_uuids"] as? [String], ["S1"])
        XCTAssertNil(b[3]["email"])
        XCTAssertEqual(b[5]["show"] as? Bool, true)
        XCTAssertEqual(b[6]["show"] as? Bool, false)
        XCTAssertEqual(b[7]["add_pct"] as? Double, 12.5)
    }

    func testSupplierActionsSendWhatTheServerExpects() async throws {
        let seen = SetsSeen()
        let api = SupplierPortalAPI(client: await client(seen))
        _ = try await api.priceSet("S1", [PortalPriceBody(lineUuid: "L1", unitPriceMinor: 95_000, leadDays: 14)])
        _ = try await api.commentOnSet("S1", kind: .swap, body: "A bigger one", line: "L1")
        _ = try await api.claimSet("S1")
        _ = try await api.offerSet("S1", PortalOfferBody(title: "Mine", lines: [.init(lineUuid: "L1", qty: 2, unitPriceMinor: 900)]))
        _ = try await api.takeBackSet("S1", offer: "O1")
        let base = "/api/v2/supplier-portal/sets/S1"
        XCTAssertEqual(seen.names, ["PUT \(base)/prices", "POST \(base)/comments", "POST \(base)/claim", "POST \(base)/offers", "DELETE \(base)/offers/O1"])
        let price = try XCTUnwrap((seen.bodies[0]["prices"] as? [[String: Any]])?.first)
        XCTAssertEqual(price["line_uuid"] as? String, "L1")
        XCTAssertEqual(price["unit_price_minor"] as? Int, 95_000)
        XCTAssertEqual(seen.bodies[1]["kind"] as? String, "swap")
        XCTAssertEqual(seen.bodies[1]["line_uuid"] as? String, "L1")
        let line = try XCTUnwrap((seen.bodies[3]["lines"] as? [[String: Any]])?.first)
        XCTAssertEqual(line["unit_price_minor"] as? Int, 900)
        XCTAssertNil(line["product_uuid"])
    }
}

/// What the stub server was asked.
private final class SetsSeen: @unchecked Sendable {
    private let lock = NSLock()
    private var rows: [(String, [String: Any])] = []
    func add(_ name: String, _ body: [String: Any]?) { lock.withLock { rows.append((name, body ?? [:])) } }
    var names: [String] { lock.withLock { rows.map(\.0) } }
    var bodies: [[String: Any]] { lock.withLock { rows.map(\.1) } }
}
