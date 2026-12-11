import SwiftUI

/// The Inbox (`/dashboard/inbox`): every email to the business, kept as conversations and sorted. Folders at the top,
/// search across every folder, a conversation opens on its own screen. Nothing is ever sent from here.
struct SmartInboxHomeView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.services) private var services
    @State private var folder: SmartInboxFolder = .needsYou
    @State private var search = ""
    @State private var summary: SmartInboxSummary?
    @State private var items: [SmartInboxThread] = []
    @State private var page = Page<SmartInboxThread>.empty
    /// The folder and search the list on screen is for (another one loading shows the skeleton, not stale mail).
    @State private var shownKey: String?
    @State private var loadError: APIError?
    @State private var loadingMore = false
    @State private var settingsOpen = false
    @State private var hasAppeared = false
    @State private var request = 0

    private var key: String { "\(folder.rawValue)|\(search.trimmingCharacters(in: .whitespacesAndNewlines))" }
    private var searching: Bool { !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var canManage: Bool { session.permissions.can(.manage, moduleName: SmartInboxAPI.module) }

    var body: some View {
        List {
            if let loadError, shownKey == nil {
                Section { InlineErrorRow(error: loadError) { Task { await reload() } } }
            }
            if let summary {
                SmartInboxMailboxNotices(summary: summary)
                if onboarding(summary) {
                    Section { SmartInboxConnectEmail() }
                } else if !searching, folder == .needsYou, let scorecard = summary.scorecard {
                    Section { SmartInboxScorecardRow(scorecard: scorecard) }
                }
            }
            if shownKey == key {
                threadSection
            }
        }
        .overlay { if shownKey != key, loadError == nil { SkeletonList() } }
        .safeAreaInset(edge: .top, spacing: 0) {
            if !searching { SmartInboxFolderBar(selection: $folder, counts: summary?.counts) }
        }
        .navigationTitle("Inbox")
        .searchable(text: $search, prompt: "Names, addresses, subjects")
        .task(id: key) {
            // Typing: wait a moment after the last key.
            if searching { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            await loadList()
        }
        .task { await loadSummary() }
        .wsRefreshable { await reload() }
        .onAppear {
            // Back from a conversation: it may have been filed, made a lead or marked done.
            if hasAppeared { Task { await reload(quiet: true) } }
            hasAppeared = true
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { settingsOpen = true } label: { Label("Inbox settings", systemImage: "gearshape") }
                    .accessibilityIdentifier("inbox.settings")
            }
        }
        .sheet(isPresented: $settingsOpen) {
            NavigationStack {
                SmartInboxSettingsView(canManage: canManage, summary: summary) { Task { await reload(quiet: true) } }
            }
        }
        .accessibilityIdentifier("inbox.home")
    }

    @ViewBuilder
    private var threadSection: some View {
        Section {
            if items.isEmpty {
                Text(searching ? "Nothing matches \u{201C}\(search.trimmingCharacters(in: .whitespaces))\u{201D}. Try a name, "
                        + "an email address or a word from the subject." : folder.empty)
                    .foregroundStyle(.secondaryText)
                    .frame(minHeight: 44, alignment: .leading)
                    .accessibilityIdentifier("inbox.empty")
            }
            ForEach(items) { thread in
                NavigationLink(value: NativeScreenRoute(SmartInboxAPI.threadScreen(thread.uuid))) {
                    SmartInboxThreadRow(thread: thread)
                }
                .accessibilityIdentifier("inbox.thread.\(thread.uuid)")
            }
            if page.hasMore {
                Button {
                    Task { await loadMore() }
                } label: {
                    HStack {
                        Text("Show more")
                        if loadingMore { Spacer(); ProgressView() }
                    }
                    .frame(minHeight: 44)
                }
                .disabled(loadingMore)
            }
        } header: {
            if searching {
                Text("Matches in every folder")
            } else if let unread = summary?.counts.unread, unread > 0 {
                Text("\(folder.label) · \(unread) unread")
            } else {
                Text(folder.label)
            }
        }
    }

    /// No mailbox keeps every email and there's no mail yet: say how to start.
    private func onboarding(_ summary: SmartInboxSummary) -> Bool {
        !summary.capturing && !summary.counts.anyMail && !searching && shownKey == key && items.isEmpty
    }

    // MARK: Loading

    private func reload(quiet: Bool = false) async {
        async let s: Void = loadSummary()
        async let l: Void = loadList(quiet: quiet)
        _ = await (s, l)
    }

    private func loadSummary() async {
        do {
            summary = try await services.inboxAPI().summary()
        } catch {
            // The list says when something is wrong; a failed summary keeps the last one.
        }
    }

    private func loadList(quiet: Bool = false) async {
        request += 1
        let id = request, wanted = key
        do {
            let result = try await services.inboxAPI().threads(folder: folder, search: search, page: 1)
            guard id == request else { return }
            page = result
            items = result.items
            shownKey = wanted
            loadError = nil
        } catch {
            guard id == request, !(error is CancellationError) else { return }
            if !quiet || shownKey == nil { loadError = error.asAPIError }
            if shownKey != wanted { shownKey = nil }
        }
    }

    private func loadMore() async {
        guard page.hasMore, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let id = request
        do {
            let next = try await services.inboxAPI().threads(folder: folder, search: search, page: page.page + 1)
            guard id == request else { return }
            page = next
            let seen = Set(items.map(\.uuid))
            items += next.items.filter { !seen.contains($0.uuid) }
        } catch {
            loadError = error.asAPIError
        }
    }
}

