import SwiftUI

/// The whole app for a supplier's or partner's own login: the leads they were given, the Sets to price, and their account.
/// Everything else in the workspace is out of their reach on the server, so none of it is shown.
struct SupplierPortalView: View {
    @Environment(\.services) private var services
    @Environment(SessionStore.self) private var session
    @Environment(DeepLinkRouter.self) private var router
    @State private var state: LoadState<SupplierIdentity> = .idle
    @State private var showsAccount = false
    @State private var hasSets = false
    @State private var area = Area.leads

    private enum Area: String, CaseIterable { case leads = "Leads", sets = "Sets to price" }
    /// Both, one or neither: what this supplier was given decides.
    private var showsBoth: Bool { hasSets && state.value?.hasLeads == true }
    private var showsSets: Bool { hasSets && (area == .sets || state.value?.hasLeads != true) }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .idle, .loading: SkeletonList(rows: 4)
                case .failed(let error): ErrorStateView(error: error) { Task { await load() } }
                case .loaded(let identity):
                    if showsSets {
                        SupplierSetsView(identity: identity)
                    } else if identity.hasLeads {
                        SupplierLeadsView(identity: identity)
                    } else {
                        ContentUnavailableView("Nothing in your portal yet", systemImage: "person.2",
                                               description: Text("Leads and Sets to price for \(identity.company ?? "your company") appear here. "
                                                                 + "Purchase orders aren’t in this app yet."))
                    }
                }
            }
            .navigationTitle(showsSets ? Area.sets.rawValue : Area.leads.rawValue)
            .navigationBarTitleDisplayMode(showsBoth ? .inline : .automatic)
            .toolbar {
                if showsBoth {
                    ToolbarItem(placement: .principal) {
                        Picker("Show", selection: $area) { ForEach(Area.allCases, id: \.self) { Text($0.rawValue).tag($0) } }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("supplier.area")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Account", systemImage: "person.crop.circle") { showsAccount = true }
                        .accessibilityIdentifier("supplier.account")
                }
            }
        }
        .task {
            // A link or alert meant for the workspace's own people opens nothing here.
            router.clear()
            await load()
        }
        .sheet(isPresented: $showsAccount) { SupplierAccountView(identity: state.value) }
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            let identity = try await services.supplierPortal.whoami()
            // An OpsAPI without Sets, or a shop that doesn't use them, has none to show.
            hasSets = ((try? await services.supplierPortal.sets()) ?? []).isEmpty == false
            state = .loaded(identity)
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            state = .failed(apiError)
        }
    }
}

/// New, Mine and Closed, with how many are in each.
struct SupplierLeadsView: View {
    let identity: SupplierIdentity
    @Environment(\.services) private var services
    @State private var tab: SupplierLeadTab = .available
    @State private var lists: [SupplierLeadTab: [SupplierLeadItem]] = [:]
    @State private var counts = SupplierLeadList.Counts()
    @State private var error: APIError?

    var body: some View {
        List {
            Section {
                Picker("Which leads", selection: $tab) {
                    ForEach(SupplierLeadTab.allCases) { tab in
                        Text("\(tab.title) (\(counts[tab]))").tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("supplier.tabs")
            } footer: {
                Text("Customer enquiries \(identity.buyerName == "us" ? "we" : identity.buyerName) pass to \(identity.company ?? "you").")
            }
            if let error { InlineErrorRow(error: error) { Task { await load() } } }
            if let items = lists[tab] {
                if items.isEmpty {
                    ContentUnavailableView(tab.emptyTitle, systemImage: "person.2", description: Text(tab.emptyText))
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        ForEach(items) { item in
                            NavigationLink(value: item.id) { SupplierLeadRow(item: item) }
                                .accessibilityIdentifier("supplier.lead.\(item.reference)")
                        }
                    }
                }
            } else if error == nil {
                SkeletonRow()
                SkeletonRow()
            }
        }
        .accessibilityIdentifier("supplier.leads")
        .navigationDestination(for: String.self) { id in
            SupplierLeadDetailView(leadId: id, identity: identity)
        }
        // Also when coming back from a lead: it may have moved to another tab.
        .onAppear { Task { await load() } }
        .onChange(of: tab) { Task { await load() } }
        .wsRefreshable { await load() }
    }

    private func load() async {
        let asked = tab
        do {
            let result = try await services.supplierPortal.leads(asked)
            lists[asked] = result.items
            counts = result.counts
            if asked == tab { error = nil }
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            if asked == tab { self.error = apiError }
        }
    }
}

private struct SupplierLeadRow: View {
    let item: SupplierLeadItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title).font(.wsHeadline)
            StatusBadge(text: item.stateLabel, systemImage: item.state.systemImage, tone: item.state.tone)
            Text([item.valueText, item.region].compactMap { $0?.trimmedOrNil }.joined(separator: " · "))
                .font(.wsSubheadline)
            if let commission = item.commission?.trimmedOrNil {
                Text("Commission: \(commission)").font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
            Text([item.reference, item.customer?.company ?? item.customer?.name, when].compactMap { $0?.trimmedOrNil }
                .joined(separator: " · "))
                .font(.wsFootnote)
                .foregroundStyle(.secondaryText)
        }
        .padding(.vertical, 4)
    }

    private var when: String? {
        if let expires = item.claimExpiresAt { return Formatters.relative(expires).map { "sign \($0)" } }
        if let closes = item.closesAt { return Formatters.relative(closes).map { "closes \($0)" } }
        return Formatters.day(item.offeredAt).map { "\(item.kind.receivedWord) \($0)" }
    }
}

/// Who is signed in, unlocking, appearance, privacy and signing out.
struct SupplierAccountView: View {
    let identity: SupplierIdentity?
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var biometricEnabled = BiometricGate().isEnabled
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DetailRow(label: "Name", value: identity?.user.name)
                    DetailRow(label: "Email", value: identity?.user.email ?? session.user?.email)
                    DetailRow(label: "Company", value: identity?.company)
                    DetailRow(label: "Portal of", value: identity?.buyer?.name ?? session.workspace?.name)
                }
                Section {
                    if session.biometrics.availableKind != .none {
                        Toggle("Unlock with \(session.biometrics.displayName)", isOn: $biometricEnabled)
                            .onChange(of: biometricEnabled) { _, enabled in setBiometrics(enabled) }
                    }
                    NavigationLink { AppearanceSettingsView() } label: { Label("Appearance", systemImage: "paintpalette") }
                    NavigationLink { PrivacyView() } label: { Label("Privacy policy", systemImage: "hand.raised") }
                    LabeledContent("Version", value: Bundle.main.shortVersion)
                    LabeledContent("Environment", value: session.environmentName)
                }
                Section {
                    Button("Sign out", role: .destructive) { confirming = true }
                        .accessibilityIdentifier("supplier.signOut")
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .wsCancel) { Button("Close") { dismiss() } } }
            .confirmationDialog("Sign out?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Sign out", role: .destructive) {
                    dismiss()
                    Task { await session.signOut() }
                }
            } message: {
                Text("You’ll need your email, password and a new code to sign in again.")
            }
        }
        .wsSettingsSheetSize()
    }

    private func setBiometrics(_ enabled: Bool) {
        guard enabled else { session.biometrics.isEnabled = false; return }
        guard !session.biometrics.isEnabled else { return }
        Task {
            if await session.biometrics.authenticate(reason: "Enable \(session.biometrics.displayName) unlock") {
                session.biometrics.isEnabled = true
            } else {
                biometricEnabled = false
            }
        }
    }
}
