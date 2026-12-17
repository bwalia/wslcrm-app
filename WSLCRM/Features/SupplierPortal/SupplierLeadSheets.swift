import SwiftUI

/// Claim a lead, then read and sign its agreement, in one sheet.
struct SupplierClaimSheet: View {
    let lead: SupplierLead
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var jobTitle = ""
    @State private var company = ""
    @State private var token: String?
    @State private var claiming = false
    @State private var error: APIError?
    /// Claimed, but the answer had no link the app can open: the emailed one still works.
    @State private var claimedWithoutLink = false

    var body: some View {
        if let token {
            SupplierSigningView(token: token)
        } else {
            NavigationStack {
                Form {
                    if claimedWithoutLink {
                        Section {
                            Label("The lead is held for you. We’ve emailed you the agreement to sign.", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Tone.success.textColor)
                        }
                    } else {
                        fields
                    }
                }
                .navigationTitle("Claim \(lead.reference)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .wsCancel) {
                        Button(claimedWithoutLink ? "Close" : "Cancel") { dismiss() }.disabled(claiming)
                    }
                }
            }
            .interactiveDismissDisabled(claiming)
        }
    }

    @ViewBuilder
    private var fields: some View {
        Section {
            DetailRow(label: "Commission", value: lead.terms?.commission ?? lead.commission)
            Text("We hold the lead for you\(lead.claimHours.map { " for \($0) hours" } ?? "") while you sign. If you don’t sign "
                 + "in time, it’s offered again.").font(.wsSubheadline)
        }
        Section {
            TextField("Your job title (optional)", text: $jobTitle)
                .textContentType(.jobTitle)
                .accessibilityIdentifier("supplier.claim.title")
            TextField("Company number and registered address (optional)", text: $company, axis: .vertical)
                .lineLimit(2...4)
        } footer: {
            Text("These go into the agreement, so it names you and your company properly.")
        }
        Section {
            if let error { InlineErrorRow(error: error) }
            Button { Task { await claim() } } label: {
                if claiming { ProgressView() } else { Label("Claim and read the agreement", systemImage: "signature") }
            }
            .buttonStyle(.large(fill: true))
            .disabled(claiming)
            .accessibilityIdentifier("supplier.claim.confirm")
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    private func claim() async {
        claiming = true
        defer { claiming = false }
        do {
            let result = try await services.supplierPortal.claim(
                lead.id, SupplierClaimBody(signerTitle: String(jobTitle.prefix(200)).trimmedOrNil,
                                           companyDetails: String(company.prefix(300)).trimmedOrNil))
            error = nil
            token = result.token
            claimedWithoutLink = result.token == nil
        } catch {
            self.error = error.asAPIError
        }
    }
}

/// Opens the agreement of a lead claimed earlier.
struct SupplierSignSheet: View {
    let leadId: String
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var token: String?
    @State private var error: APIError?

    var body: some View {
        if let token {
            SupplierSigningView(token: token)
        } else {
            NavigationStack {
                Group {
                    if let error {
                        ErrorStateView(error: error) { Task { await open() } }
                    } else {
                        ProgressView("Opening the agreement…")
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle("Agreement")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .wsCancel) { Button("Close") { dismiss() } } }
            }
            .task { await open() }
        }
    }

    private func open() async {
        error = nil
        do {
            let link = try await services.supplierPortal.signLink(leadId)
            guard let token = link.token else {
                throw ResourceService.problem(0, "The agreement couldn’t be opened here. We’ve emailed you the link to it.")
            }
            self.token = token
        } catch {
            self.error = error.asAPIError
        }
    }
}

/// An email to the customer (with a subject), or an answer to us (without).
struct SupplierComposeSheet: View {
    let title: String
    let to: String
    let footer: String
    let send: (String, String) async -> APIError?
    private let hasSubject: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var subject: String
    @State private var message = ""
    @State private var sending = false
    @State private var error: APIError?
    @State private var confirmingDiscard = false

    init(title: String, to: String, subject: String?, footer: String, send: @escaping (String, String) async -> APIError?) {
        self.title = title
        self.to = to
        self.footer = footer
        self.send = send
        hasSubject = subject != nil
        _subject = State(initialValue: subject ?? "")
    }

    private var ready: Bool { message.trimmedOrNil != nil && (!hasSubject || subject.trimmedOrNil != nil) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("To", value: to)
                    if hasSubject {
                        TextField("Subject", text: $subject).accessibilityIdentifier("supplier.compose.subject")
                    }
                    TextField("Your message", text: $message, axis: .vertical)
                        .lineLimit(6...14)
                        .accessibilityIdentifier("supplier.compose.message")
                } footer: {
                    Text(footer)
                }
                if let error { InlineErrorRow(error: error) }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) {
                    Button("Cancel") { if message.trimmedOrNil == nil { dismiss() } else { confirmingDiscard = true } }
                        .disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await submit() } } label: { if sending { ProgressView() } else { Text("Send") } }
                        .disabled(!ready || sending)
                        .accessibilityIdentifier("supplier.compose.send")
                }
            }
            .confirmationDialog("Throw this message away?", isPresented: $confirmingDiscard, titleVisibility: .visible) {
                Button("Throw it away", role: .destructive) { dismiss() }
            }
        }
        .interactiveDismissDisabled(sending || message.trimmedOrNil != nil)
    }

    private func submit() async {
        sending = true
        error = await send(subject.trimmingCharacters(in: .whitespacesAndNewlines),
                           message.trimmingCharacters(in: .whitespacesAndNewlines))
        sending = false
        if error == nil { dismiss() }
    }
}

