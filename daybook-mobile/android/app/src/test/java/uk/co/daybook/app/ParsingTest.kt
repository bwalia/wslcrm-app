package uk.co.daybook.app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import uk.co.daybook.app.core.ApiError
import uk.co.daybook.app.core.decode
import uk.co.daybook.app.core.pounds
import uk.co.daybook.app.data.AgentMode
import uk.co.daybook.app.data.BankAccount
import uk.co.daybook.app.data.CategoryReport
import uk.co.daybook.app.data.Company
import uk.co.daybook.app.data.CompanyDeadline
import uk.co.daybook.app.data.Employer
import uk.co.daybook.app.data.FilingOverview
import uk.co.daybook.app.data.Many
import uk.co.daybook.app.data.MonthTotals
import uk.co.daybook.app.data.One
import uk.co.daybook.app.data.Paged
import uk.co.daybook.app.data.PayRun
import uk.co.daybook.app.data.Payslip
import uk.co.daybook.app.data.PayslipSummary
import uk.co.daybook.app.data.PeriodDetail
import uk.co.daybook.app.data.QueueItem
import uk.co.daybook.app.data.Statement
import uk.co.daybook.app.data.Transaction
import uk.co.daybook.app.data.VatClient
import uk.co.daybook.app.data.VatReturn

fun fixture(name: String): String =
    checkNotNull(object {}.javaClass.getResource("/contract/$name.json")) { "No fixture $name" }.readText()

/** Real answers from the fictional demo data, cut short. */
class ParsingTest {
    @Test
    fun `a transaction carries its category, confidence and reason`() {
        val list = decode<Paged<Transaction>>(fixture("transactions"))
        val line = list.items.first()
        assertEquals("SCREWFIX DIRECT", line.description)
        assertEquals("£597.55", line.amount.pounds())
        assertFalse(line.moneyIn)
        assertEquals("Plumbers' merchant: parts and materials used on jobs.", line.reason)
        assertEquals("Sorted by a rule", line.sorter)
        assertFalse(line.needsCheck)
    }

    @Test
    fun `a single transaction finds the same reason inside the stored answer`() {
        val line = decode<One<Transaction>>(fixture("transaction")).data
        assertTrue(line.id.isNotEmpty())
        assertEquals("Plumbers' merchant: parts and materials used on jobs.", line.reason)
    }

    @Test
    fun `a flagged line is spotted even though confirmation_status says CONFIRMED`() {
        val line = decode<Transaction>("""{"id":"1","amount":64.99,"classification_status":"NEEDS_REVIEW","confirmation_status":"CONFIRMED","classified_by":"agent"}""")
        assertTrue(line.needsCheck)
        assertEquals("Sorted by the AI", line.sorter)
    }

    @Test
    fun `the tax estimate matches the server to the penny`() {
        val e = decode<One<FilingOverview>>(fixture("overview")).data.estimate!!
        assertEquals("£12,553.81", e.total!!.pounds())
        assertEquals("£10,160.77", e.incomeTax!!.pounds())
        assertEquals("£2,393.04", e.class4!!.pounds())
        assertEquals("£18,830.72", e.dueJanuary!!.pounds())
    }

    @Test
    fun `books screens parse`() {
        assertEquals(3, decode<Many<MonthTotals>>(fixture("months")).data.size)
        assertEquals("£22,028.50", decode<CategoryReport>(fixture("categories")).totalExpenses.pounds())
        assertEquals("£50,012.44", decode<Many<Statement>>(fixture("statements")).data.first().closing!!.pounds())
        assertTrue(decode<One<AgentMode>>(fixture("agent_mode")).data.summary.isNotEmpty())
    }

    @Test
    fun `a bank number is only ever its last four digits`() {
        assertNull(decode<Many<BankAccount>>(fixture("bank_accounts")).data.first().ending)
        val full = decode<BankAccount>("""{"id":"a","account_number":"00001234"}""")
        assertEquals("1234", full.ending)
        assertFalse(full.toString().contains("00001234"))
    }

    @Test
    fun `corporation tax screens parse, including a nil return`() {
        assertEquals("Harbour Street Café Ltd", decode<Many<Company>>(fixture("companies")).data.first().name)
        assertEquals("£30,549.11", decode<Many<CompanyDeadline>>(fixture("deadlines")).data.first().payable!!.pounds())
        val dormant = decode<One<PeriodDetail>>(fixture("period")).data
        assertTrue(dormant.computation!!.nil)
        assertEquals("£0.00", dormant.computation!!.payable!!.pounds())
        assertFalse(dormant.filing!!.live)
    }

    @Test
    fun `practice and VAT screens parse`() {
        assertEquals("Sam Rivers", decode<Many<QueueItem>>(fixture("queue")).data.first().customer.name)
        assertEquals("Corner Cup Café", decode<Many<VatClient>>(fixture("vat_clients")).data.first().name)
        val vat = decode<One<VatReturn>>(fixture("vat_return")).data
        assertEquals("£1,111.10", vat.box4!!.pounds())
        assertEquals("£6,790.27", vat.box5!!.pounds())
    }

    @Test
    fun `payroll screens parse`() {
        assertEquals("Corner Cup Café Ltd", decode<Many<Employer>>(fixture("employers")).data.first().name)
        val run = decode<One<PayRun>>(fixture("run")).data
        assertEquals("Owen Price", run.lines.single().employee.name)
        assertEquals("£1,204.63", run.lines.single().cost!!.pounds())
        assertTrue(run.lines.single().result!!.explanation.isNotEmpty())
        assertEquals("£1,606.95", decode<Many<PayslipSummary>>(fixture("payslips")).data.first().net!!.pounds())
        assertEquals("£293.85", decode<One<Payslip>>(fixture("payslip")).data.deducted!!.pounds())
    }

    @Test
    fun `an empty list written as an object is an empty list`() {
        assertEquals(0, decode<Many<Statement>>("""{"data":{}}""").data.size)
    }

    @Test
    fun `an object with nothing in it yet, written as a list, is left out`() {
        val run = decode<Many<PayRun>>("""{"data":[{"uuid":"r1","status":"draft","totals":[],"lines":{},"employer":{"name":"A"}}]}""").data.single()
        assertNull(run.totals)
        assertTrue(run.lines.isEmpty())
        assertEquals("A", run.employer!!.name)
    }

    @Test
    fun `an answer that isn't JSON says so without quoting it`() {
        val error = assertThrows(ApiError.Unreadable::class.java) { decode<Many<Statement>>("<html>secret</html>") }
        assertFalse(error.message!!.contains("secret"))
    }
}
