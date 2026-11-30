import Foundation

/// One short link, as `lapis/lib/short-links.lua` `present()` sends it: `/s/<code>` on the dashboard goes to `target`.
struct ShortLink: Identifiable, Hashable, Sendable {
    let record: Record
    var id: String { record.string("uuid") ?? record.id }
    var code: String { record.string("code") ?? "" }
    /// "/s/<code>": the dashboard's address goes in front (`url(dashboard:)`).
    var shortPath: String { record.string("short_path") ?? "/s/\(code)" }
    /// A dashboard path ("/f/abc?utm_source=x", "/dashboard/invoices/<uuid>") or an https link on the workspace's form domain.
    var target: String { record.string("target") ?? "" }
    var title: String? { record.string("title") }
    var clicks: Int { record.int("click_count") ?? 0 }
    var lastClickedAt: Date? { record.date("last_clicked_at") }
    var createdBy: String? { record.string("created_by_uuid") }

    init(_ record: Record) { self.record = record }

    /// The whole short link (web `shortUrl`): the dashboard's address and `/s/<code>`. Just the path when the app doesn't
    /// know the dashboard's address (an API not named `…opsapi…`, `DashboardURL`).
    func url(dashboard: URL?) -> String {
        guard let dashboard else { return shortPath }
        var origin = dashboard.absoluteString
        while origin.hasSuffix("/") { origin.removeLast() }
        return origin + shortPath
    }

    /// The short link without "https://", as the web shows it.
    func shownURL(dashboard: URL?) -> String { ShortLink.withoutScheme(url(dashboard: dashboard)) }

    /// Where it goes, as the web shows it: a dashboard path on the dashboard's host, a full link without "https://".
    func shownTarget(dashboard: URL?) -> String {
        if target.hasPrefix("/"), let host = dashboard?.host { return host + (dashboard?.port.map { ":\($0)" } ?? "") + target }
        return ShortLink.withoutScheme(target)
    }

    static func withoutScheme(_ text: String) -> String {
        text.replacingOccurrences(of: "^https?://", with: "", options: .regularExpression)
    }
}

/// A page of short links and whose they are (`meta.scope`).
struct ShortLinksPage: Equatable, Sendable {
    var links: [ShortLink]
    var total: Int
    /// "all": everyone's links in the workspace (short_links.read); otherwise only the links the person made.
    var everyone: Bool

    init(_ json: JSONValue) {
        links = WorkspaceAPI.records(json).map(ShortLink.init)
        total = json["meta"]?["total"]?.stringValue.flatMap { Int($0) } ?? links.count
        everyone = json["meta"]?["scope"]?.stringValue != "mine"
    }
}

/// The short links calls (`lapis/routes/short-links.lua`).
struct ShortLinksAPI: Sendable {
    let api: WorkspaceAPI

    init(_ services: Services) { api = services.workspace() }
    init(api: WorkspaceAPI) { self.api = api }

    /// Newest first. ponytail: the first 200, as the web's page; a workspace with more would page.
    func list(search: String = "") async throws -> ShortLinksPage {
        ShortLinksPage(try await api.get("/api/v2/short-links", query: ["per_page": "200", "q": search.trimmedOrNil]))
    }

    /// Makes the link, or gives back the one the person already has for the same target.
    func create(target: String, code: String? = nil, title: String? = nil) async throws -> ShortLink {
        let json = try await api.send(.post, "/api/v2/short-links", body: Self.body(target: target, code: code, title: title))
        guard let record = WorkspaceAPI.record(json) else { throw ResourceService.problem(502, "The short link wasn't made. Try again.") }
        return ShortLink(record)
    }

    func delete(_ uuid: String) async throws { try await api.send(.delete, "/api/v2/short-links/\(uuid)") }

    /// `{ target, code?, title? }`: a blank code leaves it to the server to make one up.
    static func body(target: String, code: String?, title: String?) -> JSONValue {
        .fields(["target": .string(target.trimmingCharacters(in: .whitespacesAndNewlines)), "code": .text(code),
                 "title": .text(title.map { String($0.prefix(200)) })])
    }
}

/// Who may do what, as the server checks it: every member makes links and deletes their own; deleting other people's
/// needs short_links.delete (`Links.may_delete`). Seeing everyone's comes from the server (`meta.scope`).
enum ShortLinkAccess {
    static func canDelete(_ link: ShortLink, me: String?, _ p: PermissionSet) -> Bool {
        if let me, link.createdBy == me { return true }
        return p.can(.delete, moduleName: "short_links")
    }

    /// The server has short links (its menu has the item; every member sees it).
    static func available(_ p: PermissionSet) -> Bool { p.menuKeys.contains("short_links") }
}
