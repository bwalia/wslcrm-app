import SwiftUI

/// The five tabs. Daybook has no search, app launcher or link that opens a module by name, so what
/// is listed here, and what those screens lead to, is all a person can reach.
struct DaybookTabs: View {
    enum Tab: String, CaseIterable { case home, books, ai, returns, more }

    @State private var tab = Tab.home

    var body: some View {
        TabView(selection: $tab) {
            page(.home, "Home", "house") { HomeTab() }
            page(.books, "Books", "book") { BooksTab() }
            page(.ai, "AI", "sparkles") { AITab() }
            page(.returns, "Returns", "doc.text") { ReturnsTab() }
            page(.more, "More", "ellipsis.circle") { MoreTab() }
        }
    }

    private func page(_ value: Tab, _ title: String, _ image: String,
                      @ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack { content().withAppDestinations() }
            .tabItem { Label(title, systemImage: image) }
            .tag(value)
    }
}

/// A row that opens one of the shared native screens.
struct ScreenRow: View {
    let screen: String
    let title: String
    let detail: String
    let image: String

    init(_ screen: String, _ title: String, _ detail: String, _ image: String) {
        (self.screen, self.title, self.detail, self.image) = (screen, title, detail, image)
    }

    var body: some View {
        NavigationLink(value: NativeScreenRoute(screen)) { RowLabel(title: title, detail: detail, image: image) }
            .accessibilityIdentifier("row.\(screen)")
    }
}

struct RowLabel: View {
    let title: String
    let detail: String
    let image: String

    var body: some View {
        HStack(spacing: 14) {
            AppIconTile(systemImage: image, color: Palette.tile(for: title), size: 38).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.wsHeadline)
                Text(detail).font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct BooksTab: View {
    @Environment(Overview.self) private var overview
    @Environment(\.demo) private var demo

    var body: some View {
        List {
            if let books = overview.books, overview.hasBooks {
                Section("All your statements") {
                    TaxAmountRow(label: "Money in", value: books.money("total_income"))
                    TaxAmountRow(label: "Money out", value: books.money("total_expenses"))
                    TaxAmountRow(label: "Transactions", value: books.string("total_transactions") ?? "0")
                }
            }
            Section {
                ScreenRow("tax.transactions", "Transactions", "Every line, with its category and why", "arrow.left.arrow.right")
                ScreenRow("tax.statements", "Statements", "Bank statements and the lines in them", "doc.text")
                ScreenRow("tax.bank_accounts", "Bank accounts", "The accounts your statements come from", "building.columns")
                ScreenRow("tax.reports", "Reports", "Categories, monthly figures and HMRC boxes", "chart.bar")
                ScreenRow("tax.categories", "Categories", "What each category means for tax", "tag")
                if demo == nil {
                    ScreenRow("tax.my_income", "Other income", "Jobs, property, pensions, savings", "wallet.pass")
                }
            }
        }
        .daybookList("Books")
    }
}

struct ReturnsTab: View {
    @Environment(Overview.self) private var overview
    @Environment(SessionStore.self) private var session
    @Environment(\.demo) private var demo

    var body: some View {
        let menu = session.permissions.menuKeys
        List {
            if overview.estimate != nil || demo == nil {
                Section("Self Assessment") {
                    NavigationLink { SelfAssessmentView() } label: {
                        RowLabel(title: "Tax for \(TaxYear.filing())", detail: "What you may owe, and why", image: "sterlingsign.circle")
                    }
                    .accessibilityIdentifier("row.selfAssessment")
                    if demo == nil {
                        ScreenRow("tax.file", "File My Tax", "Connect HMRC, check your figures, sign", "building.2")
                    }
                }
            }
            if shows(menu.contains("corporation_tax"), overview.companies) {
                Section("Companies") {
                    ScreenRow("ct.companies", "Corporation Tax", "Each company’s year end and what it owes", "building.columns.circle")
                }
            }
            if shows(menu.contains("tax_vat_clients"), overview.vatClients) || demo == nil {
                Section("VAT") {
                    if demo == nil { ScreenRow("tax.vat", "VAT", "Your VAT returns", "percent") }
                    if shows(menu.contains("tax_vat_clients"), overview.vatClients) {
                        ScreenRow("tax.vat_clients", "VAT clients", "Clients’ VAT returns, as their agent", "person.2")
                    }
                }
            }
            if shows(menu.contains("tax_filing_requests"), overview.filingRequests) {
                Section("Clients") {
                    ScreenRow("tax.filing_requests", "Filing requests", "Returns clients asked you to file", "tray.full")
                }
            }
        }
        .daybookList("Returns")
    }

    /// A demo lists only what it has something in; your own workspace lists what you may open.
    private func shows(_ allowed: Bool, _ rows: [Record]) -> Bool { allowed && (demo == nil || !rows.isEmpty) }
}

extension View {
    func daybookList(_ title: String) -> some View {
        scrollContentBackground(.hidden).brandCanvas().navigationTitle(title)
    }
}
