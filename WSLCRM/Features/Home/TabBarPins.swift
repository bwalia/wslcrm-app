import SwiftUI

/// A shortcut the person pinned to the tab bar: one of their work areas, or any app (server menu key).
/// Home, the AI (in the middle) and Apps are always on the tab bar; these fill the places between them.
enum TabPin: Hashable, Sendable {
    case hub(NavigationPolicy.Home)
    case app(String)

    /// How many there is room for. A phone's tab bar holds five: Home, Apps, and three shortcuts, or two with the AI in
    /// the middle. The Mac's sidebar has room for more.
    static func places(withAssistant: Bool) -> Int {
        #if targetEnvironment(macCatalyst)
        8
        #else
        withAssistant ? 2 : 3
        #endif
    }

    var storageKey: String {
        switch self {
        case .hub(let hub): "hub:\(hub.key)"
        case .app(let key): "app:\(key)"
        }
    }

    init?(storageKey: String) {
        if storageKey.hasPrefix("hub:"), let hub = NavigationPolicy.Home(key: String(storageKey.dropFirst(4))) {
            self = .hub(hub)
        } else if storageKey.hasPrefix("app:") {
            self = .app(String(storageKey.dropFirst(4)))
        } else {
            return nil
        }
    }
}

/// One place on the tab bar between Home and Apps, ready to draw.
struct TabSlot: Identifiable, Hashable {
    let pin: TabPin
    let title: String
    let systemImage: String
    var id: String { pin.storageKey }

    var tab: AppTab {
        switch pin {
        case .hub(let hub): .hub(hub)
        case .app(let key): .app(key)
        }
    }
}

enum TabBarLayout {
    /// The places between Home and Apps: the person's pins (those still available to them in this workspace), or, when
    /// they pinned nothing, their busiest work areas. With the AI in the middle there is always the same number on each
    /// side of it, so it stays the middle.
    static func slots(policy: NavigationPolicy, catalog: AppCatalog, pins: [TabPin]?) -> [TabSlot] {
        let shown = chosen(policy: policy, catalog: catalog, pins: pins)
        guard policy.showsAssistantTab, !shown.count.isMultiple(of: 2) else { return shown }
        // One on its own: the next thing they use sits on the other side. With nothing else to show, it stays on Home.
        guard let other = next(besides: shown.map(\.pin), policy: policy, catalog: catalog) else { return [] }
        return shown + [other]
    }

    /// The next work area, else the first app, that isn't one of `taken`.
    static func next(besides taken: [TabPin], policy: NavigationPolicy, catalog: AppCatalog) -> TabSlot? {
        if let hub = policy.ordered.first(where: { !taken.contains(.hub($0)) && !taken.contains(.app($0.menuKey ?? "")) }) {
            return TabSlot(pin: .hub(hub), title: hub.title, systemImage: hub.systemImage)
        }
        // An area's hub and its app are the same place, and the AI has its own.
        let shown = Set(taken.compactMap { pin -> String? in
            switch pin {
            case .hub(let hub): hub.menuKey
            case .app(let key): key
            }
        }).union(policy.ordered.compactMap(\.menuKey)).union([AppMenu.aiChatKey])
        return catalog.groups.lazy.flatMap(\.entries)
            .first { !shown.contains($0.key) && NativeModules.destination(forKey: $0.key) != nil }
            .map { TabSlot(pin: .app($0.key), title: shortTitle($0.name), systemImage: $0.systemImage) }
    }

