package uk.co.daybook.app.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LocalTextStyle
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import uk.co.daybook.app.core.ApiError
import uk.co.daybook.app.core.pounds
import uk.co.daybook.app.core.spoken
import uk.co.daybook.app.data.Books
import uk.co.daybook.app.data.Loaded
import uk.co.daybook.app.data.MonthTotals
import uk.co.daybook.app.core.ukMonth
import java.math.BigDecimal

private val sides = 16.dp

/**
 * Every data screen: title, pull to refresh, and the loading, empty, offline and error states.
 * [detail] marks a screen about one record, which a demo's half-hourly reset can take away.
 */
@Composable
fun <T : Any> DataPage(
    title: String,
    key: String,
    read: suspend Books.() -> T,
    subtitle: String? = null,
    detail: Boolean = false,
    isEmpty: (T) -> Boolean = { false },
    empty: String = "Nothing here yet.",
    top: LazyListScope.() -> Unit = {},
    content: LazyListScope.(T) -> Unit,
) {
    val shell = LocalShell.current
    val place = shell.place
    val flow = remember(place, key) { place.watch<T>(key) }
    val state by flow.collectAsStateWithLifecycle()
    val generation by place.generation.collectAsStateWithLifecycle()
    LaunchedEffect(place, key, generation) { place.load<T>(key) { read() } }

    // The demo was reset while this record was open: go back and read the list again, quietly.
    // Nobody gets here without the list showing the record, so "not allowed" means it has gone too.
    val vanished = detail && place.isDemo && (state.error is ApiError.Gone || state.error is ApiError.NotAllowed)
    LaunchedEffect(vanished) {
        if (vanished) {
            shell.back()
            place.clear()
        }
    }

    Page(title, subtitle, refreshing = state.loading, onRefresh = { place.load<T>(key, again = true) { read() } }) {
        top()
        states(state, place.isDemo, isEmpty, empty, onRetry = { place.load<T>(key, again = true) { read() } }, content = content)
    }
}

private fun <T : Any> LazyListScope.states(
    state: Loaded<T>,
    isDemo: Boolean,
    isEmpty: (T) -> Boolean,
    empty: String,
    onRetry: () -> Unit,
    content: LazyListScope.(T) -> Unit,
) {
    val value = state.value
    if (state.error != null) item(key = "problem") { Problem(state.error, isDemo, hasOldData = value != null, onRetry) }
    when {
        value == null && state.loading -> item(key = "loading") { Loading() }
        value != null && isEmpty(value) -> item(key = "empty") { Note(empty) }
        value != null -> content(value)
    }
}

/** Title, back button and a refresh button, for people who can't pull to refresh. */
@Composable
fun Page(
    title: String,
    subtitle: String? = null,
    refreshing: Boolean = false,
    onRefresh: (() -> Unit)? = null,
    content: LazyListScope.() -> Unit,
) {
    val shell = LocalShell.current
    Column(Modifier.fillMaxSize()) {
        Row(Modifier.fillMaxWidth().padding(start = if (shell.canGoBack) 4.dp else sides, end = 4.dp, top = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            if (shell.canGoBack) IconButton(onClick = shell.back) { Icon(Icons.Back, "Back") }
            Column(Modifier.weight(1f).padding(vertical = 4.dp)) {
                Text(title, style = MaterialTheme.typography.headlineSmall, modifier = Modifier.semantics { heading() })
                if (subtitle != null) Text(subtitle, style = MaterialTheme.typography.bodyMedium, color = LocalPalette.current.ink2)
            }
            if (onRefresh != null) IconButton(onClick = onRefresh) { Icon(Icons.Refresh, "Refresh") }
        }
        val list = @Composable {
            LazyColumn(
                Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = sides, end = sides, top = 8.dp, bottom = 32.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                content = content,
            )
        }
        if (onRefresh == null) list() else PullToRefreshBox(refreshing, onRefresh, Modifier.fillMaxSize()) { list() }
    }
}

@Composable
private fun Loading() {
    Box(Modifier.fillMaxWidth().padding(48.dp).semantics { contentDescription = "Loading" }, Alignment.Center) { CircularProgressIndicator() }
}

@Composable
private fun Problem(error: ApiError, isDemo: Boolean, hasOldData: Boolean, onRetry: () -> Unit) {
    val p = LocalPalette.current
    val partOfDemo = !(isDemo && error is ApiError.NotAllowed)
    val text = when {
        !partOfDemo -> "This isn't part of this demo. Try another demo to see it."
        hasOldData && error is ApiError.Offline -> "You're offline. This is what was here when you last looked."
        else -> error.message.orEmpty()
    }
    Surface(color = p.amberTint, contentColor = p.ink, shape = MaterialTheme.shapes.small, modifier = Modifier.fillMaxWidth().semantics { liveRegion = LiveRegionMode.Polite }) {
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(text)
            if (partOfDemo) OutlinedButton(onClick = onRetry) { Text("Try again") }
        }
    }
}

