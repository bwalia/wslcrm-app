import SwiftUI

/// The Leads home's first view: every lead's one next step, in three groups (To do, Waiting, Won). A row opens the
/// lead; its button opens the lead on the tab that does the step ("Answer Jane" → Reply). Refreshes every 30 seconds
/// while on screen.
struct LeadsTodayPane: View {
    let reload: Int
    /// Switches the Leads home to Pipeline (where Today isn't on the workspace's server yet).
    var showPipeline: () -> Void = {}
    @Environment(\.services) private var services
    @Environment(SessionStore.self) private var session
    @AppStorage("leads.today.mineOnly") private var mineOnly = false
    @State private var today: LoadState<LeadToday> = .idle
    @State private var group: LeadToday.Group = .todo
    @State private var health: LeadHealth?
    @State private var opening: LeadRoute?

    var body: some View {
        List {
            if let health, health.worst != nil {
                LeadsHealthSection(health: health, canSetUpAI: WorkspaceManageAccess.namespaceRead(session.permissions))
            }
            Section {
                Picker("Show", selection: $group) {
                    ForEach(LeadToday.Group.allCases) { group in
                        Text(title(group)).tag(group)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("leads.today.group")
                Toggle("Mine only", isOn: $mineOnly)
                    .accessibilityIdentifier("leads.today.mine")
            }
            rows
        }
        .listStyle(.insetGrouped)
        .task(id: "\(mineOnly)-\(reload)") { await load() }
        .task(id: mineOnly) {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                if opening == nil { await load() }
            }
        }
        .wsRefreshable { await load() }
        .navigationDestination(item: $opening) { route in
            LeadDetailView(leadUuid: route.uuid, initialTab: route.tab)
        }
    }

    private func title(_ group: LeadToday.Group) -> String {
        guard let count = today.value?.count(group) else { return group.label }
        return "\(group.label) (\(count))"
    }

    @ViewBuilder
    private var rows: some View {
        switch today {
        case .idle, .loading:
            Section { SkeletonRow(); SkeletonRow(); SkeletonRow() }
        case .failed(let error):
            if case .notFound = error {
                Section {
                    Text("Today isn't on your workspace yet. Pipeline and List show all your leads.")
                        .font(.wsSubheadline).foregroundStyle(.secondaryText)
                    Button("Open Pipeline") { showPipeline() }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("leads.today.showPipeline")
                }
            } else {
                Section { InlineErrorRow(error: error) { Task { await load() } } }
            }
        case .loaded(let today):
            let list = today.rows(group)
            Section {
                if list.isEmpty {
                    Text(empty(group)).font(.wsSubheadline).foregroundStyle(.secondaryText)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("leads.today.empty")
                }
                ForEach(list) { row in
                    LeadTodayRow(row: row, prominent: group == .todo) { tab in
                        opening = LeadRoute(uuid: row.uuid, tab: tab)
                    }
                }
            } footer: {
                if today.more { Text("There are more leads than fit here. Use List to see them all.") }
            }
            // As on the web: the ones not going ahead, a tap away.
            if today.counts.closed > 0 {
                Section {
                    NavigationLink {
                        LeadListView(title: "Not going ahead", owner: mineOnly ? .mine : .everyone, stage: "lost")
                    } label: {
                        Label("Not going ahead: \(today.counts.closed) in the last 30 days", systemImage: "xmark.circle")
                    }
                    .accessibilityIdentifier("leads.today.closed")
                }
            }
        }
    }

    private func empty(_ group: LeadToday.Group) -> String {
        switch group {
        case .todo: "Nothing to do right now. New enquiries and replies land here."
        case .waiting: "Nobody to wait for. Leads waiting on a customer or a supplier show here."
        case .won: "No wins in progress. Once a customer says yes, ordering, delivery and payment show here."
        }
    }

    private func load() async {
        if today.value == nil { today = .loading }
        async let healthResult = try? services.leads.health()
        do {
            today = .loaded(try await services.leads.today(mineOnly: mineOnly))
        } catch {
            if today.value == nil { today = .failed(error.asAPIError) }
        }
        health = await healthResult ?? health
    }
}

/// One lead's row: who, its next step (marked late when it is), and the one button that does it.
struct LeadTodayRow: View {
    let row: LeadToday.Row
    var prominent = true
    let open: (LeadDeskTab?) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button { open(nil) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(row.name).font(.wsHeadline).foregroundStyle(Color(.label)).lineLimit(1)
                        if let company = row.companyName, company != row.name {
                            Text(company).font(.wsSubheadline).foregroundStyle(.secondaryText).lineLimit(1)
                        }
                    }
                    if let now = row.now {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if now.late {
                                StatusBadge(text: "Late", systemImage: "exclamationmark.circle.fill", tone: .danger)
                            }
                            Text(now.title).font(.wsSubheadline.weight(.semibold)).foregroundStyle(Color(.label))
                        }
                        if let detail = now.detail {
                            Text(detail).font(.wsCaption).foregroundStyle(.secondaryText).lineLimit(2)
                        }
                    } else if let stage = row.stageLabel {
                        Text(stage).font(.wsSubheadline).foregroundStyle(.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the lead")
            .accessibilityIdentifier("leads.today.row.\(row.uuid)")
            if let now = row.now, let button = now.button, let tab = now.tab {
                Button(button) { open(tab) }
                    .buttonStyle(.action(prominent: prominent || now.late))
                    .accessibilityIdentifier("leads.today.do.\(row.uuid)")
            }
        }
        .padding(.vertical, 4)
    }
}
