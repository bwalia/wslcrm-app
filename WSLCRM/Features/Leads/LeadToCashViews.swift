import SwiftUI

// From a lead to the money, on the phone (opsapi #1121): email the customer or a supplier with a ready template and a
// signature, track the order from won to delivered, make and send the invoice, and mark it paid. No other email app.

// MARK: - The email window

/// Email the customer or a supplier: a template filled in from the lead, a signature, copies, and (when a supplier
/// would learn who the customer is) the customer's agreement, as the server checks.
struct LeadComposeSheet: View {
    let lead: Lead
    let start: LeadComposeStart
    let send: (LeadEmailBody) async throws -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var audience: LeadAudience
    /// "This is what they'll get", shown before anything goes.
    @State private var preview: LeadEmailPreview?
    @State private var sent = false
    @State private var draft: LeadCompose?
    @State private var loadError: APIError?
    @State private var loading = false
    @State private var supplierUuid: String?
    @State private var templateUuid: String?
    @State private var subject = ""
    @State private var message = ""
    /// They changed the wording: a new template or supplier asks before replacing it.
    @State private var edited = false
    @State private var pending: LeadCompose?
    @State private var signatureUuid: String?
    @State private var signature = ""
    @State private var ccMe = false
    @State private var ccCustomer = false
    @State private var consent = false
    /// The AI's words are in the email, not a template's.
    @State private var usedReadyText: Bool

    init(lead: Lead, start: LeadComposeStart, send: @escaping (LeadEmailBody) async throws -> Void) {
        self.lead = lead
        self.start = start
        self.send = send
        _audience = State(initialValue: start.audience)
        _supplierUuid = State(initialValue: start.supplierUuid)
        _templateUuid = State(initialValue: start.template)
        _usedReadyText = State(initialValue: start.body != nil)
    }

    private var who: String { lead.firstName.nonEmpty ?? lead.displayName }
    private var supplier: LeadCompose.Supplier? { draft?.suppliers.first { $0.uuid == supplierUuid } }
    private var toEmail: String? { audience == .customer ? lead.email : supplier?.email }

    private var needsConsent: Bool {
        audience == .supplier && (ccCustomer || LeadConsent.sharesCustomer(subject + "\n" + message, email: lead.email,
                                                                         phone: lead.phone, firstName: lead.firstName,
                                                                         lastName: lead.lastName))
    }

    private var ready: Bool {
        draft != nil && !loading && toEmail != nil && subject.trimmedOrNil != nil && message.trimmedOrNil != nil
            && (!needsConsent || consent)
    }

    /// Why Send is greyed out, in plain words, right under who it goes to (no email address: that line says so).
    private var whyNot: String? {
        guard draft != nil, !loading, !ready, toEmail != nil else { return nil }
        if subject.trimmedOrNil == nil { return "Write a subject first, then tap Check and send." }
        if message.trimmedOrNil == nil { return "Write a message first, then tap Check and send." }
        return "Tick “\(lead.displayName) agreed” below, then tap Check and send."
    }

    /// Passing the lead on, their own message says enough; a price request or an order should list the items.
    private var noItems: Bool {
        audience == .supplier && lead.items?.lines.isEmpty == true && !usedReadyText
            && templateUuid != "builtin:supplier:introduce"
    }

    /// Suppliers of something on this lead first, then the rest by name.
    private var suppliers: [LeadCompose.Supplier] {
        (draft?.suppliers ?? []).sorted { ($0.onLead ? 0 : 1, $0.name.lowercased()) < ($1.onLead ? 0 : 1, $1.name.lowercased()) }
    }

