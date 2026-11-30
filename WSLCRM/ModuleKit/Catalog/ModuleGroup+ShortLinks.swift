import SwiftUI

/// Short links (`lapis/routes/short-links.lua`): a hand-built screen (`Features/ShortLinks/`). "Copy short link" on a
/// record's page is `View.shortLinkAction(_:title:)`.
extension ModuleGroup {
    static let shortLinks = ModuleGroup(
        id: "short_links",
        screens: ["short_links": "shortlinks.home"],
        screen: { id in id == "shortlinks.home" ? AnyView(ShortLinksView()) : nil })
}