    private static func chosen(policy: NavigationPolicy, catalog: AppCatalog, pins: [TabPin]?) -> [TabSlot] {
        let places = TabPin.places(withAssistant: policy.showsAssistantTab)
        let entries = Dictionary(catalog.groups.flatMap(\.entries).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        #if DAYBOOK
        // Nothing pinned: the returns first, then what else this workspace has.
        if pins?.isEmpty ?? true {
            let usual = chosen(policy: policy, catalog: catalog, pins: DaybookTabs.usual)
            if !usual.isEmpty { return usual }
        }
        #endif
        guard let pins, !pins.isEmpty else {
            return policy.tabs.prefix(places).map { TabSlot(pin: .hub($0), title: $0.title, systemImage: $0.systemImage) }
        }
        var slots: [TabSlot] = []
        for pin in pins where slots.count < places {
            switch pin {
            case .hub(let hub) where policy.available.contains(hub):
                slots.append(TabSlot(pin: pin, title: hub.title, systemImage: hub.systemImage))
            case .app(let key):
                if let entry = entries[key], NativeModules.destination(forKey: key) != nil {
                    slots.append(TabSlot(pin: pin, title: shortTitle(entry.name), systemImage: entry.systemImage))
                }
            default:
                continue
            }
        }
        return slots
    }

    /// Tab bar labels are short: "Purchase orders" → "Purchase orders" fits, longer names are cut at a word.
    static func shortTitle(_ name: String) -> String {
        guard name.count > 16 else { return name }
        let words = name.split(separator: " ")
        var title = ""
        for word in words where (title + " " + word).trimmingCharacters(in: .whitespaces).count <= 16 {
            title = (title + " " + word).trimmingCharacters(in: .whitespaces)
        }
        return title.isEmpty ? String(name.prefix(16)) : title
    }
}

/// Opens a work area that has no tab of its own, from Home.
struct HubScreenRoute: Hashable {
    let hub: NavigationPolicy.Home
}

// MARK: - Settings › Tab bar

/// Pin shortcuts between Home and Apps, one each side of the AI: work areas or any app.
struct TabBarSettingsView: View {
    @Environment(SessionStore.self) private var session
    @State private var pins: [TabPin] = []
    @State private var prepared = false

    var body: some View {
        let policy = NavigationPolicy(session: session)
        let catalog = AppCatalog(menu: session.menu)
        let candidates = Self.candidates(policy: policy, catalog: catalog)
        let places = TabPin.places(withAssistant: policy.showsAssistantTab)
        List {
            Section {
                // The Mac pins to the top of its sidebar: no Home/Apps around them, and nothing until something is pinned.
                if !MacSupport.isMac { Label("Home", systemImage: "house").foregroundStyle(.secondaryText) }
                if pins.isEmpty, MacSupport.isMac {
                    Text("Nothing pinned yet. Pin areas and apps below, or right-click one in the sidebar.")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                } else if pins.isEmpty {
                    ForEach(TabBarLayout.slots(policy: policy, catalog: catalog, pins: nil)) { slot in
                        Label(slot.title, systemImage: slot.systemImage)
                    }
                    Text("Automatic: your busiest work areas. Pin your own below.")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                } else {
                    ForEach(pins, id: \.self) { pin in
                        if let candidate = candidates.first(where: { $0.pin == pin }) {
                            Label(candidate.title, systemImage: candidate.systemImage)
                                .accessibilityIdentifier("tabBar.pinned.\(pin.storageKey)")
                        }
                    }
                    .onMove { pins.move(fromOffsets: $0, toOffset: $1); save(places) }
                    .onDelete { pins.remove(atOffsets: $0); save(places) }
                    // Only one pinned: what the bar puts on the other side of the AI.
                    if policy.showsAssistantTab,
                       let added = TabBarLayout.slots(policy: policy, catalog: catalog, pins: pins).first(where: { !pins.contains($0.pin) }) {
                        Label("\(added.title) (automatic)", systemImage: added.systemImage).foregroundStyle(.secondaryText)
                            .accessibilityIdentifier("tabBar.added")
                    }
                }
                if !MacSupport.isMac { Label("Apps", systemImage: "square.grid.2x2").foregroundStyle(.secondaryText) }
            } header: {
                Text(MacSupport.isMac ? "Pinned in the sidebar" : "Your tab bar")
            } footer: {
                if MacSupport.isMac {
                    Text("Up to \(places), at the top of the sidebar. Drag to reorder, swipe to remove.")
                } else if policy.showsAssistantTab {
                    Text("Home, the AI in the middle, and Apps are always there. Pin up to \(places) shortcuts, one each side of the AI; drag to reorder, swipe to remove.")
                } else {
                    Text("Home and Apps are always there. Pin up to \(places) shortcuts in between; drag to reorder, swipe to remove.")
                }
            }

            ForEach(Self.sections(candidates), id: \.title) { section in
                Section(section.title) {
                    ForEach(section.items) { candidate in
                        let pinned = pins.contains(candidate.pin)
                        Button {
                            toggle(candidate.pin, places)
                        } label: {
                            HStack {
                                Label(candidate.title, systemImage: candidate.systemImage).foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: pinned ? "pin.fill" : "pin")
                                    .foregroundStyle(pinned ? Color.accentColor : .secondary)
                                    .accessibilityLabel(pinned ? "Pinned" : "Not pinned")
                            }
                        }
                        .frame(minHeight: 44)
                        .disabled(!pinned && pins.count >= places)
                        .accessibilityIdentifier("tabBar.option.\(candidate.pin.storageKey)")
                    }
                }
            }

            if !pins.isEmpty {
                Section {
                    Button("Go back to automatic") {
                        pins = []
                        save(places)
                    }
                    .accessibilityIdentifier("tabBar.automatic")
                }
            }
        }
        .environment(\.editMode, .constant(pins.isEmpty ? .inactive : .active))
        .navigationTitle(MacSupport.isMac ? "Pinned" : "Tab bar")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !prepared else { return }
            prepared = true
            // Those the bar shows: not ones they can't open any more, nor more than fit.
            let open = Set(candidates.map(\.pin))
            pins = Array((HomePreferences.shared.pins ?? []).filter(open.contains).prefix(places))
        }
    }

    private func toggle(_ pin: TabPin, _ places: Int) {
        if let index = pins.firstIndex(of: pin) {
            pins.remove(at: index)
        } else if pins.count < places {
            pins.append(pin)
        }
        save(places)
    }

    private func save(_ places: Int) {
        HomePreferences.shared.setPins(pins.isEmpty ? nil : pins, places: places)
    }

    struct Candidate: Identifiable, Hashable {
        let pin: TabPin
        let title: String
        let systemImage: String
        let group: String
        var id: String { pin.storageKey }
    }

    /// Work areas first, then every app the person can open.
    static func candidates(policy: NavigationPolicy, catalog: AppCatalog) -> [Candidate] {
        var result = policy.available.map {
            Candidate(pin: .hub($0), title: $0.longTitle, systemImage: $0.systemImage, group: "Work areas")
        }
        for group in catalog.groups {
            for entry in group.entries {
                result.append(Candidate(pin: .app(entry.key), title: entry.name, systemImage: entry.systemImage,
                                        group: group.title))
            }
        }
        return result
    }

    static func sections(_ candidates: [Candidate]) -> [(title: String, items: [Candidate])] {
        var order: [String] = []
        var grouped: [String: [Candidate]] = [:]
        for candidate in candidates {
            if grouped[candidate.group] == nil { order.append(candidate.group) }
            grouped[candidate.group, default: []].append(candidate)
        }
        return order.map { ($0, grouped[$0] ?? []) }
    }
}