@Composable
fun Note(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier.fillMaxWidth(), color = LocalPalette.current.ink2, style = MaterialTheme.typography.bodyMedium)

@Composable
fun Heading(text: String) =
    Text(text, Modifier.padding(top = 12.dp).semantics { heading() }, style = MaterialTheme.typography.titleLarge)

/** A paper card. Tappable when [onClick] is given. */
@Composable
fun Block(onClick: (() -> Unit)? = null, color: Color = LocalPalette.current.surface, content: @Composable ColumnScope.() -> Unit) {
    val border = BorderStroke(1.dp, LocalPalette.current.line)
    val inside = @Composable { Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(6.dp), content = content) }
    val whole = Modifier.fillMaxWidth().heightIn(min = 48.dp)
    if (onClick == null) Surface(whole, MaterialTheme.shapes.small, color, LocalPalette.current.ink, border = border) { inside() }
    else Surface(onClick, whole, shape = MaterialTheme.shapes.small, color = color, contentColor = LocalPalette.current.ink, border = border) { inside() }
}

@Composable
fun Amount(value: BigDecimal?, style: TextStyle = LocalTextStyle.current, suffix: String = "") {
    if (value == null) return Text("Not known yet", style = style)
    Text(value.pounds() + suffix, Modifier.semantics { contentDescription = value.spoken() + suffix }, style = style.copy(fontFeatureSettings = "tnum"))
}

/** A label with an amount. The amount drops below the label when large text needs the room. */
@Composable
fun MoneyRow(label: String, value: BigDecimal?, total: Boolean = false, note: String? = null) {
    val style = if (total) MaterialTheme.typography.titleMedium else MaterialTheme.typography.bodyLarge
    Column(Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}) {
        if (total) HorizontalDivider(Modifier.padding(bottom = 8.dp), color = LocalPalette.current.gold)
        FlowRow(Modifier.fillMaxWidth().padding(vertical = 4.dp), Arrangement.SpaceBetween) {
            Text(label, Modifier.padding(end = 16.dp).widthIn(max = 190.dp), style = style)
            Amount(value, style)
        }
        if (note != null) Text(note, style = MaterialTheme.typography.bodySmall, color = LocalPalette.current.ink2)
    }
}

@Composable
fun TextRow(label: String, value: String) {
    FlowRow(Modifier.fillMaxWidth().padding(vertical = 4.dp).semantics(mergeDescendants = true) {}, Arrangement.SpaceBetween) {
        Text(label, Modifier.padding(end = 16.dp), color = LocalPalette.current.ink2)
        Text(value)
    }
}