    var body: some View {
        LeadSheet(title: audience == .customer ? "Email \(lead.displayName)" : "Send to a supplier", action: "Check and send",
                  canSave: ready, closes: false) {
            preview = try await services.leads.previewEmail(lead.uuid, emailBody())
        } content: {
            Section {
                Picker("Who it's for", selection: Binding(get: { audience }, set: { switchAudience($0) })) {
                    Text("The customer").tag(LeadAudience.customer)
                    Text("A supplier").tag(LeadAudience.supplier)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("leadCompose.audience")
                if audience == .supplier, draft != nil {
                    if suppliers.isEmpty {
                        Text("No suppliers yet. Add them, with an email address, in Shop → Suppliers.")
                            .font(.wsSubheadline).foregroundStyle(.secondaryText)
                    } else {
                        Picker("Supplier", selection: Binding(get: { supplierUuid }, set: { pickSupplier($0) })) {
                            if supplierUuid == nil { Text("Choose a supplier").tag(String?.none) }
                            ForEach(suppliers) { s in
                                Text(s.name + (s.onLead ? " · on this lead" : "") + (s.email == nil ? " (no email address)" : ""))
                                    .tag(Optional(s.uuid))
                            }
                        }
                        .accessibilityIdentifier("leadCompose.supplier")
                    }
                }
                if let draft, !draft.templates.isEmpty {
                    Picker("Template", selection: Binding(get: { templateUuid }, set: { pickTemplate($0) })) {
                        ForEach(draft.templates) { t in Text(t.name).tag(Optional(t.uuid)) }
                    }
                    .accessibilityIdentifier("leadCompose.template")
                }
                toLine
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if let whyNot {
                        Text(whyNot).foregroundStyle(Tone.warning.textColor).accessibilityIdentifier("leadCompose.whyNot")
                    }
                    if usedReadyText { Text("The AI's words are in the email. Pick a template to use its wording instead.") }
                }
            }

            if noItems {
                Section {
                    Label("This lead has no items yet, so the email uses \(who)'s message to say what they want. To list "
                          + "exactly what to quote or order, close this and add the items on the lead (the invoice is made "
                          + "from them too).", systemImage: "exclamationmark.triangle")
                        .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
                }
            }

            if let pending {
                Section {
                    Text("You changed the wording. Use the new template's wording instead?").font(.wsSubheadline)
                    Button("Use the template") { apply(pending); self.pending = nil }
                    Button("Keep mine") { draft = pending; self.pending = nil }
                }
            }

            Section("Email") {
                TextField("Subject", text: Binding(get: { subject }, set: { subject = $0; edited = true }))
                    .accessibilityIdentifier("leadCompose.subject")
                TextField("Message", text: Binding(get: { message }, set: { message = $0; edited = true }), axis: .vertical)
                    .lineLimit(8...20)
                    .accessibilityIdentifier("leadCompose.message")
            }

            Section {
                Picker("Signature", selection: Binding(get: { signatureUuid }, set: { pickSignature($0) })) {
                    ForEach(draft?.signatures ?? []) { s in
                        Text(s.isMine || s.name.localizedCaseInsensitiveContains("company") ? s.name : "\(s.name) (company)")
                            .tag(Optional(s.uuid))
                    }
                    Text(draft?.signatures.isEmpty == false ? "No signature" : "Just my name").tag(String?.none)
                }
                TextField("No signature on this email", text: $signature, axis: .vertical)
                    .lineLimit(2...6)
                    .accessibilityIdentifier("leadCompose.signature")
                NavigationLink {
                    LeadEmailSetupView { Task { await refreshLists() } }
                } label: {
                    Label("Templates and signatures", systemImage: "square.and.pencil")
                }
            } header: {
                Text("Signature")
            } footer: {
                Text("Changes here are for this email only.")
            }

            Section {
                if audience == .supplier, lead.email != nil {
                    Toggle("Copy \(who) in, so they and the supplier can talk directly", isOn: $ccCustomer)
                }
                Toggle("Send me a copy", isOn: $ccMe)
            } footer: {
                Text("Sent from your workspace's email account and saved on this lead's timeline. Replies come back to the lead.")
            }

            if needsConsent, let supplier {
                Section {
                    Toggle(isOn: $consent) {
                        Text("\(lead.displayName) agreed to us passing their details to \(supplier.name).")
                    }
                    .accessibilityIdentifier("leadCompose.consent")
                } footer: {
                    Text(ccCustomer
                         ? "This email copies them in. Turn off “Copy in” if they haven't agreed."
                         : "This email has their name or contact details in it. If they haven't agreed, take those out, "
                            + "or use the template that asks for a price and keeps the customer private.")
                }
            }

            if let loadError {
                Section { InlineErrorRow(error: loadError) { Task { await load(first: draft == nil) } } }
            }
        }
        .task { if draft == nil { await load(first: true) } }
        .sheet(item: $preview, onDismiss: { if sent { dismiss() } }) { p in
            LeadEmailPreviewSheet(preview: p,
                                  recipient: audience == .customer ? who : (supplier?.name ?? "the supplier")) {
                try await send(emailBody())
                sent = true
            }
        }
    }

    @ViewBuilder
    private var toLine: some View {
        if loading && draft == nil {
            HStack { ProgressView(); Text("Getting the email ready…").foregroundStyle(.secondaryText) }
        } else if let toEmail {
            let name = audience == .customer ? lead.displayName : (supplier?.contactName ?? supplier?.name ?? "")
            LabeledContent("To", value: name.isEmpty ? toEmail : "\(name) <\(toEmail)>")
        } else if draft != nil {
            Label(audience == .customer ? "This lead has no email address. Add one in its details first."
                  : supplier.map { "\($0.name) has no email address. Add one in Shop → Suppliers." } ?? "Choose who it goes to.",
                  systemImage: "exclamationmark.triangle")
                .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
        }
    }

    // MARK: Changes

    private func switchAudience(_ to: LeadAudience) {
        guard to != audience else { return }
        audience = to
        ccCustomer = false
        consent = false
        edited = false
        pending = nil
        usedReadyText = false
        templateUuid = nil
        Task { await load() }
    }

    private func pickSupplier(_ uuid: String?) {
        supplierUuid = uuid
        Task { await load() }
    }

    private func pickTemplate(_ uuid: String?) {
        templateUuid = uuid
        if usedReadyText { edited = false }
        usedReadyText = false
        Task { await load() }
    }

    private func pickSignature(_ uuid: String?) {
        signatureUuid = uuid
        if let s = draft?.signatures.first(where: { $0.uuid == uuid }) {
            signature = s.body
        } else {
            signature = draft?.signatures.isEmpty == false ? "" : (draft?.fallbackSignature ?? "")
        }
    }

    private func apply(_ d: LeadCompose) {
        draft = d
        subject = d.subject
        message = d.message
        edited = false
    }

    /// The server fills the template in for the customer or the chosen supplier (and picks the supplier on the lead's
    /// items when none was chosen). Wording they changed is kept until they say otherwise.
    private func load(first: Bool = false) async {
        loading = true
        defer { loading = false }
        do {
            let d = try await services.leads.compose(lead.uuid, audience: audience,
                                                     supplierUuid: audience == .supplier ? supplierUuid : nil,
                                                     template: templateUuid, step: first ? start.step : nil)
            loadError = nil
            if audience == .supplier { supplierUuid = d.supplierUuid }
            templateUuid = d.templateUuid
            if first {
                draft = d
                subject = start.subject ?? d.subject
                message = start.body ?? d.message
                let chosen = d.signatures.first { $0.uuid == d.signatureUuid }
                signatureUuid = chosen?.uuid
                signature = chosen?.body ?? d.fallbackSignature
            } else if edited {
                pending = d
            } else {
                apply(d)
            }
        } catch {
            loadError = error.asAPIError
        }
    }

