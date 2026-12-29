import SwiftUI

/// One conversation: whose turn it is and by when, how it was sorted and why, the AI's summary and suggested next
/// step (with the sentence from the email that backs it), what the person wants, warnings, the records it is filed
/// on, the emails themselves (plain text, never HTML) with their files, and notes for the team.
/// The actions: reply, reply all, forward (each waits out the undo time before it goes), ask the AI for a draft,
/// give it to someone, snooze, file it, make a lead, done. Only a person pressing Send sends anything.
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
    /// Phase 2: writing, the undo window, the team.
    @State private var composing: SmartInboxComposeState?
    @State private var pending: [SmartInboxPendingSend] = []
    @State private var undoing: String?
    @State private var members: [SmartInboxPerson] = []
    @State private var mailboxes: [SmartInboxMailbox] = []
    @State private var noteText = ""
    @State private var removingNote: SmartInboxNote?
    @State private var removingOutbox: SmartInboxOutboxItem?
    @State private var snoozePicking = false
    @State private var previewURL: URL?
    @State private var opening: String?

    private var canUpdate: Bool { session.permissions.can(.update, moduleName: SmartInboxAPI.module) }
    private var canManage: Bool { session.permissions.can(.manage, moduleName: SmartInboxAPI.module) }
    private var canMakeLead: Bool { canUpdate && session.permissions.can(.create, moduleName: "crm_leads") }
    /// Phase 3: recording a bill also needs purchase orders.
    private var canRecordBills: Bool { canUpdate && session.permissions.can(.update, moduleName: "purchase_orders") }
    private var canOpenPOs: Bool { session.permissions.can(.read, moduleName: "purchase_orders") }
    private var me: String? { session.user?.uuid }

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
        // On the List itself: after the insets it would replace the ids of the bars inside them.
        .accessibilityIdentifier("inbox.thread")
        .overlay { if detail == nil, loadError == nil { SkeletonList(rows: 4) } }
        .safeAreaInset(edge: .top, spacing: 0) { FeedbackBar(feedback: feedback) }
        .safeAreaInset(edge: .bottom, spacing: 0) { sendingBars }
        .navigationTitle(detail?.thread.title ?? "Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .task { await loadTeam() }
        .task(id: draftPollKey) { await pollDraft() }
        .task(id: billPollKey) { await pollBills() }
        .task(id: sendingItems.isEmpty) { await watchSends() }
        .wsRefreshable { await load() }
        .toolbar { if let detail, canUpdate { ToolbarItem(placement: .primaryAction) { moreMenu(detail) } } }
        .quickLookPreview($previewURL)
        .sheet(item: Binding(get: { composing.map(ComposeSheet.init) }, set: { if $0 == nil { composing = nil } })) { sheet in
            NavigationStack {
                SmartInboxComposer(state: sheet.state, detail: detail, mailboxes: mailboxes) { queued, sent in
                    queuedSend(queued, sent)
                }
            }
        }
        .sheet(isPresented: $snoozePicking) {
            NavigationStack {
                SmartInboxSnoozeSheet { date in
                    await run("snooze", "Snoozed until \(SmartInboxThread.when(date)). It comes back by itself then.") {
                        try await services.inboxAPI().snooze(uuid, until: date)
                    }
                    snoozePicking = false
                }
            }
        }
        .confirmationDialog("Remove this note?", isPresented: Binding(get: { removingNote != nil }, set: { if !$0 { removingNote = nil } }),
                            titleVisibility: .visible, presenting: removingNote) { note in
            Button("Remove the note", role: .destructive) { Task { await deleteNote(note) } }
            Button("Keep it", role: .cancel) {}
        } message: { _ in
            Text("The note is removed for everyone.")
        }
        .confirmationDialog("Remove this email?", isPresented: Binding(get: { removingOutbox != nil }, set: { if !$0 { removingOutbox = nil } }),
                            titleVisibility: .visible, presenting: removingOutbox) { item in
            Button("Remove it", role: .destructive) { Task { await removeOutbox(item) } }
            Button("Keep it", role: .cancel) {}
        } message: { _ in
            Text("It wasn’t sent. Removing it throws it away.")
        }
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
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ d: SmartInboxThreadDetail) -> some View {
        let t = d.thread
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(t.title).font(.wsHeadline)
                Text(fromLine(t)).font(.wsSubheadline).foregroundStyle(.secondaryText)
                if let line = t.stateLine() {
                    Label(line.text, systemImage: line.systemImage)
                        .font(.wsFootnote.weight(.medium))
                        .foregroundStyle(line.tone.textColor)
                        .accessibilityIdentifier("inbox.state")
                }
                if let assignee = t.assignee {
                    Label(assignee.uuid == me ? "Given to you" : "Given to \(assignee.displayName)", systemImage: "person.crop.circle")
                        .font(.wsFootnote)
                        .foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("inbox.assignee")
                }
            }
            .padding(.vertical, 2)
            .accessibilityElement(children: .combine)
            if canUpdate {
                replyRow(d)
                actionRow(d)
            }
        }

        if let lead = t.lead, session.permissions.can(.read, moduleName: "crm_leads") {
            leadStrip(lead)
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

        // First, so a changed-bank-details warning is seen before anything else (as on the web).
        billsSection(d)
        ackSection(d)
        draftSection(d)
        outboxSection(d)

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
                SmartInboxMessageRow(message: message, startsOpen: index >= d.messages.count - 2, opening: opening) { file, offset in
                    Task { await openAttachment(message, file, offset: offset) }
                }
            }
        } header: {
            Text(d.messages.count == 1 ? "The email" : "The emails (\(d.messages.count))")
        }

        notesSection(d)
    }

    // MARK: Phase 2 sections

    /// Reply, reply all, forward; or why this conversation can't be answered from here.
    @ViewBuilder
    private func replyRow(_ d: SmartInboxThreadDetail) -> some View {
        if let reply = d.reply {
            if reply.canSend {
                HStack(spacing: 8) {
                    replyButton(.reply, d)
                    if reply.replyAllAddsPeople { replyButton(.replyAll, d) }
                    replyButton(.forward, d)
                }
                .padding(.vertical, 2)
            } else if let why = reply.whyNot?.trimmedOrNil {
                Label(why, systemImage: "exclamationmark.triangle")
                    .font(.wsFootnote)
                    .foregroundStyle(Tone.warning.textColor)
                    .accessibilityIdentifier("inbox.cantReply")
            }
        }
    }

    private func replyButton(_ mode: SmartInboxSendMode, _ d: SmartInboxThreadDetail) -> some View {
        Button { composing = SmartInboxCompose.prefill(d, mode: mode) } label: {
            Label(mode.title, systemImage: mode.systemImage)
                .font(.wsSubheadline.weight(.medium))
                .frame(maxWidth: .infinity, minHeight: 36)
        }
        .buttonStyle(.bordered)
        .disabled(busy != nil)
        .accessibilityIdentifier("inbox.\(mode.rawValue)")
    }

    @ViewBuilder
    private func draftSection(_ d: SmartInboxThreadDetail) -> some View {
        let canAsk = canUpdate && (d.reply?.canSend ?? false)
        if d.draft != nil || canAsk {
            Section {
                SmartInboxDraftCard(draft: d.draft, canAsk: canAsk, asking: busy == "draft") { instructions in
                    Task { await askDraft(instructions) }
                } use: {
                    var state = SmartInboxCompose.prefill(d, mode: .reply)
                    if let text = d.draft?.text { state.text = text; state.draftText = text }
                    composing = state
                }
            } header: {
                Text("AI draft")
            }
        }
    }

    /// Emails failed or on their way (this person's own queued ones are in the sending bar at the bottom).
    @ViewBuilder
    private func outboxSection(_ d: SmartInboxThreadDetail) -> some View {
        // Not the person's own queued send (the undo bar has it), nor AutoPilot's thank-you (its own row has Stop it).
        let shown = d.outbox.filter { !$0.isMyQueuedSend && !($0.autopilot && $0.isQueued) }
        if !shown.isEmpty {
            Section("Sending") {
                ForEach(shown) { item in
                    SmartInboxOutboxRow(item: item, canAct: canUpdate && (item.mine || canManage), busy: busy == "outbox:\(item.uuid)") {
                        Task { await retryOutbox(item) }
                    } remove: {
                        removingOutbox = item
                    }
                }
            }
        }
    }

    // MARK: Phase 3 sections

    /// AutoPilot's thank-you email, waiting to go: anyone who can act on the inbox can stop it.
    @ViewBuilder
    private func ackSection(_ d: SmartInboxThreadDetail) -> some View {
        if let ack = d.pendingAck {
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.ackLine(ack, name: d.thread.contactName)).font(.wsSubheadline)
                        Text("It’s the thank-you email from Inbox settings, and nothing else. Stop it if you’d rather answer "
                             + "yourself.")
                            .font(.wsFootnote).foregroundStyle(.secondaryText)
                    }
                } icon: { Image(systemName: "paperplane.circle") }
                if canUpdate {
                    Button(role: .destructive) { Task { await stopAck(ack) } } label: {
                        busyLabel("ack", "Stop it", systemImage: "stop.circle")
                    }
                    .disabled(busy != nil)
                    .accessibilityIdentifier("inbox.ack.stop")
                }
            } header: {
                Text("AutoPilot")
            }
        }
    }

    /// "AutoPilot will thank Sarah at 10:05, and say when you'll reply."
    static func ackLine(_ ack: SmartInboxOutboxItem, name: String?, now: Date = Date()) -> String {
        let who = name?.trimmedOrNil.flatMap { $0.split(separator: " ").first.map(String.init) } ?? "them"
        var when = "in a moment"
        if let at = ack.sendAfter, at > now { when = "at \(at.formatted(date: .omitted, time: .shortened))" }
        return "AutoPilot will thank \(who) \(when), and say when you’ll reply."
    }

    /// Bills read from the PDFs on this conversation: record one on a purchase order, or say it isn't one.
    @ViewBuilder
    private func billsSection(_ d: SmartInboxThreadDetail) -> some View {
        if !d.bills.isEmpty {
            Section {
                ForEach(d.bills) { bill in
                    SmartInboxBillCard(bill: bill, canUpdate: canUpdate, canRecord: canRecordBills, canOpenPO: canOpenPOs) { body in
                        let saved = try await services.inboxAPI().recordBill(bill.uuid, body)
                        let order = bill.choices.first { $0.uuid == body.poUuid }?.number ?? "the purchase order"
                        let number = saved.fields?.number ?? bill.fields?.number
                        feedback = .done("Recorded\(number.map { " \($0)" } ?? "") on \(order). The PDF is on the purchase order.")
                        await load()
                    } dismiss: {
                        try await services.inboxAPI().dismissBill(bill.uuid)
                        feedback = .done("Marked as not a bill to record.")
                        await load()
                    } retry: {
                        try await services.inboxAPI().retryBill(bill.uuid)
                        feedback = .done("Reading it again. It shows here in a moment.")
                        await load()
                    }
                    .id("\(bill.uuid):\(bill.status)")
                }
            } header: {
                Text(d.bills.count == 1 ? "Bill" : "Bills (\(d.bills.count))")
            } footer: {
                Text("Nothing is recorded by itself. Recording puts the PDF on the purchase order as its invoice.")
            }
        }
    }

    @ViewBuilder
    private func notesSection(_ d: SmartInboxThreadDetail) -> some View {
        if canUpdate || !d.notes.isEmpty {
            Section {
                ForEach(d.notes) { note in
                    SmartInboxNoteRow(note: note)
                        .contextMenu {
                            if canUpdate, note.mine || canManage {
                                Button(role: .destructive) { removingNote = note } label: { Label("Remove the note", systemImage: "trash") }
                            }
                        }
                        .swipeActions {
                            if canUpdate, note.mine || canManage {
                                Button(role: .destructive) { removingNote = note } label: { Label("Remove", systemImage: "trash") }
                            }
                        }
                }
                if canUpdate {
                    TextField("Add a note for your team", text: $noteText, axis: .vertical)
                        .lineLimit(1...6)
                        .accessibilityIdentifier("inbox.note.text")
                    if noteText.trimmedOrNil != nil {
                        Button { Task { await addNote() } } label: {
                            HStack {
                                Label("Add the note", systemImage: "note.text.badge.plus")
                                if busy == "note" { Spacer(); ProgressView() }
                            }
                            .frame(minHeight: 44)
                        }
                        .disabled(busy != nil)
                        .accessibilityIdentifier("inbox.note.add")
                    }
                }
            } header: {
                Text("Notes for your team")
            } footer: {
                Text("Only people in your workspace see notes. They’re never sent to the customer.")
            }
        }
    }

    /// The undo window for each email this person just sent from here (or left queued earlier).
    @ViewBuilder
    private var sendingBars: some View {
        let bars = sendingItems
        if !bars.isEmpty {
            VStack(spacing: 0) {
                ForEach(bars, id: \.uuid) { bar in
                    SmartInboxSendingBar(label: bar.label, deadline: bar.deadline, undoing: undoing == bar.uuid) {
                        Task { await undoSend(bar.uuid) }
                    }
                }
            }
        }
    }

    private struct SendingItem { let uuid: String; let label: String; let deadline: Date }

    /// Just sent (the local countdown) plus this person's queued emails the server knows about.
    private var sendingItems: [SendingItem] {
        var items = pending.map { SendingItem(uuid: $0.outboxUuid, label: $0.label, deadline: $0.deadline) }
        let known = Set(items.map(\.uuid))
        for item in detail?.outbox ?? [] where item.isMyQueuedSend && !known.contains(item.uuid) {
            items.append(SendingItem(uuid: item.uuid, label: "To \(item.recipients)", deadline: item.sendAfter ?? Date()))
        }
        return items
    }

    private func fromLine(_ t: SmartInboxThread) -> String {
        var line = "From \(t.senderName)"
        if t.contactName != nil, let email = t.contactEmail { line += " <\(email)>" }
        if let box = t.mailbox, let name = box.name { line += " · to \(name)" }
        return line
    }

    /// The lead this conversation belongs to: its stage, its one next step, and the way to it.
    private func leadStrip(_ lead: SmartInboxLeadRef) -> some View {
        Section {
            NavigationLink(value: RecordSearchTarget.lead(lead.uuid)) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Label(lead.name ?? "The lead", systemImage: "person.crop.circle.badge.checkmark")
                            .font(.wsSubheadline.weight(.semibold))
                        if let stage = lead.stageLabel {
                            StatusBadge(text: stage, systemImage: "flag", tone: .info)
                        }
                    }
                    if let next = lead.next {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            if next.late { StatusBadge(text: "Late", systemImage: "exclamationmark.circle.fill", tone: .danger) }
                            Text("Next: \(next.title)").font(.wsSubheadline)
                        }
                    }
                    Text("Open the lead").font(.wsFootnote.weight(.semibold)).foregroundStyle(Tone.brand.textColor)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier("inbox.openLead")
        } header: {
            Text("Lead")
        }
    }

    /// The main actions: make a lead, done (or back to the inbox), undo a CoPilot lead.
    @ViewBuilder
    private func actionRow(_ d: SmartInboxThreadDetail) -> some View {
        let t = d.thread
        // A conversation with a lead has the lead's strip under the title (`leadStrip`).
        if t.lead == nil, canMakeLead, t.contactEmail != nil, t.route != .bill, t.route != .spam {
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
                // A person's filing already names them in the reason ("Filed by Ruth Fernley."), so don't say it twice.
                if !(t.decidedBy == "human" && t.routeReason != nil), let who = decidedByText(t) {
                    Text(who).font(.wsFootnote).foregroundStyle(.secondaryText)
                }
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
        case "human": return "Filed by a person"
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
            if d.reply?.canSend ?? false {
                Button { composing = SmartInboxCompose.prefill(d, mode: .forward) } label: {
                    Label("Forward", systemImage: SmartInboxSendMode.forward.systemImage)
                }
            }
            assignMenu(d)
            snoozeMenu(d)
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

    /// Give it to someone who can see the inbox (they're told), take it yourself, or give it back.
    @ViewBuilder
    private func assignMenu(_ d: SmartInboxThreadDetail) -> some View {
        let current = d.thread.assignee?.uuid
        Menu {
            if let me, current != me {
                Button { Task { await assign(me, name: "you") } } label: { Label("Me", systemImage: "person.fill") }
            }
            ForEach(members.filter { $0.uuid != me }) { person in
                Button { Task { await assign(person.uuid, name: person.displayName) } } label: {
                    if person.uuid == current { Label(person.displayName, systemImage: "checkmark") } else { Text(person.displayName) }
                }
            }
            if current != nil {
                Button(role: .destructive) { Task { await assign(nil, name: nil) } } label: { Label("Nobody", systemImage: "person.slash") }
            }
        } label: {
            Label(current == nil ? "Give to…" : "Give to someone else…", systemImage: "person.crop.circle.badge.plus")
        }
        .accessibilityIdentifier("inbox.assign")
    }

    @ViewBuilder
    private func snoozeMenu(_ d: SmartInboxThreadDetail) -> some View {
        if d.thread.isSnoozed {
            Button {
                Task { await run("snooze", "Back in your inbox.") { try await services.inboxAPI().unsnooze(uuid) } }
            } label: { Label("Bring it back now", systemImage: "sun.max") }
        } else if !d.thread.isDone {
            Menu {
                ForEach(SmartInboxSnoozePreset.allCases) { preset in
                    Button { Task { await snooze(preset) } } label: { Label(preset.label, systemImage: preset.systemImage) }
                }
                Button { snoozePicking = true } label: { Label("Choose a day and time…", systemImage: "calendar.badge.clock") }
            } label: {
                Label("Snooze", systemImage: "moon.zzz")
            }
            .accessibilityIdentifier("inbox.snooze")
        }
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
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            if detail == nil { loadError = apiError } else { feedback = .failed(apiError) }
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

    // MARK: Phase 2 actions

    /// Who it can be given to, and the mailboxes (their signatures), once per visit.
    private func loadTeam() async {
        guard canUpdate else { return }
        async let people = services.inboxAPI().members()
        async let summary = services.inboxAPI().summary()
        members = (try? await people) ?? []
        mailboxes = (try? await summary)?.mailboxes ?? []
    }

    private func queuedSend(_ queued: SmartInboxQueued, _ state: SmartInboxComposeState) {
        composing = nil
        let send = SmartInboxPendingSend(queued, state: state)
        pending.removeAll { $0.outboxUuid == send.outboxUuid }
        pending.append(send)
        feedback = queued.undoSeconds > 0 ? .none : .done("Sent.")
        Task { await load() }
    }

    private func undoSend(_ outbox: String) async {
        undoing = outbox
        defer { undoing = nil }
        let snapshot = pending.first { $0.outboxUuid == outbox }?.snapshot
        do {
            let back = try await services.inboxAPI().undo(outbox: outbox)
            pending.removeAll { $0.outboxUuid == outbox }
            var state = SmartInboxCompose.restore(back, threadUuid: uuid)
            // The server keeps the text; the messageUuid answered and the draft words only live here.
            if let snapshot {
                state.messageUuid = snapshot.messageUuid
                if back.draft != nil { state.draftText = snapshot.draftText }
            }
            feedback = .none
            await load()
            composing = state
        } catch {
            pending.removeAll { $0.outboxUuid == outbox }
            feedback = .failed(error.asAPIError)
            await load()
        }
    }

    /// When an undo window ends, look again a moment later: by then it has gone (or failed, and says so). If the
    /// server's sender hasn't got to it yet, keep looking every few seconds for a minute.
    private func watchSends() async {
        var late = 0
        while !Task.isCancelled, late < 20 {
            guard let next = sendingItems.map(\.deadline).min() else { return }
            if next < Date() { late += 1 }
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 3))
            guard !Task.isCancelled else { return }
            pending.removeAll { $0.deadline.addingTimeInterval(2) < Date() }
            await load()
        }
    }

    private var draftPollKey: String { detail?.draft?.isWorking == true ? "working:\(detail?.draft?.at?.timeIntervalSince1970 ?? 0)" : "idle" }

    /// While the AI writes, look every few seconds (for up to two minutes).
    private func pollDraft() async {
        guard detail?.draft?.isWorking == true else { return }
        for _ in 0..<40 {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            if let fresh = try? await services.inboxAPI().thread(uuid) {
                detail = fresh
                if fresh.draft?.isWorking != true { return }
            }
        }
    }

    private func askDraft(_ instructions: String?) async {
        await run("draft", "Writing a draft. It shows here in a moment.") {
            try await services.inboxAPI().requestDraft(uuid, instructions: instructions)
        }
    }

    private func stopAck(_ item: SmartInboxOutboxItem) async {
        busy = "ack"
        defer { busy = nil }
        do {
            try await services.inboxAPI().stopAck(outbox: item.uuid)
            feedback = .done("Stopped. AutoPilot won’t send it, so answer them yourself.")
            await load()
        } catch {
            feedback = .failed(error.asAPIError)
            await load()
        }
    }

    private var billPollKey: String { detail?.bills.contains(where: \.isWorking) == true ? "reading" : "idle" }

    /// While a bill is being read, look every few seconds (for up to two minutes).
    private func pollBills() async {
        guard detail?.bills.contains(where: \.isWorking) == true else { return }
        for _ in 0..<40 {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            if let fresh = try? await services.inboxAPI().thread(uuid) {
                detail = fresh
                if !fresh.bills.contains(where: \.isWorking) { return }
            }
        }
    }

    private func retryOutbox(_ item: SmartInboxOutboxItem) async {
        busy = "outbox:\(item.uuid)"
        defer { busy = nil }
        do {
            try await services.inboxAPI().retry(outbox: item.uuid)
            feedback = .done("Sending it again.")
            await load()
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func removeOutbox(_ item: SmartInboxOutboxItem) async {
        busy = "outbox:\(item.uuid)"
        defer { busy = nil }
        do {
            try await services.inboxAPI().remove(outbox: item.uuid)
            feedback = .done("Removed. It wasn’t sent.")
            await load()
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func assign(_ user: String?, name: String?) async {
        let text = user == nil ? "Nobody has it now." : (user == me ? "It’s yours now." : "Given to \(name ?? "them"). They’ve been told.")
        await run("assign", text) { try await services.inboxAPI().assign(uuid, to: user) }
    }

    private func snooze(_ preset: SmartInboxSnoozePreset) async {
        busy = "snooze"
        defer { busy = nil }
        do {
            let updated = try await services.inboxAPI().snooze(uuid, preset: preset)
            detail = updated
            feedback = .done("Snoozed until \(SmartInboxThread.when(updated.thread.snoozedUntil)). It comes back by itself then.")
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func addNote() async {
        guard let text = noteText.trimmedOrNil else { return }
        guard text.count <= SmartInboxNote.limit else {
            feedback = .failed(ResourceService.problem(422, "A note can be 5,000 characters at most."))
            return
        }
        busy = "note"
        defer { busy = nil }
        do {
            _ = try await services.inboxAPI().addNote(uuid, body: text)
            noteText = ""
            feedback = .done("Note added. Only your team sees it.")
            await load()
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func deleteNote(_ note: SmartInboxNote) async {
        do {
            try await services.inboxAPI().deleteNote(note.uuid)
            feedback = .done("Note removed.")
            await load()
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    /// Fetch the file from the mailbox, save it, and open it with Quick Look (never as a web page).
    private func openAttachment(_ message: SmartInboxMessage, _ file: SmartInboxAttachment, offset: Int) async {
        let index = file.index ?? offset
        let key = "\(message.uuid):\(index)"
        guard opening == nil else { return }
        opening = key
        defer { opening = nil }
        do {
            let (data, name) = try await services.inboxAPI().attachment(message: message.uuid, index: index)
            previewURL = try SmartInboxFiles.save(data, name: name ?? file.name, fallback: "Attachment \(index + 1)", message: message.uuid)
        } catch let error as APIError {
            feedback = .failed(error)
        } catch {
            feedback = .failed(ResourceService.problem(500, "That file couldn’t be saved on this device. Try again."))
        }
    }
}

/// The composer's sheet item.
private struct ComposeSheet: Identifiable {
    let state: SmartInboxComposeState
    var id: String { "\(state.mode.rawValue)|\(state.threadUuid ?? "")|\(state.restored)" }
}

/// One email: who, when, to whom, the text (long text folds), and its files (tap one to open it).
struct SmartInboxMessageRow: View {
    let message: SmartInboxMessage
    /// "message:index" of the file being fetched.
    var opening: String?
    var openFile: ((SmartInboxAttachment, Int) -> Void)?
    @State private var open: Bool

    init(message: SmartInboxMessage, startsOpen: Bool, opening: String? = nil,
         openFile: ((SmartInboxAttachment, Int) -> Void)? = nil) {
        self.message = message
        self.opening = opening
        self.openFile = openFile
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
                    ForEach(Array(message.attachments.enumerated()), id: \.offset) { offset, attachment in
                        fileRow(attachment, offset: offset)
                    }
                }
                if message.sentByAutoPilot {
                    Label("Sent by AutoPilot: the thank-you email from Inbox settings", systemImage: "paperplane.circle")
                        .font(.wsCaption).foregroundStyle(.secondaryText)
                        .accessibilityIdentifier("inbox.message.autopilot")
                } else if message.isOutgoing, let sentBy = message.sentBy {
                    Label("Sent from OpsAPI by \(sentBy.displayName)", systemImage: "paperplane")
                        .font(.wsCaption).foregroundStyle(.secondaryText)
                }
                if message.aiStatus == "failed", let why = message.aiError {
                    Text(why).font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .padding(.top, 4)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(message.sentByAutoPilot ? "AutoPilot (\(message.sender))" : message.isOutgoing ? "You (\(message.sender))"
                         : message.sender).font(.wsSubheadline.weight(.semibold))
                    Spacer()
                    if let when = Formatters.dateTime(message.receivedAt) { Text(when).font(.wsCaption).foregroundStyle(.secondaryText) }
                }
                if message.fromName != nil, let address = message.fromAddress {
                    Text(address).font(.wsCaption).foregroundStyle(.secondaryText)
                }
                // Only theirs: the badge says the other side really sent it, which says nothing on our own email.
                if message.nameShowsOtherAddress, !message.isOutgoing {
                    Label("The name shows a different address", systemImage: "exclamationmark.triangle.fill")
                        .font(.wsCaption).foregroundStyle(Tone.warning.textColor)
                        .accessibilityHint("The name on this email contains an email address that isn’t the one it came from.")
                        .accessibilityIdentifier("inbox.message.nameSpoof")
                } else if message.senderVerified, !message.isOutgoing {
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

    @ViewBuilder
    private func fileRow(_ attachment: SmartInboxAttachment, offset: Int) -> some View {
        let label = "\(attachment.title)\(size(attachment.size))"
        if let openFile {
            Button { openFile(attachment, offset) } label: {
                HStack {
                    Label(label, systemImage: "paperclip").font(.wsFootnote).multilineTextAlignment(.leading)
                    Spacer()
                    if opening == "\(message.uuid):\(attachment.index ?? offset)" { ProgressView() }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .disabled(opening != nil)
            .accessibilityHint("Opens the file")
            .accessibilityIdentifier("inbox.attachment.\(attachment.index ?? offset)")
        } else {
            Label(label, systemImage: "paperclip").font(.wsFootnote).foregroundStyle(.secondaryText)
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
