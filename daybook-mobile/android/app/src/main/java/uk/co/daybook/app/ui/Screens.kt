package uk.co.daybook.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.FilterChip
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import uk.co.daybook.app.BuildConfig
import uk.co.daybook.app.core.ApiError
import uk.co.daybook.app.core.paymentDate
import uk.co.daybook.app.core.ukDate
import uk.co.daybook.app.data.HomeSummary
import uk.co.daybook.app.data.Routes

/** Every screen inside a workspace. */
val screens: List<Screen> = listOf(
    Screen(Routes.HOME) { HomeScreen() },
    Screen(Routes.BOOKS) { BooksScreen() },
    Screen(Routes.AI) { AiScreen() },
    Screen(Routes.RETURNS) { ReturnsScreen() },
    Screen(Routes.MORE) { MoreScreen() },
    Screen(Routes.TRANSACTIONS) { TransactionsScreen(toCheck = false) },
    Screen(Routes.TO_CHECK) { TransactionsScreen(toCheck = true) },
    Screen(Routes.TRANSACTION, 1) { (id) -> TransactionScreen(id) },
    Screen(Routes.STATEMENTS) { StatementsScreen() },
    Screen(Routes.STATEMENT, 1) { (id) -> StatementScreen(id) },
    Screen(Routes.BANK_ACCOUNTS) { BankAccountsScreen() },
    Screen(Routes.MONTHS) { MonthsScreen() },
    Screen(Routes.CATEGORIES) { CategoriesScreen() },
    Screen(Routes.ESTIMATE) { EstimateScreen() },
    Screen(Routes.QUARTERS) { QuartersScreen() },
    Screen(Routes.COMPANIES) { CompaniesScreen() },
    Screen(Routes.COMPANY, 1) { (id) -> CompanyScreen(id) },
    Screen(Routes.PERIOD, 1) { (id) -> PeriodScreen(id) },
    Screen(Routes.QUEUE) { QueueScreen() },
    Screen(Routes.QUEUE_ITEM, 1) { (id) -> QueueItemScreen(id) },
    Screen(Routes.VAT_CLIENTS) { VatClientsScreen() },
    Screen(Routes.VAT_RETURNS, 1) { (client) -> VatReturnsScreen(client) },
    Screen(Routes.VAT_RETURN, 2) { (client, id) -> VatReturnScreen(client, id) },
    Screen(Routes.EMPLOYERS) { EmployersScreen() },
    Screen(Routes.EMPLOYER, 1) { (id) -> EmployerScreen(id) },
    Screen(Routes.RUN, 1) { (id) -> RunScreen(id) },
    Screen(Routes.RUN_LINE, 2) { (run, line) -> RunLineScreen(run, line) },
    Screen(Routes.PAYSLIPS) { PayslipsScreen() },
    Screen(Routes.PAYSLIP, 1) { (id) -> PayslipScreen(id) },
    Screen(Routes.TOUR) { TourScreen() },
    Screen(Routes.READ_ONLY) { ReadOnlyScreen() },
    Screen(Routes.DEMOS) { DemosInside() },
)

const val INFORMATION_ONLY = "This is information, not tax advice."

// Home

