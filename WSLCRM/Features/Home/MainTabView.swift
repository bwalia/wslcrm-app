import SwiftUI

/// The signed-in app: the same kinds of tab, always in the same places.
///
/// - **Home** — the dashboard: greeting, your work, today's numbers, quick actions, your apps.
/// - **Shortcuts** — what the person pinned (Settings › Tab bar, or press and hold an app), or, until they pin
///   any, their busiest work areas: one each side of the AI, or up to three for someone without it.
/// - **AI** — the large button in the middle (`AssistantTab`): the assistant, opened on the area in front.
/// - **Apps** — everything else in the workspace, every entry a native screen.
///
/// The profile, workspace switch, sync queue, settings and sign out live behind the avatar on
/// Home, as in Apple's own apps.
struct MainTabView: View {
    @Environment(SessionStore.self) private var session
    @Environment(SyncCenter.self) private var sync
    @Environment(ConnectivityMonitor.self) private var connectivity
    @Environment(DeepLinkRouter.self) private var router
    @State private var selection: AppTab = .home
    @State private var showingPendingChanges = false
    @State private var homePath = NavigationPath()
    @State private var hubPaths: [NavigationPolicy.Home: NavigationPath] = [:]
    @State private var appPaths: [String: NavigationPath] = [:]
    @State private var appsPath = NavigationPath()
    @State private var commandFocus = 0
    @State private var showingSearch = false
    @State private var bottomBar = BottomBarState()
    /// Why a link to a record didn't open (the role doesn't include it), shown instead of leaving the person on Home.
    @State private var blockedLink: String?