/// The folders, with how many are waiting in each.
struct SmartInboxFolderBar: View {
    @Binding var selection: SmartInboxFolder
    let counts: SmartInboxCounts?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SmartInboxFolder.allCases) { folder in
                    let on = folder == selection
                    let count = folder.count(in: counts) ?? 0
                    Button {
                        selection = folder
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: folder.systemImage).imageScale(.small)
                            Text(folder.label)
                            if count > 0 {
                                Text("\(count)")
                                    .font(.wsCaption.weight(.semibold).monospacedDigit())
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(on ? Color.white.opacity(0.25) : Color(.tertiarySystemFill), in: Capsule())
                            }
                        }
                        .font(.wsSubheadline.weight(on ? .semibold : .regular))
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .foregroundStyle(on ? Color.white : Color.primary)
                        .background(on ? Color.accentColor : Color(.secondarySystemFill), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(count > 0 ? "\(folder.label), \(count)" : folder.label)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("inbox.folder.\(folder.rawValue)")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }
}

/// One conversation in the list: who, what about, the AI's line and what to look out for.
struct SmartInboxThreadRow: View {
    let thread: SmartInboxThread

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if thread.unread {
                    Circle().fill(Color.accentColor).frame(width: 8, height: 8).accessibilityHidden(true)
                }
                Text(thread.senderName)
                    .font(thread.unread ? .wsHeadline : .wsBody)
                    .lineLimit(1)
                if thread.messageCount > 1 {
                    Text("(\(thread.messageCount))").font(.wsCaption).foregroundStyle(.secondaryText)
                }
                Spacer()
                if let when = Formatters.relative(thread.lastInAt ?? thread.createdAt) {
                    Text(when).font(.wsCaption).foregroundStyle(.secondaryText)
                }
            }
            Text(thread.title).font(.wsSubheadline).lineLimit(1)
            if let preview = thread.preview {
                Text(preview).font(.wsCaption).foregroundStyle(.secondaryText).lineLimit(2)
            }
            chips.font(.wsCaption)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var chips: some View {
        SmartInboxFlowLayout(spacing: 6) {
            if let route = thread.route {
                SmartInboxRouteBadge(route: route)
            } else if thread.sorting {
                Label("Being read by the AI", systemImage: "sparkles").foregroundStyle(.secondaryText)
            }
            if thread.flags.lookalike != nil {
                Label("Lookalike address", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tone.danger.textColor)
            } else if thread.flags.unverifiedSender != nil {
                Label("Sender not confirmed", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tone.danger.textColor)
            }
            ForEach(thread.flags.warnings, id: \.self) { warning in
                Label(warning.label, systemImage: "exclamationmark.circle").foregroundStyle(Tone.warning.textColor)
            }
            if thread.lead != nil {
                Label("Lead", systemImage: "person.crop.circle.badge.plus").foregroundStyle(Tone.success.textColor)
            }
            if thread.imported {
                Label("Older mail", systemImage: "clock.arrow.circlepath").foregroundStyle(.secondaryText)
            }
        }
    }
}

/// The route as a small coloured label.
struct SmartInboxRouteBadge: View {
    let route: SmartInboxRoute

    var body: some View {
        Label(route.label, systemImage: route.systemImage)
            .font(.wsCaption.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 2)
            .foregroundStyle(route.tone.textColor)
            .background(route.tone.color.opacity(0.14), in: Capsule())
    }
}