/// "Pin to tab bar" / "Remove from tab bar", for an app's press-and-hold menu.
struct PinToTabBarButton: View {
    let pin: TabPin
    @Environment(SessionStore.self) private var session

    var body: some View {
        let preferences = HomePreferences.shared
        let policy = NavigationPolicy(session: session)
        let catalog = AppCatalog(menu: session.menu)
        // The Mac's sidebar shows only what was pinned; a phone's tab bar is automatic until something is.
        let current = MacSupport.isMac ? (preferences.pins ?? [])
            : TabBarLayout.slots(policy: policy, catalog: catalog, pins: preferences.pins).map(\.pin)
        let places = TabPin.places(withAssistant: policy.showsAssistantTab)
        let pinned = current.contains(pin)
        // One each side of the AI: something else takes the place of the one taken off.
        let replacement = pinned && policy.showsAssistantTab
            ? TabBarLayout.next(besides: current, policy: policy, catalog: catalog) : nil
        let place = MacSupport.isMac ? "sidebar" : "tab bar"
        // Nothing to put in its place: taking it off would only bring it back.
        if !(pinned && policy.showsAssistantTab && replacement == nil) {
            Button {
                // From automatic, the bar keeps what it shows now and this replaces the last place.
                preferences.togglePin(pin, current: current, places: places, replacement: replacement?.pin)
            } label: {
                if pinned {
                    Label(MacSupport.isMac ? "Unpin" : replacement.map { "Remove from tab bar (\($0.title) takes its place)" }
                          ?? "Remove from tab bar", systemImage: "pin.slash")
                } else {
                    Label(current.count >= places ? "Pin to \(place) (replaces \(lastTitle(current)))" : "Pin to \(place)",
                          systemImage: "pin")
                }
            }
        }
    }

    private func lastTitle(_ current: [TabPin]) -> String {
        guard let last = current.last else { return "the last" }
        switch last {
        case .hub(let hub): return hub.title
        case .app(let key): return AppCatalog(menu: session.menu).entry(forKey: key)?.name ?? "the last"
        }
    }
}
