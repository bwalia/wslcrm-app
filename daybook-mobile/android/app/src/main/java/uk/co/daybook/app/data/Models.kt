package uk.co.daybook.app.data

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import uk.co.daybook.app.core.DaybookJson
import uk.co.daybook.app.core.Money
import java.math.BigDecimal

// The server's answers, field for field. Amounts are shown as sent; nothing is added up here.

@Serializable
class One<T>(val data: T)

@Serializable
class Many<T>(val data: List<T> = emptyList())

@Serializable
class Paged<T>(
    val items: List<T> = emptyList(),
    val page: Int = 1,
    @SerialName("total_pages") val totalPages: Int = 1,
    val total: Int = 0,
)

// Books

@Serializable
data class Transaction(
    private val uuid: String? = null,
    @SerialName("id") private val altId: String? = null,
    val description: String = "",
    val amount: Money = BigDecimal.ZERO,
    @SerialName("transaction_date") val date: String? = null,
    @SerialName("transaction_type") val type: String? = null,
    val category: String? = null,
    @SerialName("classification_status") val status: String? = null,
    @SerialName("classified_by") val sortedBy: String? = null,
    @SerialName("confidence_score") val confidence: Money? = null,
    private val reasoning: String? = null,
    @SerialName("llm_response") private val rawAnswer: String? = null,
    @SerialName("hmrc_label") val hmrcLabel: String? = null,
    @SerialName("non_business") val nonBusiness: Boolean? = null,
    @SerialName("is_tax_deductible") val deductible: Boolean? = null,
    @SerialName("bank_name") val bank: String? = null,
    @SerialName("account_name") val account: String? = null,
    @SerialName("statement_file_name") val statement: String? = null,
) {
    val id: String get() = uuid ?: altId.orEmpty()
    val moneyIn: Boolean get() = type.equals("CREDIT", ignoreCase = true)

    /** Only this field marks a line to check: `confirmation_status` says CONFIRMED even on flagged ones. */
    val needsCheck: Boolean get() = status == "NEEDS_REVIEW"

    /** Lists carry the reason; a single transaction has it inside the stored answer. */
    val reason: String?
        get() = reasoning ?: rawAnswer?.let { text ->
            val answer = runCatching { DaybookJson.parseToJsonElement(text) }.getOrNull() as? JsonObject
            (answer?.get("reasoning") as? JsonPrimitive)?.contentOrNull
        }

    /** Says who sorted it. A fixed rule is never described as the AI. */
    val sorter: String
        get() = when {
            status == "CONFIRMED" -> "Confirmed by a person"
            sortedBy == "rule_engine" -> "Sorted by a rule"
            sortedBy == "agent" || sortedBy?.contains("llm") == true || sortedBy?.contains("ai") == true -> "Sorted by the AI"
            sortedBy == "manual" || sortedBy == "user" -> "Sorted by a person"
            else -> "Not sorted yet"
        }
}

data class TransactionList(val year: String, val items: List<Transaction>, val total: Int, val nextPage: Int?)

@Serializable
data class Statement(
    val id: String,
    @SerialName("file_name") val fileName: String = "",
    @SerialName("bank_name") val bank: String? = null,
    @SerialName("account_name") val account: String? = null,
    @SerialName("period_start") val from: String? = null,
    @SerialName("period_end") val to: String? = null,
    @SerialName("opening_balance") val opening: Money? = null,
    @SerialName("closing_balance") val closing: Money? = null,
    @SerialName("transaction_count") val lines: Int = 0,
    @SerialName("processing_status") val status: String? = null,
    @SerialName("tax_year") val taxYear: String? = null,
)

data class StatementDetail(val statement: Statement, val lines: List<Transaction>)

@Serializable
data class BankAccount(
    val id: String,
    @SerialName("bank_name") val bank: String = "",
    @SerialName("account_name") val name: String = "",
    @SerialName("account_type") val type: String? = null,
    @SerialName("account_number") private val number: String? = null,
    @SerialName("statement_count") val statements: Int = 0,
    @SerialName("is_primary") val primary: Boolean = false,
) {
    /** Only ever the last four digits; the full number isn't available to a screen. */
    val ending: String? get() = number?.filter(Char::isDigit)?.takeIf { it.length >= 4 }?.takeLast(4)

    override fun toString() = "BankAccount($id)"
}

@Serializable
data class MonthTotals(
    val month: String,
    val income: Money = BigDecimal.ZERO,
    val expenses: Money = BigDecimal.ZERO,
    @SerialName("transaction_count") val lines: Int = 0,
)

data class MonthReport(val year: String, val months: List<MonthTotals>)

@Serializable
data class CategoryTotal(
    val category: String,
    @SerialName("total_amount") val total: Money = BigDecimal.ZERO,
    @SerialName("transaction_count") val lines: Int = 0,
)

