import SwiftUI

/// One conversation: how it was sorted and why, the AI's summary and suggested next step (with the sentence from
/// the email that backs it), what the person wants, warnings, the records it is filed on and the emails themselves
/// (plain text, never HTML). The actions file it, make a lead, mark it done or unread. Nothing is ever sent.
struct SmartInboxThreadView: View {
    let uuid: String
    @Environment(SessionStore.self) private var session
    @Environment(\.services) private var services
    @State private var detail: SmartInboxThreadDetail?
    @State private var loadError: APIError?
    @State private var feedback: Feedback = .none
    @State private var busy: String?
    @State private var fileAsOpen = false
    @State private var confirmUndo = false

    private var canUpdate: Bool { session.permissions.can(.update, moduleName: SmartInboxAPI.module) }
    private var canMakeLead: Bool { canUpdate && session.permissions.can(.create, moduleName: "crm_leads") }

    var body: some View {
        List {
            if let detail {
                content(detail)
            } else if let loadError {
                Section {
                    if case .notFound = loadError {
                        Text("This conversation isn’t here any more. It may have been removed.").foregroundStyle(.secondaryText)
                    } else {
                        InlineErrorRow(error: loadError) { Task { await load() } }
                    }
                }
            }
        }
        .overlay { if detail == nil, loadError == nil { SkeletonList(rows: 4) } }
        .safeAreaInset(edge: .top, spacing: 0) { FeedbackBar(feedback: feedback) }
        .navigationTitle(detail?.thread.title ?? "Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .wsRefreshable { await load() }
        .toolbar { if let detail, canUpdate { ToolbarItem(placement: .primaryAction) { moreMenu(detail) } } }
        .sheet(isPresented: $fileAsOpen) {
            if let detail {
                NavigationStack {
                    SmartInboxFileAsSheet(thread: detail.thread) { route, remember in
                        await file(detail, as: route, remember: remember)
                    }
                }
            }
        }
        .confirmationDialog("Undo the lead?", isPresented: $confirmUndo, titleVisibility: .visible) {
            Button("Undo the lead", role: .destructive) { Task { await undoLead() } }
            Button("Keep the lead", role: .cancel) {}
        } message: {
            Text("CoPilot made this lead from the email by itself. Undoing removes the lead; the email stays in your inbox.")
        }
        .accessibilityIdentifier("inbox.thread")
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ d: SmartInboxThreadDetail) -> some View {
        let t = d.thread
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(t.title).font(.wsHeadline)
                Text(fromLine(t)).font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            if canUpdate { actionRow(d) }
        }

        if let lookalike = t.flags.lookalike {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Lookalike address: \(lookalike)").font(.wsSubheadline.weight(.semibold))
                        Text("This sender’s address looks like one you know, but isn’t. Check before you reply or pay anything.")
                            .font(.wsFootnote)
                    }
                } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .foregroundStyle(Tone.danger.textColor)
                .accessibilityIdentifier("inbox.lookalike")
            }
        }

        if let claimed = t.flags.unverifiedSender {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sender not confirmed").font(.wsSubheadline.weight(.semibold))
                        Text("We couldn’t confirm this email really came from \(claimed). Check with them before you act on "
                             + "it, especially before paying anything or changing bank details.")
                            .font(.wsFootnote)
                    }
                } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .foregroundStyle(Tone.danger.textColor)
                .accessibilityIdentifier("inbox.unverifiedSender")
            }
        }

        sortedSection(d)

        if t.summary != nil || t.nextStep?.text != nil {
            Section("In short") {
                if let summary = t.summary { Text(summary) }
                if let step = t.nextStep, let text = step.text {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Suggested next step: ").font(.wsSubheadline.weight(.semibold)) + Text(text).font(.wsSubheadline)
                        if let why = step.why {
                            Label { Text("\u{201C}\(why)\u{201D}").italic() } icon: { Image(systemName: "quote.opening") }
                                .font(.wsFootnote)
                                .foregroundStyle(.secondaryText)
                        }
                    }
                }
            }
        }

        wantsSection(t)

        if !t.flags.warnings.isEmpty || !t.modeReasons.isEmpty || t.flags.budgetOut {
            Section {
                ForEach(t.flags.warnings, id: \.self) { warning in
                    Label(warning.text, systemImage: "exclamationmark.circle").foregroundStyle(Tone.warning.textColor)
                }
                if t.flags.budgetOut {
                    Label("The AI’s budget for today was used up, so a person needs to sort this one.", systemImage: "gauge.with.dots.needle.100percent")
                        .foregroundStyle(.secondaryText)
                }
                ForEach(Array(t.modeReasons.enumerated()), id: \.offset) { _, reason in
                    if let message = reason.message { Label(message, systemImage: "hand.raised").foregroundStyle(.secondaryText) }
                }
            } header: {
                Text(t.modeReasons.isEmpty ? "Look out for" : "Why it waits for you")
            }
            .font(.wsSubheadline)
        }

        if !d.links.isEmpty {
            Section("Filed on") {
                ForEach(d.links) { link in linkRow(link) }
            }
        }

        Section {
            if d.messages.isEmpty {
                Text("No emails in this conversation yet.").foregroundStyle(.secondaryText)
            }
            ForEach(Array(d.messages.enumerated()), id: \.element.id) { index, message in
                SmartInboxMessageRow(message: message, startsOpen: index >= d.messages.count - 2)
            }
        } header: {
            Text(d.messages.count == 1 ? "The email" : "The emails (\(d.messages.count))")
        }
    }

    private func fromLine(_ t: SmartInboxThread) -> String {
        var line = "From \(t.senderName)"
        if t.contactName != nil, let email = t.contactEmail { line += " <\(email)>" }
        if let box = t.mailbox, let name = box.name { line += " · to \(name)" }
        return line
    }

    /// The main actions: make a lead (or open it), done (or back to the inbox), undo a CoPilot lead.
    @ViewBuilder
    private func actionRow(_ d: SmartInboxThreadDetail) -> some View {
        let t = d.thread
        if let lead = t.lead, session.permissions.can(.read, moduleName: "crm_leads") {
            NavigationLink(value: RecordSearchTarget.lead(lead.uuid)) {
                Label("Open the lead\(lead.name.map { ": \($0)" } ?? "")", systemImage: "person.crop.circle.badge.checkmark")
            }
            .accessibilityIdentifier("inbox.openLead")
        } else if t.lead == nil, canMakeLead, t.contactEmail != nil {
            Button { Task { await makeLead(d) } } label: {
                busyLabel("lead", "Make a lead", systemImage: "person.crop.circle.badge.plus")
            }
            .disabled(busy != nil)
            .accessibilityIdentifier("inbox.makeLead")
        }
        if t.isDone {
            Button { Task { await run("reopen", "Back in your inbox.") { try await services.inboxAPI().reopen(uuid) } } } label: {
                busyLabel("reopen", "Back to inbox", systemImage: "arrow.uturn.backward")
            }
            .disabled(busy != nil)
        } else {
            Button { Task { await run("done", "Marked as done.") { try await services.inboxAPI().done(uuid) } } } label: {
                busyLabel("done", "Done", systemImage: "checkmark.circle")
            }
            .disabled(busy != nil)
            .accessibilityIdentifier("inbox.done")
        }
        if d.leadMadeByCoPilot {
            Button(role: .destructive) { confirmUndo = true } label: {
                busyLabel("undo", "Undo the lead", systemImage: "arrow.uturn.backward.circle")
            }
            .disabled(busy != nil)
            .accessibilityIdentifier("inbox.undoLead")
        }
    }

    /// How it was sorted, who decided, and the quick corrections.
    @ViewBuilder
    private func sortedSection(_ d: SmartInboxThreadDetail) -> some View {
        let t = d.thread
        Section {
            if let route = t.route {
                HStack(spacing: 8) {
                    SmartInboxRouteBadge(route: route)
                    if t.isDone { Label("Done", systemImage: "checkmark").font(.wsCaption).foregroundStyle(Tone.success.textColor) }
                    Spacer()
                }
                if let reason = t.routeReason { Text(reason).font(.wsSubheadline) }
                if let who = decidedByText(t) { Text(who).font(.wsFootnote).foregroundStyle(.secondaryText) }
            } else if t.sorting {
                Label("The AI is reading it. It’s sorted in a moment.", systemImage: "sparkles").foregroundStyle(.secondaryText)
            } else {
                Text("Not sorted yet. Use “File as…” to say where it belongs.").foregroundStyle(.secondaryText)
            }
            if canUpdate {
                if t.route != nil, t.decidedBy != "human" {
                    Button { Task { await run("confirm", "Thanks. That helps it learn.") { try await services.inboxAPI().confirm(uuid) } } } label: {
                        busyLabel("confirm", "That’s right", systemImage: "hand.thumbsup")
                    }
                    .disabled(busy != nil)
                    .accessibilityLabel("That’s right: it is \(t.route?.label ?? "")")
                    .accessibilityIdentifier("inbox.confirm")
                }
                Button { fileAsOpen = true } label: { Label("File as…", systemImage: "folder") }
                    .disabled(busy != nil)
                    .accessibilityIdentifier("inbox.fileAs")
                if t.route == .enquiry, t.lead == nil {
                    Button {
                        Task { await file(d, as: .other, remember: t.contactEmail == nil ? nil : .sender) }
                    } label: {
                        busyLabel("route", "Not an enquiry", systemImage: "xmark.bubble")
                    }
                    .disabled(busy != nil)
                    .accessibilityIdentifier("inbox.notEnquiry")
                }
            }
        } header: {
            Text("How it was sorted")
        }
    }

    private func decidedByText(_ t: SmartInboxThread) -> String? {
        switch t.decidedBy {
        case "rules": return "Sorted by a rule"
        case "memory": return "You taught it this"
        case "ai":
            guard let confidence = t.routeConfidence else { return "Sorted by the AI" }
            return "Sorted by the AI · \(Int((confidence * 100).rounded()))% sure"
        case "human": return "Filed by you"
        default: return nil
        }
    }

    @ViewBuilder
    private func wantsSection(_ t: SmartInboxThread) -> some View {
        let wants = t.details?.wants
        let contact = t.details?.contact
        if (wants.map { !$0.isEmpty } ?? false) || (contact.map { !$0.isEmpty } ?? false) {
            Section("What they want") {
                if let wants {
                    if !wants.products.isEmpty { DetailRow(label: "Products or services", value: wants.products.joined(separator: ", ")) }
                    if let quantity = wants.quantity { DetailRow(label: "How many", value: quantity) }
                    if let date = wants.date { DetailRow(label: "When", value: date) }
                    if let postcode = wants.postcode { DetailRow(label: "Postcode", value: postcode) }
                    if let budget = wants.budget { DetailRow(label: "Budget", value: budget) }
                }
                if let contact {
                    if let name = contact.name { DetailRow(label: "Name", value: name) }
                    if let company = contact.company { DetailRow(label: "Company", value: company) }
                    if let phone = contact.phone { PhoneLinkRow(name: contact.name, phone: phone) }
                }
            }
        }
    }

    @ViewBuilder
    private func linkRow(_ link: SmartInboxLink) -> some View {
        let text = "\(link.typeLabel): \(link.label ?? "Open")"
        if let target = recordTarget(link) {
            NavigationLink(value: target) { Text(text) }
        } else if link.type == "supplier", session.permissions.can(.read, moduleName: "shop") {
            NavigationLink { ShopSuppliersListView() } label: { Text(text) }
        } else {
            Text(text)
        }
    }

    /// The record's own screen, when the person may see it.
    private func recordTarget(_ link: SmartInboxLink) -> RecordSearchTarget? {
        let p = session.permissions
        switch link.type {
        case "lead" where p.can(.read, moduleName: "crm_leads"): return .lead(link.uuid)
        case "account" where p.can(.read, moduleName: "crm_accounts"): return .crmAccount(link.uuid)
        case "order" where p.can(.read, moduleName: "shop"): return .shopOrder(link.uuid)
        case "purchase_order" where p.can(.read, moduleName: "purchase_orders"): return .purchaseOrder(link.uuid)
        default: return nil
        }
    }

    private func moreMenu(_ d: SmartInboxThreadDetail) -> some View {
        Menu {
            Button { fileAsOpen = true } label: { Label("File as…", systemImage: "folder") }
            if !d.thread.unread {
                Button {
                    Task { await run("unread", "Marked as unread.") { try await services.inboxAPI().markUnread(uuid) } }
                } label: { Label("Mark unread", systemImage: "envelope.badge") }
            }
        } label: {
            Label("More", systemImage: "ellipsis.circle")
        }
        .disabled(busy != nil)
        .accessibilityIdentifier("inbox.more")
    }

    private func busyLabel(_ key: String, _ title: String, systemImage: String) -> some View {
        HStack {
            Label(title, systemImage: systemImage)
            if busy == key { Spacer(); ProgressView() }
        }
        .frame(minHeight: 44)
    }

    // MARK: Actions

    private func load() async {
        do {
            detail = try await services.inboxAPI().thread(uuid)
            loadError = nil
        } catch {
            if detail == nil { loadError = error.asAPIError } else { feedback = .failed(error.asAPIError) }
        }
    }

    /// Runs an action; the answer is the conversation as it is now.
    private func run(_ key: String, _ done: String, _ call: () async throws -> SmartInboxThreadDetail) async {
        busy = key
        defer { busy = nil }
        do {
            detail = try await call()
            feedback = .done(done)
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func makeLead(_ d: SmartInboxThreadDetail) async {
        busy = "lead"
        defer { busy = nil }
        do {
            let updated = try await services.inboxAPI().makeLead(uuid)
            detail = updated
            feedback = .done("Lead made from this email. Tap “Open the lead” to work it.")
        } catch let error as APIError {
            if case .forbidden = error {
                feedback = .failed(ResourceService.problem(403, "You can’t make leads. Ask an owner or admin to give you access to Leads."))
            } else {
                feedback = .failed(error)
            }
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func file(_ d: SmartInboxThreadDetail, as route: SmartInboxRoute, remember: SmartInboxRemember?) async {
        busy = "route"
        defer { busy = nil }
        do {
            detail = try await services.inboxAPI().file(uuid, as: route, remember: remember)
            let email = d.thread.contactEmail ?? ""
            var text = "Filed as \(route.label)."
            switch remember {
            case .sender: text += " Mail from \(email) will go there from now on."
            case .domain: text += " Mail from everyone at \(SmartInboxDomains.business(email) ?? email) will go there from now on."
            case nil: break
            }
            feedback = .done(text)
            fileAsOpen = false
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func undoLead() async {
        await run("undo", "The lead was removed. The email stays here for you to decide.") {
            try await services.inboxAPI().undoLead(uuid)
        }
    }
}

/// One email: who, when, to whom, the text (long text folds), attachments by name.
struct SmartInboxMessageRow: View {
    let message: SmartInboxMessage
    @State private var open: Bool

    init(message: SmartInboxMessage, startsOpen: Bool) {
        self.message = message
        _open = State(initialValue: startsOpen)
    }

    private var text: String { (message.bodyText ?? "").replacingOccurrences(of: "\r\n", with: "\n").trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            VStack(alignment: .leading, spacing: 8) {
                if message.to != nil || message.cc != nil {
                    Text([message.to.map { "To: \($0)" }, message.cc.map { "Copy to: \($0)" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                }
                if message.imported { Label("Older mail", systemImage: "clock.arrow.circlepath").font(.wsCaption).foregroundStyle(.secondaryText) }
                if message.bodyRemoved {
                    Text("The text was removed after the retention period.").italic().foregroundStyle(.secondaryText)
                } else if text.isEmpty {
                    Text("This email has no text.").italic().foregroundStyle(.secondaryText)
                } else {
                    ExpandableText(text: text, lineLimit: 14)
                        .textSelection(.enabled)
                }
                if !message.attachments.isEmpty {
                    ForEach(Array(message.attachments.enumerated()), id: \.offset) { _, attachment in
                        Label("\(attachment.name ?? "Attachment")\(size(attachment.size))", systemImage: "paperclip")
                            .font(.wsFootnote).foregroundStyle(.secondaryText)
                    }
                }
                if message.aiStatus == "failed", let why = message.aiError {
                    Text(why).font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .padding(.top, 4)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(message.isOutgoing ? "You (\(message.sender))" : message.sender).font(.wsSubheadline.weight(.semibold))
                    Spacer()
                    if let when = Formatters.dateTime(message.receivedAt) { Text(when).font(.wsCaption).foregroundStyle(.secondaryText) }
                }
                if message.fromName != nil, let address = message.fromAddress {
                    Text(address).font(.wsCaption).foregroundStyle(.secondaryText)
                }
                if message.senderVerified {
                    Label("Verified sender", systemImage: "checkmark.seal.fill")
                        .font(.wsCaption).foregroundStyle(Tone.success.textColor)
                        .accessibilityHint("The sender’s email provider confirmed this email really came from this address.")
                }
                if !open, !text.isEmpty {
                    Text(text).font(.wsCaption).foregroundStyle(.secondaryText).lineLimit(2)
                }
            }
        }
    }

    private func size(_ bytes: Int?) -> String {
        guard let bytes, bytes > 0 else { return "" }
        if bytes < 1024 { return " · \(bytes) B" }
        if bytes < 1024 * 1024 { return " · \(bytes / 1024) KB" }
        return String(format: " · %.1f MB", Double(bytes) / 1_048_576)
    }
}

/// "File as…": pick where it belongs, and optionally teach it for next time.
struct SmartInboxFileAsSheet: View {
    let thread: SmartInboxThread
    let save: (SmartInboxRoute, SmartInboxRemember?) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var route: SmartInboxRoute?
    @State private var rememberSender = false
    @State private var rememberDomain = false
    @State private var saving = false

    private var domain: String? { SmartInboxDomains.business(thread.contactEmail) }

    var body: some View {
        Form {
            Section {
                ForEach(SmartInboxRoute.allCases) { option in
                    Button { route = option } label: {
                        HStack(spacing: 12) {
                            Image(systemName: option.systemImage).foregroundStyle(option.tone.textColor).frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.label).foregroundStyle(Color.primary)
                                Text(option.help).font(.wsFootnote).foregroundStyle(.secondaryText)
                            }
                            Spacer()
                            if route == option { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityAddTraits(route == option ? .isSelected : [])
                    .accessibilityIdentifier("inbox.fileAs.\(option.rawValue)")
                }
            } header: {
                Text("Where does it belong?")
            }
            if let email = thread.contactEmail {
                Section {
                    Toggle(isOn: $rememberSender) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Always file mail from this sender here")
                            Text(email).font(.wsFootnote).foregroundStyle(.secondaryText)
                        }
                    }
                    .onChange(of: rememberSender) { _, on in if on { rememberDomain = false } }
                    if let domain {
                        Toggle(isOn: $rememberDomain) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("…and everyone at their company")
                                Text("Anyone with an @\(domain) address.").font(.wsFootnote).foregroundStyle(.secondaryText)
                            }
                        }
                        .onChange(of: rememberDomain) { _, on in if on { rememberSender = false } }
                    }
                } footer: {
                    Text("It learns from this: next time it files their mail straight away, without the AI.")
                }
            }
        }
        .navigationTitle("File as…")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    guard let route else { return }
                    saving = true
                    Task {
                        await save(route, rememberDomain ? .domain : rememberSender ? .sender : nil)
                        saving = false
                    }
                } label: {
                    if saving { ProgressView() } else { Text("File it") }
                }
                .disabled(route == nil || saving)
                .accessibilityIdentifier("inbox.fileAs.save")
            }
        }
        .onAppear { route = route ?? thread.route }
    }
}
