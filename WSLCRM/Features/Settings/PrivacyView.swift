import SwiftUI

/// The app's privacy policy in plain words (App Review 5.1.1(i): reachable in the app, signed in or not), the
/// AI choice (`AIConsent`), and the way to delete the account. Built natively: the app has no web views.
/// The full policy is the publisher's (`Brand.house`), at the address shown at the bottom.
struct PrivacyView: View {
    /// Signed out (opened from the sign-in screen) there is no account to delete.
    var signedIn = true
    @AppStorage(AIConsent.storageKey) private var aiAllowed = false

    private static let collected: [(icon: String, title: String, detail: String)] = [
        ("person.crop.circle", "Your sign-in details",
         "Your name, email and phone number, and the workspace and role you belong to, so you can sign in. "
            + "Face ID only unlocks the app on this device; your face data never leaves it."),
        ("location", "Your location, only at a punch or check-in",
         "Read once when you punch in or out of a shift, check in to a visit, or capture a property's address, "
            + "as proof you were there. Never tracked in the background or in between. Your organisation can see it."),
        ("camera", "Photos you take or attach",
         "Only when you add one, such as a job photo, a chat photo, a scanned statement or a barcode at the till."),
        ("mic", "Voice notes and dictation",
         "Only while you record. Dictation is turned into text on this device. Voice notes for your PA go to "
            + "Workstation's own speech service."),
        ("iphone", "This device",
         "An ID for this app on this device, sent with each shift punch, and a notification token if you allow alerts."),
        ("sparkles", "AI features",
         "Only when you use one, and only after you allow it below."),
        ("tray.full", "Your work",
         "The records you add or open, such as customers, jobs, invoices, shifts, tax and, in care and hospital "
            + "workspaces, resident or patient records. Your organisation controls them."),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(Self.collected, id: \.title) { item in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.wsBody.weight(.semibold))
                            Text(item.detail).font(.wsSubheadline).foregroundStyle(.secondaryText)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    } icon: {
                        Image(systemName: item.icon)
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: {
                Text("What the app collects, and why")
            } footer: {
                Text("It's used only to run the app for you and your organisation. No adverts, no tracking across other "
                     + "companies' apps or websites, and your information is never sold.")
            }

            Section {
                Toggle(isOn: $aiAllowed) {
                    Label("Allow AI features", systemImage: "sparkles")
                }
                .accessibilityIdentifier("privacy.aiAllowed")
            } header: {
                Text("AI")
            } footer: {
                Text(AIConsent.explanation)
            }

            Section("Your choices") {
                Button("Turn permissions on or off in Settings", systemImage: "gearshape") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                if signedIn {
                    NavigationLink {
                        AccountDeleteView()
                    } label: {
                        Label("Delete my account", systemImage: "person.crop.circle.badge.xmark")
                            .foregroundStyle(Tone.danger.textColor)
                    }
                    .accessibilityIdentifier("privacy.deleteAccount")
                }
            }

            Section("Questions") {
                if let email = Brand.house.privacyEmail, let mail = URL(string: "mailto:\(email)") {
                    Link(destination: mail) {
                        LabeledContent("Email us", value: email)
                    }
                }
                if let policy = Brand.house.privacyPolicy {
                    LabeledContent("Full policy", value: policy)
                        .textSelection(.enabled)
                }
            }
        }
        .navigationTitle("Privacy policy")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Shown on an AI screen until the person allows AI (`AIConsent`), so they decide before typing anything.
struct AIConsentCard: View {
    @AppStorage(AIConsent.storageKey) private var aiAllowed = false

    var body: some View {
        if !(aiAllowed || AIConsent.isAllowed) {
            VStack(alignment: .leading, spacing: 10) {
                Label("Before AI can help", systemImage: "sparkles").font(.wsBody.weight(.semibold))
                Text(AIConsent.explanation)
                    .font(.wsSubheadline)
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Allow AI features") { aiAllowed = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("aiConsent.allow")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityIdentifier("aiConsent.card")
        }
    }
}