@Serializable
data class CategoryReport(
    @SerialName("tax_year") val year: String = "",
    @SerialName("income_categories") val income: List<CategoryTotal> = emptyList(),
    @SerialName("expense_categories") val expenses: List<CategoryTotal> = emptyList(),
    @SerialName("total_income") val totalIncome: Money = BigDecimal.ZERO,
    @SerialName("total_expenses") val totalExpenses: Money = BigDecimal.ZERO,
)

@Serializable
data class Category(val key: String, val name: String, @SerialName("non_business") val nonBusiness: Boolean = false)

// Income Tax

@Serializable
data class Estimate(
    val income: Money? = null,
    val expenses: Money? = null,
    val profit: Money? = null,
    @SerialName("total_income") val totalIncome: Money? = null,
    @SerialName("personal_allowance") val personalAllowance: Money? = null,
    @SerialName("taxable_income") val taxableIncome: Money? = null,
    @SerialName("income_tax") val incomeTax: Money? = null,
    @SerialName("class4_nic") val class4: Money? = null,
    @SerialName("class2_nic") val class2: Money? = null,
    @SerialName("property_finance_costs") val financeCosts: Money? = null,
    @SerialName("finance_cost_reduction") val financeCredit: Money? = null,
    @SerialName("total_tax_and_nic") val total: Money? = null,
    @SerialName("tax_already_paid") val alreadyPaid: Money? = null,
    @SerialName("balancing_payment") val balancing: Money? = null,
    @SerialName("payment_on_account") val onAccount: Money? = null,
    @SerialName("total_due_31_jan") val dueJanuary: Money? = null,
    val transactions: Int = 0,
    val unreviewed: Int = 0,
)

@Serializable
data class FilingOverview(@SerialName("tax_year") val year: String = "", val estimate: Estimate? = null)

@Serializable
data class Obligation(
    @SerialName("tax_year") val year: String? = null,
    @SerialName("period_start") val from: String? = null,
    @SerialName("period_end") val to: String? = null,
    @SerialName("due_date") val due: String? = null,
    val status: String? = null,
)

data class Quarters(val year: String, val fromHmrc: List<Obligation>)

@Serializable
data class AgentMode(
    val effective: String = "",
    @SerialName("effective_label") val label: String = "",
    val modes: List<Mode> = emptyList(),
) {
    @Serializable
    data class Mode(val key: String, val summary: String = "")

    val summary: String get() = modes.firstOrNull { it.key == effective }?.summary.orEmpty()
}

data class AiWork(val year: String, val mode: AgentMode?, val flagged: List<Transaction>, val sorted: List<Transaction>)

// Corporation Tax

@Serializable
data class Company(
    val uuid: String,
    val name: String = "",
    @SerialName("is_dormant") val dormant: Boolean = false,
    val deadlines: CompanyDates? = null,
    @SerialName("latest_period") val latest: Period? = null,
    val periods: List<Period> = emptyList(),
)

@Serializable
data class CompanyDates(
    val payment: String? = null,
    @SerialName("return_filing") val filing: String? = null,
    @SerialName("companies_house_accounts") val accounts: String? = null,
)

@Serializable
data class Period(
    val uuid: String,
    @SerialName("start_date") val from: String? = null,
    @SerialName("end_date") val to: String? = null,
    val status: String? = null,
    @SerialName("total_payable") val payable: Money? = null,
)

@Serializable
data class CompanyDeadline(
    @SerialName("company_uuid") val company: String,
    @SerialName("period_uuid") val period: String,
    val name: String = "",
    @SerialName("end_date") val to: String? = null,
    @SerialName("total_payable") val payable: Money? = null,
    val deadlines: CompanyDates? = null,
)

@Serializable
data class PeriodDetail(
    val company: CompanyName? = null,
    @SerialName("start_date") val from: String? = null,
    @SerialName("end_date") val to: String? = null,
    val status: String? = null,
    val computation: Computation? = null,
    val deadlines: CompanyDates? = null,
    val filing: Filing? = null,
) {
    @Serializable
    data class CompanyName(val name: String = "")

    @Serializable
    data class Filing(val live: Boolean = false)
}

@Serializable
data class Computation(
    val lines: List<Line> = emptyList(),
    @SerialName("corporation_tax") val corporationTax: Money? = null,
    val s455: Money? = null,
    @SerialName("total_payable") val payable: Money? = null,
    @SerialName("nil_return") val nil: Boolean = false,
    val warnings: List<String> = emptyList(),
) {
    @Serializable
    data class Line(val label: String = "", val section: String = "", val note: String? = null, val amount: Money = BigDecimal.ZERO)
}

// Practice