    /// Back from changing the templates or signatures: new lists, the email as it is.
    private func refreshLists() async {
        guard let d = try? await services.leads.compose(lead.uuid, audience: audience,
                                                        supplierUuid: audience == .supplier ? supplierUuid : nil,
                                                        template: templateUuid) else { return }
        draft = d
        if let uuid = signatureUuid, !d.signatures.contains(where: { $0.uuid == uuid }) { signatureUuid = nil }
    }

    private func emailBody() -> LeadEmailBody {
        LeadEmailBody(subject: subject.trimmingCharacters(in: .whitespacesAndNewlines), message: message, ccMe: ccMe,
                      audience: audience.rawValue, supplierUuid: audience == .supplier ? supplierUuid : nil,
                      signature: signature.trimmedOrNil, ccCustomer: audience == .supplier ? ccCustomer : nil,
                      consentConfirmed: needsConsent ? consent : nil, templateUuid: usedReadyText ? nil : templateUuid)
    }
}

/// The finished email before it goes: who it's from and to, the copies, the subject and the body as they'll see it
/// (drawn natively, no web view). Send it, or go back and change something.
struct LeadEmailPreviewSheet: View {
    let preview: LeadEmailPreview
    let recipient: String
    let send: () async throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var sending = false
    @State private var error: APIError?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("From", value: preview.from)
                    if let replyTo = preview.replyTo, !preview.from.contains(replyTo) {
                        LabeledContent("Replies go to", value: replyTo)
                    }
                    LabeledContent("To", value: preview.toName.map { "\($0) <\(preview.to)>" } ?? preview.to)
                    if !preview.cc.isEmpty { LabeledContent("Copy to", value: preview.cc.joined(separator: ", ")) }
                    LabeledContent("Subject", value: preview.subject)
                } header: {
                    Text("This is what \(recipient) will get").font(.wsHeadline).foregroundStyle(.primary).textCase(nil)
                } footer: {
                    Text("Nothing has been sent yet. Read it through, then send it.")
                }
                Section {
                    MailHTMLText(html: preview.html)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .accessibilityIdentifier("leadPreview.body")
                }
                if let error { Section { InlineErrorRow(error: error) } }
            }
            // Always in view, however long the email: nobody has to find Send at the bottom of it.
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button {
                        Task { await go() }
                    } label: {
                        HStack {
                            if sending { ProgressView() }
                            Text("Send to \(recipient)").bold()
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(sending)
                    .accessibilityIdentifier("leadPreview.send")
                    Button {
                        dismiss()
                    } label: {
                        Text("Change something").frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .disabled(sending)
                    .accessibilityIdentifier("leadPreview.change")
                }
                .padding()
                .background(.bar)
            }
            .navigationTitle("Check before sending")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) { Button("Back") { dismiss() }.disabled(sending) }
            }
            .interactiveDismissDisabled(sending)
        }
    }

    private func go() async {
        sending = true
        error = nil
        defer { sending = false }
        do {
            try await send()
            dismiss()
        } catch {
            self.error = error.asAPIError
        }
    }
}

// MARK: - From order to paid

/// Won → ordered from the supplier → on its way → delivered → invoice sent → paid, one tap each, with the next step
/// marked and its button right there. Each step can tell the customer by email, or be undone.
struct LeadOrderSection: View {
    let lead: Lead
    let canWork: Bool
    let compose: (LeadComposeStart) -> Void
    let editItems: () -> Void
    /// Opens the invoice (`send`: with its email window open).
    let openInvoice: (LeadInvoiceOpen) -> Void
    let onLead: (Lead) async -> Void
    /// Just the rows, inside another card (the lead page's "Do it here", Order tab).
    var bare = false
    /// The win is marked from "What to do now" ("Jane said yes", confirmed first), as on the web: no "We won it" here.
    var wonFromNowCard = false
    @Environment(\.services) private var services
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var tracking = ""
    @State private var vat: Decimal = 20
    @State private var busy: String?
    @State private var problem: APIError?
    @State private var done: String?
    @State private var confirmingPaid = false
    @State private var paidBy = "bank_transfer"

    private struct Row: Identifiable {
        let id: String
        let label: String
        let isDone: Bool
        let at: Date?
    }

    private var order: LeadOrder? { lead.order }
    private var invoice: LeadOrder.Invoice? { order?.invoices.first }
    private var next: String { order?.next ?? "won" }
    private var currency: String { order?.currency ?? lead.currency ?? Formatters.defaultCurrency }
    private var who: String { lead.firstName.nonEmpty ?? "the customer" }

    private var rows: [Row] {
        [Row(id: "won", label: "Won", isDone: order?.won == true, at: order?.wonAt),
         Row(id: "ordered", label: "Ordered from the supplier", isDone: order?.orderedAt != nil, at: order?.orderedAt),
         Row(id: "shipped", label: "On its way", isDone: order?.shippedAt != nil, at: order?.shippedAt),
         Row(id: "delivered", label: "Delivered", isDone: order?.deliveredAt != nil, at: order?.deliveredAt),
         Row(id: "invoice", label: "Invoice sent", isDone: invoice.map { !$0.isDraft } ?? false, at: invoice?.sentAt),
         Row(id: "paid", label: "Paid", isDone: invoice?.isPaid == true, at: invoice?.paidAt)]
    }

