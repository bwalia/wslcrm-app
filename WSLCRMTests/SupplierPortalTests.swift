import XCTest
@testable import WSLCRM

/// The supplier portal: real responses decode, each action sends what the server expects, a supplier's login gets
/// the portal (and only the portal), and an agreement never loses a word on its way to the screen.
final class SupplierPortalTests: XCTestCase {
    private func envelope<T: Decodable & Sendable>(_ type: T.Type, _ fixture: String) throws -> T {
        try Fixture.decode(Envelope.Standard<T>.self, from: "supplier_\(fixture)").data
    }

    // MARK: Decoding

    func testTheListAndWhoami() throws {
        let me = try envelope(SupplierIdentity.self, "whoami")
        XCTAssertTrue(me.hasLeads)
        XCTAssertNotNil(me.company)
        let list = try envelope(SupplierLeadList.self, "leads")
        XCTAssertEqual(list.counts[.available], 4)
        XCTAssertEqual(list.items.count, 4)
        XCTAssertEqual(list.items.map(\.state), [.available, .beingClaimed, .available, .available])
        XCTAssertTrue(list.items.allSatisfy { $0.customer == nil }, "no customer details before the lead is theirs")
        XCTAssertNotNil(list.items[0].offeredAt)
    }

    func testALeadAtEachStage() throws {
        let new = try envelope(SupplierLead.self, "lead_available")
        XCTAssertEqual(new.can.claim, true)
        XCTAssertNil(new.customer)

        // The answer to claiming has no `kind`.
        let claimed = try envelope(SupplierSignLink.self, "lead_claimed")
        XCTAssertEqual(claimed.token, "test-token")
        XCTAssertEqual(claimed.lead.state, .signAgreement)
        XCTAssertEqual(claimed.lead.agreementStatus(buyer: "Acme")?.title, "Waiting for your signature")

        let yours = try envelope(SupplierLead.self, "lead_yours")
        XCTAssertEqual(yours.state, .yours)
        XCTAssertEqual(yours.customer?.headline, "Taylor Brooks at Example Design Studio Ltd")
        XCTAssertEqual(yours.can.report, true)
        XCTAssertEqual(yours.chats?.first?.messages.count, 5)
        XCTAssertNotNil(yours.chats?.first?.messages.first?.at)

        XCTAssertEqual(try envelope(SupplierLead.self, "lead_emailed").conversation?.first?.isOurs, true)

        let won = try envelope(SupplierLead.self, "lead_won")
        XCTAssertEqual(won.wonValue, 61500)
        let notice = try XCTUnwrap(won.notice(buyer: "Acme")).text
        XCTAssertTrue(notice.contains("SO-2041"), notice)
    }

    func testAnUnknownStateStillShowsItsLabel() throws {
        let json = #"{"id":"1","kind":"gift","reference":"L-1","title":"T","state":"on_ice","state_label":"On ice","can":{}}"#
        let lead = try JSONDecoder.opsAPI().decode(SupplierLead.self, from: Data(json.utf8))
        XCTAssertEqual(lead.state, .other)
        XCTAssertEqual(lead.stateLabel, "On ice")
        XCTAssertNil(lead.can.claim)
    }

    func testTheTokenComesOnlyFromASigningAddress() {
        XCTAssertEqual(SupplierSignLink.token(in: "https://x.test/sign/abc_D-9?lang=en"), "abc_D-9")
        XCTAssertNil(SupplierSignLink.token(in: "https://x.test/other/abc"))
        XCTAssertNil(SupplierSignLink.token(in: "https://x.test/sign/"))
        XCTAssertNil(SupplierSignLink.token(in: "https://x.test/sign/a%2Fb"))
        XCTAssertNil(SupplierSignLink.token(in: nil))
    }

