package uk.co.daybook.app.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import uk.co.daybook.app.AppViewModel
import uk.co.daybook.app.BuildConfig
import uk.co.daybook.app.core.humanise
import uk.co.daybook.app.core.ukDate
import uk.co.daybook.app.data.DemoList
import uk.co.daybook.app.data.Routes
import java.math.BigDecimal

@Composable
fun MoreScreen() {
    val shell = LocalShell.current
    val app = shell.app
    val place = shell.place
    val session by place.session.current.collectAsStateWithLifecycle()
    val links = LocalUriHandler.current
    var asking by remember { mutableStateOf(false) }
    val canLock = canUnlock(LocalContext.current)

    Page("More") {
        item { Heading("Payroll") }
        item {
            Links(
                { LinkRow("Employers and pay runs") { shell.go(Routes.EMPLOYERS) } },
                { LinkRow("My payslips") { shell.go(Routes.PAYSLIPS) } },
            )
        }
        if (place.isDemo) {
            item { Heading("This demo") }
            item {
                Links(
                    { LinkRow("Tour", place.demo?.title) { shell.go(Routes.TOUR) } },
                    { LinkRow("Open another demo") { shell.go(Routes.DEMOS) } },
                    { LinkRow("Leave this demo", onClick = app::closeDemo) },
                )
            }
        } else {
            val signedIn = session
            if (signedIn != null) {
                item { Heading("Account") }
                item {
                    Block {
                        Text(signedIn.user.name, style = MaterialTheme.typography.titleMedium)
                        Note(signedIn.user.email)
                        TextRow("Workspace", signedIn.workspace?.name.orEmpty())
                    }
                }
                val others = signedIn.workspaces.filter { it.uuid != signedIn.workspace?.uuid }
                if (others.isNotEmpty()) {
                    item { Heading("Change workspace") }
                    item { Links(*others.map { w -> @Composable { LinkRow(w.name) { place.session.choose(w) } } }.toTypedArray()) }
                }
            }
            item { Heading("Security") }
            item {
                Block {
                    Text(
                        if (canLock) "Daybook locks after 5 minutes away. Unlock it with your fingerprint, face or screen lock."
                        else "Daybook can't lock itself because this phone has no screen lock. Set one in your phone's settings to protect your figures.",
                    )
                }
            }
            item { Links({ LinkRow("Explore a demo", "You stay signed in to your own account") { shell.go(Routes.DEMOS) } }) }
            item { QuietButton("Sign out") { asking = true } }
        }
        item { Heading("About") }
        item {
            Links(
                { LinkRow("Privacy") { runCatching { links.openUri(BuildConfig.WEBSITE + "/privacy") } } },
                { LinkRow("Terms") { runCatching { links.openUri(BuildConfig.WEBSITE + "/terms") } } },
            )
        }
        item { Note("${BuildConfig.APP_NAME} ${BuildConfig.VERSION_NAME}. $INFORMATION_ONLY") }
    }
    if (asking) {
        AlertDialog(
            onDismissRequest = { asking = false },
            title = { Text("Sign out?") },
            text = { Text("Your figures are taken off this phone. They stay safe in Daybook.") },
            confirmButton = { TextButton(onClick = { asking = false; app.signOut() }) { Text("Sign out") } },
            dismissButton = { TextButton(onClick = { asking = false }) { Text("Stay signed in") } },
        )
    }
}

@Composable
fun DemosInside() {
    val shell = LocalShell.current
    val list by shell.app.demoList.collectAsStateWithLifecycle()
    Page("Explore a demo", if (shell.place.isDemo) null else "You stay signed in to your own account") { demoCards(shell.app, list) }
}

/** The list of demos, inside a workspace or before signing in. */
fun LazyListScope.demoCards(app: AppViewModel, list: DemoList) {
    item(key = "message") {
        LaunchedEffect(Unit) { app.refreshDemos() }
        val message by app.message.collectAsStateWithLifecycle()
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Note("Made-up people and businesses. One tap opens a demo. There's nothing to type and nothing to break.")
            message?.let { Block(color = LocalPalette.current.amberTint) { Text(it) } }
        }
    }
    items(list.demos, { it.slug }) { demo ->
        val opening by app.opening.collectAsStateWithLifecycle()
        Block(onClick = { app.open(demo) }) {
            Text(demo.title, style = MaterialTheme.typography.titleMedium)
            Text(demo.short)
            if (opening == demo.slug) Tag("Opening")
        }
    }
}

// Payroll

fun runStatus(status: String) = when (status) {
    "draft" -> "Being prepared"
    "calculated" -> "Waiting for approval"
    "approved" -> "Approved"
    "paid" -> "Paid"
    "closed" -> "Paid and closed"
    else -> humanise(status)
}

@Composable
fun EmployersScreen() {
    val shell = LocalShell.current
    DataPage("Employers", "employers", read = { employers() }, isEmpty = { it.isEmpty() }, empty = "This workspace doesn't run payroll for anyone.") { all ->
        items(all, { it.uuid }) { e ->
            Block(onClick = { shell.go("${Routes.EMPLOYER}/${e.uuid}") }) {
                Text(e.name, style = MaterialTheme.typography.titleMedium)
                Text(if (e.people == 1) "1 person" else "${e.people} people")
                e.latest?.let { Note("Latest pay run: ${ukDate(it.payDate)}, ${runStatus(it.status).lowercase()}") }
            }
        }
    }
}

