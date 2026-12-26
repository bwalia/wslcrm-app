package uk.co.daybook.app.data

import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import uk.co.daybook.app.core.ApiError
import uk.co.daybook.app.core.Session
import uk.co.daybook.app.core.decode
import uk.co.daybook.app.core.humanise
import uk.co.daybook.app.core.taxYearOf
import java.time.LocalDate
import java.util.concurrent.ConcurrentHashMap

/** Reads one workspace. Every method is a GET; this version of the app changes nothing. */
class Books(private val session: Session, private val today: () -> LocalDate = LocalDate::now) {
    private val once = Mutex()
    private var known: Basics? = null
    private val seen = ConcurrentHashMap<String, Transaction>()

    @Volatile
    private var chosenYear: String? = null

    private class Basics(val statements: List<Statement>, val categories: Map<String, Category>)

    /** The statements and category names, read once: most screens need them. */
    private suspend fun basics(): Basics = once.withLock {
        known ?: coroutineScope {
            val statements = async { optional(emptyList()) { statements() } }
            val categories = async { optional(emptyList()) { decode<Many<Category>>(session.get("/api/v2/tax/categories")).data } }
            Basics(statements.await(), categories.await().associateBy { it.key })
        }.also { known = it }
    }

    /** The year in use: the one picked, else the newest one with a statement, else today's. */
    suspend fun year(): String = chosenYear ?: basics().statements.mapNotNull { it.taxYear }.maxOrNull() ?: taxYearOf(today())

    suspend fun years(): List<String> =
        (basics().statements.mapNotNull { it.taxYear } + taxYearOf(today()) + listOfNotNull(chosenYear)).distinct().sortedDescending()

    fun choose(year: String) {
        chosenYear = year
    }

    fun forgetBasics() {
        known = null
    }

    fun categoryName(key: String?): String = when {
        key.isNullOrBlank() -> "Not sorted yet"
        else -> known?.categories?.get(key)?.name ?: humanise(key)
    }

    fun isPersonal(category: String): Boolean = known?.categories?.get(category)?.nonBusiness == true

    // Home

    suspend fun home(): HomeSummary = coroutineScope {
        val year = year()
        val estimate = async { optional(null) { overview() } }
        val months = async { optional(null) { months() } }
        val companies = async { optional(emptyList()) { companyDeadlines() } }
        val queue = async { optional(emptyList()) { queue() } }
        val employers = async { optional(emptyList()) { employers() } }
        val payslips = async { optional(emptyList()) { payslips() } }
        HomeSummary(
            year, basics().statements.firstOrNull()?.account, estimate.await()?.estimate?.takeIf { it.transactions > 0 },
            months.await()?.months.orEmpty(), companies.await(), queue.await(), employers.await(), payslips.await(),
        )
    }

    /** True only when the server itself says it uses HMRC's test service. Not knowing is never "test". */
    suspend fun hmrcIsTest(): Boolean =
        optional(false) { decode<HmrcStatus>(session.get("/api/v2/hmrc/status")).sandbox == true }

    // Books

    /** [toCheck] keeps only the lines somebody should look at, least certain first. */
    suspend fun transactions(toCheck: Boolean, page: Int = 1): TransactionList {
        basics()
        val year = year()
        val query = buildMap {
            put("tax_year", year)
            put("limit", "100")
            put("page", page.toString())
            if (toCheck) put("classification_status", "NEEDS_REVIEW")
        }
        val answer = decode<Paged<Transaction>>(session.get("/api/v2/tax/transactions", query))
        answer.items.forEach { seen[it.id] = it }
        val items = if (toCheck) answer.items.filter { it.needsCheck }.sortedBy { it.confidence } else answer.items
        return TransactionList(year, items, answer.total, if (page < answer.totalPages) page + 1 else null)
    }

    suspend fun transaction(id: String): Transaction {
        basics()
        return seen[id] ?: decode<One<Transaction>>(session.get("/api/v2/tax/transactions/$id")).data
    }

    suspend fun statements(): List<Statement> = decode<Many<Statement>>(session.get("/api/v2/tax/statements")).data

