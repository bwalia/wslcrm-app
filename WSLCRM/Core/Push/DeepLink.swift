import Foundation
import Observation

/// Where a push tap or a `wslcrm://` link should take someone.
///
/// Property Deals pushes carry `{ namespace_id, route: task|approval|deal|digest, uuid, plugin }`
/// (opsapi `docs/property-deals/API.md` §3). The same targets open from
/// `wslcrm://pd/<route>/<uuid>?namespace_id=<uuid>`, which is also how UI tests drive it.
/// Lead alerts (new lead, a reply, back again, and the stage engine's "Suggested: move …" / "The AI moved …":
/// opsapi lib/crm/lead-notify.lua, lib/leads/stage-engine.lua) carry `route: lead`, new
/// shop orders `route: order`, accepted quotes `route: quote` and recorded payments `route: invoice`;
/// they also open from `wslcrm://lead/<uuid>`, `wslcrm://order/<uuid>` (and quote, invoice).
/// Workforce alerts (cover offers, swaps, leave, no-shows: opsapi WorkforceQueries notify_staff) carry
/// `route: workforce` and no uuid: they open the Workforce screen, where the item is waiting.
/// Smart Inbox alerts (opsapi lib/inbox/actions.lua) carry `route: inbox`, `event: new_enquiry` and the
/// conversation's uuid, and open from `wslcrm://inbox/<uuid>`. "An inbox stopped connecting"
/// (lib/crm/lead-replies.lua) also says `route: inbox`, but `event: inbox_stopped` and the mailbox's uuid.
/// The morning briefing (lib/inbox/briefing.lua) carries `route: briefing` and the briefing's uuid, and opens from
/// `wslcrm://briefing/<uuid>`.
struct AppDeepLink: Equatable, Sendable, Identifiable {
    enum Target: Equatable, Sendable {
        case task(String)
        case approval(String)
        case deal(String)
        /// The daily digest: open Today.
        case today
        // Property PA
        /// A priority card is due (e.g. a promised follow-up): open the PA.
        case paCard(String)
        /// The morning brief: open the PA.
        case paBrief
        /// A decision is needed, or a reply came back.
        case handoff(String)
        /// A voice note has been worked through: open the confirm screen.
        case paCapture(String)
        /// A new chat message (`type: chat_message`, `channel_uuid`): open that conversation.
        case chat(String)
        /// A lead: new, replied, back again, a step due.
        case lead(String)
        /// A customer (a to-do given to someone on them: `record_note.todo`).
        case customer(String)
        /// A shop order that just came in.
        case order(String)
        /// A shop quote the customer accepted.
        case quote(String)
        /// An invoice someone recorded a payment on.
        case invoice(String)
        /// Workforce: a shift offered to you, a swap, leave, a no-show. Opens the Workforce screen.
        case workforce
        /// Smart Inbox: one conversation (a new enquiry).
        case inbox(String)
        /// A mailbox stopped connecting: Workspace › Email, where its sign-in is fixed.
        case mailStopped
        /// This morning's briefing.
        case briefing(String)

        var isPA: Bool {
            switch self {
            case .paCard, .paBrief, .handoff, .paCapture: true
            default: false
            }
        }
    }

    let id = UUID()
    var namespaceId: String?
    var target: Target

    static func == (a: AppDeepLink, b: AppDeepLink) -> Bool {
        a.namespaceId == b.namespaceId && a.target == b.target
    }

    init(namespaceId: String?, target: Target) {
        self.namespaceId = namespaceId
        self.target = target
    }

    /// From a notification's `userInfo`. Nil for pushes that aren't routable.
    init?(userInfo: [AnyHashable: Any]) {
        // Chat pushes (opsapi routes/chat-messages.lua): `{ type: "chat_message", channel_uuid, message_uuid }`.
        if userInfo["type"] as? String == "chat_message",
           let channel = Self.plainId(userInfo["channel_uuid"] as? String) {
            self.init(namespaceId: userInfo["namespace_id"] as? String, target: .chat(channel))
            return
        }
        let route = userInfo["route"] as? String
        let uuid = userInfo["uuid"] as? String
        guard let target = Self.target(route: route, uuid: uuid, event: userInfo["event"] as? String) else { return nil }
        self.init(namespaceId: userInfo["namespace_id"] as? String, target: target)
    }

