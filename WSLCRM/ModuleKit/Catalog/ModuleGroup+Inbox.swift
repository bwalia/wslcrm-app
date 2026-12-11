import SwiftUI

/// Smart Inbox (`lapis/routes/inbox.lua`, docs/SMART_INBOX.md): every business email as a conversation, sorted by
/// the AI into enquiries, customers, suppliers and bills. Hand-built (`Features/Inbox/`): the folders, the "how it
/// was sorted" card and the one-tap corrections are decisions, which a described list can't express.
extension ModuleGroup {
    static let inbox = ModuleGroup(
        id: "inbox",
        screens: [SmartInboxAPI.menuKey: SmartInboxAPI.screen],
        screen: { id in
            if id == SmartInboxAPI.screen { return AnyView(SmartInboxHomeView()) }
            if let uuid = SmartInboxAPI.thread(inScreen: id) { return AnyView(SmartInboxThreadView(uuid: uuid)) }
            return nil
        })
}
