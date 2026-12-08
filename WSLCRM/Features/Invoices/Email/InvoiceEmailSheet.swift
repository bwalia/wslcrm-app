import SwiftUI

/// Email an invoice to the customer, as the web's Email invoice dialog: start from a template, edit the recipients,
/// subject, message and signature, look at the email and the attached PDF, check it, send yourself a test, then send
/// it. Every email sent is listed under History. Native only: the email is drawn as text, the PDF with PDFKit.
struct InvoiceEmailSheet: View {
    @State private var model: InvoiceEmailModel
    private let made: WorkspacePDF.Result?
    @Environment(\.services) private var services
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var replacingWith: String?
    @State private var insertion: String?
    @State private var keptPDF: KeptPDF?
    @FocusState private var typingTo: Bool

    /// `made`: the PDF Preview already made for this version of the invoice (attached as it is).
    init(invoice: Invoice, api: InvoicesAPI, made: WorkspacePDF.Result?, quickSend: Bool = false,
         onSent: @escaping @MainActor (String) -> Void) {
        _model = State(initialValue: InvoiceEmailModel(invoice: invoice, api: api, quickSend: quickSend, onSent: onSent))
        self.made = made
    }

    private var canManageEmail: Bool { session.permissions.can(.update, moduleName: "namespace") }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle(model.draft.map { "Email invoice \($0.number)" } ?? "Email invoice")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .wsCancel) {
                        Button("Close") { dismiss() }.disabled(model.activity != .idle)
                    }
                }
                .navigationDestination(item: $keptPDF) { kept in
                    PDFKitView(data: kept.data, accessibilityID: "invoiceEmail.keptPDF")
                        .navigationTitle(kept.title)
                        .navigationBarTitleDisplayMode(.inline)
                }
        }
        .wsSettingsSheetSize()
        .interactiveDismissDisabled(model.activity != .idle)
        .task { await model.load() }
        .task { await makePDF(again: false) }
        .onChange(of: model.finished) { _, done in if done { dismiss() } }
        .confirmationDialog("Replace your edits with this template?",
                            isPresented: Binding(get: { replacingWith != nil }, set: { if !$0 { replacingWith = nil } }),
                            titleVisibility: .visible) {
            Button("Replace") {
                if let key = replacingWith { Task { await model.useTemplate(key) } }
                replacingWith = nil
            }
            Button("Keep my edits", role: .cancel) { replacingWith = nil }
        } message: {
            Text("The subject and message start again from the template.")
        }
    }

    @ViewBuilder
    private var content: some View {
        if let draft = model.draft {
            Group {
                switch model.tab {
                case .write: write(draft)
                case .preview: previewTab(draft)
                case .check: checkTab
                case .history: historyTab(draft)
                }
            }
            .task(id: model.previewKey) { await model.refreshPreview() }
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Picker("Show", selection: $model.tab) {
                        ForEach(InvoiceEmailModel.Tab.allCases) { Text(tabTitle($0)).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("invoiceEmail.tabs")
                    if let notice = model.notice { NoticeBar(notice: notice) { model.notice = nil } }
                }
                .background(.bar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { InvoiceEmailActionBar(model: model, draft: draft) }
        } else if let error = model.loadError {
            List { Section { InlineErrorRow(error: error) { Task { await model.load() } } } }
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Getting the email ready…").foregroundStyle(.secondaryText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func tabTitle(_ tab: InvoiceEmailModel.Tab) -> String {
        switch tab {
        case .write: return "Write"
        case .preview: return "Preview"
        case .check:
            let n = model.check?.blocking.count ?? 0
            return n > 0 ? "Check (\(n))" : "Check"
        case .history:
            return model.sentCount > 0 ? "History (\(model.sentCount))" : "History"
        }
    }

    /// The same PDF as Preview and Download: the workspace's template from the server when it chose one.
    private func makePDF(again: Bool) async {
        if !again, let made {
            model.setPDF(made)
            return
        }
        model.setPDF(nil)
        let invoice = (try? await services.invoices.invoice(model.invoice.id)) ?? model.invoice
        model.setPDF(await InvoicePDFRenderer.make(invoice, company: session.workspace?.name, services: services,
                                                   workspace: session.workspace?.uuid))
    }

    // MARK: - Write

    private func write(_ draft: InvoiceEmailDraft) -> some View {
        Form {
            // No customer email on the invoice: To comes first, ready to type in, rather than below the fold.
            if model.asksForRecipient { recipients(draft) }
            banners(draft)

            if draft.templates.count > 1 {
                Section("Template") {
                    Picker("Start from", selection: Binding(get: { model.templateKey }, set: { key in
                        guard key != model.templateKey else { return }
                        if model.isDirty { replacingWith = key } else { Task { await model.useTemplate(key) } }
                    })) {
                        ForEach(draft.templates, id: \.key) { Text($0.title).tag($0.key) }
                    }
                    .accessibilityIdentifier("invoiceEmail.template")
                }
            }

            if !model.asksForRecipient { recipients(draft) }

            Section("Subject") {
                TextField("Subject", text: $model.subject, axis: .vertical)
                    .accessibilityIdentifier("invoiceEmail.subject")
            }

            Section {
                MessageField(text: $model.message, insertion: $insertion)
                    .frame(minHeight: 200)
                    .accessibilityIdentifier("invoiceEmail.message")
                // The exact checks, live from the preview: a wrong name, number, sum or date shows as you type.
                ForEach(Array(InvoiceEmailIssue.sorted((model.preview?.issues ?? []).filter(\.isBlocking)).enumerated()),
                        id: \.offset) { IssueRow(issue: $0.element) }
            } header: {
                HStack {
                    Text("Message")
                    Spacer()
                    Menu {
                        ForEach(draft.placeholders, id: \.name) { p in
                            Button(p.value?.trimmedOrNil.map { "\(p.label) — \($0)" } ?? p.label) { insertion = "{{\(p.name)}}" }
                        }
                    } label: {
                        Label("Insert placeholder", systemImage: "curlybraces").font(.wsCaption)
                    }
                    .textCase(nil)
                    .accessibilityIdentifier("invoiceEmail.placeholder")
                }
            }

            signatureSection(draft)
            attachmentSection(draft)
        }
        .task(id: model.asksForRecipient) {
            guard model.asksForRecipient, model.to.trimmedOrNil == nil else { return }
            // After the sheet has settled, or the keyboard doesn't come up.
            try? await Task.sleep(for: .milliseconds(500))
            typingTo = true
        }
    }

    private func recipients(_ draft: InvoiceEmailDraft) -> some View {
        Section {
            TextField("Customer email", text: $model.to)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($typingTo)
                .accessibilityIdentifier("invoiceEmail.recipient")
            if !draft.sharedServer {
                if model.showCopies {
                    TextField("Cc", text: $model.cc).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Bcc", text: $model.bcc).keyboardType(.emailAddress).textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    Button("Add Cc / Bcc", systemImage: "plus") { model.showCopies = true }
                }
            }
            Toggle(draft.sender?.email.map { "Send me a copy (\($0))" } ?? "Send me a copy", isOn: $model.ccMe)
        } header: {
            Text("To")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if model.asksForRecipient && model.to.trimmedOrNil == nil {
                    Text("This invoice has no customer email. Type the address to send it to.")
                        .foregroundStyle(Tone.warning.textColor)
                }
                Text(draft.sharedServer ? "Up to \(draft.platformMaxTo ?? 2) addresses, separated by commas."
                     : "Separate several addresses with commas.")
            }
        }
    }

    @ViewBuilder
    private func banners(_ draft: InvoiceEmailDraft) -> some View {
        if !draft.warnings.isEmpty || draft.canSend == false || draft.canEmail == false {
            Section {
                ForEach(draft.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tone.warning.textColor)
                }
                if draft.canSend == false {
                    Label("No email account can send invoices yet.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Tone.warning.textColor)
                    emailSettingsRow("Set up an email account")
                }
                if draft.canEmail == false {
                    Label("Your role can look at this email but not send it. Ask the workspace owner if you need to.",
                          systemImage: "lock.fill")
                        .foregroundStyle(.secondaryText)
                }
            }
        }
        if let sending = draft.sending, let summary = sending.summary?.trimmedOrNil {
            Section {
                Label(summary.hasSuffix(".") ? summary : summary + ".", systemImage: "envelope")
                    .accessibilityIdentifier("invoiceEmail.from")
                emailSettingsRow("Change")
                if draft.sharedServer && draft.canSend != false {
                    Label("The shared mail server sends to the customer only. Set up your own email account to send from "
                          + "your address and add Cc/Bcc.", systemImage: "info.circle")
                        .font(.wsSubheadline)
                        .foregroundStyle(.secondaryText)
                    if canManageEmail { NavigationLink("Set up my email account") { emailSettings } }
                }
            } header: {
                Text("Sends from")
            }
        }
    }

    /// Workspace → Email (native). Back from it, the account it sends from may have changed; the edits stay.
    private var emailSettings: some View {
        MailSettingsView().onDisappear { Task { await model.reloadSending() } }
    }

    /// Workspace → Email for those who may change it; for everyone else, who can.
    @ViewBuilder
    private func emailSettingsRow(_ title: String) -> some View {
        if canManageEmail {
            NavigationLink(title) { emailSettings }
                .accessibilityIdentifier("invoiceEmail.emailSettings")
        } else {
            Text("Only a workspace admin can change the email account invoices go from. Ask them to do it in Workspace → Email.")
                .font(.wsCaption)
                .foregroundStyle(.secondaryText)
        }
    }

    private func signatureSection(_ draft: InvoiceEmailDraft) -> some View {
        Section {
            Toggle("Add the signature", isOn: $model.includeSignature)
            if model.includeSignature {
                TextEditor(text: $model.signature)
                    .frame(minHeight: 90)
                    .accessibilityIdentifier("invoiceEmail.signature")
                if model.signatureEdited && model.signature.trimmedOrNil != nil {
                    Button("Save as my signature", systemImage: "person.crop.circle") {
                        Task { await model.saveSignature(forWorkspace: false) }
                    }
                    if draft.canEditWorkspaceSignature == true {
                        Button("Save for the whole workspace", systemImage: "building.2") {
                            Task { await model.saveSignature(forWorkspace: true) }
                        }
                    }
                }
            }
        } header: {
            Text("Signature")
        } footer: {
            Text(model.signatureEdited ? "Changed for this email." : InvoiceEmailWords.signatureSource(model.signatureSource))
        }
    }

    private func attachmentSection(_ draft: InvoiceEmailDraft) -> some View {
        Section {
            AttachmentRow(model: model, draft: draft)
            if model.pdf != nil || model.pdfFailed {
                Button("Make the PDF again", systemImage: "arrow.clockwise") { Task { await makePDF(again: true) } }
            }
            if model.blockedByPDF {
                Label(InvoiceEmailWords.tooBig(size: model.pdf?.count, max: model.maxPDF), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Tone.danger.textColor)
                if TemplateAccess.readDesigns(session.permissions) {
                    NavigationLink("Change how invoices look") { DocumentLookView(initialKind: .invoice) }
                }
            }
        } header: {
            Text("Attached")
        } footer: {
            if draft.serverPDF {
                Text("Your invoice template's PDF is made on our server when it's sent.")
            } else if let notice = model.pdfNotice {
                Text(notice)
            }
        }
    }

    // MARK: - Preview

    private func previewTab(_ draft: InvoiceEmailDraft) -> some View {
        List {
            Section {
                LabeledContent("From", value: fromLine(draft))
                LabeledContent("To", value: model.preview.map { $0.to.joined(separator: ", ") }?.trimmedOrNil ?? model.to.trimmedOrNil ?? "—")
                if let cc = model.preview?.cc, !cc.isEmpty { LabeledContent("Cc", value: cc.joined(separator: ", ")) }
                LabeledContent("Subject", value: model.preview?.subject ?? model.subject)
            }
            Section("The email") {
                if let error = model.previewError {
                    Label("\(error) The email itself isn't affected: you can keep editing.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Tone.danger.textColor)
                }
                if let preview = model.preview {
                    Text(EmailBodyText.attributed(preview.html))
                        .textSelection(.enabled)
                        .padding(.vertical, 6)
                        .accessibilityIdentifier("invoiceEmail.previewBody")
                } else if model.previewError == nil {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Loading preview…").foregroundStyle(.secondaryText)
                    }
                }
            }
            Section("Attached") { AttachmentRow(model: model, draft: draft) }
        }
    }

    private func fromLine(_ draft: InvoiceEmailDraft) -> String {
        let from: String
        if let email = draft.sending?.fromEmail?.trimmedOrNil {
            from = draft.sending?.fromName?.trimmedOrNil.map { "\($0) <\(email)>" } ?? email
        } else {
            from = model.preview?.from?.name ?? draft.sender?.name ?? "You"
        }
        return "\(from) · replies come to \(draft.sender?.email ?? "you")"
    }

    // MARK: - Check

    private var checkTab: some View {
        List {
            Section {
                Text("Checks the email against the invoice and the attached PDF, then the AI reviews it and suggests improvements.")
                    .font(.wsSubheadline)
                    .foregroundStyle(.secondaryText)
                Button(model.check == nil ? "Check with AI" : "Check again", systemImage: "sparkles") {
                    Task { await model.checkNow() }
                }
                .disabled(model.checkStarted != nil || model.isBusy)
                .accessibilityIdentifier("invoiceEmail.checkNow")
            }
            if let started = model.checkStarted {
                Section { CheckProgress(started: started) }
            } else if model.check == nil {
                Section { Text("Not checked yet. It runs by itself when you send to the customer.").foregroundStyle(.secondaryText) }
            }
            if let check = model.check { CheckResults(check: check, stale: model.checkIsStale) { model.useImproved($0) } }
        }
    }

    // MARK: - History

    private func historyTab(_ draft: InvoiceEmailDraft) -> some View {
        List {
            if let history = model.history {
                if history.isEmpty {
                    Section { Text("This invoice hasn't been emailed yet.").foregroundStyle(.secondaryText) }
                } else {
                    if let note = draft.sending?.bounceNote?.trimmedOrNil {
                        Section { Text("“Sent” means the mail server accepted it. \(note)").font(.wsCaption).foregroundStyle(.secondaryText) }
                    }
                    Section {
                        ForEach(history) { item in
                            HistoryRow(item: item, canRetry: model.canEmail && !model.isBusy,
                                       retry: { Task { await model.retry(item) } },
                                       openCopy: { Task { await openCopy(item) } })
                        }
                    }
                }
            } else {
                Section { ProgressView() }
            }
        }
        .accessibilityIdentifier("invoiceEmail.history")
        .refreshable { await model.refreshHistory() }
    }

    private func openCopy(_ item: InvoiceEmailHistoryItem) async {
        guard let data = await model.keptCopy(item) else { return }
        keptPDF = KeptPDF(data: data, title: item.attachment ?? "Invoice PDF")
    }
}

/// A kept copy of a sent PDF, opened with PDFKit.
struct KeptPDF: Identifiable, Hashable {
    let id = UUID()
    let data: Data
    let title: String
}

// MARK: - Pieces

/// What happened, at the top of the sheet: green when it went, plain when it's a note, red when it didn't.
private struct NoticeBar: View {
    let notice: InvoiceEmailModel.Notice
    let close: () -> Void

    var body: some View {
        let tone: Tone = switch notice.kind {
        case .success: .success
        case .info: .info
        case .failure: .danger
        }
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: notice.kind == .success ? "checkmark.circle.fill"
                  : notice.kind == .failure ? "exclamationmark.triangle.fill" : "info.circle.fill")
            Text(notice.text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
        }
        .font(.wsSubheadline)
        .foregroundStyle(tone.textColor)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(tone.color.opacity(0.12))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("invoiceEmail.notice")
    }
}