@Composable
private fun HomeScreen() {
    val shell = LocalShell.current
    val session by shell.place.session.current.collectAsStateWithLifecycle()
    DataPage(
        title = session?.workspace?.name?.ifBlank { null } ?: "Home",
        key = "home",
        read = { home() },
        top = { if (shell.place.isDemo) item(key = "tour") { TourCard() } },
    ) { home ->
        nextStep(home, shell)
        if (home.companies.isNotEmpty()) {
            item { Heading("Corporation Tax to pay") }
            items(home.companies, { "c" + it.period }) { c ->
                Block(onClick = { shell.go("${Routes.PERIOD}/${c.period}") }) {
                    MoneyRow(c.name, c.payable, note = c.deadlines?.payment?.let { "Pay by ${ukDate(it)}. File by ${ukDate(c.deadlines.filing)}." })
                }
            }
        }
        if (home.employers.isNotEmpty()) {
            item { Heading("Payroll") }
            items(home.employers, { "e" + it.uuid }) { e ->
                Block(onClick = { shell.go("${Routes.EMPLOYER}/${e.uuid}") }) {
                    Text(e.name, style = MaterialTheme.typography.titleMedium)
                    e.latest?.let { Text("Latest pay run: ${ukDate(it.payDate)}, ${runStatus(it.status).lowercase()}") }
                }
            }
        }
        home.estimate?.let { estimate ->
            item {
                Heading("Tax to set aside, ${home.year}")
                home.owner?.let { Note("For $it") }
            }
            item {
                Block(onClick = { shell.go(Routes.ESTIMATE) }) {
                    Amount(estimate.total, MaterialTheme.typography.displaySmall)
                    estimate.profit?.let { MoneyRow("Estimate, on a profit of", it) }
                    MoneyRow("Income Tax", estimate.incomeTax)
                    if (estimate.class4?.signum() == 1) MoneyRow("National Insurance (Class 4)", estimate.class4)
                    paymentDate(home.year)?.let { date ->
                        MoneyRow("To pay by $date", estimate.dueJanuary, total = true, note = if (estimate.onAccount?.signum() == 1) "Includes a first payment towards next year's tax" else null)
                    }
                    Note(INFORMATION_ONLY)
                }
            }
        }
        if (home.months.isNotEmpty()) {
            item { Heading("All money in and out, by month") }
            item {
                Block(onClick = { shell.go(Routes.MONTHS) }) {
                    MonthBars(home.months)
                    Note("Includes transfers, tax payments and personal spending.")
                }
            }
        }
        if (home.estimate == null && home.months.isEmpty() && home.companies.isEmpty() && home.employers.isEmpty() && home.queue.isEmpty()) {
            item { Note("Nothing here yet. Add a bank statement on the website and it will show here once it's sorted.") }
        }
    }
}

/** One thing to do next, from what the server counted. */
private fun androidx.compose.foundation.lazy.LazyListScope.nextStep(home: HomeSummary, shell: Shell) {
    val waiting = home.queue.count { it.status != "filed" && it.status != "rejected" }
    val step = when {
        waiting > 0 -> "$waiting returns are waiting in the filing queue" to Routes.QUEUE
        home.employers.any { it.latest?.status == "calculated" } -> "Pay runs are waiting for approval" to Routes.EMPLOYERS
        home.companies.isNotEmpty() -> "See each company's computation" to Routes.COMPANIES
        (home.estimate?.unreviewed ?: 0) > 0 -> home.estimate!!.unreviewed.let { (if (it == 1) "1 transaction needs" else "$it transactions need") + " checking" } to Routes.TO_CHECK
        home.estimate != null -> "All sorted. See your tax estimate" to Routes.ESTIMATE
        else -> return
    }
    item(key = "next") {
        Block(onClick = { shell.go(step.second) }, color = LocalPalette.current.accentTint) {
            Text("Next step", style = MaterialTheme.typography.labelLarge, color = LocalPalette.current.gold)
            Text(step.first, style = MaterialTheme.typography.titleMedium)
        }
    }
}

// Tour

@Composable
private fun TourCard() {
    val shell = LocalShell.current
    val steps = shell.place.demo?.steps.orEmpty()
    val done by shell.place.stepsDone.collectAsStateWithLifecycle()
    val next = steps.indices.firstOrNull { it !in done }
    if (steps.isEmpty()) return
    Block(color = LocalPalette.current.goldTint) {
        if (next == null) {
            Text("You've finished the tour", style = MaterialTheme.typography.titleMedium)
            Text("Look around as long as you like. The data resets every ${resetMinutes()} minutes.")
        } else {
            Text("Tour, step ${next + 1} of ${steps.size}", style = MaterialTheme.typography.labelLarge, color = LocalPalette.current.gold)
            Text(steps[next].text)
            BigButton("Show me") {
                shell.place.markStep(next)
                shell.go(steps[next].route)
            }
        }
        QuietButton("See every step") { shell.go(Routes.TOUR) }
    }
}

