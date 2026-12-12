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
            // Phase 3: the morning briefing (a push opens one) and every next step.
            if let briefing = SmartInboxDayAPI.briefing(inScreen: id) { return AnyView(SmartInboxBriefingView(uuid: briefing)) }
            if id == SmartInboxDayAPI.stepsScreen { return AnyView(SmartInboxStepsView()) }
            if id == SmartInboxAPI.measuresScreen { return AnyView(SmartInboxMeasuresView()) }
            return nil
        })
}