    /// From `wslcrm://pd/<route>/<uuid>?namespace_id=<uuid>`, or `wslcrm://chat/<channel uuid>`.
    init?(url: URL) {
        if url.scheme == "wslcrm", url.host == "chat" {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count == 1, let channel = Self.plainId(parts.first) else { return nil }
            let namespace = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "namespace_id" }?.value
            self.init(namespaceId: namespace, target: .chat(channel))
            return
        }
        let records = ["lead", "customer", "order", "quote", "invoice", "inbox", "briefing"]
        guard url.scheme == "wslcrm", let host = url.host, (["pd", "pa"] + records).contains(host) else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        // Exactly the parts expected: `wslcrm://inbox/a%2F..%2Fx` decodes into several, so it opens nothing.
        guard records.contains(host) ? parts.count == 1 : (1...2).contains(parts.count) else { return nil }
        let route = records.contains(host) ? host : parts.first
        let uuid = records.contains(host) ? parts.first : parts.dropFirst().first
        guard let target = Self.target(route: route, uuid: uuid) else { return nil }
        let namespace = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "namespace_id" }?.value
        self.init(namespaceId: namespace, target: target)
    }

    /// A route and uuid (a push's `userInfo`, an in-app alert's `data`) → what to open. `event` tells the two
    /// kinds of Inbox alert apart.
    static func target(route: String?, uuid: String?, event: String? = nil) -> Target? {
        let uuid = plainId(uuid)
        if route == "inbox", event == "inbox_stopped" { return .mailStopped }
        switch (route, uuid) {
        case ("task", let id?): return .task(id)
        case ("approval", let id?): return .approval(id)
        case ("deal", let id?): return .deal(id)
        case ("digest", _), ("today", _): return .today
        case ("pa_card", let id?): return .paCard(id)
        case ("pa_brief", _): return .paBrief
        case ("handoff", let id?): return .handoff(id)
        case ("pa_capture_ready", let id?): return .paCapture(id)
        case ("lead", let id?): return .lead(id)
        case ("customer", let id?): return .customer(id)
        case ("order", let id?): return .order(id)
        case ("quote", let id?): return .quote(id)
        case ("invoice", let id?): return .invoice(id)
        case ("workforce", _): return .workforce
        case ("inbox", let id?): return .inbox(id)
        case ("briefing", let id?): return .briefing(id)
        default: return nil
        }
    }
}

extension AppDeepLink {
    /// Ids from a push or a link end up in API paths, so only plain ids are taken: ASCII letters, digits, `-` and
    /// `_`, at most 64 characters (every uuid fits). `wslcrm://inbox/a%2F..` must not reach another endpoint.
    static func plainId(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty, raw.count <= 64,
              raw.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else { return nil }
        return raw
    }
}

/// What to do with a link given who is signed in where.
enum DeepLinkResolution: Equatable {
    /// Open it in the current workspace.
    case open
    /// Switch to this workspace first; the link opens once it has loaded.
    case switchWorkspace(Workspace)
    /// The link is for a workspace this person isn't a member of.
    case ignore
}

enum DeepLinkResolver {
    static func resolve(_ link: AppDeepLink, currentWorkspaceId: String?, workspaces: [Workspace]) -> DeepLinkResolution {
        guard let namespace = link.namespaceId, namespace != currentWorkspaceId else { return .open }
        guard let workspace = workspaces.first(where: { $0.uuid == namespace }) else { return .ignore }
        return .switchWorkspace(workspace)
    }
}

/// Holds the link that's waiting to be opened. A link that arrives while signed out, locked or
/// mid-switch stays here until the tab view is ready for it.
@MainActor
@Observable
final class DeepLinkRouter {
    private(set) var pending: AppDeepLink?

    func open(_ link: AppDeepLink) {
        pending = link
    }

    func open(_ url: URL) {
        if let link = AppDeepLink(url: url) { pending = link }
    }

    func clear() {
        pending = nil
    }
}
