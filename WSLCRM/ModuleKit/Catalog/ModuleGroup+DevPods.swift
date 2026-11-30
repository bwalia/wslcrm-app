import SwiftUI

/// Dev Pods (`lapis/routes/devpods.lua`): projects, my sessions and time drafts, one hand-built screen with three parts
/// (`Features/DevPods/`). Each menu item opens its own part.
extension ModuleGroup {
    static let devPods = ModuleGroup(
        id: "devpods",
        screens: ["devpods": "devpods.projects", "devpods_sessions": "devpods.sessions", "devpods_time": "devpods.time"],
        screen: { id in
            switch id {
            case "devpods.projects": AnyView(DevPodsView(tab: .projects))
            case "devpods.sessions": AnyView(DevPodsView(tab: .sessions))
            case "devpods.time": AnyView(DevPodsView(tab: .time))
            default: nil
            }
        })
}