    func testAmounts() {
        let uk = Locale(identifier: "en_GB"), de = Locale(identifier: "de_DE")
        XCTAssertEqual(SupplierOutcomeBody.amount("£61,500.50", locale: uk), "61500.50")
        XCTAssertEqual(SupplierOutcomeBody.amount("61.500,50", locale: de), "61500.50")
        XCTAssertEqual(SupplierOutcomeBody.amount("61500.50", locale: de), "61500.50")
        XCTAssertEqual(SupplierOutcomeBody.amount("61.500", locale: de), "61500")
        XCTAssertEqual(SupplierOutcomeBody.amount("61500", locale: de), "61500")
        XCTAssertNil(SupplierOutcomeBody.amount("61.500", locale: uk), "unclear, so asked again")
        for bad in ["", "0", "-5", "abc", "1.2.3", "10.999"] { XCTAssertNil(SupplierOutcomeBody.amount(bad, locale: uk), bad) }
    }

    // MARK: The agreement

    func testTheWholeAgreementIsShown() throws {
        let signing = try envelope(AgreementSigning.self, "sign_view")
        XCTAssertEqual(signing.canSign, true)
        XCTAssertEqual(signing.signsFor, "Sample Supplier Ltd")
        let words = { (text: String) in text.components(separatedBy: .whitespacesAndNewlines).joined() }
        let source = RichHTMLParser.tokenize(signing.contract.bodyHtml).compactMap { token -> String? in
            if case .text(let text) = token { return text }
            return nil
        }.joined()
        let blocks = AgreementText.blocks(signing.contract.bodyHtml)
        XCTAssertEqual(words(blocks.map(\.plain).joined()), words(source))
        XCTAssertEqual(blocks.first?.kind, .heading(1))
        XCTAssertEqual(blocks.first?.centred, true)
        XCTAssertEqual(blocks.filter { $0.marker != nil }.prefix(2).map(\.marker), ["1.", "2."])

        let done = try envelope(AgreementSigning.self, "sign_done")
        XCTAssertTrue(done.isSignedByMe)
        XCTAssertEqual(done.parties.compactMap(\.signedAt).count, 2)
    }

    func testNestedListsTablesAndUnknownTagsKeepTheirWords() {
        let blocks = AgreementText.blocks("<ol><li><p>One</p><ul><li>a</li></ul></li><li>Two</li></ol>"
            + "<table><tr><th>Fee</th><td>10%</td></tr></table><mystery>Kept</mystery><p>x<br>y &amp; z</p>tail")
        XCTAssertEqual(blocks.map { ($0.marker.map { "\($0) " } ?? "") + $0.plain },
                       ["1. One", "• a", "2. Two", "Fee  |  10%", "Kept", "x\ny & z", "tail"])
    }

    // MARK: Requests

    func testEachActionSendsWhatTheServerExpects() async throws {
        let lead = String(decoding: try Fixture.data("supplier_lead_yours"), as: UTF8.self)
        let claimed = String(decoding: try Fixture.data("supplier_lead_claimed"), as: UTF8.self)
        let signed = String(decoding: try Fixture.data("supplier_sign_done"), as: UTF8.self)
        let seen = Seen()
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session { request in
            let path = request.url!.path
            seen.add("\(request.httpMethod!) \(path)", request.jsonBody,
                     authorised: request.value(forHTTPHeaderField: "Authorization") != nil)
            if path.hasSuffix("/claim") { return .json(200, claimed) }
            return .json(200, path.contains("/contracts/") ? signed : lead)
        }, tokenStore: InMemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")), retryPolicy: .none)
        await client.setNamespace("ns-1")
        let api = SupplierPortalAPI(client: client)
        _ = try await api.claim("L1", SupplierClaimBody(signerTitle: "Director", companyDetails: nil))
        _ = try await api.signAgreement("tok", AgreementSignBody(typedName: "Alex Morgan", title: nil))
        _ = try await api.emailCustomer("L1", subject: "Hi", message: "When can we call?")
        _ = try await api.report("L1", SupplierOutcomeBody(outcome: "won", dealValue: "61500", reference: "SO-1", notes: nil))
        _ = try await api.decline("L1", reason: nil)

        let base = "POST /api/v2/supplier-portal/leads/L1"
        XCTAssertEqual(seen.names, ["\(base)/claim", "POST /api/v2/public/contracts/sign/tok", "\(base)/email-customer",
                                    "\(base)/outcome", "\(base)/decline"])
        XCTAssertEqual(seen.bodies[0]["signer_title"] as? String, "Director")
        XCTAssertEqual(seen.bodies[1]["typed_name"] as? String, "Alex Morgan")
        XCTAssertEqual(seen.bodies[1]["consent"] as? Bool, true)
        XCTAssertEqual(seen.bodies[2]["subject"] as? String, "Hi")
        XCTAssertEqual(seen.bodies[3]["deal_value"] as? String, "61500")
        XCTAssertEqual(seen.bodies[3]["outcome"] as? String, "won")
        XCTAssertEqual(seen.authorised, [true, false, true, true, true], "the signing link is its own credential")
    }

