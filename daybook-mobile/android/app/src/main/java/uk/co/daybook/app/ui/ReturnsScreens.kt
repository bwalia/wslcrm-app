package uk.co.daybook.app.ui

import androidx.compose.foundation.lazy.items
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import uk.co.daybook.app.core.humanise
import uk.co.daybook.app.core.paymentDate
import uk.co.daybook.app.core.standardQuarters
import uk.co.daybook.app.core.ukDate
import uk.co.daybook.app.data.Estimate
import uk.co.daybook.app.data.Obligation
import uk.co.daybook.app.data.Routes
import java.math.BigDecimal

private fun BigDecimal?.some() = this != null && signum() != 0

@Composable
fun EstimateScreen() {
    val shell = LocalShell.current
    DataPage("Tax estimate", "estimate", read = { overview() }, isEmpty = { it.estimate == null || it.estimate.transactions == 0 }, empty = "No estimate yet. It appears once a statement has been sorted.") { overview ->
        val e = overview.estimate ?: return@DataPage
        item {
            Note("Tax year ${overview.year}")
            Block {
                Text("Tax and National Insurance", style = MaterialTheme.typography.titleMedium)
                Amount(e.total, MaterialTheme.typography.displaySmall)
                Note("An estimate from ${e.transactions} bank lines. $INFORMATION_ONLY")
            }
        }
        if (e.unreviewed > 0) item {
            Block(onClick = { shell.go(Routes.TO_CHECK) }, color = LocalPalette.current.amberTint) {
                Text("${e.unreviewed} ${if (e.unreviewed == 1) "line needs" else "lines need"} checking", style = MaterialTheme.typography.titleMedium)
                Text("The estimate may change once they're checked.")
            }
        }
        item { Heading("How it's worked out") }
        item { Block { EstimateRows(e) } }
        item { Heading("What to pay") }
        item {
            Block {
                if (e.alreadyPaid.some()) MoneyRow("Tax already paid", e.alreadyPaid, note = "For example, through a job")
                MoneyRow("Left to pay for ${overview.year}", e.balancing)
                if (e.onAccount.some()) MoneyRow("Payment on account", e.onAccount, note = "HMRC asks many people to pay part of next year's tax early")
                MoneyRow("Due by ${paymentDate(overview.year) ?: "31 January"}", e.dueJanuary, total = true)
            }
        }
    }
}

@Composable
private fun EstimateRows(e: Estimate) {
    MoneyRow("Business and property income", e.income)
    MoneyRow("Allowable costs", e.expenses, note = "Costs HMRC lets you take off your income")
    MoneyRow("Profit", e.profit, total = true)
    if (e.totalIncome != e.profit) MoneyRow("Total income, with any job", e.totalIncome)
    MoneyRow("Personal allowance", e.personalAllowance, note = "The part of your income that isn't taxed")
    MoneyRow("Taxable income", e.taxableIncome)
    if (e.financeCosts.some()) MoneyRow("Mortgage interest", e.financeCosts, note = "Not a cost. It gives a 20% tax credit instead")
    if (e.financeCredit.some()) MoneyRow("Tax credit for mortgage interest", e.financeCredit)
    MoneyRow("Income Tax", e.incomeTax)
    if (e.class4.some()) MoneyRow("National Insurance (Class 4)", e.class4, note = "Paid by self-employed people on their profits")
    if (e.class2.some()) MoneyRow("National Insurance (Class 2)", e.class2)
    MoneyRow("Tax and National Insurance", e.total, total = true)
}

@Composable
fun QuartersScreen() {
    val isDemo = LocalShell.current.place.isDemo
    DataPage("Quarterly updates", "quarters", read = { quarters() }) { quarters ->
        item {
            Text("Under Making Tax Digital, sole traders and landlords over HMRC's income limit send their figures four times a year. Each update covers the year so far.")
        }
        if (quarters.fromHmrc.isNotEmpty()) {
            item { Heading(if (isDemo) "Dates from HMRC's test service" else "Dates from HMRC") }
            items(quarters.fromHmrc) { QuarterCard(it) }
        } else {
            item { Heading("Standard dates, ${quarters.year}") }
            item { Note("This workspace isn't connected to HMRC, so these are the usual dates and not a record of anything sent.") }
            items(standardQuarters(quarters.year), { it.to }) { q ->
                Block {
                    Text("${q.from} to ${q.to}", style = MaterialTheme.typography.titleMedium)
                    Text("Due ${q.due}")
                }
            }
        }
    }
}

