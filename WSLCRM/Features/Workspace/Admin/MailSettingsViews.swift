import SwiftUI
import UIKit

/// Email (`/dashboard/namespace/email`): the workspace's own mail servers, which account sends each
/// kind of email, and the wording of the emails it sends.
struct MailSettingsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.services) private var services
    @State private var tab: MailTab = .accounts
    @State private var overview: Record?
    @State private var templates: [Record] = []
    @State private var loadError: APIError?
    @State private var feedback: Feedback = .none
    @State private var adding = false
    @State private var hasAppeared = false
    @State private var signIn = SystemSignInSheet()
    @State private var connecting: String?
    @State private var askingGoogle = false

    private var canEdit: Bool { session.permissions.can(.update, moduleName: "namespace") }

    var body: some View {
        List {
            if let loadError, overview == nil {
                Section { InlineErrorRow(error: loadError) { Task { await load() } } }
            }
            switch tab {
            case .accounts: accounts
            case .routing: routing
            case .templates: templateList
            }
        }
        .overlay { if overview == nil, loadError == nil { SkeletonList() } }
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                SectionTabs(tabs: MailTab.allCases, selection: $tab) { $0.title }
                FeedbackBar(feedback: feedback)
            }
        }
        .navigationTitle("Email")
        .task { await load() }
        .wsRefreshable { await load() }
        .onAppear {
            if hasAppeared { Task { await load() } }
            hasAppeared = true
        }
        .toolbar {
            if canEdit, tab == .accounts {
                ToolbarItem(placement: .primaryAction) {
                    if microsoftAvailable || googleAvailable {
                        Menu {
                            if googleAvailable {
                                Button { askingGoogle = true } label: {
                                    Label("Connect Google Workspace", systemImage: "envelope.badge.shield.half.filled")
                                }
                                .accessibilityIdentifier("mail.connectGoogle")
                            }
                            if microsoftAvailable {
                                Button { Task { await connectMicrosoft(nil) } } label: {
                                    Label("Connect Microsoft 365", systemImage: "envelope.badge.shield.half.filled")
                                }
                                .accessibilityIdentifier("mail.connectMicrosoft")
                            }
                            Button { adding = true } label: { Label("Add an email account (SMTP)", systemImage: "server.rack") }
                                .accessibilityIdentifier("mail.addAccount")
                        } label: {
                            if connecting != nil { ProgressView() } else { Label("Add", systemImage: "plus") }
                        }
                        .disabled(connecting != nil)
                    } else {
                        Button { adding = true } label: { Label("Add an email account", systemImage: "plus") }
                            .accessibilityIdentifier("mail.addAccount")
                    }
                }
            }
        }
        .sheet(isPresented: $askingGoogle) {
            GoogleConnectSheet { importDays in
                askingGoogle = false
                Task { await connectGoogle(nil, importDays: importDays) }
            }
        }
        .sheet(isPresented: $adding) {
            NavigationStack {
                ResourceFormView(descriptor: WorkspaceAdminCatalog.mailAccounts, existing: nil) { _ in
                    feedback = .done("Email account added. Send a test email to check it works.")
                    Task { await load() }
                }
            }
        }
    }

    // MARK: Accounts

    private var accountRecords: [Record] { overview?.records("accounts", idKeys: ["uuid"]) ?? [] }

    @ViewBuilder
    private var accounts: some View {
        Section {
            if overview != nil, accountRecords.isEmpty {
                Text("No email accounts yet. Until you add one, emails go out from the platform’s own server.")
                    .foregroundStyle(.secondaryText)
            }
            ForEach(accountRecords) { account in
                NavigationLink(value: ResourceRoute(descriptorID: WorkspaceAdminCatalog.mailAccounts.id,
                                                    recordID: account.id, seed: account)) {
                    MailAccountRow(account: account)
                }
                .accessibilityIdentifier("mail.account.\(account.id)")
                if canEdit, googleAvailable, MailRouting.googleNeedsSignIn(account) {
                    Button { Task { await connectGoogle(account, importDays: nil) } } label: {
                        Label("Sign in again with Google", systemImage: "envelope.badge.shield.half.filled").frame(minHeight: 44)
                    }
                    .disabled(connecting != nil)
                    .accessibilityIdentifier("mail.account.\(account.id).google")
                }
                if canEdit, microsoftAvailable, let action = MailRouting.microsoftAction(account) {
                    Button { Task { await connectMicrosoft(account) } } label: {
                        Label(action, systemImage: "envelope.badge.shield.half.filled").frame(minHeight: 44)
                    }
                    .disabled(connecting != nil)
                    .accessibilityIdentifier("mail.account.\(account.id).microsoft")
                }
            }
        } header: {
            Text("Your email accounts")
        } footer: {
            Text("Open an account to send a test email, make it the default, change it or delete it.")
        }
        if let overview {
            Section {
                let name = overview.string("platform.from_name")
                let email = overview.string("platform.from_email")
                DetailRow(label: "Platform server", value: [name, email.map { "<\($0)>" }].compactMap { $0 }
                    .joined(separator: " ").trimmedOrNil ?? "Not set up")
                ForEach(overview.array("platform_only").compactMap(\.stringValue), id: \.self) { kind in
                    Label(kind, systemImage: "lock").font(.wsFootnote)
                }
            } header: {
                Text("Always sent by the platform")
            } footer: {
                Text("These emails always come from the platform’s server, whatever you choose here.")
            }
        }
    }

    // MARK: Microsoft 365

    /// "Connect Microsoft 365" is offered when the server's Microsoft app is set up.
    private var microsoftAvailable: Bool { overview?.bool("microsoft.available") == true }

    /// Microsoft's own sign-in in Apple's sign-in sheet; Microsoft sends the person back to the app.
    /// `account`: switch that password account to the Microsoft sign-in, or sign it in again.
    private func connectMicrosoft(_ account: Record?) async {
        connecting = account?.id ?? "new"
        defer { connecting = nil }
        do {
            let response = try await services.workspace().get("\(WorkspaceAdminCatalog.mailBase)/microsoft/connect", query: [
                "return_url": MailRouting.microsoftReturn, "account": account?.id,
                "name": account == nil ? "Microsoft 365" : nil,
            ])
            guard let raw = WorkspaceAPI.object(response).string("data.auth_url"), let url = URL(string: raw) else {
                feedback = .failed(ResourceService.problem(422, "Microsoft’s sign-in page couldn’t be opened. Try again."))
                return
            }
            switch await signIn.run(url) {
            case .returned(let back):
                if await finishSignIn(MailRouting.microsoftOutcome(back), provider: "microsoft") {
                    feedback = .done("Microsoft 365 is connected. Send a test email to check it.")
                }
                await load()
            case .cancelled: break
            case .failed: feedback = .failed(ResourceService.problem(422, "Microsoft’s sign-in didn’t open. Try again."))
            }
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    // MARK: Google Workspace

    /// "Connect Google Workspace" is offered when the server's Google app is set up (opsapi lib/mail-google.lua).
    private var googleAvailable: Bool { overview?.bool("google.available") == true }

    /// Google's own sign-in in Apple's sign-in sheet, like Microsoft's. A new mailbox keeps every email for the
    /// Inbox and can bring in older mail (`importDays`); signing an account in again keeps its Inbox settings.
    private func connectGoogle(_ account: Record?, importDays: Int?) async {
        connecting = account?.id ?? "google"
        defer { connecting = nil }
        do {
            let response = try await services.workspace().get("\(WorkspaceAdminCatalog.mailBase)/google/connect",
                                                              query: MailRouting.googleConnectQuery(account: account?.id,
                                                                                                    importDays: importDays))
            guard let raw = WorkspaceAPI.object(response).string("data.auth_url"), let url = URL(string: raw) else {
                feedback = .failed(ResourceService.problem(422, "Google’s sign-in page couldn’t be opened. Try again."))
                return
            }
            switch await signIn.run(url) {
            case .returned(let back):
                if await finishSignIn(MailRouting.googleOutcome(back), provider: "google") {
                    feedback = .done(account == nil
                        ? "Google Workspace is connected. New emails now show in the Inbox, sorted."
                        : "Signed in again. New emails are coming in.")
                }
                await load()
            case .cancelled: break
            case .failed: feedback = .failed(ResourceService.problem(422, "Google’s sign-in didn’t open. Try again."))
            }
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    /// What the sign-in sheet brought back. The server connects the mailbox only when this signed-in person, in
    /// this workspace, finishes the sign-in they started (opsapi routes/namespace-mail.lua `finish`), so a sign-in
    /// link someone else opened can't attach their mailbox here. @return true when the mailbox is connected.
    private func finishSignIn(_ outcome: MailRouting.SignInOutcome, provider: String) async -> Bool {
        switch outcome {
        case .connected:
            return true
        case .failed(let reason):
            feedback = .failed(ResourceService.problem(422, reason))
            return false
        case .finish(let code, let state):
            do {
                _ = try await services.workspace().send(.post, MailRouting.finishPath(provider),
                                                        body: MailRouting.finishBody(code: code, state: state))
                return true
            } catch {
                feedback = .failed(error.asAPIError)
                return false
            }
        }
    }

    // MARK: Routing

    private var routes: [Record] { overview?.records("routing", idKeys: ["key"]) ?? [] }

    @ViewBuilder
    private var routing: some View {
        let groups = MailRouting.groups(routes)
        if overview != nil, groups.isEmpty {
            Section { Text("There are no kinds of email to choose for.").foregroundStyle(.secondaryText) }
        }
        ForEach(groups, id: \.0) { group, rows in
            Section(group) {
                ForEach(rows) { row in
                    MailRouteRow(row: row, accounts: accountRecords, canEdit: canEdit) { uuid in
                        Task { await route(row, to: uuid) }
                    }
                }
            }
        }
        if overview != nil {
            Section {
                EmptyView()
            } footer: {
                Text(canEdit ? "“Default account” sends with whichever account is the default. Sign-in codes and "
                     + "security alerts always come from the platform."
                     : "Only people who can change workspace settings can choose these.")
            }
        }
    }

    // MARK: Templates

    @ViewBuilder
    private var templateList: some View {
        Section {
            if overview != nil, templates.isEmpty {
                Text("No email wording can be changed here.").foregroundStyle(.secondaryText)
            }
            ForEach(templates) { template in
                NavigationLink {
                    MailTemplateEditorView(template: template, canEdit: canEdit) { message in
                        feedback = .done(message)
                        Task { await load() }
                    }
                } label: {
                    MailTemplateRow(template: template)
                }
                .accessibilityIdentifier("mail.template.\(template.id)")
            }
        } footer: {
            Text("Change the wording of the emails your workspace sends. Built-in wording is used until you change it.")
        }
    }

    // MARK: Work

    private func load() async {
        let api = services.workspace()
        do {
            let json = try await api.get("/api/v2/namespace/mail-accounts")
            overview = WorkspaceAPI.object(json).object("data") ?? WorkspaceAPI.object(json)
            loadError = nil
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            loadError = apiError
        }
        if let json = try? await api.get("/api/v2/namespace/email-templates") {
            templates = WorkspaceAPI.records(json, idKeys: ["key"])
        }
    }

    private func route(_ row: Record, to uuid: String?) async {
        guard let key = row.string("key") else { return }
        let name = row.string("name") ?? Formatters.humanize(key)
        let account = accountRecords.first { $0.id == uuid }?.string("name")
        let message = key == "default"
            ? (account.map { "\($0) is now the default account." } ?? "Emails now go out from the platform’s server.")
            : (account.map { "\(name) emails now go out from \($0)." } ?? "\(name) emails now use the default account.")
        await perform($feedback, done: message) {
            let json = try await services.workspace().send(.put, "/api/v2/namespace/mail-routing",
                                                            body: MailRouting.body(key: key, account: uuid))
            let updated = WorkspaceAPI.records(json, idKeys: ["key"])
            if !updated.isEmpty, var fields = overview?.fields {
                fields["routing"] = .array(updated.map(\.json))
                overview = Record(fields)
            }
        }
        await load()
    }
}

private enum MailTab: String, CaseIterable, Identifiable, Hashable {
    case accounts, routing, templates
    var id: String { rawValue }
    var title: String {
        switch self {
        case .accounts: "Accounts"
        case .routing: "Who sends what"
        case .templates: "Wording"
        }
    }
}

/// Which account sends each kind of email (`/api/v2/namespace/mail-routing`).
enum MailRouting {
    /// Rows grouped as the server orders them (General, Leads and customers, Sales, …).
    static func groups(_ rows: [Record]) -> [(String, [Record])] {
        var order: [String] = []
        var groups: [String: [Record]] = [:]
        for row in rows {
            let group = row.string("group") ?? "Other"
            if groups[group] == nil { order.append(group) }
            groups[group, default: []].append(row)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }

    /// `{routes: {key: uuid | null}}`. null: the default account (for `default`: the platform's server).
    static func body(key: String, account: String?) -> JSONValue {
        .object(["routes": .object([key: account.map(JSONValue.string) ?? .null])])
    }

    /// How an account's health reads: off, its last test failed, tested when, or never tested.
    static func status(_ account: Record) -> (String, Tone, String) {
        if account.bool("enabled") == false { return ("Off", .neutral, "pause.circle") }
        if account.bool("needs_reconnect") == true { return ("Sign in again", .danger, "person.crop.circle.badge.exclamationmark") }
        if account.string("last_error") != nil { return ("Last test failed", .danger, "xmark.octagon") }
        if let tested = account.date("last_tested_at") {
            return ("Tested \(Formatters.relative(tested) ?? "")", .success, "checkmark.circle")
        }
        return ("Not tested", .warning, "questionmark.circle")
    }
}

extension MailRouting {
    /// Where Microsoft's sign-in sends the person back (opsapi lib/mail-microsoft.lua `MS.APP_RETURN`).
    static let microsoftReturn = "wslcrm://mail-connected"

    /// What Google's or Microsoft's sign-in sent back to `wslcrm://mail-connected` (opsapi routes/namespace-mail.lua
    /// `callback_back`):
    /// - `?<provider>=finish&code=…&state=…`: the app finishes it (`finishPath`); nothing is connected before that.
    /// - `?<provider>=error&reason=denied|unfinished`: a fixed sentence; the text in the link is never shown.
    /// - `?<provider>=connected`: a server from before the finish step.
    enum SignInOutcome: Equatable { case finish(code: String, state: String), connected, failed(String) }

    static func signInOutcome(_ url: URL, provider: String, name: String) -> SignInOutcome {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ key: String) -> String? { items.first { $0.name == key }?.value?.trimmedOrNil }
        switch value(provider) {
        case "finish":
            if let code = value("code"), let state = value("state") { return .finish(code: code, state: state) }
        case "connected":
            return .connected
        default:
            break
        }
        return .failed(value("reason") == "denied"
            ? "Access wasn’t allowed, so nothing was connected."
            : "\(name) didn’t finish the sign-in, so nothing was connected. Try again.")
    }

    /// `POST …/<provider>/finish {code, state}`: connects the mailbox for the person who started the sign-in.
    static func finishPath(_ provider: String) -> String { "\(WorkspaceAdminCatalog.mailBase)/\(provider)/finish" }

    static func finishBody(code: String, state: String) -> JSONValue {
        .object(["code": .string(code), "state": .string(state)])
    }

    static func microsoftOutcome(_ url: URL) -> SignInOutcome {
        signInOutcome(url, provider: "microsoft", name: "Microsoft 365")
    }

    /// An account Microsoft is switching off password sign-in for (Office 365 / Outlook servers).
    static func isMicrosoftPasswordAccount(_ account: Record) -> Bool {
        guard account.string("provider") != "microsoft", let host = account.string("host")?.lowercased() else { return false }
        return host.hasSuffix("office365.com") || host.hasSuffix("outlook.com")
    }

    /// The Microsoft button under an account, if it needs one.
    static func microsoftAction(_ account: Record) -> String? {
        if account.string("provider") == "google" { return nil }
        if account.bool("needs_reconnect") == true { return "Sign in again with Microsoft" }
        if isMicrosoftPasswordAccount(account) { return "Switch to the Microsoft sign-in" }
        return nil
    }
}

// MARK: Google Workspace

extension MailRouting {
    static func googleOutcome(_ url: URL) -> SignInOutcome {
        signInOutcome(url, provider: "google", name: "Google")
    }

    /// `GET …/google/connect`: a new mailbox is named and keeps every email for the Inbox (`capture=1`), with
    /// `import_days` of older mail; signing an account in again sends only its id, so its Inbox settings stay.
    static func googleConnectQuery(account: String?, importDays: Int?) -> [String: String?] {
        guard account == nil else { return ["return_url": microsoftReturn, "account": account] }
        return ["return_url": microsoftReturn, "name": "Google Workspace", "capture": "1",
                "import_days": importDays.map(String.init)]
    }

    /// A Google account whose sign-in stopped working (Google said no to the stored sign-in).
    static func googleNeedsSignIn(_ account: Record) -> Bool {
        account.string("provider") == "google" && account.bool("needs_reconnect") == true
    }

    /// "Bringing in the last 30 days of email for the Inbox: 120 so far…" while an import runs.
    static func importProgress(_ account: Record) -> String? {
        guard account.bool("inbox_capture") == true,
              let status = account.string("import_state.status"), status == "queued" || status == "running" else { return nil }
        let days = account.int("import_state.days") ?? 30
        let count = account.int("import_state.count") ?? 0
        return "Bringing in the last \(days) days of email for the Inbox" + (count > 0 ? ": \(count) so far…" : "…")
    }
}

/// Before Google's sign-in: what connecting does, and whether to bring in the last 30 days too.
private struct GoogleConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var bringInOlder = true
    let onContinue: (Int?) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("You’ll sign in with Google and allow OpsAPI to read and send email for this mailbox. Every "
                        + "email it receives is kept and sorted in your Inbox, so enquiries never get lost. Nothing is "
                        + "sent without you, and nothing is marked read or moved in Gmail.")
                        .font(.wsSubheadline)
                }
                Section {
                    Toggle(isOn: $bringInOlder) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Also bring in the last 30 days of email")
                            Text("So enquiries from the past month show in your Inbox too.")
                                .font(.wsFootnote).foregroundStyle(.secondaryText)
                        }
                    }
                    .accessibilityIdentifier("mail.google.import")
                }
                Section {
                    Button { onContinue(bringInOlder ? 30 : nil) } label: {
                        Text("Continue to Google").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityIdentifier("mail.google.continue")
                }
            }
            .navigationTitle("Connect Google Workspace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

private struct MailAccountRow: View {
    let account: Record

    var body: some View {
        let (text, tone, symbol) = MailRouting.status(account)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(account.string("name") ?? "Email account").font(.wsHeadline)
                if account.bool("is_default") == true {
                    Image(systemName: "star.fill").foregroundStyle(Tone.info.textColor).accessibilityLabel("Default")
                }
            }
            if let from = account.string("from_email") {
                Text(from).font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
            if account.string("provider") == "microsoft" {
                Label("Microsoft 365 · signed in with Microsoft", systemImage: "checkmark.shield")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            } else if account.string("provider") == "google" {
                Label("Google Workspace · signed in with Google", systemImage: "checkmark.shield")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            } else if let host = account.string("host") {
                Text("\(host):\(account.int("port") ?? 587)").font(.wsFootnote.monospaced()).foregroundStyle(.secondaryText)
            }
            if MailRouting.isMicrosoftPasswordAccount(account) {
                Text("Microsoft switches off password sign-in for sending at the end of December 2026.")
                    .font(.wsFootnote).foregroundStyle(Tone.warning.textColor)
            }
            if account.bool("inbox_capture") == true {
                Label("Keeps every email for the Inbox", systemImage: "tray.and.arrow.down")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            if let progress = MailRouting.importProgress(account) {
                Text(progress).font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            StatusBadge(text: text, systemImage: symbol, tone: tone)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

private struct MailRouteRow: View {
    let row: Record
    let accounts: [Record]
    let canEdit: Bool
    let choose: (String?) -> Void

    var body: some View {
        let isDefault = row.string("key") == "default"
        VStack(alignment: .leading, spacing: 4) {
            Picker(selection: Binding(get: { row.string("account_uuid") ?? "" },
                                      set: { choose($0.isEmpty ? nil : $0) })) {
                Text(isDefault ? "Platform server" : "Default account").tag("")
                ForEach(accounts) { account in
                    Text((account.string("name") ?? "Account") + (account.bool("enabled") == false ? " (off)" : ""))
                        .tag(account.id)
                }
            } label: {
                Text(row.string("name") ?? Formatters.humanize(row.string("key"))).font(.wsBody)
            }
            .disabled(!canEdit)
            .accessibilityIdentifier("mail.route.\(row.id)")
            if let description = row.string("description") {
                Text(description).font(.wsFootnote).foregroundStyle(.secondaryText)
            }
        }
    }
}

private struct MailTemplateRow: View {
    let template: Record

    var body: some View {
        let customised = template.bool("customised") == true
        VStack(alignment: .leading, spacing: 4) {
            Text(template.string("name") ?? Formatters.humanize(template.string("key"))).font(.wsHeadline)
            if let subject = template.string("subject") {
                Text(subject).font(.wsSubheadline).foregroundStyle(.secondaryText).lineLimit(2)
            }
            StatusBadge(text: customised ? "Customised" : "Built-in",
                        systemImage: customised ? "pencil.circle" : "shippingbox", tone: customised ? .brand : .neutral)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Editing an email's wording

private struct MailTemplateEditorView: View {
    let template: Record
    let canEdit: Bool
    let changed: (String) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var subject = ""
    @State private var html = ""
    @State private var prepared = false
    @State private var preview: MailPreview?
    @State private var feedback: Feedback = .none
    @State private var working = false
    @State private var confirmingReset = false

    private var key: String { template.string("key") ?? template.id }
    private var customised: Bool { template.bool("customised") == true }

    var body: some View {
        Form {
            FeedbackSection(feedback: feedback)
            Section("Subject") {
                TextField(template.string("default_subject") ?? "Subject", text: $subject, axis: .vertical)
                    .disabled(!canEdit)
                    .accessibilityIdentifier("mailTemplate.subject")
            }
            Section {
                TextEditor(text: $html)
                    .font(.wsFootnote.monospaced())
                    .frame(minHeight: 220)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(!canEdit)
                    .accessibilityIdentifier("mailTemplate.html")
            } header: {
                Text("Email body (HTML)")
            } footer: {
                Text(customised || !html.isEmpty ? "Up to 100 kB."
                     : "This email uses the built-in wording. Write your own here to replace it; preview to see the built-in one.")
            }
            let variables = template.array("variables").compactMap(\.stringValue)
            if !variables.isEmpty {
                Section {
                    ForEach(variables, id: \.self) { variable in
                        Button {
                            html += "{{\(variable)}}"
                        } label: {
                            HStack {
                                Text("{{\(variable)}}").font(.wsFootnote.monospaced())
                                Spacer()
                                Image(systemName: "plus.circle").accessibilityHidden(true)
                            }
                        }
                        .disabled(!canEdit)
                        .accessibilityLabel("Add \(variable)")
                    }
                } header: {
                    Text("Details you can put in")
                } footer: {
                    Text("Tap one to add it to the end of the body. It’s filled in when the email is sent.")
                }
            }
            Section {
                Button { Task { await showPreview() } } label: { Label("Preview", systemImage: "eye") }
                    .disabled(working)
                    .accessibilityIdentifier("mailTemplate.preview")
                if canEdit, customised {
                    Button(role: .destructive) { confirmingReset = true } label: {
                        Label("Go back to the built-in wording", systemImage: "arrow.uturn.backward")
                    }
                    .disabled(working)
                    .accessibilityIdentifier("mailTemplate.reset")
                }
            }
        }
        .navigationTitle(template.string("name") ?? "Email")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if canEdit {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }
                        .disabled(working)
                        .accessibilityIdentifier("mailTemplate.save")
                }
            }
        }
        .onAppear {
            guard !prepared else { return }
            prepared = true
            subject = template.string("subject") ?? template.string("default_subject") ?? ""
            html = template.string("html") ?? ""
        }
        .sheet(item: $preview) { preview in
            NavigationStack {
                MailPreviewView(preview: preview)
            }
        }
        .confirmationDialog("Go back to the built-in wording?", isPresented: $confirmingReset, titleVisibility: .visible) {
            Button("Use the built-in wording", role: .destructive) { Task { await reset() } }
        } message: {
            Text("Your version of this email is deleted.")
        }
    }

    private func showPreview() async {
        working = true
        defer { working = false }
        var draft: [String: JSONValue] = [:]
        if let text = JSONValue.text(subject) { draft["subject"] = text }
        if !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft["html"] = .string(html) }
        do {
            let json = try await services.workspace().send(.post, "/api/v2/namespace/email-templates/\(key)/preview",
                                                            body: .object(draft))
            let data = WorkspaceAPI.object(json).object("data") ?? WorkspaceAPI.object(json)
            preview = MailPreview(subject: data.string("subject") ?? subject, html: data.string("html") ?? "")
            feedback = .none
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func save() async {
        let trimmedSubject = subject.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedSubject.isEmpty, trimmedSubject.count <= 200 else {
            feedback = .failed(ResourceService.problem(422, "The subject is needed (up to 200 characters)."))
            return
        }
        guard !html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            feedback = .failed(ResourceService.problem(422, "Write the email body before saving."))
            return
        }
        working = true
        defer { working = false }
        if await perform($feedback, done: "Saved.", {
            try await services.workspace().send(.put, "/api/v2/namespace/email-templates/\(key)",
                                                body: .object(["subject": .string(trimmedSubject), "html": .string(html)]))
        }) {
            changed("“\(template.string("name") ?? "Email")” now uses your wording.")
            dismiss()
        }
    }

    private func reset() async {
        working = true
        defer { working = false }
        if await perform($feedback, done: "Reset.", {
            try await services.workspace().send(.delete, "/api/v2/namespace/email-templates/\(key)")
        }) {
            changed("“\(template.string("name") ?? "Email")” uses the built-in wording again.")
            dismiss()
        }
    }
}

private struct MailPreview: Identifiable {
    let id = UUID()
    let subject: String
    let html: String
}

private struct MailPreviewView: View {
    let preview: MailPreview
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(preview.subject).font(.wsHeadline).textSelection(.enabled)
                Divider()
                MailHTMLText(html: preview.html)
                    .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
            }
            .padding()
        }
        .navigationTitle("Preview")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
        }
    }
}

/// HTML drawn as styled text (no web view): what an email or document looks like, near enough.
struct MailHTMLText: UIViewRepresentable {
    let html: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.accessibilityIdentifier = "mail.preview.body"
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        view.attributedText = Self.attributed(html)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let width = proposal.width ?? 320
        let size = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
        return CGSize(width: width, height: size.height)
    }

    static func attributed(_ html: String) -> NSAttributedString {
        guard let data = html.data(using: .utf8),
              let text = try? NSAttributedString(data: data, options: [
                  .documentType: NSAttributedString.DocumentType.html,
                  .characterEncoding: String.Encoding.utf8.rawValue,
              ], documentAttributes: nil) else {
            return NSAttributedString(string: html)
        }
        return text
    }
}
