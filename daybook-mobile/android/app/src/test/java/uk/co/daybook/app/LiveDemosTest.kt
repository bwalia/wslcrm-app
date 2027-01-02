package uk.co.daybook.app

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.runners.Parameterized
import uk.co.daybook.app.core.pounds
import uk.co.daybook.app.data.Books
import uk.co.daybook.app.data.Demo
import uk.co.daybook.app.data.DemoCatalogue
import uk.co.daybook.app.data.openDemo
import java.io.File

/**
 * Opens each published demo with the app's own code and checks every screen has something to show.
 * Skipped unless DAYBOOK_DEMO_PASSWORD is set. Reads only. See README.md.
 */
@RunWith(Parameterized::class)
class LiveDemosTest(@Suppress("unused") private val name: String, private val demo: Demo) {
    private val password: String? = System.getenv("DAYBOOK_DEMO_PASSWORD")

    @Test
    fun `every screen has data`() = runBlocking {
        assumeTrue("Set DAYBOOK_DEMO_PASSWORD to run this", !password.isNullOrBlank())
        val session = openDemo(BuildConfig.DEMO_API, demo, password!!, CoroutineScope(SupervisorJob() + Dispatchers.IO))
        assertEquals(demo.namespace, session.current.value!!.workspace!!.slug)
        val books = Books(session)

        val all = books.transactions(toCheck = false)
        assertTrue(all.items.isNotEmpty() && all.items.all { it.id.isNotEmpty() && it.reason != null && it.confidence != null && it.category != null })
        assertTrue(books.transactions(toCheck = true).items.let { list -> list.isNotEmpty() && list.all { it.needsCheck } })
        assertTrue(all.nextPage == null || books.transactions(false, all.nextPage).items.isNotEmpty())
        assertTrue(Books(session).transaction(all.items.first().id).reason != null)
        val statements = books.statements()
        assertTrue(books.statement(statements.first().id).lines.isNotEmpty())
        assertTrue(books.bankAccounts().isNotEmpty())
        assertTrue(books.months().months.isNotEmpty())
        assertTrue(books.categories().let { it.income.isNotEmpty() && it.expenses.isNotEmpty() })
        val estimate = books.overview().estimate!!
        assertTrue(estimate.transactions > 0 && estimate.total != null && estimate.dueJanuary != null)
        books.quarters()
        assertTrue(books.hmrcIsTest())
        val ai = books.aiWork()
        assertTrue(ai.flagged.isNotEmpty() && ai.sorted.isNotEmpty() && ai.mode!!.label.isNotEmpty())
        val home = books.home()
        assertTrue(home.estimate != null && home.months.isNotEmpty())
        var extra = ""

        when (demo.slug) {
            "practice" -> {
                assertTrue(home.queue.isNotEmpty())
                for (item in books.queue()) assertTrue(books.queueItem(item.uuid).summary != null)
                val client = books.vatClients().first()
                val returns = books.vatReturns(client.uuid)
                for (r in returns) assertTrue(books.vatReturn(client.uuid, r.uuid).box9 != null)
                extra = "queue ${home.queue.size}, VAT returns ${returns.size}"
            }
            "companies" -> {
                assertTrue(home.companies.isNotEmpty())
                val owed = books.companies().associate { c ->
                    val period = books.company(c.uuid).periods.first()
                    val detail = books.period(period.uuid)
                    assertTrue(detail.computation!!.lines.isNotEmpty())
                    c.name to detail.computation!!.payable!!.pounds()
                }
                assertEquals(mapOf("Northgate Consulting Ltd" to "£30,549.11", "Harbour Street Café Ltd" to "£2,337.76", "Oldfield Holdings Ltd" to "£0.00"), owed)
                extra = "companies $owed"
            }
            "payroll" -> {
                val employers = books.employers()
                assertTrue(home.employers.isNotEmpty() && home.payslips.isNotEmpty())
                var runs = 0
                for (e in employers) {
                    val list = books.runs(e.uuid)
                    runs += list.size
                    val run = books.run(list.first().uuid)
                    assertTrue(run.lines.isNotEmpty() && run.lines.all { it.net != null && it.result!!.explanation.isNotEmpty() })
                }
                val slips = books.payslips()
                for (p in slips) assertTrue(books.payslip(p.uuid).let { it.payments.isNotEmpty() && it.net != null })
                extra = "employers ${employers.size}, runs $runs, payslips ${slips.size}"
            }
        }
        println("${demo.slug}: ${all.total} lines, ${ai.flagged.size} flagged, ${statements.size} statements, estimate ${estimate.total!!.pounds()} $extra")
    }

    companion object {
        @JvmStatic
        @Parameterized.Parameters(name = "{0}")
        fun demos(): List<Array<Any>> =
            DemoCatalogue("https://example.test", OkHttpClient(), File("src/main/assets/demos.json").readText()).offline.demos.map { arrayOf(it.slug, it) }
    }
}
