import SwiftUI

/// The first screen: look around a demo with one tap, or sign in.
struct WelcomeView: View {
    @Environment(SessionStore.self) private var session

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 14) {
                        BrandMark(size: 56)
                        Text("Daybook").font(.brandHero).foregroundStyle(Palette.onDarkInk)
                        Text("Your books, tax and payroll. The AI sorts them; you check and sign.")
                            .font(.wsBody).foregroundStyle(Palette.onDarkMuted)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.heroGradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)

                    if let reason = session.signedOutReason {
                        TaxCallout(tone: .info) { Text(reason) }
                    }

                    VStack(spacing: 12) {
                        NavigationLink("Explore a demo") { DemoListView() }
                            .buttonStyle(.large(fill: true))
                            .accessibilityIdentifier("welcome.demos")
                        NavigationLink("Sign in") { SignInView() }
                            .buttonStyle(.large(prominent: false, fill: true))
                            .accessibilityIdentifier("welcome.signIn")
                    }
                    Text("The demos are fictional businesses with a full year of books. No account needed.")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                }
                .padding(20)
            }
            .brandCanvas()
        }
    }
}

struct SignInView: View {
    @Environment(SessionStore.self) private var session
    @State private var email = ""
    @State private var password = ""
    @State private var busy = false
    @State private var error: APIError?
    @State private var forgot = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                field("Email") {
                    TextField("Email", text: $email)
                        .textContentType(.username)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("signIn.email")
                }
                field("Password") {
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                        .accessibilityIdentifier("signIn.password")
                }
                if let error { InlineErrorRow(error: error) }
                Button(action: submit) {
                    if busy { ProgressView() } else { Text("Sign in") }
                }
                .buttonStyle(.large(fill: true))
                .disabled(busy || email.trimmedOrNil == nil || password.isEmpty)
                .accessibilityIdentifier("signIn.submit")
                Button("Forgotten your password?") { forgot = true }
                    .frame(minHeight: 44)
                Text("You need an invitation from your accountant, or from whoever runs your business’s workspace.")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            .padding(20)
        }
        .brandCanvas()
        .navigationTitle("Sign in")
        .onAppear { if email.isEmpty { email = session.lastIdentifier } }
        .sheet(isPresented: $forgot) { ForgotPasswordView(prefill: email) }
    }

    private func field(_ label: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.brandCaption).foregroundStyle(.secondaryText).accessibilityHidden(true)
            content().fieldStyle()
        }
    }

    private func submit() {
        guard !busy, let name = email.trimmedOrNil, !password.isEmpty else { return }
        busy = true
        error = nil
        Task {
            do { try await session.signIn(identifier: name, password: password) } catch { self.error = error.asAPIError }
            busy = false
        }
    }
}
