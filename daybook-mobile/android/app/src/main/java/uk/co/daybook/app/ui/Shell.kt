package uk.co.daybook.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawing
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.windowInsetsPadding
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import uk.co.daybook.app.AppViewModel
import uk.co.daybook.app.data.Place
import uk.co.daybook.app.data.Routes

const val DEMO_NOTICE = "Demo: nothing here reaches HMRC's live records"
private const val TEST_NOTICE = "Test: nothing here reaches HMRC's live records"

/** What every screen inside a workspace can reach. */
class Shell(val app: AppViewModel, val place: Place, val canGoBack: Boolean, val go: (String) -> Unit, val back: () -> Unit)

val LocalShell = staticCompositionLocalOf<Shell> { error("Not inside a workspace") }

/** One screen: its name in [Routes] and how many ids follow it. */
class Screen(val route: String, private val ids: Int = 0, val content: @Composable (List<String>) -> Unit) {
    val names = List(ids) { "id$it" }
    val pattern = (listOf(route) + names.map { "{$it}" }).joinToString("/")
}

private class Tab(val route: String, val label: String, val icon: ImageVector)

private val tabs = listOf(
    Tab(Routes.HOME, "Home", Icons.Home),
    Tab(Routes.BOOKS, "Books", Icons.Books),
    Tab(Routes.AI, "AI", Icons.Ai),
    Tab(Routes.RETURNS, "Returns", Icons.Returns),
    Tab(Routes.MORE, "More", Icons.More),
)

@Composable
fun WorkspaceShell(app: AppViewModel, place: Place) {
    val nav = rememberNavController()
    val entry by nav.currentBackStackEntryAsState()
    val route = entry?.destination?.route
    var lit by rememberSaveable { mutableStateOf(Routes.HOME) }
    LaunchedEffect(route) { tabs.firstOrNull { it.route == route }?.let { lit = it.route } }

    // Said only when the server confirms it, so an app talking to a live server can't claim to be a test.
    val testService by remember(place) { place.watch<Boolean>("hmrcIsTest") }.collectAsState()
    val generation by place.generation.collectAsState()
    LaunchedEffect(place, generation) { place.load<Boolean>("hmrcIsTest") { hmrcIsTest() } }

    Column(Modifier.fillMaxSize().background(LocalPalette.current.bg)) {
        Notice(if (place.isDemo) DEMO_NOTICE else if (testService.value == true) TEST_NOTICE else "", onLeave = if (place.isDemo) app::closeDemo else null)
        Box(Modifier.weight(1f).windowInsetsPadding(sides())) {
            NavHost(nav, Routes.HOME) {
                for (screen in screens) {
                    composable(screen.pattern) { opened ->
                        val shell = Shell(
                            app, place, canGoBack = tabs.none { it.route == screen.route },
                            go = { nav.navigate(it) { launchSingleTop = true } }, back = { nav.popBackStack() },
                        )
                        CompositionLocalProvider(LocalShell provides shell) {
                            screen.content(screen.names.map { opened.arguments?.getString(it).orEmpty() })
                        }
                    }
                }
            }
        }
        NavigationBar(containerColor = LocalPalette.current.surface) {
            for (tab in tabs) {
                NavigationBarItem(
                    selected = lit == tab.route,
                    onClick = {
                        nav.navigate(tab.route) {
                            popUpTo(Routes.HOME)
                            launchSingleTop = true
                        }
                    },
                    icon = { Icon(tab.icon, null) },
                    label = { Text(tab.label, maxLines = 1, fontSize = tabLabelSize()) },
                    colors = NavigationBarItemDefaults.colors(
                        indicatorColor = LocalPalette.current.goldTint,
                        selectedIconColor = LocalPalette.current.gold,
                        selectedTextColor = LocalPalette.current.ink,
                    ),
                )
            }
        }
    }
}

/** Keeps clear of the camera and, on its side, the phone's navigation buttons. */
@Composable
private fun sides() = WindowInsets.safeDrawing.only(WindowInsetsSides.Horizontal)

/** Five labels share one row, so they stop growing at 1.2 times. Everything else follows the phone's text size. */
@Composable
private fun tabLabelSize(): TextUnit = (12 * minOf(1f, 1.2f / LocalDensity.current.fontScale)).sp

/** The strip that stays on every screen. */
@Composable
private fun Notice(text: String, onLeave: (() -> Unit)?) {
    val p = LocalPalette.current
    Box(Modifier.fillMaxWidth().background(p.band).statusBarsPadding().windowInsetsPadding(sides())) {
        if (text.isEmpty()) return@Box
        Row(
            Modifier.fillMaxWidth().heightIn(min = if (onLeave == null) 32.dp else 48.dp).padding(start = 16.dp, end = if (onLeave == null) 16.dp else 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(text, Modifier.weight(1f).padding(vertical = 6.dp), color = p.bandInk, style = MaterialTheme.typography.labelLarge)
            if (onLeave != null) TextButton(onLeave) { Text("Leave demo", color = p.bandAccent, fontWeight = FontWeight.SemiBold) }
        }
    }
}