@Serializable
data class QueueItem(
    val uuid: String,
    val customer: Customer = Customer(),
    val status: String = "",
    @SerialName("tax_year") val year: String = "",
    @SerialName("our_total_due") val due: Money? = null,
    val unreviewed: Int = 0,
    val summary: Estimate? = null,
    val boxes: List<Box> = emptyList(),
) {
    @Serializable
    data class Customer(val name: String = "")

    @Serializable
    data class Box(val box: String? = null, val item: String = "", val amount: Money = BigDecimal.ZERO, val section: String = "")
}

@Serializable
data class VatClient(
    val uuid: String,
    @SerialName("business_name") val name: String = "",
    val scheme: String? = null,
    val stagger: String? = null,
)

@Serializable
data class VatReturn(
    val uuid: String,
    @SerialName("period_start") val from: String? = null,
    @SerialName("period_end") val to: String? = null,
    @SerialName("due_date") val due: String? = null,
    val status: String = "",
    val direction: String? = null,
    val box1: Money? = null,
    val box2: Money? = null,
    val box3: Money? = null,
    val box4: Money? = null,
    val box5: Money? = null,
    val box6: Money? = null,
    val box7: Money? = null,
    val box8: Money? = null,
    val box9: Money? = null,
    @SerialName("line_count") val lines: Int = 0,
    @SerialName("uncoded_count") val uncoded: Int = 0,
)

// Payroll

@Serializable
data class Employer(
    val uuid: String,
    val name: String = "",
    @SerialName("employee_count") val people: Int = 0,
    @SerialName("latest_run") val latest: PayRun? = null,
)

@Serializable
data class PayRun(
    val uuid: String,
    @SerialName("pay_date") val payDate: String? = null,
    @SerialName("period_number") val number: Int? = null,
    @SerialName("tax_year") val year: String? = null,
    val status: String = "",
    val employer: Named? = null,
    val totals: Totals? = null,
    val lines: List<RunLine> = emptyList(),
) {
    @Serializable
    data class Named(val name: String = "")

    @Serializable
    data class Totals(
        val employees: Int = 0,
        @SerialName("gross_pay") val gross: Money? = null,
        @SerialName("net_pay") val net: Money? = null,
        val tax: Money? = null,
        @SerialName("ni_employee") val niEmployee: Money? = null,
        @SerialName("ni_employer") val niEmployer: Money? = null,
        @SerialName("hmrc_liability") val hmrc: Money? = null,
        @SerialName("employer_cost") val cost: Money? = null,
    )
}

@Serializable
data class RunLine(
    val uuid: String,
    val employee: Person = Person(),
    @SerialName("gross_pay") val gross: Money? = null,
    @SerialName("net_pay") val net: Money? = null,
    val tax: Money? = null,
    @SerialName("ni_employee") val niEmployee: Money? = null,
    @SerialName("ni_employer") val niEmployer: Money? = null,
    @SerialName("pension_employee") val pension: Money? = null,
    @SerialName("pension_employer") val pensionEmployer: Money? = null,
    @SerialName("student_loan") val studentLoan: Money? = null,
    @SerialName("employer_cost") val cost: Money? = null,
    val result: Working? = null,
) {
    @Serializable
    data class Person(
        @SerialName("first_name") val first: String = "",
        @SerialName("last_name") val last: String = "",
        @SerialName("tax_code") val taxCode: String? = null,
    ) {
        val name: String get() = "$first $last".trim()
    }

    @Serializable
    data class Working(val explanation: List<String> = emptyList())
}

@Serializable
data class PayslipSummary(
    val uuid: String,
    val employer: String = "",
    @SerialName("pay_date") val payDate: String? = null,
    @SerialName("net_pay") val net: Money? = null,
    @SerialName("gross_pay") val gross: Money? = null,
)

@Serializable
data class Payslip(
    @SerialName("employer_name") val employer: String = "",
    val employee: Employee = Employee(),
    val period: When = When(),
    val payments: List<Item> = emptyList(),
    val deductions: List<Item> = emptyList(),
    @SerialName("gross_pay") val gross: Money? = null,
    @SerialName("total_deductions") val deducted: Money? = null,
    @SerialName("net_pay") val net: Money? = null,
    val explanation: List<String> = emptyList(),
) {
    @Serializable
    data class Employee(val name: String = "", @SerialName("tax_code") val taxCode: String? = null)

    @Serializable
    data class When(@SerialName("pay_date") val payDate: String? = null, val number: Int? = null, @SerialName("tax_year") val year: String? = null)

    @Serializable
    data class Item(val label: String = "", val amount: Money = BigDecimal.ZERO)
}

/** What the Home screen shows. A part the workspace doesn't have is empty and left out. */
data class HomeSummary(
    val year: String,
    val owner: String?,
    val estimate: Estimate?,
    val months: List<MonthTotals>,
    val companies: List<CompanyDeadline>,
    val queue: List<QueueItem>,
    val employers: List<Employer>,
    val payslips: List<PayslipSummary>,
)

@Serializable
data class HmrcStatus(val sandbox: Boolean? = null)
