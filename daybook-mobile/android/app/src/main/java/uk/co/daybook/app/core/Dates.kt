package uk.co.daybook.app.core

import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Spelled out here because phones disagree: some write "Sept", some "Sep". */
private val shortMonths = listOf("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")
private val month = DateTimeFormatter.ofPattern("MMMM yyyy", Locale.UK)

/** "2026-03-27" or a server timestamp becomes "27 Mar 2026". Anything else is shown as it came. */
fun ukDate(value: String?): String = value.orEmpty().let { text ->
    runCatching { LocalDate.parse(text.take(10)).let { "${it.dayOfMonth} ${shortMonths[it.monthValue - 1]} ${it.year}" } }.getOrDefault(text)
}

/** "2025-04" becomes "April 2025". */
fun ukMonth(value: String): String = runCatching { YearMonth.parse(value.take(7)).format(month) }.getOrDefault(value)

/** The tax year a date falls in: 6 April starts a new one. "2026-27". */
fun taxYearOf(date: LocalDate): String {
    val start = if (date >= LocalDate.of(date.year, 4, 6)) date.year else date.year - 1
    return label(start)
}

private fun label(start: Int) = "$start-%02d".format((start + 1) % 100)

/** Tax for 2025-26 is due by 31 January 2027. */
fun paymentDate(taxYear: String): String? =
    taxYear.take(4).toIntOrNull()?.let { "31 January ${it + 2}" }

data class QuarterDates(val from: String, val to: String, val due: String)

/** HMRC's standard quarterly update dates. Each update covers the year so far. */
fun standardQuarters(taxYear: String): List<QuarterDates> {
    val year = taxYear.take(4).toIntOrNull() ?: return emptyList()
    val from = "6 Apr $year"
    return listOf(
        QuarterDates(from, "5 Jul $year", "7 Aug $year"),
        QuarterDates(from, "5 Oct $year", "7 Nov $year"),
        QuarterDates(from, "5 Jan ${year + 1}", "7 Feb ${year + 1}"),
        QuarterDates(from, "5 Apr ${year + 1}", "7 May ${year + 1}"),
    )
}

/** "needs_info" becomes "Needs info". */
fun humanise(key: String?): String =
    key.orEmpty().replace('_', ' ').lowercase(Locale.UK).trim().replaceFirstChar { it.titlecase(Locale.UK) }