    var body: some View {
        if bare {
            Group { content }.disabled(busy != nil)
        } else {
            DetailSection("From order to paid", systemImage: "shippingbox") { content }
                .disabled(busy != nil)
        }
    }

    @ViewBuilder
    private var content: some View {
        if next == "done" {
            Label("All done: delivered and paid.", systemImage: "checkmark.seal.fill")
                .font(.wsSubheadline.weight(.semibold)).foregroundStyle(Tone.success.textColor)
        }
        if let done {
            Label(done, systemImage: "checkmark.circle.fill").font(.wsSubheadline).foregroundStyle(Tone.success.textColor)
        }
        if let problem, !isItemsProblem {
            InlineErrorRow(error: problem)
        }
        ForEach(rows) { row in rowView(row) }
    }

    private func isNext(_ row: Row) -> Bool {
        row.id == next || (row.id == "invoice" && (next == "invoice" || next == "send_invoice"))
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        let now = isNext(row) && !row.isDone
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: row.isDone ? "checkmark.circle.fill" : now ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(row.isDone ? Tone.success.color : now ? Color.accentColor : Color.secondary)
                    .font(.wsHeadline)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.label).font(.wsSubheadline.weight(row.isDone || now ? .semibold : .regular))
                        .accessibilityValue(row.isDone ? "Done" : now ? "Next" : "")
                    if row.isDone, let at = row.at {
                        Text(at, format: .dateTime.day().month().hour().minute()).font(.wsCaption).foregroundStyle(.secondaryText)
                    }
                    if row.id == "shipped", let ref = order?.trackingRef {
                        Text("Tracking: \(ref)").font(.wsCaption).foregroundStyle(.secondaryText)
                    }
                    if row.id == "invoice", let invoice { invoiceLink(invoice) }
                }
                Spacer(minLength: 0)
                if row.isDone, canWork, ["ordered", "shipped", "delivered"].contains(row.id) {
                    Button {
                        Task { await step(row.id, undo: true) }
                    } label: {
                        Label("Undo", systemImage: "arrow.uturn.backward").font(.wsSubheadline).frame(minHeight: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Undo \(row.label)")
                }
            }
            if row.isDone, canWork, lead.email != nil, ["ordered", "shipped", "delivered"].contains(row.id) {
                Button { compose(LeadComposeStart(audience: .customer, step: row.id)) } label: {
                    Label("Tell \(who)", systemImage: "envelope")
                }
                .buttonStyle(.borderless)
                .padding(.leading, 34)
            }
            if canWork, now {
                Text(hint(row.id))
                    .font(.wsSubheadline).foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 34)
                actions(row.id)
                    .padding(.leading, 34)
            }
        }
        .padding(.vertical, 4)
    }

    private func invoiceLink(_ invoice: LeadOrder.Invoice) -> some View {
        let total = Formatters.money(invoice.total, currency: invoice.currency ?? currency) ?? ""
        let state = invoice.isDraft ? "not sent yet"
            : invoice.isPaid ? "paid" : "\(Formatters.money(invoice.balanceDue, currency: invoice.currency ?? currency) ?? "") to pay"
        return Button { openInvoice(LeadInvoiceOpen(uuid: invoice.uuid, send: false)) } label: {
            Text("Invoice \(invoice.number) · \(total) · \(state)").font(.wsCaption).multilineTextAlignment(.leading)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("leadOrder.invoice")
    }

    @ViewBuilder
    private func actions(_ id: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch id {
            case "won":
                if !wonFromNowCard { stepButton("We won it", id) }
                if lead.suppliersContacted.isEmpty {
                    Button { compose(LeadComposeStart(audience: .supplier)) } label: {
                        Label("Send to a supplier", systemImage: "paperplane")
                    }
                    .buttonStyle(.action)
                    .accessibilityIdentifier("leadOrder.sendToSupplier")
                }
                if lead.items?.lines.isEmpty == true {
                    Button { editItems() } label: { Label("Add the items", systemImage: "list.bullet") }
                        .buttonStyle(.action)
                        .accessibilityIdentifier("leadOrder.addItems")
                }
            case "ordered":
                // The email lists the items and ticks "ordered" once it's sent.
                Button {
                    compose(LeadComposeStart(audience: .supplier, template: "builtin:supplier:place_order", markOnSend: "ordered"))
                } label: {
                    Label("Email the order to the supplier", systemImage: "paperplane.fill")
                }
                .buttonStyle(.action(prominent: true))
                .accessibilityIdentifier("leadOrder.emailOrder")
                stepButton("Mark as ordered", id, prominent: false)
            case "shipped":
                TextField("Tracking reference (optional)", text: $tracking)
                    .textFieldStyle(.roundedBorder)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                stepButton("Mark as on its way", id, systemImage: "truck.box")
                Button("It's already delivered") { Task { await step("delivered") } }
                    .buttonStyle(.borderless)
            case "delivered":
                stepButton("Mark as delivered", id)
            case "invoice":
                invoiceActions
            case "paid":
                paidActions
            default:
                EmptyView()
            }
        }
    }

    private func stepButton(_ title: String, _ id: String, systemImage: String = "checkmark", prominent: Bool = true) -> some View {
        Button { Task { await step(id) } } label: {
            HStack {
                if busy == id { ProgressView().tint(prominent ? .white : nil) }
                Label(title, systemImage: systemImage)
            }
        }
        .buttonStyle(.action(prominent: prominent))
        .accessibilityIdentifier("leadOrder.do.\(id)")
    }

    @ViewBuilder
    private var invoiceActions: some View {
        if let invoice {
            if invoice.isDraft {
                Button { openInvoice(LeadInvoiceOpen(uuid: invoice.uuid, send: true)) } label: {
                    Label("Check and send invoice \(invoice.number)", systemImage: "paperplane.fill")
                }
                .buttonStyle(.action(prominent: true))
                .accessibilityIdentifier("leadOrder.sendInvoice")
            }
        } else if lead.permissions?.canInvoice == true {
            Picker("VAT", selection: $vat) {
                Text("VAT 20%").tag(Decimal(20))
                Text("VAT 5%").tag(Decimal(5))
                Text("No VAT").tag(Decimal(0))
            }
            .pickerStyle(.segmented)
            Button { Task { await makeInvoice() } } label: {
                HStack {
                    if busy == "invoice" { ProgressView().tint(.white) }
                    Label("Create the invoice", systemImage: "doc.text")
                }
            }
            .buttonStyle(.action(prominent: true))
            .accessibilityIdentifier("leadOrder.createInvoice")
            if let problem, isItemsProblem {
                Label(problem.plainMessage, systemImage: "exclamationmark.triangle")
                    .font(.wsSubheadline).foregroundStyle(Tone.danger.textColor)
                Button { editItems() } label: { Label("Change the items", systemImage: "list.bullet") }
                    .buttonStyle(.action)
            }
        } else {
            Text("Ask someone who can create invoices to do this.").font(.wsCaption).foregroundStyle(.secondaryText)
        }
    }

    @ViewBuilder
    private var paidActions: some View {
        if let invoice {
            if lead.permissions?.canMarkPaid != true {
                Text("Ask someone who can record payments to do this.").font(.wsCaption).foregroundStyle(.secondaryText)
            } else if confirmingPaid {
                Text("Record \(Formatters.money(invoice.balanceDue, currency: invoice.currency ?? currency) ?? "the balance") paid today by")
                    .font(.wsSubheadline)
                Picker("Paid by", selection: $paidBy) {
                    Text("Bank").tag("bank_transfer")
                    Text("Card").tag("credit_card")
                    Text("Cash").tag("cash")
                }
                .pickerStyle(.segmented)
                HStack(spacing: 8) {
                    Button { Task { await markPaid(invoice) } } label: {
                        HStack {
                            if busy == "paid" { ProgressView().tint(.white) }
                            Text("Yes, it's paid")
                        }
                    }
                    .buttonStyle(.action(prominent: true))
                    .accessibilityIdentifier("leadOrder.confirmPaid")
                    Button("Not yet") { confirmingPaid = false }.buttonStyle(.action)
                }
            } else {
                Button { confirmingPaid = true } label: { Label("Mark as paid", systemImage: "sterlingsign.circle") }
                    .buttonStyle(.action(prominent: true))
                    .accessibilityIdentifier("leadOrder.markPaid")
            }
        }
    }

    /// What to do now, in plain words, under the next step (the same words as the web).
    private func hint(_ id: String) -> String {
        switch id {
        case "won":
            let press = wonFromNowCard ? "tap “\(lead.firstName.nonEmpty ?? "They") said yes” under What to do now"
                                       : "tap “We won it”"
            if lead.suppliersContacted.isEmpty { return "Need a price? Ask a supplier first. When \(who) says yes, \(press)." }
            if lead.items?.lines.isEmpty == true {
                return "Add what \(who) wants and the price: the order and the invoice are made from them. "
                    + "When \(who) says yes, \(press)."
            }
            return "When \(who) says yes to your price, \(press)."
        case "ordered":
            return "Email the order to the supplier: it lists the items and ticks this step for you. Ordered by phone? "
                + "Tap “Mark as ordered”."
        case "shipped":
            return "When the supplier sends it, tap “Mark as on its way”. Add the tracking number if you have one, so you can "
                + "tell \(who)."
        case "delivered": return "When \(who) has it, tap “Mark as delivered”."
        case "invoice":
            return invoice != nil
                ? "Check the invoice, then send it to \(who). It goes from your email account with the PDF attached."
                : "Make the invoice for \(who). It's made from the items and prices on this lead, and you check it before it goes."
        case "paid": return "When \(who)'s money is in your account, tap “Mark as paid”."
        default: return ""
        }
    }

    private var isItemsProblem: Bool {
        ["ORDER_NO_LINES", "ORDER_ITEM_PRICE"].contains(problem?.serverError?.code ?? "")
    }

    // MARK: Work

    private func run(_ id: String, _ work: () async throws -> String) async {
        busy = id
        problem = nil
        done = nil
        defer { busy = nil }
        do {
            done = try await work()
        } catch {
            problem = error.asAPIError
        }
    }

    private func step(_ id: String, undo: Bool = false) async {
        await run(id + (undo ? "-undo" : "")) {
            let ref = id == "shipped" ? tracking.trimmedOrNil : nil
            let updated = try await services.leads.progress(lead.uuid, LeadProgressBody(step: id, undo: undo ? true : nil,
                                                                                         trackingRef: ref))
            if id == "shipped" { tracking = "" }
            await onLead(updated)
            if undo { return "Undone." }
            switch id {
            case "won": return "Won. Well done!"
            case "shipped": return "Marked as on its way."
            default: return "Marked as \(id)."
            }
        }
    }

    private func makeInvoice() async {
        await run("invoice") {
            let result = try await services.leads.invoice(lead.uuid, taxRate: vat)
            await refresh()
            return result.existing == true ? "This lead already has an invoice." : "Invoice ready. Check it, then send it."
        }
    }

    private func markPaid(_ invoice: LeadOrder.Invoice) async {
        await run("paid") {
            _ = try await services.invoices.markPaid(invoice.uuid, PaymentBody(amount: invoice.balanceDue, paymentMethod: paidBy,
                                                                               paymentDate: CalendarDay(date: Date())))
            confirmingPaid = false
            await refresh()
            return "Invoice \(invoice.number) marked as paid."
        }
    }

    private func refresh() async {
        if let lead = try? await services.leads.lead(lead.uuid) { await onLead(lead) }
    }
}