@Composable
private fun TourScreen() {
    val shell = LocalShell.current
    val demo = shell.place.demo ?: return
    val done by shell.place.stepsDone.collectAsStateWithLifecycle()
    Page("Tour", demo.title) {
        item { Text(demo.short) }
        item {
            Links(*demo.steps.mapIndexed { index, step ->
                @Composable {
                    LinkRow("${index + 1}. ${step.text}", done = index in done) {
                        shell.place.markStep(index)
                        shell.go(step.route)
                    }
                }
            }.toTypedArray())
        }
        item { Note("People and businesses here are made up. The data resets every ${resetMinutes()} minutes.") }
    }
}

@Composable
private fun resetMinutes(): Int = LocalShell.current.app.demoList.collectAsStateWithLifecycle().value.resetMinutes

@Composable
private fun ReadOnlyScreen() {
    val shell = LocalShell.current
    Page("Read-only") {
        item { Text("This is a demo. Start your own to do this.", style = MaterialTheme.typography.titleMedium) }
        item { Text("Everyone shares this demo, so nobody can change, approve or file anything in it. In your own account you can accept or change each category.") }
        item { StartYourOwn() }
        item { QuietButton("Carry on looking", onClick = shell.back) }
    }
}

@Composable
fun StartYourOwn() {
    val links = LocalUriHandler.current
    BigButton("Start your own on daybook.co.uk") { runCatching { links.openUri(BuildConfig.WEBSITE) } }
}

// Tabs that are lists of links

@Composable
private fun BooksScreen() {
    val go = LocalShell.current.go
    Page("Books") {
        item {
            Links(
                { LinkRow("Transactions", "Every bank line, with its category and why") { go(Routes.TRANSACTIONS) } },
                { LinkRow("To check", "Lines Daybook wasn't sure about") { go(Routes.TO_CHECK) } },
            )
        }
        item {
            Links(
                { LinkRow("Statements") { go(Routes.STATEMENTS) } },
                { LinkRow("Bank accounts") { go(Routes.BANK_ACCOUNTS) } },
            )
        }
        item {
            Links(
                { LinkRow("Money in and out by month") { go(Routes.MONTHS) } },
                { LinkRow("Category report", "Totals for each kind of income and cost") { go(Routes.CATEGORIES) } },
            )
        }
        item { YearPicker() }
    }
}

@Composable
private fun YearPicker() {
    val place = LocalShell.current.place
    val generation by place.generation.collectAsStateWithLifecycle()
    var years by remember { mutableStateOf(emptyList<String>()) }
    var chosen by remember { mutableStateOf("") }
    LaunchedEffect(place, generation) {
        try {
            years = place.books.years()
            chosen = place.books.year()
        } catch (_: ApiError) {
            // The screens themselves say what's wrong; the picker just stays away.
        }
    }
    if (years.isEmpty()) return
    Block {
        Text("Tax year", style = MaterialTheme.typography.titleMedium)
        Note("A tax year runs from 6 April to 5 April.")
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (year in years) {
                FilterChip(selected = year == chosen, onClick = {
                    place.books.choose(year)
                    place.clear()
                }, label = { Text(year, Modifier.padding(vertical = 12.dp)) })
            }
        }
    }
}

@Composable
private fun ReturnsScreen() {
    val go = LocalShell.current.go
    Page("Returns") {
        item { Heading("Income Tax") }
        item {
            Links(
                { LinkRow("Tax estimate", "What you may owe, and how it's made up") { go(Routes.ESTIMATE) } },
                { LinkRow("Quarterly updates", "The dates HMRC expects your figures") { go(Routes.QUARTERS) } },
            )
        }
        item { Heading("Companies and clients") }
        item {
            Links(
                { LinkRow("Corporation Tax", "Companies, periods and computations") { go(Routes.COMPANIES) } },
                { LinkRow("Filing queue", "Clients who have asked the practice to file") { go(Routes.QUEUE) } },
                { LinkRow("VAT clients", "Clients' VAT returns, box by box") { go(Routes.VAT_CLIENTS) } },
            )
        }
        item { Note("This version of the app shows returns. It can't send anything to HMRC.") }
    }
}
