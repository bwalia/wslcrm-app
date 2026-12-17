import SwiftUI

/// One lead, from reading it to reporting the sale. The buttons follow what the server says this login may do.
struct SupplierLeadDetailView: View {
    let leadId: String
    let identity: SupplierIdentity
    @Environment(\.services) private var services
    @State private var state: LoadState<SupplierLead> = .idle
    @State private var sheet: Sheet?
    @State private var busy = false
    @State private var actionError: APIError?
    @State private var banner: String?
    @State private var declining = false
    @State private var declineReason = ""

    enum Sheet: String, Identifiable {
        case claim, sign, emailCustomer, messageUs, outcome
        var id: String { rawValue }
    }

    private var buyer: String { identity.buyerName }
    private var api: SupplierPortalAPI { services.supplierPortal }

    var body: some View {
        Group {
            switch state {
            case .idle, .loading: SkeletonList(rows: 4)
            case .failed(let error):
                if case .notFound = error {
                    ContentUnavailableView("Lead not found", systemImage: "person.crop.circle.badge.questionmark",
                                           description: Text("This lead doesn’t exist, or it isn’t one of yours."))
                } else {
                    ErrorStateView(error: error) { Task { await load() } }
                }
            case .loaded(let lead): content(lead)
            }
        }
        .navigationTitle("Lead")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        // While the agreement waits for a signature, the lead can become theirs at any moment.
        .task(id: state.value?.state) {
            while state.value?.state == .signAgreement, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                if !Task.isCancelled, sheet == nil { await load() }
            }
        }
        .wsRefreshable { await load() }
        .safeAreaInset(edge: .bottom) { bannerView }
        .animation(.easeOut(duration: 0.2), value: banner)
        .sheet(item: $sheet, onDismiss: { Task { await load() } }) { sheet in
            if let lead = state.value { sheetView(sheet, lead) }
        }
        .alert(declineTitle, isPresented: $declining) {
            TextField("Reason (optional)", text: $declineReason)
            Button(state.value?.state == .signAgreement ? "Give up" : "Pass", role: .destructive) {
                let reason = declineReason.trimmedOrNil
                declineReason = ""
                Task { await act("You passed on this lead") { try await api.decline(leadId, reason: reason) } }
            }
            Button("Keep it", role: .cancel) { declineReason = "" }
        } message: {
            Text(declineMessage)
        }
    }

    // MARK: The page

    private func content(_ lead: SupplierLead) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(lead.title).font(.wsTitle2.bold()).accessibilityAddTraits(.isHeader)
                    StatusBadge(text: lead.stateLabel, systemImage: lead.state.systemImage, tone: lead.state.tone)
                        .accessibilityIdentifier("supplier.lead.state")
                    Text([lead.reference, lead.region,
                          Formatters.day(lead.offeredAt).map { "\((lead.kind ?? .offer).receivedWord) \($0)" }]
                        .compactMap { $0?.trimmedOrNil }.joined(separator: " · "))
                        .font(.wsSubheadline).foregroundStyle(.secondaryText)
                }
                .padding(.vertical, 4)
                if let notice = lead.notice(buyer: buyer) {
                    Label(notice.text, systemImage: notice.systemImage)
                        .font(.wsSubheadline).foregroundStyle(notice.tone.textColor)
                        .accessibilityIdentifier("supplier.lead.notice")
                }
                if let actionError { InlineErrorRow(error: actionError) }
            }
            agreementSection(lead)
            takeSection(lead)
            if lead.kind == .emailed { ourEmailsSection(lead) } else { briefSection(lead) }
            if lead.state.isMine || lead.state == .toAccept { customerSection(lead) }
            conversationSection(lead)
            ForEach(lead.chats ?? []) { chat in
                if lead.state.isMine { SupplierChatSection(chat: chat, customer: lead.customer?.name) }
            }
            if lead.can.report == true {
                Section {
                    Button { sheet = .outcome } label: { Label("Report the outcome", systemImage: "flag.checkered") }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("supplier.report")
                } footer: {
                    Text("Tell us whether this lead turned into a sale. You can report it once.")
                }
            }
            termsSection(lead)
        }
        .accessibilityIdentifier("supplier.lead")
        .disabled(busy)
    }

    @ViewBuilder
    private func agreementSection(_ lead: SupplierLead) -> some View {
        if let status = lead.agreementStatus(buyer: buyer) {
            Section {
                Label(status.title, systemImage: "signature").font(.wsHeadline)
                Text(status.text).font(.wsSubheadline)
                if lead.can.sign == true {
                    Button { sheet = .sign } label: { Label("Read and sign", systemImage: "signature") }
                        .buttonStyle(.large())
                        .accessibilityIdentifier("supplier.sign")
                }
                if lead.can.decline == true {
                    Button("Give up this lead", role: .destructive) { declining = true }.frame(minHeight: 44)
                }
            }
        }
    }

    /// Claim, accept or pass on a new lead.
    @ViewBuilder
    private func takeSection(_ lead: SupplierLead) -> some View {
        if lead.can.claim == true || lead.can.accept == true {
            Section {
                if lead.can.claim == true {
                    Button { sheet = .claim } label: { Label("Claim this lead", systemImage: "hand.raised.fill") }
                        .buttonStyle(.large())
                        .accessibilityIdentifier("supplier.claim")
                }
                if lead.can.accept == true {
                    Button {
                        Task { await act("The lead is yours") { try await api.accept(leadId) } }
                    } label: {
                        Label("Accept this lead", systemImage: "checkmark")
                    }
                    .buttonStyle(.large())
                    .accessibilityIdentifier("supplier.accept")
                }
                if lead.can.decline == true {
                    Button("Pass on this lead", role: .destructive) { declining = true }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("supplier.decline")
                }
            } footer: {
                if lead.can.claim == true {
                    Text("We hold it for you\(lead.claimHours.map { " for \($0) hours" } ?? "") while you sign a short agreement. "
                         + "Once it’s signed the lead is yours.")
                }
            }
        }
    }

    private func briefSection(_ lead: SupplierLead) -> some View {
        Section("What the customer wants") {
            Text(lead.brief?.trimmedOrNil ?? "No more detail than the title yet.").font(.wsBody)
            DetailRow(label: "Estimated value", value: Formatters.money(lead.dealValue, currency: lead.currency) ?? "Not known")
            DetailRow(label: "Region", value: lead.region)
            if let message = lead.message?.trimmedOrNil {
                VStack(alignment: .leading, spacing: 4) {
                    Text("A note from \(buyer)").font(.wsFootnote).foregroundStyle(.secondaryText)
                    Text(message).font(.wsBody)
                }
            }
        }
    }

    @ViewBuilder
    private func termsSection(_ lead: SupplierLead) -> some View {
        if let terms = lead.terms {
            Section("Commission terms") {
                DetailRow(label: "Commission", value: terms.commission ?? lead.commission)
                if let months = terms.commissionMonths {
                    DetailRow(label: "Applies to", value: "Sales to this customer within \(months) months of signing")
                }
                if let days = terms.paymentTermsDays {
                    DetailRow(label: "Payment", value: "Within \(days) days of our commission invoice")
                }
            }
        }
    }

    private func customerSection(_ lead: SupplierLead) -> some View {
        Section("The customer") {
            if let customer = lead.customer, lead.contactShared == true {
                Text(customer.headline).font(.wsHeadline)
                if let phone = customer.phone?.trimmedOrNil { PhoneLinkRow(name: customer.name, phone: phone) }
                if let email = customer.email?.trimmedOrNil {
                    if lead.can.emailCustomer == true {
                        // Written from the lead, so the conversation stays with it.
                        Button { sheet = .emailCustomer } label: { Label(email, systemImage: "envelope.fill") }
                            .frame(minHeight: 44)
                    } else {
                        EmailLinkRow(email: email)
                    }
                }
                Text("The customer agreed to be introduced to you.").font(.wsFootnote).foregroundStyle(.secondaryText)
            } else {
                Text(lead.contactNote?.trimmedOrNil
                     ?? "\(buyer == "us" ? "We" : buyer) will introduce you to the customer.").font(.wsSubheadline)
            }
        }
        .accessibilityIdentifier("supplier.customer")
    }

    @ViewBuilder
    private func conversationSection(_ lead: SupplierLead) -> some View {
        if lead.can.emailCustomer == true {
            Section {
                ForEach(lead.conversation ?? []) { SupplierEmailRow(email: $0) }
                Button { sheet = .emailCustomer } label: { Label("Write to the customer", systemImage: "square.and.pencil") }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("supplier.emailCustomer")
            } header: {
                Text("Emails with the customer")
            } footer: {
                Text("Sent from \(buyer == "us" ? "our" : "\(buyer)’s") email with your name and company. You’re copied in.")
            }
        }
    }

    private func ourEmailsSection(_ lead: SupplierLead) -> some View {
        Section("Emails with \(buyer)") {
            ForEach(lead.emails ?? []) { SupplierEmailRow(email: $0) }
            if lead.can.messageUs == true {
                Button { sheet = .messageUs } label: { Label("Answer \(buyer)", systemImage: "arrowshape.turn.up.left") }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("supplier.messageUs")
            }
        }
    }

    @ViewBuilder
    private var bannerView: some View {
        if let banner {
            Label(banner, systemImage: "checkmark.circle.fill")
                .font(.wsSubheadline.weight(.semibold))
                .foregroundStyle(Tone.success.textColor)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .shadow(radius: 6, y: 2)
                .padding(.horizontal, 16).padding(.bottom, 12)
                .onTapGesture { self.banner = nil }
                .transition(.opacity)
                .accessibilityIdentifier("supplier.banner")
        }
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetView(_ sheet: Sheet, _ lead: SupplierLead) -> some View {
        switch sheet {
        case .claim: SupplierClaimSheet(lead: lead)
        case .sign: SupplierSignSheet(leadId: leadId)
        case .emailCustomer:
            SupplierComposeSheet(title: "Email the customer", to: lead.customer?.name ?? "the customer",
                                 subject: String("Your enquiry: \(lead.title)".prefix(200)),
                                 footer: "They see your name and company. You’re copied in.") { subject, message in
                await save("Sent. You’ve been copied in.") {
                    try await api.emailCustomer(leadId, subject: subject, message: message)
                }
            }
        case .messageUs:
            SupplierComposeSheet(title: "Answer \(buyer)", to: buyer, subject: nil,
                                 footer: "Goes to \(buyer)’s team with this lead.") { _, message in
                await save("Sent to \(buyer)") { try await api.messageUs(leadId, message: message) }
            }
        case .outcome:
            SupplierOutcomeSheet(currency: lead.currency) { body in
                await save(body.outcome == "won" ? "Thanks: we’ve recorded the sale" : "Thanks for letting us know") {
                    try await api.report(leadId, body)
                }
            }
        }
    }

    // MARK: Work

    private var declineTitle: String {
        state.value?.state == .signAgreement ? "Give up this lead?" : "Pass on this lead?"
    }

    private var declineMessage: String {
        switch state.value?.state {
        case .signAgreement: "Your claim is cancelled and the agreement withdrawn. The lead may be offered to other partners."
        case .toAccept: "It moves to Closed and \(buyer) will find someone else for the customer."
        default: "It moves to Closed and you won’t be able to claim it later."
        }
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            let before = state.value?.state
            let lead = try await api.lead(leadId)
            state = .loaded(lead)
            if before == .signAgreement, lead.state == .yours { show("Agreement signed: the lead is yours") }
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            // Keep what's on screen through a lost signal; say it only when there's nothing to show.
            if state.value == nil { state = .failed(apiError) } else { actionError = apiError }
        }
    }

    /// A button on the page: its error shows on the page.
    private func act(_ done: String, _ work: () async throws -> SupplierLead) async {
        busy = true
        let error = await save(done, work)
        busy = false
        if let error {
            // Someone else may have got there first: show the lead as it is now, and why this didn't work.
            await load()
            actionError = error
        }
    }

    /// Saves and shows the lead as the server now has it; returns the error for a sheet to show.
    private func save(_ done: String, _ work: () async throws -> SupplierLead) async -> APIError? {
        do {
            state = .loaded(try await work())
            actionError = nil
            show(done)
            return nil
        } catch {
            return error.asAPIError
        }
    }

    private func show(_ text: String) {
        banner = text
        AccessibilityNotification.Announcement(text).post()
        Task {
            try? await Task.sleep(for: .seconds(6))
            if banner == text { banner = nil }
        }
    }
}

