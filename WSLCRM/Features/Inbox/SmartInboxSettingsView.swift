import SwiftUI

/// Inbox settings: how much it does by itself, replying (the undo time, reply deadlines, AI drafts and what they may
/// say), the AI and its daily budget, alerts and privacy, what it has learned, and each mailbox (its signature,
/// bringing in older mail). Read-only without `inbox` manage.
struct SmartInboxSettingsView: View {
    let canManage: Bool
    let summary: SmartInboxSummary?
    var onSaved: () -> Void = {}
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var bundle: SmartInboxSettingsBundle?
    @State private var form = SmartInboxSettings()
    @State private var budget = ""
    @State private var dailyMax = ""
    @State private var retention = ""
    @State private var blocked = ""
    @State private var rules: [SmartInboxMemoryRule] = []
    @State private var loadError: APIError?
    @State private var feedback: Feedback = .none
    @State private var saving = false
    @State private var importing: String?
    @State private var forgetting: SmartInboxMemoryRule?

    var body: some View {
        Form {
            if let loadError, bundle == nil {
                Section { InlineErrorRow(error: loadError) { Task { await load() } } }
            }
            if !feedback.isNone { Section { FeedbackRow(feedback: feedback) } }
            if bundle != nil {
                if !canManage {
                    Section {
                        Text("Only an owner or admin can change these settings.").font(.wsFootnote).foregroundStyle(.secondaryText)
                    }
                }
                modeSection
                if bundle?.autopilot != nil { thankYouSection }
                repliesSection
                aiSection
                privacySection
                billsBriefingSection
                learnedSection
                mailboxesSection
            }
        }
        .overlay { if bundle == nil, loadError == nil { SkeletonList(rows: 5) } }
        .disabled(saving)
        .navigationTitle("Inbox settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .toolbar {
            ToolbarItem(placement: .wsCancel) { Button(canManage ? "Cancel" : "Close") { dismiss() } }
            if canManage {
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Save") } }
                        .disabled(bundle == nil || saving)
                        .accessibilityIdentifier("inbox.settings.save")
                }
            }
        }
        .confirmationDialog("Forget this rule?", isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            titleVisibility: .visible, presenting: forgetting) { rule in
            Button("Forget it", role: .destructive) { Task { await forget(rule) } }
            Button("Keep it", role: .cancel) {}
        } message: { rule in
            Text("Mail from \(rule.who.lowercasedFirst) will be sorted again from scratch.")
        }
    }

    // MARK: Sections

    private var modeSection: some View {
        Section {
            Picker("How much it does by itself", selection: $form.mode) {
                ForEach(bundle?.openModes ?? ["pilot", "copilot"], id: \.self) { mode in
                    Text(Self.modeName(mode)).tag(mode)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .disabled(!canManage)
            .accessibilityIdentifier("inbox.settings.mode")
            if let progress = bundle?.autopilot {
                Text(progress.text)
                    .font(.wsFootnote)
                    .foregroundStyle(.secondaryText)
                    .accessibilityIdentifier("inbox.settings.autopilot")
            }
        } header: {
            Text("How much it does by itself")
        } footer: {
            Text(Self.modeFooter(form.mode))
        }
    }

    static func modeName(_ mode: String) -> String {
        switch mode {
        case "copilot": "CoPilot"
        case "autopilot": "AutoPilot"
        default: "Pilot"
        }
    }

    static func modeFooter(_ mode: String) -> String {
        switch mode {
        case "copilot":
            "CoPilot: a clear enquiry from a verified sender becomes a lead by itself. Bills and anything unsure still "
                + "wait for you. It never sends an email by itself."
        case "autopilot":
            "AutoPilot: everything CoPilot does, and it sends one email by itself: your thank-you email below, to a "
                + "new enquiry, in working hours. Anyone can stop it before it goes. Replies are always yours."
        default:
            "Pilot: watch only. Everything is sorted and suggested; you do every action. Start here for a week."
        }
    }

    /// AutoPilot's only email: the business's own words, with the reply time filled in by code.
    private var thankYouSection: some View {
        Section {
            Toggle(isOn: $form.autosend) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Thank new enquiries by email")
                    Text("Only in AutoPilot. Once per conversation, never to the same person twice in a week.")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .disabled(!canManage)
            .accessibilityIdentifier("inbox.settings.autosend")
            if form.autosend {
                VStack(alignment: .leading, spacing: 4) {
                    Text("The thank-you email")
                    TextField("Hi {first_name}, thank you…", text: $form.ackText, axis: .vertical)
                        .lineLimit(3...8)
                        .disabled(!canManage)
                        .accessibilityIdentifier("inbox.settings.ackText")
                    if let problem = SmartInboxAck.problem(form.ackText) {
                        Text(problem).font(.wsFootnote).foregroundStyle(Tone.danger.textColor)
                            .accessibilityIdentifier("inbox.settings.ackProblem")
                    } else {
                        Text("Sarah would read: \(SmartInboxAck.preview(form.ackText))")
                            .font(.wsFootnote).foregroundStyle(.secondaryText)
                            .accessibilityIdentifier("inbox.settings.ackPreview")
                    }
                }
                Stepper(value: $form.ackDelayMinutes, in: 1...60) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(form.ackDelayMinutes == 1 ? "Wait 1 minute first" : "Wait \(form.ackDelayMinutes) minutes first")
                        Text("Time for someone to stop it, or to answer properly instead.")
                            .font(.wsFootnote).foregroundStyle(.secondaryText)
                    }
                }
                .disabled(!canManage)
                .accessibilityIdentifier("inbox.settings.ackDelay")
            }
        } header: {
            Text("Thank-you email")
        } footer: {
            Text("{first_name} becomes their first name and {reply_by} when you’ll reply, from your reply time and working "
                + "hours. No links, so it can’t be mistaken for spam.")
        }
    }

    private var billsBriefingSection: some View {
        Section {
            Toggle(isOn: $form.billsEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Read bills from PDFs")
                    Text("Suppliers’ invoices are read and matched to a purchase order. A person always records them.")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .disabled(!canManage)
            .accessibilityIdentifier("inbox.settings.bills")
            Toggle(isOn: $form.briefingEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Morning briefings for the team")
                    Text("Each person can choose their own time, or switch theirs off.")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .disabled(!canManage)
            .accessibilityIdentifier("inbox.settings.briefing")
            NavigationLink { SmartInboxBriefingSettingsView() } label: {
                Label("My morning briefing", systemImage: "sun.max").frame(minHeight: 44)
            }
            .accessibilityIdentifier("inbox.settings.myBriefing")
            NavigationLink(value: NativeScreenRoute(SmartInboxAPI.measuresScreen)) {
                Label("How the inbox is doing", systemImage: "chart.xyaxis.line").frame(minHeight: 44)
            }
        } header: {
            Text("Bills and briefings")
        }
    }

    private var repliesSection: some View {
        Section {
            Stepper(value: $form.undoSeconds, in: 0...30) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(form.undoSeconds == 0 ? "Send straight away" : "Wait \(form.undoSeconds) seconds before sending")
                    Text("Time to press Undo after Send.").font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .disabled(!canManage)
            .accessibilityIdentifier("inbox.settings.undo")
            Picker("Answer enquiries within", selection: $form.replyEnquiryMinutes) {
                ForEach(Self.targetChoices(including: form.replyEnquiryMinutes, from: [30, 60, 120, 240, 0]), id: \.self) { minutes in
                    Text(Self.targetLabel(minutes)).tag(minutes)
                }
            }
            .disabled(!canManage)
            Picker("Answer everyone else within", selection: $form.replyOtherMinutes) {
                ForEach(Self.targetChoices(including: form.replyOtherMinutes, from: [120, 240, 480, 0]), id: \.self) { minutes in
                    Text(Self.targetLabel(minutes)).tag(minutes)
                }
            }
            .disabled(!canManage)
            Toggle(isOn: $form.draftsEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Let the AI draft replies")
                    Text("Only when someone asks, from your own records. A person always checks and sends it.")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .disabled(!canManage)
            if form.draftsEnabled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What drafts may say about your business")
                    TextField("Opening hours, delivery areas and times, payment terms", text: $form.businessFacts, axis: .vertical)
                        .lineLimit(3...8)
                        .disabled(!canManage)
                        .accessibilityIdentifier("inbox.settings.facts")
                    Text("\(form.businessFacts.count) of \(SmartInboxSettings.businessFactsLimit) characters")
                        .font(.wsFootnote)
                        .foregroundStyle(form.businessFacts.count > SmartInboxSettings.businessFactsLimit ? Tone.danger.textColor : .secondaryText)
                }
            }
        } header: {
            Text("Replying")
        } footer: {
            Text("Reply times count your working hours (Leads › Settings). Late replies show as overdue under Waiting on you.")
        }
    }

    /// The usual choices, plus whatever is set now.
    static func targetChoices(including current: Int, from usual: [Int]) -> [Int] {
        usual.contains(current) ? usual : (usual.dropLast() + [current, 0]).sorted { a, b in
            a == 0 ? false : b == 0 ? true : a < b
        }
    }

    /// 0 → "1 working day", 30 → "30 minutes", 120 → "2 working hours".
    static func targetLabel(_ minutes: Int) -> String {
        if minutes <= 0 { return "1 working day" }
        if minutes < 60 { return "\(minutes) minutes" }
        if minutes % 60 == 0 { return minutes == 60 ? "1 working hour" : "\(minutes / 60) working hours" }
        return "\(minutes) working minutes"
    }

    private var aiSection: some View {
        Section {
            Toggle("Use the AI for emails the rules can’t sort", isOn: $form.aiEnabled).disabled(!canManage)
            if form.aiEnabled {
                Picker("Model", selection: Binding(get: { form.aiProviderUuid ?? "" },
                                                   set: { form.aiProviderUuid = $0.isEmpty ? nil : $0 })) {
                    Text("Automatic (the fastest one)").tag("")
                    ForEach(bundle?.models ?? []) { model in
                        Text(modelName(model)).tag(model.uuid)
                    }
                }
                .disabled(!canManage)
                LabeledContent("Daily budget ($)") {
                    TextField("2", text: $budget).keyboardType(.decimalPad).multilineTextAlignment(.trailing).disabled(!canManage)
                }
                LabeledContent("Emails a day, at most") {
                    TextField("300", text: $dailyMax).keyboardType(.numberPad).multilineTextAlignment(.trailing).disabled(!canManage)
                }
            }
        } header: {
            Text("The AI")
        } footer: {
            Text("When the day’s budget is used up, new emails wait for a person. 0 means no limit. The AI sorts, "
                + "summarises and drafts a reply when you ask; it never sends anything.")
        }
    }

    private var privacySection: some View {
        Section {
            Toggle(isOn: $form.notifyEnquiries) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tell me about new enquiries")
                    Text("A notification on your phone and in OpsAPI when a new enquiry arrives.")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .disabled(!canManage)
            VStack(alignment: .leading, spacing: 4) {
                Text("Blocked senders")
                TextField("spam@example.com, @junk.example", text: $blocked, axis: .vertical)
                    .lineLimit(2...5)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.emailAddress)
                    .disabled(!canManage)
                Text("Addresses, or @domain for everyone there. Their mail always goes to Possible spam.")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            LabeledContent("Keep email text for (days)") {
                TextField("90", text: $retention).keyboardType(.numberPad).multilineTextAlignment(.trailing).disabled(!canManage)
            }
        } header: {
            Text("Alerts and privacy")
        } footer: {
            Text("After that, the text of older emails is cleared and Other and Spam are deleted. 7 to 3650 days.")
        }
    }

    @ViewBuilder
    private var learnedSection: some View {
        Section {
            if rules.isEmpty {
                Text("Nothing yet. When you file an email and choose “Always file mail from this sender here”, it shows here.")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            ForEach(rules) { rule in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.who)
                        Text("\(rule.route?.label ?? "Filed") · used \(rule.hits) \(rule.hits == 1 ? "time" : "times")")
                            .font(.wsFootnote).foregroundStyle(.secondaryText)
                    }
                    Spacer()
                    if canManage {
                        Button(role: .destructive) { forgetting = rule } label: {
                            Label("Forget", systemImage: "trash").labelStyle(.iconOnly)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Forget the rule for \(rule.who)")
                    }
                }
            }
        } header: {
            Text("What it has learned")
        }
    }

    @ViewBuilder
    private var mailboxesSection: some View {
        if let boxes = summary?.mailboxes, !boxes.isEmpty {
            Section {
                ForEach(boxes) { box in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(box.title).font(.wsSubheadline.weight(.semibold))
                        Text(mailboxStatus(box)).font(.wsFootnote).foregroundStyle(.secondaryText)
                        if canManage {
                            NavigationLink {
                                SmartInboxSignatureEditor(mailbox: box) { onSaved() }
                            } label: {
                                Label(box.signature?.trimmedOrNil == nil ? "Add a signature" : "Signature", systemImage: "signature")
                                    .frame(minHeight: 44)
                            }
                            .accessibilityIdentifier("inbox.settings.signature")
                        } else if let signature = box.signature?.trimmedOrNil {
                            Text("Signature: \(signature)").font(.wsFootnote).foregroundStyle(.secondaryText).lineLimit(3)
                        }
                        if canManage, box.capture, !(box.importState?.isBusy ?? false) {
                            Button {
                                Task { await importOlder(box) }
                            } label: {
                                HStack {
                                    Text("Bring in the last 30 days")
                                    if importing == box.uuid { Spacer(); ProgressView() }
                                }
                                .frame(minHeight: 44)
                            }
                            .buttonStyle(.borderless)
                            .disabled(importing != nil)
                        }
                    }
                }
            } header: {
                Text("Mailboxes")
            } footer: {
                Text("The signature goes under every email sent from OpsAPI with that mailbox. Older mail is sorted so you "
                    + "can see what was missed, but never acted on.")
            }
        }
    }

    private func mailboxStatus(_ box: SmartInboxMailbox) -> String {
        var parts: [String] = []
        if let email = box.email { parts.append(email) }
        if box.needsReconnect { parts.append("needs signing in again") }
        else if !box.capture { parts.append("not keeping email for the Inbox") }
        else if box.push { parts.append("new mail in seconds") }
        else if let read = Formatters.relative(box.lastReadAt) { parts.append("last read \(read)") }
        if let state = box.importState {
            switch state.status {
            case "queued", "running": parts.append("bringing in older mail…")
            case "done": parts.append("older mail brought in: \(state.count ?? 0)")
            case "failed": parts.append(state.error ?? "older mail couldn’t be brought in")
            default: break
            }
        }
        return parts.joined(separator: " · ")
    }

    private func modelName(_ model: SmartInboxModel) -> String {
        let name = model.name ?? "Model"
        return model.isLocal == true ? "\(name) (our own server: slower)" : name
    }

    // MARK: Loading and saving

    private func load() async {
        do {
            async let settings = services.inboxAPI().settings()
            async let memory = services.inboxAPI().memory()
            let loaded = try await settings
            bundle = loaded
            apply(loaded.settings)
            rules = (try? await memory) ?? []
            loadError = nil
        } catch {
            loadError = error.asAPIError
        }
    }

    private func apply(_ s: SmartInboxSettings) {
        form = s
        budget = Self.number(s.aiDailyCostUsd)
        dailyMax = String(s.aiDailyMax)
        retention = String(s.retentionDays)
        blocked = s.blockSenders.joined(separator: ", ")
    }

    static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.2f", value)
    }

    /// The form's text, checked here first so the person hears about a typo before the server does.
    static func parse(budget: String, dailyMax: String, retention: String, blocked: String,
                      into s: inout SmartInboxSettings) -> String? {
        guard let cost = Double(budget.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")), cost >= 0 else {
            return "The daily budget must be a number of dollars, like 2 or 0.50."
        }
        guard let max = Int(dailyMax.trimmingCharacters(in: .whitespaces)), max >= 0 else {
            return "“Emails a day, at most” must be a whole number."
        }
        guard let days = Int(retention.trimmingCharacters(in: .whitespaces)), (7...3650).contains(days) else {
            return "Keep email text for 7 to 3650 days."
        }
        s.aiDailyCostUsd = cost
        s.aiDailyMax = max
        s.retentionDays = days
        s.blockSenders = blocked.split(whereSeparator: { $0 == "," || $0 == ";" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .filter { !$0.isEmpty }
        return nil
    }

    private func save() async {
        var s = form
        if s.businessFacts.count > SmartInboxSettings.businessFactsLimit {
            feedback = .failed(ResourceService.problem(422, "What drafts may say can be 4,000 characters at most. Make it shorter."))
            return
        }
        if bundle?.autopilot != nil, s.autosend || s.ackText != bundle?.settings.ackText,
           let problem = SmartInboxAck.problem(s.ackText) {
            feedback = .failed(ResourceService.problem(422, problem))
            return
        }
        if let problem = Self.parse(budget: budget, dailyMax: dailyMax, retention: retention, blocked: blocked, into: &s) {
            feedback = .failed(ResourceService.problem(422, problem))
            return
        }
        saving = true
        defer { saving = false }
        do {
            let saved = try await services.inboxAPI().saveSettings(s)
            apply(saved)
            bundle?.settings = saved
            feedback = .done("Inbox settings saved.")
            onSaved()
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func forget(_ rule: SmartInboxMemoryRule) async {
        do {
            try await services.inboxAPI().forget(rule.uuid)
            rules.removeAll { $0.uuid == rule.uuid }
            feedback = .done("Forgotten. Mail from \(rule.who.lowercasedFirst) is sorted from scratch again.")
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    private func importOlder(_ box: SmartInboxMailbox) async {
        importing = box.uuid
        defer { importing = nil }
        do {
            try await services.inboxAPI().importOlder(mailbox: box.uuid)
            feedback = .done("Bringing in the last 30 days of \(box.title). It’s sorted in the next few minutes, never acted on.")
            onSaved()
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }
}

private extension String {
    /// "Everyone at acme.co.uk" → "everyone at acme.co.uk" mid-sentence.
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

/// A mailbox's signature: added under every email sent from OpsAPI with it (2,000 characters). Plain text.
struct SmartInboxSignatureEditor: View {
    let mailbox: SmartInboxMailbox
    var onSaved: () -> Void = {}
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var saving = false
    @State private var feedback: Feedback = .none

    static let limit = 2_000

    var body: some View {
        Form {
            if !feedback.isNone { Section { FeedbackRow(feedback: feedback) } }
            Section {
                TextField("Jane Smith\nSales, Acme Supplies\n01234 567890", text: $text, axis: .vertical)
                    .lineLimit(3...10)
                    .accessibilityIdentifier("inbox.signature.text")
            } header: {
                Text(mailbox.fromLine)
            } footer: {
                Text("\(text.count) of \(Self.limit) characters. Leave it empty for no signature.")
            }
        }
        .navigationTitle("Signature")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(saving)
        .onAppear { text = mailbox.signature ?? "" }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Save") } }
                    .disabled(saving)
                    .accessibilityIdentifier("inbox.signature.save")
            }
        }
    }

    private func save() async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count <= Self.limit else {
            feedback = .failed(ResourceService.problem(422, "A signature can be 2,000 characters at most."))
            return
        }
        saving = true
        defer { saving = false }
        do {
            try await services.inboxAPI().saveSignature(mailbox: mailbox.uuid, signature: trimmed)
            onSaved()
            dismiss()
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }
}