/// The attached PDF: its first page, its name and size, and the whole of it one tap away (PDFKit).
private struct AttachmentRow: View {
    let model: InvoiceEmailModel
    let draft: InvoiceEmailDraft

    var body: some View {
        let name = draft.attachment?.filename ?? "Invoice.pdf"
        if let pdf = model.pdf {
            NavigationLink {
                PDFKitView(data: pdf, accessibilityID: "invoiceEmail.pdf")
                    .navigationTitle(name)
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                HStack(spacing: 12) {
                    Group {
                        if let page = model.pdfPage { Image(uiImage: page).resizable().scaledToFit() } else { TemplatePageSketch() }
                    }
                    .frame(width: 54, height: 76)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(Palette.hairline))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(name).font(.wsHeadline)
                        Text([InvoiceEmailWords.size(pdf.count), model.pdfMadeWith].compactMap { $0 }.joined(separator: " · "))
                            .font(.wsCaption).foregroundStyle(.secondaryText)
                        Text("Look at the whole PDF").font(.wsSubheadline).foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.vertical, 4)
            }
            .accessibilityIdentifier("invoiceEmail.attachment")
        } else if model.pdfFailed {
            Label(draft.serverPDF ? "The PDF couldn't be shown here, but our server makes it when the email is sent."
                  : "The invoice PDF couldn't be made. Make it again to send.", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(draft.serverPDF ? Color.secondaryText : Tone.danger.textColor)
        } else {
            HStack(spacing: 10) {
                ProgressView()
                Text("Making the PDF…").foregroundStyle(.secondaryText)
            }
        }
    }
}

