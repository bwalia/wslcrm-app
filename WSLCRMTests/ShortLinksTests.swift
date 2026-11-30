import XCTest
@testable import WSLCRM

/// Short links (opsapi #1068, #1072): `lapis/routes/short-links.lua` and `lib/short-links.lua` `present()`. The JSON
/// below is what those send (sdk.ok / sdk.created envelopes; a NULL column comes back as null or not at all).
final class ShortLinksTests: XCTestCase {
    static let listJSON = """
    {"success":true,"data":[
      {"uuid":"7d0c5a8e-1111-4b7e-9a51-2f6a1c3e9b01","code":"kr9-6mkp","short_path":"/s/kr9-6mkp",
       "target":"/dashboard/invoices/4b1bc959-d638-46cb-bcf6-8698371ef2ef","title":"Invoice INV-0004","click_count":3,
       "last_clicked_at":"2026-11-30 09:12:44.51","created_by_uuid":"user-me","created_at":"2026-11-29 18:04:11.534822"},
      {"uuid":"7d0c5a8e-2222-4b7e-9a51-2f6a1c3e9b02","code":"spring-sale","short_path":"/s/spring-sale",
       "target":"https://forms.acme.co.uk/f/abc?utm_campaign=spring","title":null,"click_count":0,"last_clicked_at":null,
       "created_by_uuid":"user-other","created_at":"2026-11-28 08:00:00"}
    ],"meta":{"total":2,"page":1,"per_page":200,"scope":"all"}}
    """