    var body: some View {
        let policy = NavigationPolicy(session: session)
        let slots = TabBarLayout.slots(policy: policy, catalog: AppCatalog(menu: session.menu),
                                       pins: HomePreferences.shared.pins)
        Group {
            if MacSupport.isMac {
                macWindow(policy: policy, slots: slots)
            } else {
                tabBar(policy: policy, slots: slots)
            }
        }
        .sheet(isPresented: $showingPendingChanges) {
            NavigationStack { PendingChangesView() }.wsSettingsSheetSize()
        }
        .alert("You can't open this", isPresented: Binding(get: { blockedLink != nil }, set: { if !$0 { blockedLink = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(blockedLink ?? "")
        }
        .onAppear {
            activatePreferences()
            openLandingPage()
            openPendingLink()
            openPendingNotification()
        }
        .onChange(of: session.workspace?.uuid) { activatePreferences() }
        .onChange(of: router.pending) { openPendingLink() }
        // ⌘J, from anywhere: Home's command box. ⌘K: search everything.
        .onReceive(NotificationCenter.default.publisher(for: .wsAskAI)) { _ in focusCommandBox() }
        .onReceive(NotificationCenter.default.publisher(for: .wsOpenSearch)) { _ in showingSearch.toggle() }
        .commandPalette(isPresented: $showingSearch) { openFromSearch($0, slots: slots) }
        .background {
            #if !targetEnvironment(macCatalyst)
            // An iPad with a keyboard (the Mac has them in its menu bar: Edit › Search… and Ask AI…).
            Button("Search") { showingSearch.toggle() }
                .keyboardShortcut("k", modifiers: .command)
                .hidden()
            Button("Ask AI", action: focusCommandBox)
                .keyboardShortcut("j", modifiers: .command)
                .hidden()
            #endif
        }
        // A shortcut that was unpinned while open: back to Home rather than an empty selection.
        .onChange(of: slots.map(\.tab)) { _, tabs in
            if MacSupport.isMac { return } // the sidebar lists every area, pinned or not
            if case .home = selection { return }
            if case .apps = selection { return }
            if !tabs.contains(selection) { selection = .home }
        }
    }

    /// iPhone and iPad: Home, a shortcut, the AI, a shortcut, Apps (up to three shortcuts for someone without the AI).
    private func tabBar(policy: NavigationPolicy, slots: [TabSlot]) -> some View {
        let showsAssistant = policy.showsAssistantTab
        let beforeAssistant = showsAssistant ? slots.count / 2 : slots.count
        let titles = slots.map(\.title)
        let names = showsAssistant && AssistantTab.isRaised
            ? TabName.beside(titles, screenWidth: UIScreen.main.bounds.width) : titles
        let shown = zip(slots, names).map(NamedSlot.init)
        return TabView(selection: $selection) {
            homeStack(policy: policy, slots: slots)
                .tabItem { Label("Home", systemImage: "house") }
                .tag(AppTab.home)
                // Only for what needs the person: changes the server refused.
                .badge(sync.failedCount)

            // In between: the person's pins, or their busiest work areas.
            shortcuts(shown.prefix(beforeAssistant))

            if showsAssistant {
                Color(.systemBackground)
                    .ignoresSafeArea()
                    .tabItem { AssistantTab.label }
                    .tag(AppTab.assistant)
                shortcuts(shown.dropFirst(beforeAssistant))
            }

            appsStack
                .tabItem { Label("Apps", systemImage: "square.grid.2x2") }
                .tag(AppTab.apps)
        }
        .environment(bottomBar)
        .overlay {
            if showsAssistant, AssistantTab.isRaised {
                AssistantBarButton(isShown: !bottomBar.isHidden) { openAssistant(on: selection) }
            }
        }
        // The AI's own tab, chosen with VoiceOver or on an iPad: stay where they were, and open the assistant there.
        .onChange(of: selection) { previous, chosen in
            guard chosen == .assistant else { return }
            selection = previous
            openAssistant(on: previous)
        }
    }

    /// A shortcut, and its name as the bar shows it (see `TabName`).
    private struct NamedSlot: Identifiable {
        let slot: TabSlot
        let name: String
        var id: String { slot.id }
    }

    private func shortcuts(_ slots: ArraySlice<NamedSlot>) -> some View {
        ForEach(slots) { shown in
            tabContent(shown.slot)
                .tabItem { Label(shown.name, systemImage: shown.slot.systemImage).accessibilityLabel(shown.slot.title) }
                .tag(shown.slot.tab)
        }
    }

    /// The assistant, on top of the area in front and knowing which one it is. Back returns there.
    private func openAssistant(on tab: AppTab) {
        let key: String? = switch tab {
        case .hub(let hub): hub.menuKey
        // The AI chat's own list opens the all-round assistant.
        case .app(let key): key == AppMenu.aiChatKey ? nil : key
        case .home, .apps, .assistant: nil
        }
        let screen = ChatAssistantRoute.screenID(path: Self.assistantPath(forKey: key, menu: session.menu))
        push(NativeScreenRoute(screen), on: tab)
    }

    /// The Mac: a sidebar with every work area and app (see `MacSidebar`), the chosen one beside it. Each keeps
    /// its own navigation, as a tab does.
    private func macWindow(policy: NavigationPolicy, slots: [TabSlot]) -> some View {
        let catalog = AppCatalog(menu: session.menu)
        // What the person pinned, still theirs in this workspace; shown once, at the top.
        let pinned: [MacSidebar.Pinned] = (HomePreferences.shared.pins ?? []).compactMap { pin in
            switch pin {
            case .hub(let hub) where policy.available.contains(hub):
                return .init(pin: pin, title: hub.title, systemImage: hub.systemImage, color: hub.color)
            case .app(let key):
                guard let entry = catalog.entry(forKey: key), NativeModules.destination(forKey: key) != nil else { return nil }
                return .init(pin: pin, title: entry.name, systemImage: entry.systemImage, color: entry.color)
            default:
                return nil
            }
        }
        let pinnedTabs = Set(pinned.map(\.tab))
        let hubs = policy.ordered.filter { !pinnedTabs.contains(.hub($0)) }
        let hubKeys = Set(policy.ordered.compactMap(\.menuKey))
        let groups = catalog.groups.compactMap { group -> AppCatalog.Group? in
            // A work area already in "Your work", or pinned, isn't listed twice.
            let entries = group.entries.filter {
                !hubKeys.contains($0.key) && !pinnedTabs.contains(.app($0.key)) && NativeModules.destination(forKey: $0.key) != nil
            }
            return entries.isEmpty ? nil : AppCatalog.Group(key: group.key, title: group.title, entries: entries)
        }
        // The Go menu (⌘1–⌘9) walks the sidebar in its order.
        let tabs: [(String, AppTab)] = [("Home", .home)] + pinned.map { ($0.title, $0.tab) }
            + hubs.map { ($0.title, .hub($0)) } + groups.flatMap(\.entries).map { ($0.name, .app($0.key)) }
        let areas = tabs.map { title, tab in MacArea(title: title) { showArea(tab) } }
        return NavigationSplitView {
            MacSidebar(selection: Binding(get: { selection }, set: { showArea($0) }),
                       pinned: pinned, hubs: hubs, groups: groups, failedCount: sync.failedCount)
        } detail: {
            Group {
                switch selection {
                case .home: homeStack(policy: policy, slots: slots)
                case .apps, .assistant: appsStack
                case .hub(let hub): tabContent(TabSlot(pin: .hub(hub), title: hub.title, systemImage: hub.systemImage))
                case .app(let key): tabContent(TabSlot(pin: .app(key), title: key, systemImage: "square"))
                }
            }
            .id(selection)
        }
        .focusedSceneValue(\.macAreas, areas)
    }

    private func homeStack(policy: NavigationPolicy, slots: [TabSlot]) -> some View {
        NavigationStack(path: $homePath) {
            HomeView(hubs: policy.ordered, open: { open($0, slots: slots) }, path: $homePath,
                     focusRequest: $commandFocus)
                .withAppDestinations()
                .navigationDestination(for: HubScreenRoute.self) { $0.hub.rootView }
                .navigationDestination(for: ChatLinkTarget.self) { ChatLinkDestinationView(target: $0) }
                .safeAreaInset(edge: .top, spacing: 0) { syncBanner }
        }
    }

    private var appsStack: some View {
        NavigationStack(path: $appsPath) {
            AppsView()
                .askAIButton(path: nil)
                .withAppDestinations()
                .safeAreaInset(edge: .top, spacing: 0) { syncBanner }
        }
    }

    @ViewBuilder
    private func tabContent(_ slot: TabSlot) -> some View {
        switch slot.pin {
        case .hub(let hub):
            NavigationStack(path: hubPath(hub)) {
                hub.rootView
                    .askAIButton(path: Self.assistantPath(forKey: hub.menuKey, menu: session.menu))
                    .withAppDestinations()
                    .safeAreaInset(edge: .top, spacing: 0) { syncBanner }
            }
        case .app(let key):
            NavigationStack(path: appPath(key)) {
                Group {
                    if let destination = NativeModules.destination(forKey: key) { destination.rootView }
                }
                .askAIButton(path: Self.assistantPath(forKey: key, menu: session.menu), isShown: key != AppMenu.aiChatKey)
                .withAppDestinations()
                .safeAreaInset(edge: .top, spacing: 0) { syncBanner }
            }
        }
    }

    /// Opens a work area from Home: its tab when it has one, else on Home's own stack.
    private func open(_ tab: AppTab, slots: [TabSlot]) {
        if MacSupport.isMac || slots.contains(where: { $0.tab == tab }) || tab == .apps || tab == .home {
            selection = tab
        } else if case .hub(let hub) = tab {
            homePath.append(HubScreenRoute(hub: hub))
        }
    }

    /// The Mac sidebar and Go menu: Home is always the Home dashboard, wherever the person went from it, and choosing
    /// the area already shown goes back to its first screen, as a Mac sidebar does.
    private func showArea(_ tab: AppTab) {
        if tab == .home || tab == selection {
            switch tab {
            case .home, .assistant: homePath = NavigationPath()
            case .apps: appsPath = NavigationPath()
            case .hub(let hub): hubPaths[hub] = nil
            case .app(let key): appPaths[key] = nil
            }
        }
        selection = tab
    }

    /// What was picked in the ⌘K search, opened natively: a record on the stack in front, a page as its own area
    /// (the Mac sidebar's, or a phone tab when it has one), the assistant on Home.
    private func openFromSearch(_ action: CommandPaletteItem.Action, slots: [TabSlot]) {
        switch action {
        case .recent:
            return
        case .ask(let text):
            selection = .home
            var path = NavigationPath()
            path.append(NativeScreenRoute(ChatAssistantRoute.screenID(path: nil, ask: text)))
            homePath = path
        case .record(let target):
            pushInFront(target)
        case .page(let entry):
            let hub = NavigationPolicy(session: session).ordered.first { $0.menuKey == entry.key }
            let tab: AppTab = hub.map { .hub($0) } ?? .app(entry.key)
            if MacSupport.isMac ? (hub != nil || NativeModules.destination(forKey: entry.key) != nil)
                : slots.contains(where: { $0.tab == tab }) {
                showArea(tab)
            } else if case .menu(let destination) = entry.destination {
                pushInFront(RecordSearchTarget.page(destination))
            }
        }
    }

    /// Opens a screen on top of the area in front (every area's stack has `withAppDestinations`).
    private func pushInFront(_ value: RecordSearchTarget) { push(value, on: selection) }

    private func push(_ value: some Hashable, on tab: AppTab) {
        switch tab {
        case .home, .assistant: homePath.append(value)
        case .apps: appsPath.append(value)
        case .hub(let hub):
            var path = hubPaths[hub] ?? NavigationPath()
            path.append(value)
            hubPaths[hub] = path
        case .app(let key):
            var path = appPaths[key] ?? NavigationPath()
            path.append(value)
            appPaths[key] = path
        }
    }

    private func focusCommandBox() {
        selection = .home
        homePath = NavigationPath()
        commandFocus += 1
    }

    /// The page assistant for an area: its dashboard path from the menu, so the agent there knows that page.
    static func assistantPath(forKey key: String?, menu: AppMenu) -> String? {
        guard let key else { return nil }
        return (menu.sections.flatMap(\.items) + menu.secondary).first { $0.key == key }?.path?.trimmedOrNil
    }

    private func appPath(_ key: String) -> Binding<NavigationPath> {
        Binding(get: { appPaths[key] ?? NavigationPath() }, set: { appPaths[key] = $0 })
    }

    /// This person's work-area order for this workspace (Edit Home, and what was waiting last time).
    private func activatePreferences() {
        guard let user = session.user?.uuid, let workspace = session.workspace?.uuid else { return }
        HomePreferences.shared.activate(user: user, workspace: workspace)
    }

    private func hubPath(_ hub: NavigationPolicy.Home) -> Binding<NavigationPath> {
        Binding(get: { hubPaths[hub] ?? NavigationPath() }, set: { hubPaths[hub] = $0 })
    }

    /// Opens a push tap or `wslcrm://` link, switching workspace first when it belongs to another
    /// one. A switch rebuilds this view (`workspaceGeneration`), and the new one opens the link.
    /// The link opens on its hub's tab; where that hub has no tab, on Home.
    private func openPendingLink() {
        guard let link = router.pending else { return }
        switch DeepLinkResolver.resolve(link, currentWorkspaceId: session.workspace?.uuid, workspaces: session.workspaces) {
        case .switchWorkspace(let workspace):
            Task { await session.select(workspace) }
        case .ignore:
            router.clear()
        case .open:
            router.clear()
            // A chat message: the conversation, on Home (chat has no hub of its own).
            if case .chat(let channel) = link.target {
                guard NativeModules.destination(forKey: AppMenu.aiChatKey) != nil,
                      session.permissions.menuKeys.contains(AppMenu.aiChatKey) else { return }
                selection = .home
                var path = NavigationPath()
                path.append(NativeScreenRoute(ChatScreens.conversation(channel)))
                homePath = path
                return
            }
            // A lead, order, quote or invoice: the record itself, on Home, when the person may see it.
            if RecordLinks.handles(link.target) {
                var path = NavigationPath()
                if RecordLinks.append(link.target, to: &path, permissions: session.permissions) {
                    selection = .home
                    homePath = path
                } else {
                    blockedLink = RecordLinks.blockedMessage(link.target)
                }
                return
            }
            let policy = NavigationPolicy(session: session)
            let hub: NavigationPolicy.Home = link.target.isPA ? .propertyPA : .propertyDeals
            guard hub == .propertyPA ? policy.showsPropertyPA : policy.showsPropertyDeals else { return }
            let slots = TabBarLayout.slots(policy: policy, catalog: AppCatalog(menu: session.menu),
                                           pins: HomePreferences.shared.pins)
            if MacSupport.isMac || slots.contains(where: { $0.pin == .hub(hub) }) {
                selection = .hub(hub)
                hubPaths[hub] = Self.path(for: link.target, startingAtHub: nil)
            } else {
                // No tab for it: open the hub's screen on Home, then the item.
                selection = .home
                homePath = Self.path(for: link.target, startingAtHub: hub)
            }
        }
    }

    /// Just signed in: the role's landing page (Roles › Opens after sign-in) opens first, on Home.
    /// The web's home page (`/dashboard`) is Home itself.
    private func openLandingPage() {
        guard let path = session.landingPath else { return }
        session.landingPath = nil
        guard let item = ChatLinks.menuItem(for: path, in: session.menu), !AppCatalog.hiddenKeys.contains(item.key),
              let destination = MenuDestination.of(item) else { return }
        selection = .home
        var stack = NavigationPath()
        stack.append(ChatLinkTarget.menu(destination, title: item.name))
        homePath = stack
    }

    /// A notification opened from another workspace: the switch rebuilt this view; open its record on Home.
    private func openPendingNotification() {
        guard let path = PendingNotificationPage.take(), let url = URL(string: path),
              case .native(let target) = ChatLinks.resolve(url, dashboardHost: nil, menu: session.menu) else { return }
        selection = .home
        var stack = NavigationPath()
        stack.append(target)
        homePath = stack
    }

    /// The navigation for a link: optionally the hub's own screen first, then the item.
    private static func path(for target: AppDeepLink.Target, startingAtHub hub: NavigationPolicy.Home?) -> NavigationPath {
        var path = NavigationPath()
        switch hub {
        case .propertyPA: path.append(PATodayRoute(manager: false))
        case .propertyDeals: path.append(NativeScreen.propertyDealsToday)
        default: break
        }
        switch target {
        case .handoff(let uuid): path.append(PAHandoffRoute(uuid: uuid))
        case .paCapture(let uuid): path.append(PACaptureRoute(uuid: uuid))
        case .task(let uuid): path.append(PDTaskRoute(uuid: uuid))
        case .approval(let uuid): path.append(PDApprovalRoute(uuid: uuid))
        case .deal(let uuid): path.append(PDDealRoute(uuid: uuid))
        case .today, .paCard, .paBrief, .chat, .lead, .customer, .order, .quote, .invoice, .workforce, .inbox,
             .mailStopped, .briefing: break
        }
        return path
    }

    /// Offline / unsynced state, just under each tab's navigation bar. (Inset on the TabView or the
    /// NavigationStack, iOS 26 draws it over the bar and its buttons.)
    private var syncBanner: some View {
        Button {
            showingPendingChanges = true
        } label: {
            SyncStatusBanner(isOnline: connectivity.isOnline, pendingCount: sync.pendingCount,
                             failedCount: sync.failedCount)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sync.banner")
    }
}

/// The records a push or an in-app alert opens: a lead, a customer, a shop order, a shop quote, an invoice, an
/// Inbox conversation, the morning briefing, and the Workforce screen (its alerts name no single record).
@MainActor
enum RecordLinks {
    static func handles(_ target: AppDeepLink.Target) -> Bool {
        switch target {
        case .lead, .customer, .order, .quote, .invoice, .workforce, .inbox, .mailStopped, .briefing: true
        default: false
        }
    }

    /// Adds the record's screen to `path`. False when it isn't a record, or the person may not see it.
    static func append(_ target: AppDeepLink.Target, to path: inout NavigationPath, permissions: PermissionSet) -> Bool {
        switch target {
        case .lead(let uuid) where permissions.can(.read, .crmLeads): path.append(LeadRoute(uuid: uuid))
        case .customer(let uuid) where permissions.can(.read, .customers): path.append(CustomerRoute(uuid: uuid))
        case .order(let uuid) where permissions.can(.read, .shop): path.append(ShopOrderRoute(uuid: uuid))
        case .quote(let uuid) where permissions.can(.read, .shop): path.append(ShopQuoteRoute(uuid: uuid))
        case .invoice(let uuid) where permissions.can(.read, .invoices): path.append(InvoiceRoute(uuid: uuid))
        case .workforce where permissions.menuKeys.contains(WorkforceAPI.menuKey):
            path.append(NativeScreenRoute(WorkforceAPI.screen))
        case .inbox(let uuid) where permissions.can(.read, moduleName: SmartInboxAPI.module):
            path.append(NativeScreenRoute(SmartInboxAPI.threadScreen(uuid)))
        // Whoever can fix the sign-in goes straight to it; anyone else sees the notice on the Inbox.
        case .mailStopped where permissions.can(.update, moduleName: "namespace"):
            path.append(NativeScreenRoute(WorkspaceScreen.email))
        case .mailStopped where permissions.can(.read, moduleName: SmartInboxAPI.module):
            path.append(NativeScreenRoute(SmartInboxAPI.screen))
        case .briefing(let uuid) where permissions.can(.read, moduleName: SmartInboxAPI.module):
            path.append(NativeScreenRoute(SmartInboxDayAPI.briefingScreen(uuid)))
        default: return false
        }
        return true
    }

    /// What to say when `append` refused a link: the role doesn't include that area, and who can change that.
    static func blockedMessage(_ target: AppDeepLink.Target) -> String {
        if target == .workforce { return "Your role doesn't include Workforce. Ask your manager if you need it." }
        if case .inbox = target { return "Your role doesn't include the Inbox. Ask your manager if you need it." }
        if case .briefing = target {
            return "Morning briefings come with the Inbox, and your role doesn't include it. Ask your manager if you need it."
        }
        if target == .mailStopped {
            return "An email account stopped connecting. An owner or admin can fix it in Workspace › Email."
        }
        let area: String? = switch target {
        case .lead: "leads"
        case .customer: "customers"
        case .order: "shop orders"
        case .quote: "quotes"
        case .invoice: "invoices"
        default: nil
        }
        guard let area else { return "Your role doesn't include this page. Ask your manager if you need it." }
        return "Your role doesn't include \(area). Ask your manager if you need them."
    }
}