/// A mailbox that stopped connecting, or none keeping email: said once, at the top.
struct SmartInboxMailboxNotices: View {
    @Environment(SessionStore.self) private var session
    let summary: SmartInboxSummary

    private var canEditEmail: Bool { session.permissions.can(.update, moduleName: "namespace") }

    var body: some View {
        let troubled = summary.mailboxes.filter { $0.needsReconnect || $0.problem != nil }
        if !troubled.isEmpty || (!summary.capturing && summary.counts.anyMail) {
            Section {
                ForEach(troubled) { box in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(box.needsReconnect ? "\(box.title) needs signing in again" : "\(box.title) isn’t connecting")
                                .font(.wsSubheadline.weight(.semibold))
                            if let problem = box.problem { Text(problem).font(.wsFootnote).foregroundStyle(.secondaryText) }
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tone.warning.textColor)
                    }
                }
                if !summary.capturing && summary.counts.anyMail {
                    Text("No mailbox is keeping new email for the Inbox, so new emails won’t show here.")
                        .font(.wsSubheadline)
                }
                emailSettingsLink
            }
        }
    }

    @ViewBuilder
    private var emailSettingsLink: some View {
        if canEditEmail {
            NavigationLink { MailSettingsView() } label: { Label("Open Workspace › Email", systemImage: "envelope") }
                .accessibilityIdentifier("inbox.emailSettings")
        } else {
            Text("An owner or admin can fix this in Workspace › Email.").font(.wsFootnote).foregroundStyle(.secondaryText)
        }
    }
}

/// Nothing connected yet.
struct SmartInboxConnectEmail: View {
    @Environment(SessionStore.self) private var session

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Connect your business email", systemImage: "tray.and.arrow.down").font(.wsHeadline)
            Text("Connect your business mailbox in Workspace › Email and switch on “Keep every email for the Inbox”. "
                + "Your emails then show here, sorted, and new enquiries never get lost. Nothing is sent without you.")
                .font(.wsSubheadline)
                .foregroundStyle(.secondaryText)
            if session.permissions.can(.update, moduleName: "namespace") {
                NavigationLink { MailSettingsView() } label: {
                    Text("Open Workspace › Email").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("inbox.connect")
            } else {
                Text("Ask an owner or admin to connect it.").font(.wsFootnote).foregroundStyle(.secondaryText)
            }
        }
        .padding(.vertical, 6)
    }
}

/// The week in numbers, for the watch-only week: what came in, what it found, how often people agreed.
struct SmartInboxScorecardRow: View {
    let scorecard: SmartInboxScorecard
    @State private var open = false

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) {
                fact("Emails this week", "\(scorecard.emails)")
                fact("Enquiries found", "\(scorecard.enquiries)")
                fact("Leads made", "\(scorecard.leadsMade)")
                fact("Enquiries without a lead", "\(scorecard.enquiriesWaiting)")
                fact("Sorting right", scorecard.accuracy.map { "\(Int(($0 * 100).rounded()))%" } ?? "Not enough checked yet")
                fact("Sorted free (rules and what it learned)", "\(scorecard.sortedFree)")
                fact("Sorted by the AI", "\(scorecard.sortedAI)")
                fact("AI today", String(format: "$%.2f · %d emails", scorecard.aiCostToday, scorecard.aiCallsToday))
                Text(autopilotText).font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            .padding(.top, 6)
        } label: {
            Label {
                Text("This week: \(scorecard.enquiries) enquiries, \(scorecard.leadsMade) leads")
            } icon: {
                Image(systemName: "chart.bar")
            }
            .font(.wsSubheadline)
        }
        .accessibilityIdentifier("inbox.scorecard")
    }

    private var autopilotText: String {
        let a = scorecard.autopilot
        if a.earned { return "AutoPilot has been earned: people agreed with nearly every decision." }
        return "AutoPilot isn’t offered yet. It needs \(a.needed) checked decisions with at least 98% agreed "
            + "(\(a.checked) checked so far)."
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondaryText)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.wsSubheadline)
        .accessibilityElement(children: .combine)
    }
}

/// Small labels side by side, wrapping onto the next line when they run out of room.
struct SmartInboxFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let width = rows.map { $0.width }.max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = rows[rows.count - 1].indices.isEmpty ? size.width : rows[rows.count - 1].width + spacing + size.width
            if needed > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            var row = rows[rows.count - 1]
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
            rows[rows.count - 1] = row
        }
        return rows.filter { !$0.indices.isEmpty }
    }
}