/// One problem a check found.
private struct IssueRow: View {
    let issue: InvoiceEmailIssue

    var body: some View {
        let tone: Tone = issue.severity == "error" ? .danger : issue.severity == "warning" ? .warning : .neutral
        Label {
            Text("\(issue.fieldLabel)\(issue.source == "ai" ? " (AI)" : ""): \(issue.message)")
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: issue.severity == "error" ? "exclamationmark.octagon.fill"
                  : issue.severity == "warning" ? "exclamationmark.triangle.fill" : "info.circle")
        }
        .font(.wsSubheadline)
        .foregroundStyle(tone.textColor)
    }
}

/// "Checking the email and the PDF, and asking the AI… 7s", with how far along the AI's 22 seconds it is.
private struct CheckProgress: View {
    let started: Date

    var body: some View {
        TimelineView(.periodic(from: started, by: 1)) { context in
            let seconds = max(0, Int(context.date.timeIntervalSince(started)))
            VStack(alignment: .leading, spacing: 8) {
                Text("Checking the email and the PDF, and asking the AI… \(seconds)s"
                     + (seconds >= 5 ? " (the AI review stops after about 20 s, then the exact checks are used on their own)" : ""))
                    .font(.wsSubheadline)
                ProgressView(value: min(0.95, Double(seconds) / 22))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("invoiceEmail.checking")
        }
    }
}

/// What the exact checks, the PDF and the AI found, the AI's suggestions, and its improved version.
private struct CheckResults: View {
    let check: InvoiceEmailCheck
    let stale: Bool
    let use: (InvoiceEmailCheck.AIReview.Improved) -> Void

