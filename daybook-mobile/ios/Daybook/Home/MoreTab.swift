import SwiftUI

struct MoreTab: View {
    @Environment(Overview.self) private var overview
    @Environment(SessionStore.self) private var session
    @Environment(DemoStore.self) private var demos
    @Environment(\.demo) private var demo
    @State private var theme = ThemeStore.shared
    @State private var locks = BiometricGate().isEnabled
    @State private var signingOut = false
    @AppStorage(AIConsent.storageKey) private var aiAllowed = false

    var body: some View {
        let menu = session.permissions.menuKeys
        List {
            if menu.contains("payroll"), demo == nil || !overview.employers.isEmpty {
                Section("Payroll") {
                    ScreenRow(PayrollScreens.home, "Payroll", "Employers, pay runs and what HMRC is owed", "person.3")
                    ScreenRow(PayrollScreens.runs, "Pay runs", "Every run, and the payslips in it", "calendar")
                }
            }
            if menu.contains("my_pay"), demo == nil || !overview.payslips.isEmpty {
                Section { ScreenRow(PayrollScreens.myPay, "My pay", "Your own payslips", "banknote") }
            }
            if menu.contains("tax_agent_modes") {
                Section { ScreenRow("tax.agent_modes", "AI modes", "How much the AI does before asking", "dial.medium") }
            }
            if demo != nil {
                Section { Button("Leave the demo") { demos.leave() }.frame(minHeight: 44) }
            } else {
                account
            }
            Section("About") {
                Picker("Appearance", selection: Binding(get: { theme.appearance }, set: { theme.setAppearance($0) })) {
                    ForEach(AppearanceChoice.allCases) { Text($0.label).tag($0) }
                }
                Link("Privacy", destination: URL(string: "https://daybook.co.uk/privacy/")!)
                LabeledContent("Version", value: Bundle.main.shortVersion)
                if session.environmentName != "Production" {
                    LabeledContent("Service", value: session.environmentName)
                }
            }
        }
        .daybookList("More")
    }

    @ViewBuilder private var account: some View {
        Section("Account") {
            if let user = session.user { LabeledContent("Signed in as", value: user.email) }
            if session.workspaces.count > 1 {
                NavigationLink("Change workspace") { WorkspacePickerView(isInitialChoice: false) }
            }
            if session.biometrics.availableKind != .none {
                Toggle("Unlock with \(session.biometrics.displayName)", isOn: $locks)
                    .onChange(of: locks) { _, on in setLock(on) }
            }
            Toggle("Use the AI (Google Gemini)", isOn: $aiAllowed)
            NavigationLink("Explore a demo") { DemoListView() }
            Button("Sign out", role: .destructive) { signingOut = true }
                .accessibilityIdentifier("more.signOut")
                .confirmationDialog("Sign out of Daybook?", isPresented: $signingOut, titleVisibility: .visible) {
                    Button("Sign out", role: .destructive) { Task { await session.signOut() } }
                }
        }
    }

    /// Turning the lock on proves the person can open it; turning it off proves it's them.
    private func setLock(_ on: Bool) {
        guard on != session.biometrics.isEnabled else { return }
        Task {
            if await session.biometrics.authenticate(reason: on ? "Turn on the app lock" : "Turn off the app lock") {
                session.biometrics.isEnabled = on
            } else {
                locks = session.biometrics.isEnabled
            }
        }
    }
}