/// An invoice to open from the lead (pushed by the lead's page, not from inside a list row).
struct LeadInvoiceOpen: Hashable, Identifiable {
    let uuid: String
    let send: Bool
    var id: String { uuid + (send ? "-send" : "") }
}

// MARK: - Suppliers

/// Which suppliers the lead went to and whether they answered; send it on from here.
struct LeadSuppliersSection: View {
    let lead: Lead
    let canWork: Bool
    let compose: (LeadComposeStart) -> Void

    var body: some View {
        DetailSection("Suppliers", systemImage: "building.2") {
            if lead.suppliersContacted.isEmpty {
                Text("Not sent to a supplier yet. Pass the lead on, or ask for a price, from here.")
                    .font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
            ForEach(lead.suppliersContacted) { s in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.name).font(.wsSubheadline.weight(.semibold))
                        Text(sentText(s)).font(.wsCaption).foregroundStyle(.secondaryText)
                        if s.replies > 0 {
                            Text("Replied\(s.lastReplyAt.map { " " + $0.formatted(.relative(presentation: .named)) } ?? "") (on the timeline)")
                                .font(.wsCaption.weight(.semibold)).foregroundStyle(Tone.success.textColor)
                        } else {
                            Text("No reply yet").font(.wsCaption).foregroundStyle(.secondaryText)
                        }
                    }
                    Spacer(minLength: 0)
                    if canWork, let uuid = s.supplierUuid {
                        Button("Email again") { compose(LeadComposeStart(audience: .supplier, supplierUuid: uuid)) }
                            .buttonStyle(.borderless)
                    }
                }
                .padding(.vertical, 2)
            }
            if canWork {
                Button { compose(LeadComposeStart(audience: .supplier)) } label: {
                    Label("Send to a supplier", systemImage: "paperplane")
                }
                .accessibilityIdentifier("lead.suppliers.send")
            }
        }
    }

    private func sentText(_ s: LeadSupplierContact) -> String {
        guard s.sent > 0 else { return "Wrote to us" }
        let times = s.sent == 1 ? "once" : "\(s.sent) times"
        return "Sent \(times)" + (s.lastSentAt.map { ", last " + $0.formatted(.relative(presentation: .named)) } ?? "")
    }
}

