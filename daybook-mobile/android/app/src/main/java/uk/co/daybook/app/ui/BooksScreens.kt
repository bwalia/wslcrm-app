package uk.co.daybook.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import uk.co.daybook.app.core.humanise
import uk.co.daybook.app.core.percent
import uk.co.daybook.app.core.ukDate
import uk.co.daybook.app.core.ukMonth
import uk.co.daybook.app.data.CategoryTotal
import uk.co.daybook.app.data.Place
import uk.co.daybook.app.data.Routes
import uk.co.daybook.app.data.Transaction
import uk.co.daybook.app.data.TransactionList

@Composable
fun TransactionsScreen(toCheck: Boolean) {
    val shell = LocalShell.current
    val key = if (toCheck) "to-check" else "transactions"
    DataPage(
        title = if (toCheck) "To check" else "Transactions",
        key = key,
        read = { transactions(toCheck) },
        isEmpty = { it.items.isEmpty() },
        empty = if (toCheck) "Nothing to check. Every line has a category." else "No transactions in this tax year.",
    ) { list ->
        item {
            Note(if (toCheck) "Least certain first. ${list.year}" else "${list.total} lines in ${list.year}, newest first. Showing ${list.items.size}.")
        }
        lines(list.items, shell)
        list.nextPage?.let { page ->
            item(key = "more$page") {
                // Reaching the end of the list reads the next part.
                LaunchedEffect(page) { shell.place.loadMore(key, toCheck, page) }
                QuietButton("Show more") { shell.place.loadMore(key, toCheck, page) }
            }
        }
    }
}

private fun Place.loadMore(key: String, toCheck: Boolean, page: Int) = load<TransactionList>(key, again = true) { old ->
    val more = transactions(toCheck, page)
    val had = old?.items.orEmpty()
    val ids = had.mapTo(HashSet()) { it.id }
    more.copy(items = had + more.items.filter { it.id !in ids })
}

fun LazyListScope.lines(lines: List<Transaction>, shell: Shell) =
    itemsIndexed(lines, { index, line -> "$index${line.id}" }) { _, line ->
        TransactionCard(line, shell.place.books.categoryName(line.category)) { shell.go("${Routes.TRANSACTION}/${line.id}") }
    }

@Composable
fun TransactionCard(line: Transaction, category: String, withReason: Boolean = false, onClick: () -> Unit) = Block(onClick) {
    FlowRow(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}, Arrangement.SpaceBetween) {
        Text(line.description, Modifier.padding(end = 12.dp), fontWeight = FontWeight.SemiBold)
        Amount(line.amount, suffix = if (line.moneyIn) " in" else " out")
    }
    Text(ukDate(line.date), style = MaterialTheme.typography.bodySmall, color = LocalPalette.current.ink2)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Tag(category)
        if (line.needsCheck) Tag("To check", warn = true)
        line.confidence?.let { Tag("${it.percent()} sure", warn = line.needsCheck) }
    }
    if (withReason) line.reason?.let { Text(it) }
}

@Composable
fun TransactionScreen(id: String) {
    val shell = LocalShell.current
    DataPage("Transaction", "transaction/$id", read = { transaction(id) }, detail = true) { line ->
        item {
            Block {
                Text(line.description, style = MaterialTheme.typography.titleLarge)
                Amount(line.amount, MaterialTheme.typography.displaySmall, if (line.moneyIn) " in" else " out")
                Text(ukDate(line.date))
            }
        }
        item {
            Block {
                TextRow("Category", shell.place.books.categoryName(line.category))
                line.confidence?.let { TextRow("How sure", it.percent()) }
                TextRow("How it was sorted", line.sorter)
                if (line.needsCheck) Tag("Needs a person to check", warn = true)
            }
        }
        line.reason?.let { reason ->
            item {
                Block(color = LocalPalette.current.goldTint) {
                    Text("Why", style = MaterialTheme.typography.titleMedium)
                    Text(reason)
                }
            }
        }
        item {
            Block {
                line.hmrcLabel?.let { TextRow("Goes in HMRC's box for", it) }
                line.deductible?.let { if (!line.moneyIn) TextRow("Counts as a business cost", if (it) "Yes" else "No") }
                line.bank?.let { TextRow("Bank", it) }
                line.account?.let { TextRow("Account", it) }
                line.statement?.let { TextRow("Statement", it) }
            }
        }
        item {
            if (shell.place.isDemo) QuietButton("Change category") { shell.go(Routes.READ_ONLY) }
            else Note("To change this line, use Daybook on the website. Changing it here is coming.")
        }
    }
}

@Composable
fun StatementsScreen() {
    val shell = LocalShell.current
    DataPage("Statements", "statements", read = { statements() }, isEmpty = { it.isEmpty() }, empty = "No statements yet. Add one on the website.") { all ->
        items(all, { it.id }) { s ->
            Block(onClick = { shell.go("${Routes.STATEMENT}/${s.id}") }) {
                Text("${s.bank ?: "Bank"}, ${ukDate(s.from)} to ${ukDate(s.to)}", style = MaterialTheme.typography.titleMedium)
                s.account?.let { Note(it) }
                Text("${s.lines} lines. ${statementStatus(s.status)}")
            }
        }
    }
}

