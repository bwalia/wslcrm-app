import SwiftUI

// The Mac app (Mac Catalyst, "Optimize Interface for Mac"): the same screens as iPhone and iPad, with what a Mac
// lacks made up for here. Everything in this file is a no-op on iPhone and iPad.

enum MacSupport {
    /// True in the Mac app.
    static var isMac: Bool {
        #if targetEnvironment(macCatalyst)
        true
        #else
        false
        #endif
    }

    /// "this Mac" in the Mac app, else "this phone": for messages about what's kept on the device.
    static var thisDevice: String { isMac ? "this Mac" : "this phone" }

    /// Below this the screens' two-column layouts and forms get cramped.
    static let minimumWindowSize = CGSize(width: 720, height: 560)

    /// Stops windows being dragged smaller than `minimumWindowSize`.
    @MainActor static func applyWindowLimits() {
        #if targetEnvironment(macCatalyst)
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.sizeRestrictions?.minimumSize = minimumWindowSize
        }
        #endif
    }
}

/// The screen in front's refresh, for the Mac menu's View › Refresh (⌘R). Each refreshable screen registers while it is
/// on screen; the last one to appear is the one in front (a pushed screen, the selected tab).
@MainActor
final class MacRefreshCenter {
    static let shared = MacRefreshCenter()
    private var screens: [(id: UUID, action: @MainActor @Sendable () async -> Void)] = []

    func appeared(_ id: UUID, action: @escaping @MainActor @Sendable () async -> Void) {
        screens.removeAll { $0.id == id }
        screens.append((id, action))
    }

    func disappeared(_ id: UUID) {
        screens.removeAll { $0.id == id }
    }

    func refresh() {
        guard let action = screens.last?.action else { return }
        Task { await action() }
    }
}

/// One of the sidebar's areas, for the Go menu (⌘1–⌘9).
struct MacArea {
    let title: String
    let open: () -> Void
}

/// The list in front's "make a new one", for File › New (⌘N).
struct MacNewItem {
    let title: String
    let action: () -> Void
}

extension FocusedValues {
    /// The sidebar's areas in order (published by the window in front).
    @Entry var macAreas: [MacArea]?
    /// The list in front's New action, when the person may make one.
    @Entry var macNewItem: MacNewItem?
    /// The list in front's search field (Edit › Search This List, ⌘F).
    @Entry var macFind: MacNewItem?
}

/// The Mac menu bar's commands.
struct MacCommands: Commands {
    @FocusedValue(\.macAreas) private var areas
    @FocusedValue(\.macNewItem) private var newItem
    @FocusedValue(\.macFind) private var find

    var body: some Commands {
        // As in Mail: ⌘N makes a new one of whatever the list in front holds; a new window is ⌥⌘N.
        CommandGroup(replacing: .newItem) {
            Button(newItem.map { "\($0.title)…" } ?? "New…") { newItem?.action() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(newItem == nil)
            Button("New Window") {
                UIApplication.shared.requestSceneSessionActivation(nil, userActivity: nil, options: nil)
            }
            .keyboardShortcut("n", modifiers: [.command, .option])
        }
        // Settings… (⌘,), as in every Mac app: profile, appearance and theme, pinned areas.
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") { NotificationCenter.default.post(name: .wsOpenSettings, object: nil) }
                .keyboardShortcut(",", modifiers: .command)
        }
        CommandMenu("Go") {
            ForEach(Array((areas ?? []).prefix(9).enumerated()), id: \.offset) { index, area in
                Button(area.title) { area.open() }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }
        CommandGroup(after: .toolbar) {
            Button("Refresh") { MacRefreshCenter.shared.refresh() }
                .keyboardShortcut("r", modifiers: .command)
        }
        CommandGroup(after: .textEditing) {
            // As on the web: ⌘K searches everything, ⌘J asks the assistant.
            Button("Search…") { NotificationCenter.default.post(name: .wsOpenSearch, object: nil) }
                .keyboardShortcut("k", modifiers: .command)
            Button("Ask AI…") { NotificationCenter.default.post(name: .wsAskAI, object: nil) }
                .keyboardShortcut("j", modifiers: .command)
            Button("Search This List") { find?.action() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(find == nil)
        }
    }
}

extension Array where Element == GridItem {
    /// Stat tiles: two a row on a phone; on an iPad or a Mac as many as fit at 220 pt or wider, so a wide window
    /// doesn't stretch two tiles across it.
    static func tiles(_ sizeClass: UserInterfaceSizeClass?, spacing: CGFloat = 10) -> [GridItem] {
        sizeClass == .regular
            ? [GridItem(.adaptive(minimum: 220), spacing: spacing)]
            : [GridItem(.flexible(), spacing: spacing), GridItem(.flexible(), spacing: spacing)]
    }
}

extension View {
    /// A big action: full width and `phoneHeight` tall on a phone (thumbs, gloves); on the Mac a desktop button,
    /// as wide as its words and 40pt tall.
    func actionButtonFrame(phoneHeight: CGFloat = 56) -> some View {
        #if targetEnvironment(macCatalyst)
        padding(.horizontal, 20).frame(minWidth: 200, minHeight: 40)
        #else
        frame(maxWidth: .infinity, minHeight: phoneHeight)
        #endif
    }

    /// Pull to refresh on iPhone and iPad. A Mac has no pull, so there it is a Refresh button and View › Refresh (⌘R).
    func wsRefreshable(action: @escaping @MainActor @Sendable () async -> Void) -> some View {
        modifier(RefreshControl(action: action))
    }
}

extension EnvironmentValues {
    /// A screen shown beside a list on the Mac leaves the toolbar's Refresh button to the list (one, not two).
    @Entry var macRefreshButtonHidden = false
}

private struct RefreshControl: ViewModifier {
    let action: @MainActor @Sendable () async -> Void
    @State private var id = UUID()
    @Environment(\.macRefreshButtonHidden) private var buttonHidden

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content
            .refreshable(action: action)
            .toolbar {
                if !buttonHidden {
                    ToolbarItem(placement: .automatic) { MacRefreshButton(action: action) }
                }
            }
            .onAppear { MacRefreshCenter.shared.appeared(id, action: action) }
            .onDisappear { MacRefreshCenter.shared.disappeared(id) }
        #else
        content.refreshable(action: action)
        #endif
    }
}

#if targetEnvironment(macCatalyst)
private struct MacRefreshButton: View {
    let action: @MainActor @Sendable () async -> Void
    @State private var refreshing = false