    var body: some View {
        let problems = check.blocking.count
        let facts = check.facts
        Section {
            if stale {
                Text("You've changed the email since this check. Check again to check the new version.")
                    .font(.wsCaption).foregroundStyle(.secondaryText)
            }
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(problems == 0 ? "No problems found" : "\(problems) thing\(problems == 1 ? "" : "s") to look at before sending")
                        .font(.wsHeadline)
                    Text("Checked against invoice \(facts?.number ?? ""), billed to "
                         + "\(facts?.billToName ?? facts?.billToCompany ?? "the customer") (\(facts?.total ?? ""))"
                         + (check.pdfChecked == true ? ", and the attached PDF." : "."))
                        .font(.wsCaption)
                }
            } icon: {
                Image(systemName: problems == 0 ? "checkmark.seal.fill" : "exclamationmark.shield.fill")
            }
            .foregroundStyle(problems == 0 ? Tone.success.textColor : Tone.warning.textColor)
        }
        Section("Against the invoice and PDF") {
            if check.issues.isEmpty {
                Text("The names, numbers, sums and dates all match.").foregroundStyle(.secondaryText)
            } else {
                ForEach(Array(InvoiceEmailIssue.sorted(check.issues).enumerated()), id: \.offset) { IssueRow(issue: $0.element) }
            }
        }
        Section {
            aiReview(check.ai)
        } header: {
            Label(check.ai.model.map { "AI review · \($0)" } ?? "AI review", systemImage: "sparkles")
        }
    }

    @ViewBuilder
    private func aiReview(_ ai: InvoiceEmailCheck.AIReview) -> some View {
        if ai.status != "done" {
            Text(ai.error ?? "The AI review was skipped.").foregroundStyle(.secondaryText)
                .accessibilityIdentifier("invoiceEmail.aiNote")
        } else {
            let verdict: (String, Tone) = switch ai.verdict ?? "" {
            case "good": ("Good to send", .success)
            case "problem": ("Problem", .danger)
            default: ("Could be better", .info)
            }
            VStack(alignment: .leading, spacing: 6) {
                StatusBadge(text: verdict.0, systemImage: "sparkles", tone: verdict.1)
                if let summary = ai.summary?.trimmedOrNil { Text(summary) }
            }
            ForEach(Array(InvoiceEmailIssue.sorted(ai.issues).enumerated()), id: \.offset) { IssueRow(issue: $0.element) }
            ForEach(ai.suggestions, id: \.self) { Label($0, systemImage: "lightbulb").font(.wsSubheadline) }
            if let improved = ai.improved {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Suggested version").font(.wsCaption.weight(.semibold)).foregroundStyle(.secondaryText)
                    Text(improved.subject).font(.wsHeadline)
                    Text(improved.message).font(.wsSubheadline)
                    Text("Checked against the invoice: it keeps every name, number, sum and date, and adds or changes no link, "
                         + "email address, bank detail or phone number. Your signature stays as it is.")
                        .font(.wsCaption).foregroundStyle(.secondaryText)
                    Button("Use this version", systemImage: "wand.and.stars") { use(improved) }
                        .buttonStyle(.action(prominent: true))
                        .accessibilityIdentifier("invoiceEmail.useImproved")
                }
                .padding(.vertical, 4)
            }
            if let dropped = ai.droppedImproved?.trimmedOrNil { Text(dropped).font(.wsCaption).foregroundStyle(.secondaryText) }
        }
    }
}

