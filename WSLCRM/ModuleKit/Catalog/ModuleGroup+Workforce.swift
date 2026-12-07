import SwiftUI

/// Workforce (`lapis/routes/workforce.lua`): rotas, shifts, punching in and out on site, cover, swaps and holiday.
/// One hand-built screen (`Features/Workforce/`) with tabs by role: punching is a phone action with a location fix,
/// and the inbox is a set of decisions, which a described list can't express.
extension ModuleGroup {
    static let workforce = ModuleGroup(
        id: "workforce",
        screens: [WorkforceAPI.menuKey: WorkforceAPI.screen],
        screen: { id in
            switch id {
            case WorkforceAPI.screen: AnyView(WorkforceHomeView())
            default: nil
            }
        })
}