// MARK: - Items

/// What they want, item by item, with the price each: the invoice is made from these.
struct LeadItemsSection: View {
    let items: LeadItems
    let currency: String
    let canWork: Bool
    let edit: () -> Void

    var body: some View {
        DetailSection("What they want", systemImage: "list.bullet.rectangle") {
            if items.lines.isEmpty {
                Text("No items yet. Add what they want and the price of each, so the invoice can be made from them.")
                    .font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
            ForEach(Array(items.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.name).font(.wsSubheadline)
                        Text(detail(line)).font(.wsCaption).foregroundStyle(.secondaryText)
                    }
                    Spacer(minLength: 8)
                    if let total = line.lineTotal {
                        Text(Formatters.money(total, currency: currency) ?? "").font(.wsSubheadline).monospacedDigit()
                    } else {
                        Text("No price yet").font(.wsCaption).foregroundStyle(Tone.warning.textColor)
                    }
                }
            }
            if items.totalValue > 0 {
                LabeledContent("Total", value: Formatters.money(items.totalValue, currency: currency) ?? "")
            }
            if canWork {
                Button { edit() } label: {
                    Label(items.lines.isEmpty ? "Add items" : "Change the items", systemImage: "square.and.pencil")
                }
                .accessibilityIdentifier("lead.items.edit")
            }
        }
    }

    private func detail(_ line: LeadItems.Line) -> String {
        var parts = ["\(line.quantity) ×"
                     + (line.unitPrice.flatMap { " " + (Formatters.money($0, currency: currency) ?? "") } ?? " no price")]
        if let supplier = line.supplierName { parts.append(supplier) }
        return parts.joined(separator: " · ")
    }
}

/// Change the whole list: what, how many, the price each, and the supplier.
struct LeadItemsSheet: View {
    let items: LeadItems
    let currency: String
    let save: ([LeadItemBody]) async throws -> Void
    @State private var rows: [Row]

    struct Row: Identifiable {
        let id = UUID()
        var uuid: String?
        var name = ""
        var quantity = "1"
        var price = ""
        var supplierUuid: String?
    }

    init(items: LeadItems, currency: String, save: @escaping ([LeadItemBody]) async throws -> Void) {
        self.items = items
        self.currency = currency
        self.save = save
        let rows = items.lines.map {
            Row(uuid: $0.uuid, name: $0.name, quantity: "\($0.quantity)", price: $0.unitPrice.map { "\($0)" } ?? "",
                supplierUuid: $0.supplierUuid)
        }
        _rows = State(initialValue: rows.isEmpty ? [Row()] : rows)
    }