@Composable
fun EmployerScreen(id: String) {
    val shell = LocalShell.current
    DataPage("Pay runs", "runs/$id", read = { runs(id) }, detail = true, isEmpty = { it.isEmpty() }, empty = "No pay runs yet.") { all ->
        all.firstOrNull()?.employer?.let { item { Text(it.name, style = MaterialTheme.typography.titleLarge) } }
        items(all, { it.uuid }) { r ->
            Block(onClick = { shell.go("${Routes.RUN}/${r.uuid}") }) {
                Text((if (r.status == "paid" || r.status == "closed") "Paid on " else "Pay date ") + ukDate(r.payDate), style = MaterialTheme.typography.titleMedium)
                MoneyRow("Take-home pay", r.totals?.net)
                Tag(runStatus(r.status), warn = r.status == "calculated")
            }
        }
    }
}

private fun BigDecimal?.some() = this != null && signum() != 0

@Composable
fun RunScreen(id: String) {
    val shell = LocalShell.current
    DataPage("Pay run", "run/$id", read = { run(id) }, detail = true) { r ->
        item {
            Block {
                Text(r.employer?.name.orEmpty(), style = MaterialTheme.typography.titleLarge)
                TextRow("Pay date", ukDate(r.payDate))
                r.number?.let { TextRow("Pay period", "$it (${r.year.orEmpty()})") }
                Tag(runStatus(r.status), warn = r.status == "calculated")
            }
        }
        r.totals?.let { t ->
            item {
                Block {
                    MoneyRow("Pay before deductions", t.gross)
                    MoneyRow("Income Tax", t.tax)
                    MoneyRow("National Insurance, staff", t.niEmployee)
                    MoneyRow("National Insurance, employer", t.niEmployer)
                    MoneyRow("Take-home pay", t.net, total = true)
                    MoneyRow("Owed to HMRC", t.hmrc)
                    MoneyRow("Total cost to the employer", t.cost)
                }
            }
        }
        item { Heading("People") }
        if (r.lines.isEmpty()) item { Note("Nobody is on this pay run.") }
        items(r.lines, { it.uuid }) { line ->
            Block(onClick = { shell.go("${Routes.RUN_LINE}/$id/${line.uuid}") }) { MoneyRow(line.employee.name, line.net, note = "Take-home pay") }
        }
        item { Note("Pay details aren't sent to HMRC from Daybook yet.") }
    }
}

@Composable
fun RunLineScreen(run: String, line: String) =
    DataPage("Pay line", "run/$run", read = { run(run) }, detail = true) { r ->
        val l = r.lines.firstOrNull { it.uuid == line }
        if (l == null) {
            item { Note("This person isn't on the pay run any more.") }
            return@DataPage
        }
        item {
            Block {
                Text(l.employee.name, style = MaterialTheme.typography.titleLarge)
                TextRow("Pay date", ukDate(r.payDate))
                l.employee.taxCode?.let { TextRow("Tax code", it) }
            }
        }
        item {
            Block {
                MoneyRow("Pay before deductions", l.gross)
                MoneyRow("Income Tax", l.tax)
                MoneyRow("National Insurance", l.niEmployee)
                if (l.pension.some()) MoneyRow("Pension", l.pension)
                if (l.studentLoan.some()) MoneyRow("Student loan", l.studentLoan)
                MoneyRow("Take-home pay", l.net, total = true)
            }
        }
        item {
            Block {
                MoneyRow("Employer's National Insurance", l.niEmployer)
                if (l.pensionEmployer.some()) MoneyRow("Employer's pension", l.pensionEmployer)
                MoneyRow("Total cost to the employer", l.cost)
            }
        }
        working(l.result?.explanation.orEmpty())
        item { Note(INFORMATION_ONLY) }
    }

private fun LazyListScope.working(lines: List<String>) {
    if (lines.isEmpty()) return
    item { Heading("How it was worked out") }
    item { Block { lines.forEach { Text(it.replace(" -> ", ", ")) } } }
}

@Composable
fun PayslipsScreen() {
    val shell = LocalShell.current
    DataPage("My payslips", "payslips", read = { payslips() }, isEmpty = { it.isEmpty() }, empty = "No payslips. They appear here when your employer pays you through Daybook.") { all ->
        items(all, { it.uuid }) { p ->
            Block(onClick = { shell.go("${Routes.PAYSLIP}/${p.uuid}") }) {
                Text(ukDate(p.payDate), style = MaterialTheme.typography.titleMedium)
                MoneyRow("Take-home pay", p.net)
                Note(p.employer)
            }
        }
    }
}

@Composable
fun PayslipScreen(id: String) =
    DataPage("Payslip", "payslip/$id", read = { payslip(id) }, detail = true) { p ->
        item {
            Block {
                Text(p.employer, style = MaterialTheme.typography.titleLarge)
                TextRow("Paid to", p.employee.name)
                TextRow("Pay date", ukDate(p.period.payDate))
                p.employee.taxCode?.let { TextRow("Tax code", it) }
            }
        }
        item { Heading("Pay") }
        item {
            Block {
                p.payments.forEach { MoneyRow(it.label, it.amount) }
                MoneyRow("Pay before deductions", p.gross, total = true)
            }
        }
        item { Heading("Deductions") }
        item {
            Block {
                p.deductions.forEach { MoneyRow(it.label, it.amount) }
                MoneyRow("Total deductions", p.deducted, total = true)
            }
        }
        item { Block { MoneyRow("Take-home pay", p.net) } }
        working(p.explanation)
    }
