package uk.co.daybook.app

import org.junit.Assert.assertEquals
import org.junit.Test
import uk.co.daybook.app.core.decode
import uk.co.daybook.app.core.paymentDate
import uk.co.daybook.app.core.percent
import uk.co.daybook.app.core.pounds
import uk.co.daybook.app.core.spoken
import uk.co.daybook.app.core.standardQuarters
import uk.co.daybook.app.core.taxYearOf
import uk.co.daybook.app.core.ukDate
import uk.co.daybook.app.core.ukMonth
import uk.co.daybook.app.data.BankAccount
import uk.co.daybook.app.data.MonthTotals
import java.math.BigDecimal
import java.time.LocalDate
import java.util.Locale

class MoneyAndDatesTest {
    private fun money(text: String) = BigDecimal(text)

    @Test
    fun `money is shown as the server sent it`() {
        assertEquals("£1,111.10", money("1111.1").pounds())
        assertEquals("£800.00", money("800").pounds())
        assertEquals("£0.00", money("0").pounds())
        assertEquals("−£5,076.00", money("-5076").pounds())
        assertEquals("£1,234,567.89", money("1234567.89").pounds())
        assertEquals("£1,200.00", money("1.2E+3").pounds())
    }

    @Test
    fun `money is never rounded`() {
        assertEquals("£0.125", money("0.125").pounds())
        assertEquals("£10.10", money("10.1000").pounds())
    }

    @Test
    fun `a value a double can't hold survives parsing`() {
        val month = decode<MonthTotals>("""{"month":"2025-04","income":90071992547409.93,"expenses":0.1}""")
        assertEquals("£90,071,992,547,409.93", month.income.pounds())
        assertEquals("£0.10", month.expenses.pounds())
    }

    @Test
    fun `money ignores the phone's language`() {
        val before = Locale.getDefault()
        try {
            Locale.setDefault(Locale.GERMANY)
            assertEquals("£1,111.10", money("1111.1").pounds())
        } finally {
            Locale.setDefault(before)
        }
    }

    @Test
    fun `amounts are read out as money`() {
        assertEquals("12,553 pounds 81 pence", money("12553.81").spoken())
        assertEquals("1 pound", money("1").spoken())
        assertEquals("minus 5,076 pounds", money("-5076").spoken())
        assertEquals("0 pounds 5 pence", money("0.05").spoken())
        assertEquals("2 pounds 1 penny", money("2.01").spoken())
        assertEquals("2 pounds 10 pence", money("2.1").spoken())
        assertEquals("95%", money("0.95").percent())
    }

    @Test
    fun `dates are UK dates`() {
        assertEquals("27 Mar 2026", ukDate("2026-03-27"))
        assertEquals("30 Sep 2025", ukDate("2025-09-30 18:28:56.835196"))
        assertEquals("April 2025", ukMonth("2025-04"))
        assertEquals("soon", ukDate("soon"))
        assertEquals("", ukDate(null))
    }

    @Test
    fun `the tax year turns on 6 April`() {
        assertEquals("2025-26", taxYearOf(LocalDate.of(2026, 4, 5)))
        assertEquals("2026-27", taxYearOf(LocalDate.of(2026, 4, 6)))
        assertEquals("2099-00", taxYearOf(LocalDate.of(2099, 12, 1)))
        assertEquals("31 January 2027", paymentDate("2025-26"))
        assertEquals(listOf("7 Aug 2026", "7 Nov 2026", "7 Feb 2027", "7 May 2027"), standardQuarters("2026-27").map { it.due })
    }

    @Test
    fun `accounts without a number show none`() = assertEquals(null, BankAccount("a").ending)
}