private fun statementStatus(status: String?) = when (status) {
    "COMPLETED" -> "Read and sorted"
    "FAILED" -> "Couldn't be read"
    "PROCESSING", "PENDING", "UPLOADED" -> "Being read"
    else -> humanise(status)
}

@Composable
fun StatementScreen(id: String) {
    val shell = LocalShell.current
    DataPage("Statement", "statement/$id", read = { statement(id) }, detail = true) { (s, all) ->
        item {
            Block {
                Text(s.fileName, style = MaterialTheme.typography.titleMedium)
                TextRow("From", ukDate(s.from))
                TextRow("To", ukDate(s.to))
                s.opening?.let { MoneyRow("Balance at the start", it) }
                s.closing?.let { MoneyRow("Balance at the end", it) }
            }
        }
        item { Heading("${s.lines} lines") }
        if (all.isEmpty()) item { Note("No lines were found in this statement.") }
        lines(all, shell)
        if (all.size < s.lines) item { Note("Showing the first ${all.size}. The rest are under Transactions.") }
    }
}

@Composable
fun BankAccountsScreen() =
    DataPage("Bank accounts", "accounts", read = { bankAccounts() }, isEmpty = { it.isEmpty() }, empty = "No bank accounts yet. One is added with your first statement.") { all ->
        items(all, { it.id }) { a ->
            Block {
                Text(a.bank, style = MaterialTheme.typography.titleMedium)
                Text(a.name)
                a.ending?.let { Text("Account ending $it") }
                Note("${humanise(a.type)} account. ${a.statements} ${if (a.statements == 1) "statement" else "statements"}.")
                if (a.primary) Tag("Main account")
            }
        }
    }

@Composable
fun MonthsScreen() =
    DataPage("Money by month", "months", read = { months() }, isEmpty = { it.months.isEmpty() }, empty = "No money in or out in this tax year.") { report ->
        item { Note("${report.year}. All money in and out of the bank, including transfers, tax payments and personal spending. It isn't your profit.") }
        item { Block { MonthBars(report.months, 160.dp) } }
        items(report.months, { it.month }) { m ->
            Block {
                Text(ukMonth(m.month), style = MaterialTheme.typography.titleMedium)
                MoneyRow("Money in", m.income)
                MoneyRow("Money out", m.expenses)
            }
        }
    }

@Composable
fun CategoriesScreen() {
    val books = LocalShell.current.place.books
    DataPage("Category report", "categories", read = { categories() }, isEmpty = { it.income.isEmpty() && it.expenses.isEmpty() }, empty = "Nothing sorted in this tax year yet.") { report ->
        fun group(title: String, rows: List<CategoryTotal>) {
            if (rows.isEmpty()) return
            item { Heading(title) }
            item {
                Block { rows.forEach { MoneyRow(books.categoryName(it.category), it.total, note = if (it.lines == 1) "1 line" else "${it.lines} lines") } }
            }
        }
        item { Note(report.year) }
        group("Money in", report.income)
        item { MoneyRow("All money in", report.totalIncome, total = true) }
        val (personal, business) = report.expenses.partition { books.isPersonal(it.category) }
        group("Costs", business)
        group("Kept out of the business", personal)
        item { MoneyRow("All money out", report.totalExpenses, total = true, note = "Includes the lines kept out of the business. It isn't your business costs.") }
    }
}

// AI

@Composable
fun AiScreen() {
    val shell = LocalShell.current
    DataPage("What the AI did", "ai", read = { aiWork() }, subtitle = "Nothing is filed until a person signs it") { work ->
        item {
            Block(color = LocalPalette.current.accentTint) {
                if (shell.place.isDemo) {
                    Text("Chat needs your own account", style = MaterialTheme.typography.titleMedium)
                    Text("Everyone shares this demo, so there's no chat here. In your own account you can ask the AI about your figures.")
                    StartYourOwn()
                } else {
                    Text("Chat is coming to the app", style = MaterialTheme.typography.titleMedium)
                    Text("For now, you can ask the AI questions on the website.")
                }
            }
        }
        work.mode?.takeIf { it.label.isNotBlank() }?.let { mode ->
            item {
                Block {
                    TextRow("Mode", mode.label)
                    if (mode.summary.isNotBlank()) Note(mode.summary)
                }
            }
        }
        item { Heading("Lines it flagged") }
        if (work.flagged.isEmpty()) item { Note("None in ${work.year}.") }
        items(work.flagged, { "f" + it.id }) { line ->
            TransactionCard(line, shell.place.books.categoryName(line.category), withReason = true) { shell.go("${Routes.TRANSACTION}/${line.id}") }
        }
        item { Heading("Lines already sorted") }
        if (work.sorted.isEmpty()) item { Note("None in ${work.year}.") }
        else item { Note("The latest ${work.sorted.size}. Known shops and customers are sorted by fixed rules, the rest by the AI. Tap a line to see which.") }
        items(work.sorted, { "s" + it.id }) { line ->
            TransactionCard(line, shell.place.books.categoryName(line.category), withReason = true) { shell.go("${Routes.TRANSACTION}/${line.id}") }
        }
    }
}
