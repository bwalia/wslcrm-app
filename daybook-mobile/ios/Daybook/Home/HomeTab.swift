import SwiftUI

/// What needs doing, then the figures. Every number is the server's.
struct HomeTab: View {
    @Environment(Overview.self) private var overview
    @Environment(SessionStore.self) private var session
    @Environment(\.services) private var services
    @Environment(\.demo) private var demo

    var body: some View {
        List {
            if let demo { Section { DemoTourCard(demo: demo.demo) }.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            switch overview.state {
            case .loaded: content
            case .failed(let error): Section { InlineErrorRow(error: error) { Task { await load() } } }
            default: Section { ProgressView("Loading your figures…") }
            }
        }
        .daybookList(session.workspace?.name ?? "Home")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
    }

    @ViewBuilder private var content: some View {
        if !overview.companies.isEmpty {
            Section("Corporation Tax") {
                ForEach(overview.companies) { row in
                    NavigationLink(value: NativeScreenRoute("ct.period:\(row.string("period_uuid") ?? "")")) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(row.string("name") ?? "Company").font(.wsHeadline)
                                Spacer()
                                Text(row.moneyOrDash("total_payable")).font(.wsHeadline.monospacedDigit())
                            }
                            if let day = row.day("deadlines.payment") { detail("Pay by \(day)") }
                            if let day = row.day("deadlines.return_filing") { detail("File by \(day)") }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        if !overview.openRuns.isEmpty {
            Section("Pay runs to approve") {
                ForEach(overview.openRuns) { run in
                    NavigationLink(value: NativeScreenRoute(PayrollScreens.run(run.id))) { PayrollRunRow(run: run) }
                }
            }
        }
        if !overview.employers.isEmpty {
            Section("Employers") {
                ForEach(overview.employers) { employer in
                    NavigationLink(value: NativeScreenRoute(PayrollScreens.employer(employer.id))) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(employer.string("name") ?? "Employer").font(.wsHeadline)
                            detail("\(employer.int("employee_count") ?? 0) on the payroll")
                        }
                    }
                }
            }
        }
        if !overview.filingRequests.isEmpty {
            Section("Returns clients asked you to file") {
                ForEach(overview.filingRequests) { request in
                    NavigationLink(value: NativeScreenRoute("tax.filing_requests")) {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(request.string("customer.name") ?? "Client").font(.wsHeadline)
                                detail([request.string("tax_year"), request.string("status").map(Formatters.humanize)]
                                    .compactMap { $0 }.joined(separator: " · "))
                            }
                            Spacer()
                            Text(request.moneyOrDash("our_total_due")).font(.wsBody.monospacedDigit())
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        if overview.hasBooks || overview.estimate != nil {
            Section("Your Self Assessment, \(TaxYear.filing())") {
                if let estimate = overview.estimate {
                    NavigationLink { SelfAssessmentView() } label: {
                        TaxAmountRow(label: "Tax and National Insurance so far", value: estimate.money("total_tax_and_nic"), bold: true)
                    }
                    .accessibilityIdentifier("home.estimate")
                }
                if !overview.flagged.isEmpty {
                    NavigationLink { FlaggedLinesView() } label: {
                        Label("\(overview.flagged.count) lines to check", systemImage: "exclamationmark.circle")
                    }
                    .accessibilityIdentifier("home.flagged")
                }
            }
        }
        if !overview.hasBooks, overview.companies.isEmpty, overview.employers.isEmpty {
            Section {
                TaxEmptyRow(title: "Nothing here yet", message: "Add a bank statement in Books to start.", systemImage: "tray")
            }
        }
    }

    private func detail(_ text: String) -> some View {
        Text(text).font(.wsFootnote).foregroundStyle(.secondaryText)
    }

    private func load() async { await overview.load(services: services, session: session) }
}

/// The server's estimate, line by line. The app adds nothing up.
struct SelfAssessmentView: View {
    @Environment(Overview.self) private var overview

    private static let lines: [(key: String, label: String)] = [
        ("income", "Business income"), ("expenses", "Allowable expenses"), ("profit", "Profit"),
        ("personal_allowance", "Personal allowance"), ("taxable_income", "Taxable income"),
        ("finance_cost_reduction", "Mortgage interest tax credit"),
        ("income_tax", "Income Tax"), ("class4_nic", "Class 4 National Insurance"),
        ("tax_already_paid", "Tax already paid"),
    ]

    var body: some View {
        List {
            if let e = overview.estimate {
                Section {
                    TaxAmountRow(label: "Tax and National Insurance", value: e.money("total_tax_and_nic"), bold: true)
                    TaxAmountRow(label: "To pay by 31 January", value: e.money("total_due_31_jan"), bold: true)
                } footer: {
                    Text("An estimate for \(TaxYear.filing()) from the lines in Books. Only HMRC’s own calculation is final.")
                }
                Section("How it’s worked out") {
                    ForEach(Self.lines.filter { (e.decimal($0.key) ?? 0) != 0 }, id: \.key) { line in
                        TaxAmountRow(label: line.label, value: e.money(line.key))
                    }
                }
                if (e.decimal("payment_on_account") ?? 0) != 0 {
                    Section("Included in 31 January") {
                        TaxAmountRow(label: "Payment on account", value: e.money("payment_on_account"))
                    }
                }
                if !overview.flagged.isEmpty {
                    Section {
                        NavigationLink("\(overview.flagged.count) lines still to check") { FlaggedLinesView() }
                    } footer: { Text("Changing a line’s category changes the estimate.") }
                }
            } else {
                Section { TaxEmptyRow(title: "No estimate yet", message: "Add a bank statement in Books to start.") }
            }
        }
        .daybookList("Self Assessment")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The lines the AI wasn't sure of, with its reason.
struct FlaggedLinesView: View {
    @Environment(Overview.self) private var overview

    var body: some View {
        List {
            Section { FlaggedLines(rows: overview.flagged) } footer: {
                Text("The AI marks a line when it can’t tell. You decide.")
            }
        }
        .daybookList("Lines to check")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct FlaggedLines: View {
    let rows: [Record]

    var body: some View {
        if rows.isEmpty { TaxEmptyRow(title: "Nothing to check", systemImage: "checkmark.circle") }
        ForEach(rows) { row in
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(row.string("description") ?? "—").font(.wsHeadline)
                    Spacer()
                    Text(TaxTransactionText.amount(row)).font(.wsBody.monospacedDigit())
                }
                Text([row.day("transaction_date"), row.string("category").map(Formatters.humanize)]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
                if let why = row.string("reasoning") { Text(why).font(.wsSubheadline) }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("flagged.line")
        }
    }
}
