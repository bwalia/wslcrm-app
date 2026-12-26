package uk.co.daybook.app

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import uk.co.daybook.app.data.DemoCatalogue
import uk.co.daybook.app.data.Routes
import uk.co.daybook.app.data.tourRoute
import java.io.File

class DemosTest {
    private val bundled = File("src/main/assets/demos.json").readText()

    @Test
    fun `the copy in the app has ten demos and no password`() {
        assertFalse(bundled.contains("password"))
        val list = DemoCatalogue("https://example.test", OkHttpClient(), bundled).offline
        assertEquals(10, list.demos.size)
        assertFalse(list.canOpen)
        assertTrue(list.demos.all { it.login.contains("@") && it.namespace.startsWith("daybook-") && it.steps.isNotEmpty() })
    }

    @Test
    fun `the published list replaces it, and a missing or broken one doesn't`() = runBlocking {
        MockWebServer().use { server ->
            server.start()
            val catalogue = DemoCatalogue(server.url("/demos.json").toString(), OkHttpClient(), bundled)
            server.enqueue(MockResponse().setBody("""{"version":1,"api":"https://elsewhere.test","password":"p","demos":[{"slug":"new","title":"New","namespace":"n","login":"a@b","tour":[],"extra":1}]}"""))
            assertTrue(catalogue.published()!!.canOpen)
            server.enqueue(MockResponse().setResponseCode(404))
            assertNull(catalogue.published())
            server.enqueue(MockResponse().setBody("<html>"))
            assertNull(catalogue.published())
        }
    }

    @Test
    fun `tour steps lead to the screen they talk about`() {
        val list = DemoCatalogue("https://example.test", OkHttpClient(), bundled).offline.demos.associateBy { it.slug }
        fun routes(slug: String) = list.getValue(slug).steps.map { it.route }
        assertEquals(listOf(Routes.QUEUE, Routes.TRANSACTIONS, Routes.TO_CHECK, Routes.VAT_CLIENTS, Routes.READ_ONLY), routes("practice"))
        assertEquals(listOf(Routes.TRANSACTIONS, Routes.TO_CHECK, Routes.CATEGORIES, Routes.READ_ONLY), routes("plumbers"))
        assertEquals(listOf(Routes.TRANSACTIONS, Routes.ESTIMATE, Routes.TO_CHECK, Routes.READ_ONLY), routes("landlords"))
        assertEquals(listOf(Routes.EMPLOYERS, Routes.EMPLOYERS, Routes.EMPLOYERS, Routes.PAYSLIPS, Routes.READ_ONLY), routes("payroll"))
        assertEquals(List(4) { Routes.COMPANIES } + Routes.READ_ONLY, routes("companies"))
    }

    @Test
    fun `the website's own wording works too, without its sign-in steps`() {
        assertEquals(Routes.TO_CHECK, tourRoute("Open the lines flagged for Dave to check: a new tool, and an Amazon order with no detail."))
        assertEquals(Routes.CATEGORIES, tourRoute("See what was kept out: personal shopping, transfers to savings and HMRC payments."))
        assertEquals(Routes.EMPLOYERS, tourRoute("Open Corner Cup Café's November run and review the lines."))
        assertEquals(Routes.PAYSLIPS, tourRoute("Open My pay to see an employee's own payslips"))
    }
}