    var body: some View {
        Button {
            refreshing = true
            Task {
                await action()
                refreshing = false
            }
        } label: {
            Label("Refresh", systemImage: "arrow.clockwise")
        }
        .disabled(refreshing)
        .help("Refresh (⌘R)")
        .accessibilityIdentifier("mac.refresh")
    }
}
#endif

extension Notification.Name {
    /// "Ask AI" from anywhere (⌘J): Home's command box takes the focus.
    static let wsAskAI = Notification.Name("ws.askAI")
    /// Search everything (⌘K, the search buttons): the command palette opens, or closes when it's open.
    static let wsOpenSearch = Notification.Name("ws.openSearch")
    static let wsOpenSettings = Notification.Name("ws.openSettings")
}

extension View {
    /// Keeps a scrolling screen (a `List` or `ScrollView`) to a readable column in a wide window, centred, instead of
    /// running rows edge to edge across a Mac display. No effect when the window is narrower than `maxWidth`.
    func wsReadableWidth(_ maxWidth: CGFloat = 1100) -> some View {
        modifier(ReadableWidth(maxWidth: maxWidth))
    }
}

private struct ReadableWidth: ViewModifier {
    let maxWidth: CGFloat
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, max(0, (width - maxWidth) / 2), for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}


/// The Mac's list-beside-record, as in Mail: `list` (which selects into `selection`) on the left, the chosen record's
/// screen on the right. The first record opens with the list; one that leaves it (deleted, filtered out) hands over to
/// the first. The record's screen leaves the toolbar's Refresh button to the list.
struct MacListDetail<ID: Hashable, ListContent: View, Pane: View>: View {
    @Binding var selection: ID?
    let ids: [ID]
    @ViewBuilder let list: ListContent
    @ViewBuilder let pane: (ID) -> Pane

    var body: some View {
        HStack(spacing: 0) {
            // An empty list (loading, nothing yet, an error) has the whole width for its message.
            list.frame(minWidth: 320, idealWidth: 380, maxWidth: ids.isEmpty ? .infinity : 440)
            if !ids.isEmpty {
                Divider()
                Group {
                    if let selection, ids.contains(selection) {
                        pane(selection).id(selection).environment(\.macRefreshButtonHidden, true)
                    } else {
                        ContentUnavailableView("Choose one from the list", systemImage: "sidebar.left",
                                               description: Text("It opens here, next to the list."))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: ids, initial: true) { _, ids in
            if selection == nil || !ids.contains(where: { $0 == selection }) { selection = ids.first }
        }
    }
}

/// A record's actions, in its header: the main ones as buttons of one height (the first, given
/// `.buttonStyle(.action(prominent: true))`, is the primary), the rest — destructive ones — behind More, instead of
/// full-width rows down the page. Wraps onto a second line in a narrow window; scrolls sideways on a phone.
struct RecordActionBar<Actions: View, More: View>: View {
    var showsMore = true
    @ViewBuilder let actions: Actions
    @ViewBuilder let more: More
    @Environment(\.detailLayout) private var layout
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        if sizeClass == .compact {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) { buttons }
                    .padding(.vertical, 2)
            }
            .scrollClipDisabled()
        } else {
            ChatFlowLayout(spacing: 8) { buttons }
                .padding(.top, layout == .cards ? 2 : 6)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        Group { actions }
            .buttonStyle(.action)
        if showsMore {
            Menu { more } label: { Label("More", systemImage: "ellipsis") }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.action)
                .fixedSize()
                .accessibilityIdentifier("record.more")
                .help("More actions")
        }
    }
}

extension RecordActionBar where More == EmptyView {
    init(@ViewBuilder actions: () -> Actions) {
        showsMore = false
        self.actions = actions()
        more = EmptyView()
    }
}