    suspend fun statement(id: String): StatementDetail = coroutineScope {
        basics()
        val statement = async { decode<One<Statement>>(session.get("/api/v2/tax/statements/$id")).data }
        val lines = async { decode<Many<Transaction>>(session.get("/api/v2/tax/statements/$id/transactions")).data }
        StatementDetail(statement.await(), lines.await())
    }

    suspend fun bankAccounts(): List<BankAccount> = decode<Many<BankAccount>>(session.get("/api/v2/tax/bank-accounts")).data

    suspend fun months(): MonthReport = year().let { year ->
        MonthReport(year, decode<Many<MonthTotals>>(session.get("/api/v2/tax/reports/monthly-trend", mapOf("tax_year" to year))).data)
    }

    suspend fun categories(): CategoryReport {
        basics()
        return decode(session.get("/api/v2/tax/reports/category-breakdown", mapOf("tax_year" to year())))
    }

    // AI

    suspend fun aiWork(): AiWork = coroutineScope {
        basics()
        val mode = async { optional(null) { decode<One<AgentMode>>(session.get("/api/v2/tax/agent-mode", mapOf("regime" to "self_assessment"))).data } }
        val flagged = async { transactions(toCheck = true) }
        val all = async { transactions(toCheck = false) }
        val sorted = all.await().items.filter { !it.needsCheck && it.reason != null }
        AiWork(flagged.await().year, mode.await(), flagged.await().items, sorted.take(20))
    }

    // Returns

    suspend fun overview(): FilingOverview =
        decode<One<FilingOverview>>(session.get("/api/v2/tax/filing/overview", mapOf("tax_year" to year()))).data

    suspend fun quarters(): Quarters {
        val all = optional(emptyList()) { decode<Many<Obligation>>(session.get("/api/v2/hmrc/obligations")).data }
        return Quarters(all.mapNotNull { it.year }.maxOrNull() ?: taxYearOf(today()), all.sortedBy { it.due })
    }

    suspend fun companies(): List<Company> = decode<Many<Company>>(session.get("/api/v2/corporation-tax/companies")).data

    suspend fun company(id: String): Company = decode<One<Company>>(session.get("/api/v2/corporation-tax/companies/$id")).data

    suspend fun companyDeadlines(): List<CompanyDeadline> =
        decode<Many<CompanyDeadline>>(session.get("/api/v2/corporation-tax/deadlines")).data

    suspend fun period(id: String): PeriodDetail = decode<One<PeriodDetail>>(session.get("/api/v2/corporation-tax/periods/$id")).data

    suspend fun queue(): List<QueueItem> = decode<Many<QueueItem>>(session.get("/api/v2/tax/filing/queue")).data

    suspend fun queueItem(id: String): QueueItem = decode<One<QueueItem>>(session.get("/api/v2/tax/filing/queue/$id")).data

    suspend fun vatClients(): List<VatClient> = decode<Many<VatClient>>(session.get("/api/v2/vat/agent/clients")).data

    suspend fun vatReturns(client: String): List<VatReturn> =
        decode<Many<VatReturn>>(session.get("/api/v2/vat/returns", mapOf("client" to client))).data

    suspend fun vatReturn(client: String, id: String): VatReturn =
        decode<One<VatReturn>>(session.get("/api/v2/vat/returns/$id", mapOf("client" to client))).data

    // Payroll

    suspend fun employers(): List<Employer> = decode<Many<Employer>>(session.get("/api/v2/payroll/employers")).data

    suspend fun runs(employer: String): List<PayRun> = decode<Many<PayRun>>(session.get("/api/v2/payroll/employers/$employer/runs")).data

    suspend fun run(id: String): PayRun = decode<One<PayRun>>(session.get("/api/v2/payroll/runs/$id")).data

    suspend fun payslips(): List<PayslipSummary> = decode<Many<PayslipSummary>>(session.get("/api/v2/payroll/me/payslips")).data

    suspend fun payslip(id: String): Payslip = decode<One<Payslip>>(session.get("/api/v2/payroll/me/payslips/$id")).data

    /** A part this workspace doesn't have isn't an error on a screen that shows several. */
    private suspend fun <T> optional(fallback: T, read: suspend () -> T): T = try {
        read()
    } catch (_: ApiError.NotAllowed) {
        fallback
    } catch (_: ApiError.Gone) {
        fallback
    }
}