    static func number(_ text: String) -> Decimal? {
        Decimal(string: text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
    }

    /// The rows to send, or nil while one isn't right (a blank row is left out).
    static func bodies(_ rows: [Row]) -> [LeadItemBody]? {
        var out: [LeadItemBody] = []
        for row in rows {
            let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty && row.price.trimmedOrNil == nil { continue }
            guard !name.isEmpty, let qty = number(row.quantity), qty > 0 else { return nil }
            var price: Decimal?
            if row.price.trimmedOrNil != nil {
                guard let p = number(row.price), p > 0 else { return nil }
                price = p
            }
            out.append(LeadItemBody(uuid: row.uuid, name: name, quantity: qty, unitPrice: price, supplierUuid: row.supplierUuid))
        }
        return out
    }

    var body: some View {
        LeadSheet(title: "What they want", action: "Save", canSave: Self.bodies(rows) != nil) {
            try await save(Self.bodies(rows) ?? [])
        } content: {
            ForEach($rows) { $row in
                Section {
                    TextField("What they want", text: $row.name)
                    LabeledContent("How many") {
                        TextField("1", text: $row.quantity).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Price each (\(currency))") {
                        TextField("Not known yet", text: $row.price).keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    if !items.suppliers.isEmpty {
                        Picker("Supplier", selection: $row.supplierUuid) {
                            Text("None").tag(String?.none)
                            ForEach(items.suppliers.filter { $0.isActive || $0.uuid == row.supplierUuid }) { s in
                                Text(s.name).tag(Optional(s.uuid))
                            }
                        }
                    }
                    Button("Remove this item", role: .destructive) { rows.removeAll { $0.id == row.id } }
                }
            }
            Section {
                Button { rows.append(Row()) } label: { Label("Add an item", systemImage: "plus") }
            } footer: {
                Text("The invoice is made from these, so give each one a price.")
            }
        }
    }
}

// MARK: - Templates and signatures

/// The ready emails (built-in and the workspace's own) and the signatures: yours and the company's.
struct LeadEmailSetupView: View {
    var onClose: () -> Void = {}
    @Environment(\.services) private var services
    @State private var templates: LeadTemplatesBundle?
    @State private var signatures: LeadSignatureList?
    @State private var error: APIError?
    @State private var editing: Editor?

    enum Editor: Identifiable {
        case template(LeadEmailTemplate?, LeadAudience)
        case signature(LeadSignature?, company: Bool)

        var id: String {
            switch self {
            case .template(let t, let a): "t-\(a.rawValue)-\(t?.uuid ?? "new")"
            case .signature(let s, let company): "s-\(company)-\(s?.uuid ?? "new")"
            }
        }
    }

    var body: some View {
        List {
            if let error { Section { InlineErrorRow(error: error) { Task { await load() } } } }
            if let signatures {
                let mine = signatures.list.filter(\.isMine)
                let company = signatures.list.filter { !$0.isMine }
                Section {
                    ForEach(mine) { s in signatureRow(s, canEdit: true) }
                    Button { editing = .signature(nil, company: false) } label: { Label("Add a signature", systemImage: "plus") }
                } header: {
                    Text("Your signatures")
                } footer: {
                    Text("The default one goes under your emails. You can pick another, or change it, on each email.")
                }
                Section {
                    if company.isEmpty { Text("None yet.").foregroundStyle(.secondaryText) }
                    ForEach(company) { s in signatureRow(s, canEdit: signatures.canEditNamespace) }
                    if signatures.canEditNamespace {
                        Button { editing = .signature(nil, company: true) } label: { Label("Add a company signature", systemImage: "plus") }
                    }
                } header: {
                    Text("Company signatures")
                } footer: {
                    Text("Anyone can use a company signature. Only managers can change them.")
                }
            }
            if let templates {
                ForEach(LeadAudience.allCases) { audience in
                    Section {
                        ForEach(templates.templates(audience)) { t in templateRow(t, canEdit: templates.canEdit) }
                        if templates.canEdit {
                            Button { editing = .template(nil, audience) } label: { Label("Add a template", systemImage: "plus") }
                        }
                    } header: {
                        Text(audience == .customer ? "Emails to the customer" : "Emails to a supplier")
                    } footer: {
                        if !templates.canEdit { Text("Only a lead manager can change the templates.") }
                    }
                }
            } else if error == nil {
                Section { HStack { ProgressView(); Text("Loading…").foregroundStyle(.secondaryText) } }
            }
        }
        .navigationTitle("Templates and signatures")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onDisappear { onClose() }
        .sheet(item: $editing) { editor in
            switch editor {
            case .template(let t, let audience):
                LeadTemplateEditor(template: t, audience: audience,
                                   placeholders: templates?.placeholders[audience] ?? []) { body in
                    // A built-in one is a starting point: saving it makes the workspace's own copy.
                    try await services.leads.saveTemplate(t?.builtin == false ? t?.uuid : nil, body)
                    await load()
                } delete: {
                    guard let uuid = t?.uuid, t?.builtin == false else { return }
                    try await services.leads.deleteTemplate(uuid)
                    await load()
                }
            case .signature(let s, let company):
                LeadSignatureEditor(signature: s, company: company) { body in
                    try await services.leads.saveSignature(s?.uuid, body)
                    await load()
                } delete: {
                    guard let uuid = s?.uuid else { return }
                    try await services.leads.deleteSignature(uuid)
                    await load()
                }
            }
        }
    }

    private func signatureRow(_ s: LeadSignature, canEdit: Bool) -> some View {
        Button { editing = .signature(s, company: !s.isMine) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(s.name).font(.wsSubheadline.weight(.semibold))
                    if s.isDefault { StatusBadge(text: "Default", systemImage: "star.fill", tone: .brand) }
                }
                Text(s.body).font(.wsCaption).foregroundStyle(.secondaryText).lineLimit(2)
            }
            .foregroundStyle(Color(.label))
        }
        .disabled(!canEdit)
    }

