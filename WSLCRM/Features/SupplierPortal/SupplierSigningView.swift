import SwiftUI

/// Read the agreement, type your name, agree and sign. Then the signed copy, once everyone has signed.
struct SupplierSigningView: View {
    let token: String
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var state: LoadState<AgreementSigning> = .idle
    @State private var name = ""
    @State private var jobTitle = ""
    @State private var agreed = false
    @State private var working = false
    @State private var error: APIError?
    @State private var problem: String?
    @State private var codeSentTo: String?
    @State private var code = ""
    @State private var pdf: PDFPreviewItem?

    private var api: SupplierPortalAPI { services.supplierPortal }

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .idle, .loading: ProgressView("Opening the agreement…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let error): ErrorStateView(error: error) { Task { await load() } }
                case .loaded(let signing): page(signing)
                }
            }
            .navigationTitle("Agreement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) {
                    Button(state.value?.isSignedByMe == true ? "Done" : "Close") { dismiss() }
                        .disabled(working)
                        .accessibilityIdentifier("agreement.close")
                }
            }
        }
        .interactiveDismissDisabled(working)
        .task { await load() }
        .sheet(item: $pdf) { PDFPreviewSheet(item: $0) }
    }

    private func page(_ signing: AgreementSigning) -> some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text(signing.contract.title).font(.wsTitle2.bold()).accessibilityAddTraits(.isHeader).id("top")
                    if signing.canSign == true {
                        Button("Skip to signing", systemImage: "arrow.down") { withAnimation { scroll.scrollTo("sign", anchor: .top) } }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("agreement.skip")
                    } else {
                        status(signing)
                    }
                    people(signing)
                    AgreementDocumentView(html: signing.contract.bodyHtml)
                    if signing.canSign == true {
                        Group {
                            if signing.emailCodeRequired == true { codeForm } else { form(signing) }
                        }
                        .id("sign")
                    }
                }
                .frame(maxWidth: 760)
                .padding()
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: signing.state) { withAnimation { scroll.scrollTo("top", anchor: .top) } }
        }
    }

    private func status(_ signing: AgreementSigning) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(signing.stateText, systemImage: signing.isSignedByMe ? "checkmark.circle.fill" : "info.circle")
                .font(.wsHeadline)
                .foregroundStyle(signing.isSignedByMe ? Tone.success.textColor : Tone.neutral.textColor)
                .accessibilityIdentifier("agreement.status")
            if signing.downloadAvailable == true {
                Button { Task { await openPDF(signing) } } label: {
                    if working { ProgressView() } else { Label("View the signed agreement", systemImage: "doc.richtext") }
                }
                .buttonStyle(.large(prominent: false, fill: true))
                .disabled(working)
                .accessibilityIdentifier("agreement.pdf")
            }
            if let error { InlineErrorRow(error: error) }
        }
    }

    private func people(_ signing: AgreementSigning) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Who signs").font(.wsHeadline).accessibilityAddTraits(.isHeader)
            ForEach(Array(signing.parties.filter { $0.kind != "cc" }.enumerated()), id: \.offset) { _, party in
                VStack(alignment: .leading, spacing: 2) {
                    Text([party.name, party.company].compactMap { $0?.trimmedOrNil }.joined(separator: ", ")).font(.wsSubheadline)
                    Text(party.signedAt.flatMap(Formatters.dateTime).map { "Signed \($0)" } ?? "Not signed yet")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func form(_ signing: AgreementSigning) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(signing.signsFor.map { "Sign for \($0)" } ?? "Sign as \(signing.signer.name ?? "yourself")")
                .font(.wsTitle3.bold()).accessibilityAddTraits(.isHeader)
            Text("Typing your name is your signature. We record your name, the time, your IP address and device.")
                .font(.wsFootnote).foregroundStyle(.secondaryText)
            TextField("Your full name", text: $name)
                .textContentType(.name)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("agreement.name")
            TextField("Job title (optional)", text: $jobTitle)
                .textContentType(.jobTitle)
                .textFieldStyle(.roundedBorder)
            Toggle(isOn: $agreed) {
                Text(signing.consentText?.trimmedOrNil ?? "I agree to sign electronically").font(.wsSubheadline)
            }
            .accessibilityIdentifier("agreement.consent")
            if let problem { Text(problem).font(.wsFootnote).foregroundStyle(Tone.danger.textColor) }
            if let error { InlineErrorRow(error: error) }
            Button { Task { await sign() } } label: {
                if working { ProgressView() } else { Label("Sign agreement", systemImage: "signature") }
            }
            .buttonStyle(.large(fill: true))
            .disabled(working)
            .accessibilityIdentifier("agreement.sign")
        }
    }

    /// The workspace asks for proof of the email address before signing.
    private var codeForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Confirm your email first").font(.wsTitle3.bold()).accessibilityAddTraits(.isHeader)
            if let codeSentTo {
                Text("We sent a 6-digit code to \(codeSentTo).").font(.wsSubheadline)
                TextField("6-digit code", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("agreement.code")
            }
            if let problem { Text(problem).font(.wsFootnote).foregroundStyle(Tone.danger.textColor) }
            if let error { InlineErrorRow(error: error) }
            Button { Task { await (codeSentTo == nil ? sendCode() : checkCode()) } } label: {
                if working { ProgressView() } else { Text(codeSentTo == nil ? "Email me a code" : "Confirm") }
            }
            .buttonStyle(.large(fill: true))
            .disabled(working)
            if codeSentTo != nil {
                Button("Send another code") { Task { await sendCode() } }.frame(minHeight: 44).disabled(working)
            }
        }
    }

    // MARK: Work

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            let signing = try await api.agreement(token)
            state = .loaded(signing)
            if name.isEmpty { name = signing.signer.name ?? "" }
            if jobTitle.isEmpty { jobTitle = signing.signer.title ?? "" }
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            if state.value == nil { state = .failed(apiError) }
        }
    }

    private func sign() async {
        guard name.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2 else { problem = "Type your full name to sign."; return }
        guard agreed else { problem = "Switch on “I agree” to sign electronically."; return }
        problem = nil
        await work { try await api.signAgreement(token, AgreementSignBody(typedName: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                                                          title: jobTitle.trimmedOrNil)) }
        // Withdrawn, or signed already from the email: show how it stands.
        if case .validation(let server)? = error, server.status == 409 { await load() }
    }

    private func sendCode() async {
        working = true
        defer { working = false }
        do {
            codeSentTo = try await api.sendAgreementCode(token).to ?? "your email address"
            error = nil
        } catch { self.error = error.asAPIError }
    }

    private func checkCode() async {
        let digits = code.filter(\.isNumber)
        guard digits.count == 6 else { problem = "Type the 6 numbers from the email."; return }
        problem = nil
        await work { try await api.verifyAgreementCode(token, code: digits) }
    }

    private func work(_ action: () async throws -> AgreementSigning) async {
        working = true
        defer { working = false }
        do {
            state = .loaded(try await action())
            error = nil
        } catch { self.error = error.asAPIError }
    }

    private func openPDF(_ signing: AgreementSigning) async {
        working = true
        defer { working = false }
        do {
            let data = try await api.signedAgreementPDF(token)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("agreement-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("Signed agreement.pdf")
            try data.write(to: file, options: [.atomic, .completeFileProtection])
            pdf = PDFPreviewItem(url: file, title: "Signed agreement")
            error = nil
        } catch { self.error = error.asAPIError }
    }
}
