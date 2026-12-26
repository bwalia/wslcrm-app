import Foundation
import Observation

/// What this workspace has in it, read once and shared by the tabs. A part the person may not see,
/// or that has nothing in it, is left empty.
@MainActor
@Observable
final class Overview {
    private(set) var state: LoadState<Bool> = .idle
    private(set) var estimate: Record?
    private(set) var books: Record?
    private(set) var flagged: [Record] = []
    private(set) var companies: [Record] = []
    private(set) var payroll: Record?
    private(set) var payslips: [Record] = []
    private(set) var filingRequests: [Record] = []
    private(set) var vatClients: [Record] = []
    /// True only when the server says its HMRC connection is the test service.
    private(set) var hmrcIsTest = false

    var employers: [Record] { payroll?.records("employers") ?? [] }
    var openRuns: [Record] { payroll?.records("open_runs") ?? [] }
    var hasBooks: Bool { (books?.int("total_transactions") ?? 0) > 0 }

    func load(services: Services, session: SessionStore) async {
        if state.value == nil { state = .loading }
        let api = makeTaxAPI(services, user: session.user)
        let menu = session.permissions.menuKeys
        let year = TaxYear.filing()

        async let booksResult = Self.attempt { try await api.record("/api/v2/tax/dashboard/stats") }
        async let filing = Self.attempt { try await api.record("/api/v2/tax/filing/overview", query: ["tax_year": year]) }
        async let review = Self.attempt {
            try await api.records("/api/v2/tax/transactions",
                                  query: ["tax_year": year, "classification_status": "NEEDS_REVIEW", "limit": "100"])
        }
        async let hmrc = Self.attempt { try await api.record("/api/v2/hmrc/status") }
        async let deadlines = Self.attempt(when: menu.contains("corporation_tax")) {
            try await api.records("/api/v2/corporation-tax/deadlines")
        }
        async let pay = Self.attempt(when: menu.contains("payroll")) { try await api.record("/api/v2/payroll/overview") }
        async let mine = Self.attempt(when: menu.contains("my_pay")) { try await api.records("/api/v2/payroll/me/payslips") }
        async let queue = Self.attempt(when: menu.contains("tax_filing_requests")) {
            try await api.records("/api/v2/tax/filing/queue")
        }
        async let clients = Self.attempt(when: menu.contains("tax_vat_clients")) {
            try await api.records("/api/v2/vat/agent/clients")
        }

        let stats = await booksResult
        books = try? stats.get()
        estimate = (try? await filing.get())?["estimate"]?.record
        flagged = (try? await review.get()) ?? []
        hmrcIsTest = (try? await hmrc.get())?.bool("sandbox") == true
        companies = (try? await deadlines.get()) ?? []
        payroll = try? await pay.get()
        payslips = (try? await mine.get()) ?? []
        filingRequests = (try? await queue.get()) ?? []
        vatClients = (try? await clients.get()) ?? []

        if case .failure(let error) = stats, companies.isEmpty, employers.isEmpty {
            if case .cancelled = error { return }
            state = .failed(error)
        } else {
            state = .loaded(true)
        }
    }

    private nonisolated static func attempt<T: Sendable>(
        when offered: Bool = true, _ read: @Sendable () async throws -> T
    ) async -> Result<T, APIError> {
        guard offered else { return .failure(.cancelled) }
        do { return .success(try await read()) } catch { return .failure(error.asAPIError) }
    }
}