    private func templateRow(_ t: LeadEmailTemplate, canEdit: Bool) -> some View {
        Button { editing = .template(t, t.audience) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(t.name).font(.wsSubheadline.weight(.semibold))
                    if t.builtin { StatusBadge(text: "Ready-made", systemImage: "sparkles", tone: .neutral) }
                    if t.isDefault { StatusBadge(text: "Default", systemImage: "star.fill", tone: .brand) }
                }
                Text(t.subject).font(.wsCaption).foregroundStyle(.secondaryText).lineLimit(1)
            }
            .foregroundStyle(Color(.label))
        }
        .disabled(!canEdit)
    }

    private func load() async {
        do {
            async let t = services.leads.templates()
            async let s = services.leads.signatures()
            (templates, signatures) = try await (t, s)
            error = nil
        } catch {
            self.error = error.asAPIError
        }
    }
}

struct LeadTemplateEditor: View {
    let template: LeadEmailTemplate?
    let audience: LeadAudience
    let placeholders: [LeadTemplatesBundle.Placeholder]
    let save: (LeadTemplateBody) async throws -> Void
    let delete: () async throws -> Void
    @State private var name: String
    @State private var subject: String
    @State private var bodyText: String
    @State private var isDefault: Bool
    @State private var deleteError: APIError?

    init(template: LeadEmailTemplate?, audience: LeadAudience, placeholders: [LeadTemplatesBundle.Placeholder],
         save: @escaping (LeadTemplateBody) async throws -> Void, delete: @escaping () async throws -> Void) {
        self.template = template
        self.audience = audience
        self.placeholders = placeholders
        self.save = save
        self.delete = delete
        _name = State(initialValue: template.map { $0.builtin ? "\($0.name) (ours)" : $0.name } ?? "")
        _subject = State(initialValue: template?.subject ?? "")
        _bodyText = State(initialValue: template?.body ?? "")
        _isDefault = State(initialValue: template?.builtin == false && template?.isDefault == true)
    }

    var body: some View {
        LeadSheet(title: template == nil || template?.builtin == true ? "New template" : "Template", action: "Save",
                  canSave: name.trimmedOrNil != nil && subject.trimmedOrNil != nil && bodyText.trimmedOrNil != nil) {
            try await save(LeadTemplateBody(audience: audience.rawValue, name: name.trimmingCharacters(in: .whitespaces),
                                            subject: subject.trimmingCharacters(in: .whitespaces), body: bodyText,
                                            isDefault: isDefault))
        } content: {
            if template?.builtin == true {
                Section { Text("This is a ready-made one. Saving makes your own copy to change.").font(.wsSubheadline) }
            }
            Section {
                TextField("Name", text: $name)
                TextField("Subject", text: $subject)
                TextField("Message", text: $bodyText, axis: .vertical).lineLimit(8...24)
                Toggle("Use this one first", isOn: $isDefault)
            } footer: {
                Text("Your signature goes under it, so end with the sign-off only.")
            }
            if !placeholders.isEmpty {
                Section {
                    ForEach(placeholders) { p in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("{{\(p.name)}}").font(.wsFootnote.monospaced()).textSelection(.enabled)
                            if let d = p.description { Text(d).font(.wsCaption).foregroundStyle(.secondaryText) }
                        }
                    }
                } header: {
                    Text("Filled in for you")
                } footer: {
                    Text("Type one of these and it's replaced with the lead's details when you write an email.")
                }
            }
            if let template, !template.builtin {
                Section {
                    if let deleteError { InlineErrorRow(error: deleteError) }
                    DeleteButton(title: "Delete template", message: "The template is removed for everyone. Emails already sent stay as they are.") {
                        do {
                            try await delete()
                            return true
                        } catch {
                            deleteError = error.asAPIError
                            return false
                        }
                    }
                }
            }
        }
    }
}

struct LeadSignatureEditor: View {
    let signature: LeadSignature?
    let company: Bool
    let save: (LeadSignatureBody) async throws -> Void
    let delete: () async throws -> Void
    @State private var name: String
    @State private var bodyText: String
    @State private var isDefault: Bool
    @State private var deleteError: APIError?

    init(signature: LeadSignature?, company: Bool, save: @escaping (LeadSignatureBody) async throws -> Void,
         delete: @escaping () async throws -> Void) {
        self.signature = signature
        self.company = company
        self.save = save
        self.delete = delete
        _name = State(initialValue: signature?.name ?? (company ? "Company signature" : "My signature"))
        _bodyText = State(initialValue: signature?.body ?? "")
        _isDefault = State(initialValue: signature?.isDefault ?? false)
    }

    var body: some View {
        LeadSheet(title: signature == nil ? "New signature" : "Signature", action: "Save",
                  canSave: name.trimmedOrNil != nil && bodyText.trimmedOrNil != nil) {
            try await save(LeadSignatureBody(name: name.trimmingCharacters(in: .whitespaces), body: bodyText,
                                             scope: signature == nil ? (company ? "company" : "mine") : nil,
                                             isDefault: isDefault))
        } content: {
            Section {
                TextField("Name", text: $name)
                TextField("Kind regards,\nYour name\nCompany · phone", text: $bodyText, axis: .vertical).lineLimit(3...10)
                Toggle(company ? "The company's default" : "My default", isOn: $isDefault)
            } footer: {
                Text(company ? "Anyone in the workspace can use it." : "Only you use it.")
            }
            if signature != nil {
                Section {
                    if let deleteError { InlineErrorRow(error: deleteError) }
                    DeleteButton(title: "Delete signature", message: "Emails already sent stay as they are.") {
                        do {
                            try await delete()
                            return true
                        } catch {
                            deleteError = error.asAPIError
                            return false
                        }
                    }
                }
            }
        }
    }
}