/// Won (for how much) or it didn't happen. It can be reported once, so it's confirmed first.
struct SupplierOutcomeSheet: View {
    let currency: String?
    let save: (SupplierOutcomeBody) async -> APIError?
    @Environment(\.dismiss) private var dismiss
    @State private var won: Bool?
    @State private var value = ""
    @State private var reference = ""
    @State private var notes = ""
    @State private var problem: String?
    @State private var saving = false
    @State private var confirming = false
    @State private var error: APIError?

    private var code: String { currency?.trimmedOrNil ?? Formatters.standardCurrency }

    var body: some View {
        NavigationStack {
            Form {
                Section("Did this lead turn into a sale?") {
                    choice("We won it", systemImage: "trophy", value: true).accessibilityIdentifier("supplier.outcome.won")
                    choice("It didn’t happen", systemImage: "hand.thumbsdown", value: false)
                        .accessibilityIdentifier("supplier.outcome.lost")
                }
                if won == true {
                    Section {
                        TextField("Net value of the sale (\(code), before VAT)", text: $value)
                            .keyboardType(.decimalPad)
                            .accessibilityIdentifier("supplier.outcome.value")
                        TextField("Your order or invoice reference (optional)", text: $reference)
                            .accessibilityIdentifier("supplier.outcome.reference")
                        if let problem { Text(problem).font(.wsFootnote).foregroundStyle(Tone.danger.textColor) }
                    } footer: {
                        Text("We invoice our commission from this value.")
                    }
                }
                if let won {
                    Section {
                        TextField(won ? "Anything we should know (optional)" : "What happened? (optional)", text: $notes, axis: .vertical)
                            .lineLimit(3...8)
                        if let error { InlineErrorRow(error: error) }
                    }
                }
            }
            .navigationTitle("Outcome")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() }.disabled(saving) }
                // In the bar, not the form: the number pad would cover it.
                ToolbarItem(placement: .confirmationAction) {
                    Button { check() } label: { if saving { ProgressView() } else { Text("Report") } }
                        .disabled(won == nil || saving)
                        .accessibilityIdentifier("supplier.outcome.save")
                }
            }
            .alert(confirmTitle, isPresented: $confirming) {
                Button("Report it") { Task { await submit() } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You can report a lead once.")
            }
        }
        .interactiveDismissDisabled(saving)
    }

    private func choice(_ title: String, systemImage: String, value: Bool) -> some View {
        Button { won = value; problem = nil } label: {
            HStack {
                Label(title, systemImage: systemImage)
                Spacer()
                if won == value { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(won == value ? .isSelected : [])
    }

    private var confirmTitle: String {
        guard won == true else { return "Report that it didn’t happen?" }
        let amount = SupplierOutcomeBody.amount(value).flatMap { Decimal(string: $0, locale: Locale(identifier: "en_US_POSIX")) }
        return "Report a sale of \(Formatters.money(amount, currency: code) ?? value)?"
    }

    private func check() {
        problem = won == true && SupplierOutcomeBody.amount(value) == nil ? "Enter the value of the sale, for example 61500." : nil
        if problem == nil { confirming = true }
    }

    private func submit() async {
        guard let won else { return }
        saving = true
        error = await save(SupplierOutcomeBody(outcome: won ? "won" : "lost",
                                               dealValue: won ? SupplierOutcomeBody.amount(value) : nil,
                                               reference: won ? String(reference.prefix(120)).trimmedOrNil : nil,
                                               notes: String(notes.prefix(2000)).trimmedOrNil))
        saving = false
        if error == nil { dismiss() }
    }
}