@Composable
private fun QuarterCard(o: Obligation) = Block {
    Text("${ukDate(o.from)} to ${ukDate(o.to)}", style = MaterialTheme.typography.titleMedium)
    Text("Due ${ukDate(o.due)}")
    Tag(
        when (o.status?.lowercase()) {
            "open" -> "Not sent"
            "fulfilled" -> "HMRC has it"
            else -> humanise(o.status)
        },
    )
}

// Corporation Tax

@Composable
fun CompaniesScreen() {
    val shell = LocalShell.current
    DataPage("Corporation Tax", "companies", read = { companies() }, isEmpty = { it.isEmpty() }, empty = "No companies in this workspace.") { all ->
        items(all, { it.uuid }) { c ->
            Block(onClick = { shell.go("${Routes.COMPANY}/${c.uuid}") }) {
                Text(c.name, style = MaterialTheme.typography.titleMedium)
                c.latest?.let { Text("Year to ${ukDate(it.to)}. ${periodStatus(it.status)}") }
                c.deadlines?.let { Note("Pay by ${ukDate(it.payment)}. File by ${ukDate(it.filing)}.") }
                if (c.dormant) Tag("Dormant")
            }
        }
    }
}

@Composable
fun CompanyScreen(id: String) {
    val shell = LocalShell.current
    DataPage("Company", "company/$id", read = { company(id) }, detail = true) { c ->
        item { Text(c.name, style = MaterialTheme.typography.titleLarge) }
        item { Heading("Accounting periods") }
        if (c.periods.isEmpty()) item { Note("No periods yet.") }
        items(c.periods, { it.uuid }) { p ->
            Block(onClick = { shell.go("${Routes.PERIOD}/${p.uuid}") }) {
                Text("${ukDate(p.from)} to ${ukDate(p.to)}", style = MaterialTheme.typography.titleMedium)
                MoneyRow("To pay", p.payable)
                Tag(periodStatus(p.status))
            }
        }
    }
}

private fun periodStatus(status: String?) = when (status) {
    "computed" -> "Worked out, waiting for approval"
    "approved" -> "Approved, not filed"
    "draft", "open" -> "Being prepared"
    else -> humanise(status)
}

private val isoDate = Regex("""\d{4}-\d{2}-\d{2}""")

@Composable
fun PeriodScreen(id: String) =
    DataPage("Computation", "period/$id", read = { period(id) }, subtitle = "How the Corporation Tax is worked out", detail = true) { p ->
        item {
            Block {
                Text(p.company?.name.orEmpty(), style = MaterialTheme.typography.titleLarge)
                Text("${ukDate(p.from)} to ${ukDate(p.to)}")
                Tag(periodStatus(p.status))
            }
        }
        val c = p.computation
        if (c == null) {
            item { Note("This period hasn't been worked out yet.") }
            return@DataPage
        }
        item {
            Block {
                Text(if (c.nil) "Nothing to pay" else "To pay", style = MaterialTheme.typography.titleMedium)
                Amount(c.payable, MaterialTheme.typography.displaySmall)
                p.deadlines?.let {
                    TextRow("Pay by", ukDate(it.payment))
                    TextRow("File the return by", ukDate(it.filing))
                    TextRow("Accounts to Companies House by", ukDate(it.accounts))
                }
            }
        }
        for ((section, lines) in c.lines.groupBy { it.section }) {
            item {
                Heading(
                    when (section) {
                        "trading" -> "From accounts to trading profit"
                        "profits" -> "Taxable profits"
                        "tax" -> "Tax"
                        else -> "Summary"
                    },
                )
            }
            item {
                Block {
                    lines.forEach { line -> MoneyRow(line.label.replace(isoDate) { ukDate(it.value) }, line.amount, note = line.note?.takeIf { ' ' in it }) }
                    if (section == "tax") MoneyRow("To pay", c.payable, total = true)
                }
            }
        }
        if (c.s455?.signum() == 1) item { Note("Section 455 tax is charged when a director or shareholder still owes the company money nine months after the year ends. HMRC gives it back once the loan is repaid.") }
        items(c.warnings) { Note(it) }
        item { Note(if (p.filing?.live == true) INFORMATION_ONLY else "Daybook prepares this but can't file it with HMRC yet. $INFORMATION_ONLY") }
    }

// Practice

@Composable
fun QueueScreen() {
    val shell = LocalShell.current
    DataPage("Filing queue", "queue", read = { queue() }, isEmpty = { it.isEmpty() }, empty = "No client has asked the practice to file.") { all ->
        items(all, { it.uuid }) { q ->
            Block(onClick = { shell.go("${Routes.QUEUE_ITEM}/${q.uuid}") }) {
                Text(q.customer.name, style = MaterialTheme.typography.titleMedium)
                MoneyRow("Tax for ${q.year}", q.due)
                if (q.unreviewed > 0) Note("${q.unreviewed} ${if (q.unreviewed == 1) "line" else "lines"} still to check")
                Tag(queueStatus(q.status, shell.place.isDemo), warn = q.status == "needs_info")
            }
        }
    }
}