/** A row that opens another screen. */
@Composable
fun LinkRow(title: String, detail: String? = null, done: Boolean = false, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 56.dp).clickable(onClick = onClick).padding(vertical = 8.dp).semantics(mergeDescendants = true) {},
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge)
            if (detail != null) Text(detail, style = MaterialTheme.typography.bodySmall, color = LocalPalette.current.ink2)
        }
        Spacer(Modifier.width(8.dp))
        Icon(if (done) Icons.Done else Icons.Next, if (done) "Done" else null, tint = LocalPalette.current.gold)
    }
}

@Composable
fun Links(vararg rows: @Composable () -> Unit) = Block {
    rows.forEachIndexed { index, row ->
        if (index > 0) HorizontalDivider(color = LocalPalette.current.line)
        row()
    }
}

/** A status in words, on a tint. The words carry the meaning, not the colour. */
@Composable
fun Tag(text: String, warn: Boolean = false) {
    val p = LocalPalette.current
    Surface(color = if (warn) p.amberTint else p.accentTint, contentColor = if (warn) p.amber else p.ink, shape = MaterialTheme.shapes.small) {
        Text(text, Modifier.padding(horizontal = 8.dp, vertical = 3.dp), style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
    }
}

@Composable
fun BigButton(text: String, enabled: Boolean = true, busy: Boolean = false, onClick: () -> Unit) {
    Button(onClick, Modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = enabled && !busy, shape = MaterialTheme.shapes.small) {
        Text(if (busy) "One moment" else text, textAlign = TextAlign.Center)
    }
}

@Composable
fun QuietButton(text: String, enabled: Boolean = true, onClick: () -> Unit) {
    OutlinedButton(onClick, Modifier.fillMaxWidth().heightIn(min = 52.dp), enabled = enabled, shape = MaterialTheme.shapes.small) {
        Text(text, textAlign = TextAlign.Center)
    }
}

/** Money in and out by month. The table on the Months screen holds the same figures as text. */
@Composable
fun MonthBars(months: List<MonthTotals>, height: Dp = 120.dp) {
    val p = LocalPalette.current
    val most = months.maxOfOrNull { maxOf(it.income, it.expenses) }?.takeIf { it.signum() > 0 } ?: return
    val best = months.maxBy { it.income }
    val worst = months.maxBy { it.expenses }
    val words = "Chart of money in and out from ${ukMonth(months.first().month)} to ${ukMonth(months.last().month)}. " +
        "Most in: ${best.income.spoken()} in ${ukMonth(best.month)}. Most out: ${worst.expenses.spoken()} in ${ukMonth(worst.month)}."
    Column(Modifier.fillMaxWidth().clearAndSetSemantics { contentDescription = words }, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.fillMaxWidth().height(height), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.Bottom) {
            for (month in months) {
                Row(Modifier.weight(1f).fillMaxHeight(), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.Bottom) {
                    Bar(month.income, most, p.chartIn, Modifier.weight(1f))
                    Bar(month.expenses, most, p.chartOut, Modifier.weight(1f))
                }
            }
        }
        HorizontalDivider(color = p.line)
        FlowRow(Modifier.fillMaxWidth(), Arrangement.SpaceBetween) {
            Text(ukMonth(months.first().month), style = MaterialTheme.typography.bodySmall)
            Text(ukMonth(months.last().month), style = MaterialTheme.typography.bodySmall)
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(16.dp)) {
            Key(p.chartIn, "Money in")
            Key(p.chartOut, "Money out")
        }
    }
}

@Composable
private fun Bar(value: BigDecimal, most: BigDecimal, color: Color, modifier: Modifier) {
    // Only the height of a drawn bar: no figure on screen comes from this.
    val share = (value.toFloat() / most.toFloat()).coerceIn(0f, 1f)
    Box(modifier.fillMaxHeight(share).background(color, RoundedCornerShape(topStart = 3.dp, topEnd = 3.dp)))
}

@Composable
private fun Key(color: Color, text: String) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(12.dp).background(color, RoundedCornerShape(2.dp)))
        Spacer(Modifier.width(6.dp))
        Text(text, style = MaterialTheme.typography.bodySmall)
    }
}