/// One email in History: its status, what happened, Try again for one that wasn't sent, and what was sent.
private struct HistoryRow: View {
    let item: InvoiceEmailHistoryItem
    let canRetry: Bool
    let retry: () -> Void
    let openCopy: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                StatusBadge(text: item.statusLabel, systemImage: icon, tone: item.tone)
                Spacer()
                Text(Formatters.dateTime(item.created) ?? "").font(.wsCaption).foregroundStyle(.secondaryText)
            }
            Text(item.subject ?? "").font(.wsHeadline)
            if !item.deliveryLine.isEmpty { Text(item.deliveryLine).font(.wsCaption).foregroundStyle(.secondaryText) }
            if item.state == .failed {
                Text(item.error ?? "It wasn't sent.").font(.wsSubheadline).foregroundStyle(Tone.danger.textColor)
                Button("Try again", systemImage: "arrow.clockwise", action: retry)
                    .buttonStyle(.action)
                    .disabled(!canRetry)
                    .accessibilityIdentifier("invoiceEmail.retry")
            }
            if item.state == .bounced {
                Text("\(item.bounceReason ?? "It bounced.") Check the address, then send it again.")
                    .font(.wsSubheadline).foregroundStyle(Tone.danger.textColor)
            }
            DisclosureGroup("What was sent") {
                VStack(alignment: .leading, spacing: 6) {
                    Text(["To \(item.to ?? "")", item.cc.flatMap(\.trimmedOrNil).map { "Cc \($0)" },
                          item.bcc.flatMap(\.trimmedOrNil).map { "Bcc \($0)" }, "by \(item.sentBy ?? "staff")", item.attachment]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.wsCaption).foregroundStyle(.secondaryText)
                    if let message = item.message?.trimmedOrNil { Text(message).font(.wsSubheadline) }
                    if let signature = item.signature?.trimmedOrNil { Text(signature).font(.wsSubheadline).foregroundStyle(.secondaryText) }
                    if item.hasCopy == true {
                        Button("Look at the PDF that was attached", systemImage: "doc.richtext", action: openCopy)
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("invoiceEmail.keptCopy")
                    }
                }
                .padding(.top, 4)
            }
            .font(.wsSubheadline)
        }
        .padding(.vertical, 4)
    }

    private var icon: String {
        switch item.state {
        case .pending: "clock"
        case .sent: "checkmark.circle"
        case .failed: "xmark.octagon"
        case .bounced: "arrow.uturn.backward.circle"
        }
    }
}