private fun queueStatus(status: String, demo: Boolean) = when (status) {
    "submitted" -> "Sent to the practice"
    "reviewing" -> "Being reviewed"
    "needs_info" -> "Waiting for the client"
    "filed" -> if (demo) "Filed in HMRC's test service" else "Filed"
    "rejected" -> "Sent back"
    else -> humanise(status)
}

@Composable
fun QueueItemScreen(id: String) {
    val demo = LocalShell.current.place.isDemo
    DataPage("Client's return", "queue/$id", read = { queueItem(id) }, detail = true) { q ->
        item {
            Block {
                Text(q.customer.name, style = MaterialTheme.typography.titleLarge)
                TextRow("Tax year", q.year)
                Tag(queueStatus(q.status, demo), warn = q.status == "needs_info")
            }
        }
        q.summary?.let { summary ->
            item { Heading("How the tax is worked out") }
            item { Block { EstimateRows(summary) } }
        }
        if (q.boxes.isNotEmpty()) {
            item { Heading("Figures by HMRC box") }
            item { Block { q.boxes.forEach { MoneyRow(it.item, it.amount, note = it.box?.let { box -> "Box $box" }) } } }
        }
        item { Note(INFORMATION_ONLY) }
    }
}

// VAT

@Composable
fun VatClientsScreen() {
    val shell = LocalShell.current
    DataPage("VAT clients", "vat", read = { vatClients() }, isEmpty = { it.isEmpty() }, empty = "This workspace has no VAT clients.") { all ->
        items(all, { it.uuid }) { c ->
            Block(onClick = { shell.go("${Routes.VAT_RETURNS}/${c.uuid}") }) {
                Text(c.name, style = MaterialTheme.typography.titleMedium)
                Note("${humanise(c.scheme)} VAT scheme${if (c.stagger?.startsWith("quarterly") == true) ", every quarter" else ""}")
            }
        }
    }
}

@Composable
fun VatReturnsScreen(client: String) {
    val shell = LocalShell.current
    val demo = shell.place.isDemo
    DataPage("VAT returns", "vat/$client", read = { vatReturns(client) }, detail = true, isEmpty = { it.isEmpty() }, empty = "No VAT returns yet.") { all ->
        items(all, { it.uuid }) { v ->
            Block(onClick = { shell.go("${Routes.VAT_RETURN}/$client/${v.uuid}") }) {
                Text("${ukDate(v.from)} to ${ukDate(v.to)}", style = MaterialTheme.typography.titleMedium)
                MoneyRow(if (v.direction == "reclaim" || v.direction == "refund") "VAT to get back" else "VAT to pay", v.box5)
                Note("Due ${ukDate(v.due)}")
                Tag(vatStatus(v.status, demo))
            }
        }
    }
}

private fun vatStatus(status: String, demo: Boolean) = when (status) {
    "draft" -> "Not sent"
    "submitted" -> if (demo) "Filed in HMRC's test service" else "Filed"
    else -> humanise(status)
}

@Composable
fun VatReturnScreen(client: String, id: String) {
    val demo = LocalShell.current.place.isDemo
    DataPage("VAT return", "vat/$client/$id", read = { vatReturn(client, id) }, detail = true) { v ->
        item {
            Block {
                Text("${ukDate(v.from)} to ${ukDate(v.to)}", style = MaterialTheme.typography.titleLarge)
                TextRow("Due", ukDate(v.due))
                Tag(vatStatus(v.status, demo))
            }
        }
        item {
            Block {
                MoneyRow("1. VAT on sales", v.box1)
                MoneyRow("2. VAT on EU goods into Northern Ireland", v.box2)
                MoneyRow("3. Total VAT due", v.box3)
                MoneyRow("4. VAT reclaimed on purchases", v.box4)
                MoneyRow("5. " + if (v.direction == "reclaim" || v.direction == "refund") "VAT to get back" else "VAT to pay", v.box5, total = true)
            }
        }
        item {
            Block {
                MoneyRow("6. Sales, excluding VAT", v.box6)
                MoneyRow("7. Purchases, excluding VAT", v.box7)
                MoneyRow("8. Goods to the EU from Northern Ireland", v.box8)
                MoneyRow("9. Goods from the EU to Northern Ireland", v.box9)
            }
        }
        item { Note("From ${v.lines} bank lines. ${if (v.uncoded == 0) "None are missing a VAT code." else "${v.uncoded} still need a VAT code."}") }
    }
}