/// One email: who wrote it, when, and what it says.
private struct SupplierEmailRow: View {
    let email: SupplierLead.Email

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Label(email.sender?.trimmedOrNil.map { "\(email.by ?? "You") (\($0))" } ?? email.by ?? "Email",
                      systemImage: email.isOurs ? "arrow.up.right" : "arrow.down.left")
                    .font(.wsSubheadline.weight(.semibold))
                Spacer()
                if let at = Formatters.dateTime(email.at) {
                    Text(at).font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            if let subject = email.subject?.trimmedOrNil { Text(subject).font(.wsSubheadline.weight(.semibold)) }
            ExpandableText(text: email.text ?? "")
        }
        .padding(.vertical, 4)
    }
}

/// What the customer and the website's assistant said.
private struct SupplierChatSection: View {
    let chat: SupplierLead.Chat
    let customer: String?

    var body: some View {
        Section("Their website chat") {
            if let summary = chat.summary?.trimmedOrNil {
                Text(summary).font(.wsSubheadline.weight(.semibold))
            }
            ForEach(Array(chat.messages.enumerated()), id: \.offset) { _, message in
                VStack(alignment: .leading, spacing: 2) {
                    Text(message.isCustomer ? (customer?.trimmedOrNil ?? "The customer") : "Website assistant")
                        .font(.wsFootnote.weight(.semibold))
                        .foregroundStyle(message.isCustomer ? Tone.brand.textColor : Color.secondary)
                    Text(message.text).font(.wsBody)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