/// Send test to me / Send to customer, and the questions on the way (a test first? what the check found? send it?),
/// shown here rather than as pop-ups so one can follow another without getting lost.
private struct InvoiceEmailActionBar: View {
    let model: InvoiceEmailModel
    let draft: InvoiceEmailDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let prompt = model.prompt {
                question(prompt)
            } else {
                if model.activity == .checking, let started = model.checkStarted {
                    CheckProgress(started: started)
                } else {
                    Label(model.tested ? "Test sent for this version" : "Send a test to yourself first",
                          systemImage: model.tested ? "checkmark.circle.fill" : "testtube.2")
                        .font(.wsCaption)
                        .foregroundStyle(model.tested ? Tone.success.textColor : .secondaryText)
                }
                HStack(spacing: 10) {
                    Button { Task { await model.send(test: true) } } label: {
                        Text(model.activity == .sending(test: true) ? "Sending test…" : "Send test to me")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.action)
                    .accessibilityIdentifier("invoiceEmail.test")
                    Button { Task { await model.send(test: false) } } label: {
                        Group {
                            if model.activity == .checking, let started = model.checkStarted {
                                TimelineView(.periodic(from: started, by: 1)) { context in
                                    Text("Checking… \(max(0, Int(context.date.timeIntervalSince(started))))s")
                                }
                            } else {
                                Text(model.activity == .sending(test: false) ? "Sending…" : "Send to customer")
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.action(prominent: true))
                    .disabled(!model.canSendToCustomer)
                    .accessibilityIdentifier("invoiceEmail.send")
                }
                .disabled(model.isBusy || model.checkStarted != nil || !model.canEmail)
            }
        }
        .padding()
        .background(.bar)
    }