    private func page(_ json: String) throws -> ShortLinksPage {
        ShortLinksPage(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    func testTheListParses() throws {
        let page = try page(Self.listJSON)
        XCTAssertEqual(page.total, 2)
        XCTAssertTrue(page.everyone)
        let mine = page.links[0]
        XCTAssertEqual(mine.id, "7d0c5a8e-1111-4b7e-9a51-2f6a1c3e9b01")
        XCTAssertEqual(mine.code, "kr9-6mkp")
        XCTAssertEqual(mine.shortPath, "/s/kr9-6mkp")
        XCTAssertEqual(mine.title, "Invoice INV-0004")
        XCTAssertEqual(mine.clicks, 3)
        XCTAssertNotNil(mine.lastClickedAt)
        XCTAssertEqual(mine.createdBy, "user-me")
        let theirs = page.links[1]
        XCTAssertNil(theirs.title)
        XCTAssertNil(theirs.lastClickedAt)
        XCTAssertEqual(ShortLinksView.opened(theirs), "Opened 0 times · last opened never")
        XCTAssertTrue(ShortLinksView.opened(mine).hasPrefix("Opened 3 times · last opened "))
        XCTAssertEqual(ShortLinksView.count(page), "2 links")

        // A member without short_links.read sees only theirs; lua-cjson's empty array.
        let only = try self.page(#"{"success":true,"data":[],"meta":{"total":0,"page":1,"per_page":200,"scope":"mine"}}"#)
        XCTAssertFalse(only.everyone)
        XCTAssertTrue(only.links.isEmpty)
        XCTAssertEqual(ShortLinksView.count(only), "0 of your links")
        XCTAssertTrue(try self.page(#"{"success":true,"data":{},"meta":{"total":0,"scope":"mine"}}"#).links.isEmpty)
    }

    func testTheShortLinkIsOnTheDashboardsAddress() throws {
        let links = try page(Self.listJSON).links
        let dashboard = DashboardURL.forAPI(URL(string: "https://int-opsapi.workstation.co.uk")!)
        XCTAssertEqual(links[0].url(dashboard: dashboard), "https://int-opsapi-ui.workstation.co.uk/s/kr9-6mkp")
        XCTAssertEqual(links[0].shownURL(dashboard: dashboard), "int-opsapi-ui.workstation.co.uk/s/kr9-6mkp")
        XCTAssertEqual(links[0].shownTarget(dashboard: dashboard),
                       "int-opsapi-ui.workstation.co.uk/dashboard/invoices/4b1bc959-d638-46cb-bcf6-8698371ef2ef")
        XCTAssertEqual(links[1].shownTarget(dashboard: dashboard), "forms.acme.co.uk/f/abc?utm_campaign=spring")
        // A stack on this machine; and an API the app can't place: the path alone.
        XCTAssertEqual(links[0].url(dashboard: URL(string: "http://127.0.0.1:8039/")), "http://127.0.0.1:8039/s/kr9-6mkp")
        XCTAssertEqual(links[0].shownTarget(dashboard: URL(string: "http://127.0.0.1:8039")),
                       "127.0.0.1:8039/dashboard/invoices/4b1bc959-d638-46cb-bcf6-8698371ef2ef")
        XCTAssertEqual(links[0].url(dashboard: nil), "/s/kr9-6mkp")
    }

    func testDeletingFollowsTheServersRule() throws {
        let links = try page(Self.listJSON).links
        let member = PermissionSet(isAdmin: false, isOwner: false, grants: [:], menuKeys: ["short_links"])
        let manager = PermissionSet(isAdmin: false, isOwner: false, grants: ["short_links": ["read", "delete"]], menuKeys: [])
        // An owner whose role has no short_links grant still can't delete other people's (ownership isn't a bypass).
        let owner = PermissionSet(isAdmin: false, isOwner: true, grants: ["crm": ["read"]], menuKeys: [])
        XCTAssertTrue(ShortLinkAccess.canDelete(links[0], me: "user-me", member), "your own")
        XCTAssertFalse(ShortLinkAccess.canDelete(links[1], me: "user-me", member), "someone else's")
        XCTAssertTrue(ShortLinkAccess.canDelete(links[1], me: "user-me", manager))
        XCTAssertFalse(ShortLinkAccess.canDelete(links[1], me: "user-me", owner))
        XCTAssertFalse(ShortLinkAccess.canDelete(links[0], me: nil, member))
        XCTAssertTrue(ShortLinkAccess.available(member))
        XCTAssertFalse(ShortLinkAccess.available(manager), "an older server has no Short links menu item")
    }

    func testTheCallsSendWhatTheServerReads() async throws {
        let seen = Requests()
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session { request in
            seen.add(request)
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("GET", "/api/v2/short-links"): return .json(200, Self.listJSON)
            case ("POST", "/api/v2/short-links"):
                return .json(201, #"{"success":true,"data":{"uuid":"u-new","code":"abc-defg","short_path":"/s/abc-defg","#
                                  + #""target":"/dashboard/customers/c1","title":"Customer","click_count":0,"created_by_uuid":"user-me"}}"#)
            case ("DELETE", _): return .json(200, #"{"success":true}"#)
            default: return .json(404, #"{"success":false,"error":"Not found"}"#)
            }
        }, tokenStore: InMemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")), sleep: { _ in })
        await client.setNamespace("ns")
        let api = ShortLinksAPI(api: WorkspaceAPI(client: client))

        let page = try await api.list(search: " spring ")
        XCTAssertEqual(page.links.count, 2)
        let list = try XCTUnwrap(seen.all.first?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        XCTAssertEqual(list.queryItems?.first { $0.name == "per_page" }?.value, "200")
        XCTAssertEqual(list.queryItems?.first { $0.name == "q" }?.value, "spring")

        let made = try await api.create(target: " /dashboard/customers/c1 ", code: "  ", title: "Customer")
        XCTAssertEqual(made.code, "abc-defg")
        let body = try XCTUnwrap(seen.all.last?.jsonBody)
        XCTAssertEqual(body["target"] as? String, "/dashboard/customers/c1")
        XCTAssertNil(body["code"], "a blank code is left to the server to make up")
        XCTAssertEqual(body["title"] as? String, "Customer")

        try await api.delete("u-new")
        XCTAssertEqual(seen.all.last?.httpMethod, "DELETE")
        XCTAssertEqual(seen.all.last?.url?.path, "/api/v2/short-links/u-new")
    }

    func testTheServersPlainRefusalsReachThePerson() {
        let refused = APIError.from(status: 422, data: Data(#"{"success":false,"error":"That link carries a private key or token, so it can't be shortened"}"#.utf8),
                                    headers: [:])
        XCTAssertEqual(refused.localizedDescription, "That link carries a private key or token, so it can't be shortened")
        let taken = APIError.from(status: 409, data: Data(#"{"success":false,"error":"That short code is taken. Try another."}"#.utf8),
                                  headers: [:])
        XCTAssertEqual(taken.localizedDescription, "That short code is taken. Try another.")
    }

    @MainActor
    func testTheMenuItemOpensTheNativeScreen() {
        XCTAssertEqual(NativeModules.destination(forKey: "short_links"), .native(NativeScreenRoute("shortlinks.home")))
        XCTAssertNotNil(ModuleCatalog.screen("shortlinks.home"))
        XCTAssertEqual(MenuIcon.systemName(for: "Link"), "link")
    }
}

/// The requests a stubbed client sent, in order.
final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    func add(_ request: URLRequest) { lock.withLock { requests.append(request) } }
    var all: [URLRequest] { lock.withLock { requests } }
}