    func testTheSigningLinkIsNotLogged() {
        XCTAssertEqual(NetworkLogger.redactedURL("https://api.test/api/v2/public/contracts/sign/s3cret/pdf"),
                       "https://api.test/api/v2/public/contracts/sign/‹redacted›/pdf")
        XCTAssertTrue(NetworkLogger.sensitiveKeys.contains("signing_url"))
    }

    // MARK: Signing in

    private static let refused = #"{"error":"Supplier accounts can only use the supplier portal","code":"SUPPLIER_PORTAL_ONLY"}"#

    @MainActor
    private func session(cache: ResponseCache, _ menu: @escaping @Sendable () throws -> StubURLProtocol.Response,
                         seen: Seen = Seen()) async throws -> SessionStore {
        let me = String(decoding: try Fixture.data("supplier_me"), as: UTF8.self)
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session { request in
            let path = request.url!.path
            seen.add(path, [:], authorised: true)
            if path == "/auth/me" { return .json(200, me) }
            if path == "/api/v2/user/menu" { return try menu() }
            return .json(403, Self.refused)
        }, tokenStore: InMemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")), retryPolicy: .none)
        let store = SessionStore(auth: AuthAPI(client: client), client: client, cache: cache, environmentName: "Test",
                                 defaults: UserDefaults(suiteName: "supplier-\(UUID().uuidString)")!)
        await store.restore()
        return store
    }

    private func makeCache() -> ResponseCache {
        ResponseCache(directory: FileManager.default.temporaryDirectory.appendingPathComponent("supplier-\(UUID().uuidString)"))
    }

    @MainActor
    func testASupplierLoginOpensThePortalAlsoWithoutASignal() async throws {
        let cache = makeCache()
        let seen = Seen()
        let online = try await session(cache: cache, { .json(403, Self.refused) }, seen: seen)
        XCTAssertEqual(online.phase, .signedIn)
        XCTAssertTrue(online.isSupplier)
        XCTAssertNil(online.permissionsError)
        XCTAssertFalse(seen.names.contains { $0.contains("property-deals") || $0.contains("dev-pods") },
                       "nothing the server would refuse is asked for: \(seen.names)")

        let offline = try await session(cache: cache, { throw URLError(.notConnectedToInternet) })
        XCTAssertTrue(offline.isSupplier)
    }

    @MainActor
    func testStaffAreNotTakenForSuppliers() async throws {
        let cache = makeCache()
        let supplier = try await session(cache: cache, { .json(403, Self.refused) })
        XCTAssertTrue(supplier.isSupplier)
        // The same workspace, now with a menu: a member of staff.
        let menu = #"{"menu":[],"permissions":{"crm_leads":["read"]},"is_admin":false}"#
        let staff = try await session(cache: cache, { .json(200, menu) })
        XCTAssertFalse(staff.isSupplier)
        let offline = try await session(cache: cache, { throw URLError(.notConnectedToInternet) })
        XCTAssertFalse(offline.isSupplier, "a menu clears the remembered supplier login")
        let other = try await session(cache: makeCache(), { .json(403, #"{"error":"No","code":"FORBIDDEN"}"#) })
        XCTAssertFalse(other.isSupplier, "another refusal isn't a supplier login")
    }
}

/// What the stub server was asked.
private final class Seen: @unchecked Sendable {
    private let lock = NSLock()
    private var rows: [(String, [String: Any], Bool)] = []
    func add(_ name: String, _ body: [String: Any]?, authorised: Bool) { lock.withLock { rows.append((name, body ?? [:], authorised)) } }
    var names: [String] { lock.withLock { rows.map(\.0) } }
    var bodies: [[String: Any]] { lock.withLock { rows.map(\.1) } }
    var authorised: [Bool] { lock.withLock { rows.map(\.2) } }
}