    @ViewBuilder
    private func question(_ prompt: InvoiceEmailModel.Prompt) -> some View {
        let to = model.to.trimmingCharacters(in: .whitespaces)
        switch prompt {
        case .testFirst:
            card(title: "You haven't sent yourself a test of this email",
                 message: "Send a test first to see exactly what \(to) will get, PDF attached, in your own inbox"
                    + (draft.sender?.email.map { " (\($0))" } ?? "") + ". Or skip it and send to the customer now.") {
                choice("Send test to me first", .sendTestFirst, prominent: true)
                choice("Skip the test", .skipTest)
                choice("Cancel", .cancel)
            }
        case .findings(let found, let hasError, let aiProblem):
            let lines = found.prefix(4).map { "• \($0.message)" }
                + (found.count > 4 ? ["…and \(found.count - 4) more (see Check)."] : [])
                + (aiProblem && found.isEmpty ? ["The AI review thinks something is wrong (see Check)."] : [])
            card(title: hasError ? "The check found mistakes in this email" : "The check found things to look at",
                 message: lines.joined(separator: "\n")) {
                choice("Review", .review, prominent: true)
                choice("Send anyway", .sendAnyway, tone: hasError ? .danger : .brand)
            }
        case .confirm:
            let copies = model.preview?.cc.isEmpty == false ? "Copies to \(model.preview?.cc.joined(separator: ", ") ?? ""). " : ""
            let again = (draft.sentCount ?? 0) > 0 ? " It has been emailed before." : ""
            let from = draft.sending?.summary?.trimmedOrNil.map { " \($0.hasSuffix(".") ? $0 : $0 + ".")" } ?? ""
            card(title: "Send invoice \(draft.number) to \(to)?", message: "\(copies)The PDF is attached.\(again)\(from)") {
                choice("Send", .send, prominent: true)
                choice("Cancel", .cancel)
            }
        }
    }

    private func card<Buttons: View>(title: String, message: String, @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.wsHeadline)
            Text(message).font(.wsSubheadline).foregroundStyle(.secondaryText).fixedSize(horizontal: false, vertical: true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons() }
                VStack(spacing: 8) { buttons() }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("invoiceEmail.question")
    }

    private func choice(_ title: String, _ choice: InvoiceEmailModel.Choice, prominent: Bool = false, tone: Tone = .brand) -> some View {
        Button { Task { await model.answer(choice) } } label: { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(.action(prominent: prominent, tone: tone))
            .accessibilityIdentifier("invoiceEmail.choice.\(title)")
    }
}

/// The message box. "Insert placeholder" puts it at the cursor (iOS 18 and later), else at the end.
private struct MessageField: View {
    @Binding var text: String
    @Binding var insertion: String?

    var body: some View {
        if #available(iOS 18.0, *) {
            CursorTextEditor(text: $text, insertion: $insertion)
        } else {
            TextEditor(text: $text).onChange(of: insertion) { _, token in
                guard let token else { return }
                insertion = nil
                text += (text.isEmpty || text.hasSuffix(" ") || text.hasSuffix("\n") ? "" : " ") + token
            }
        }
    }
}

@available(iOS 18.0, *)
private struct CursorTextEditor: View {
    @Binding var text: String
    @Binding var insertion: String?
    @State private var selection: TextSelection?

    var body: some View {
        TextEditor(text: $text, selection: $selection).onChange(of: insertion) { _, token in
            guard let token else { return }
            insertion = nil
            if case .selection(let range)? = selection?.indices, range.upperBound <= text.endIndex {
                text.replaceSubrange(range, with: token)
                selection = TextSelection(insertionPoint: text.index(range.lowerBound, offsetBy: token.count))
            } else {
                text += token
            }
        }
    }
}

/// The server's email HTML (opsapi `lib/invoice-email.lua` `M.html`: escaped paragraphs with `<br>`, clickable https
/// links, then the signature in a `<div>`) drawn as styled text. Built here, tag by tag: no web view, and not
/// NSAttributedString's HTML reader (which uses WebKit).
enum EmailBodyText {
    static func attributed(_ html: String) -> AttributedString {
        var body = Substring(html)
        if let open = body.range(of: "<body", options: .caseInsensitive),
           let end = body[open.upperBound...].firstIndex(of: ">") {
            body = body[body.index(after: end)...]
        }
        if let close = body.range(of: "</body>", options: .caseInsensitive) { body = body[..<close.lowerBound] }

        var out = AttributedString()
        var link: URL?
        // The message sits in one wrapping <div>; the signature is the <div> inside it, in grey.
        var divDepth = 0
        var paragraphPending = false

        func append(_ raw: Substring) {
            let text = unescape(String(raw)).replacingOccurrences(of: "\n", with: " ")
            guard !text.isEmpty else { return }
            if paragraphPending && !out.characters.isEmpty { out += AttributedString("\n\n") }
            paragraphPending = false
            var piece = AttributedString(text)
            if let link { piece.link = link }
            if divDepth >= 2 { piece.foregroundColor = .secondary }
            out += piece
        }

        let tag = /<(\/?)([A-Za-z0-9!]+)([^>]*)>/
        while let match = body.firstMatch(of: tag) {
            append(body[..<match.range.lowerBound])
            let closing = !match.output.1.isEmpty
            switch (match.output.2.lowercased(), closing) {
            case ("br", _):
                if !out.characters.isEmpty { out += AttributedString("\n") }
            case ("p", _):
                paragraphPending = true
            case ("div", let closing):
                paragraphPending = true
                divDepth = max(0, divDepth + (closing ? -1 : 1))
            case ("a", false):
                link = match.output.3.firstMatch(of: /href="([^"]*)"/).flatMap { URL(string: unescape(String($0.output.1))) }
            case ("a", true):
                link = nil
            default:
                break
            }
            body = body[match.range.upperBound...]
        }
        append(body)
        return out
    }

    static func unescape(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&nbsp;", with: " ").replacingOccurrences(of: "&amp;", with: "&")
    }
}
