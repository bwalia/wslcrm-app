package uk.co.daybook.app

import android.graphics.Color
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.SystemBarStyle
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.fragment.app.FragmentActivity
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import uk.co.daybook.app.core.hideFromScreenshots
import uk.co.daybook.app.ui.DaybookTheme
import uk.co.daybook.app.ui.Front
import uk.co.daybook.app.ui.FrontScreens
import uk.co.daybook.app.ui.LockedScreen
import uk.co.daybook.app.ui.WorkspaceShell
import uk.co.daybook.app.ui.askToUnlock
import uk.co.daybook.app.ui.canUnlock

class MainActivity : FragmentActivity() {
    private val app: AppViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        // Until the first screen is drawn, assume it may be private.
        window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
        setContent { DaybookTheme { Root() } }
    }

    override fun onStop() {
        super.onStop()
        if (!isChangingConfigurations) app.lock.away()
    }

    override fun onStart() {
        super.onStart()
        app.lock.back()
    }

    @Composable
    private fun Root() {
        val mine by app.mine.collectAsStateWithLifecycle()
        val demo by app.demo.collectAsStateWithLifecycle()
        val lockedNow by app.lock.locked.collectAsStateWithLifecycle()
        var front by rememberSaveable { mutableStateOf(Front.WELCOME) }
        val place = demo ?: mine
        // A phone with no screen lock has nothing to unlock with. The More tab says so.
        val locked = demo == null && mine != null && lockedNow && canUnlock(this)
        val private = place != null || front == Front.SIGN_IN

        val darkIcons = place == null && !isSystemInDarkTheme()
        SideEffect {
            val hide = hideFromScreenshots(private, demo != null, BuildConfig.DEBUG)
            window.setFlags(if (hide) WindowManager.LayoutParams.FLAG_SECURE else 0, WindowManager.LayoutParams.FLAG_SECURE)
            enableEdgeToEdge(
                statusBarStyle = if (darkIcons) SystemBarStyle.light(Color.TRANSPARENT, Color.TRANSPARENT) else SystemBarStyle.dark(Color.TRANSPARENT),
            )
        }

        when {
            locked -> {
                LaunchedEffect(Unit) { askToUnlock(this@MainActivity, app.lock::unlock) }
                LockedScreen(onUnlock = { askToUnlock(this, app.lock::unlock) }, onSignOut = app::signOut)
            }
            // A new workspace starts at its Home screen, with none of the last one's screens behind it.
            place != null -> key(place) {
                LaunchedEffect(place) { if (mine != null) front = Front.WELCOME }
                WorkspaceShell(app, place)
            }
            else -> {
                BackHandler(front != Front.WELCOME) { front = Front.WELCOME }
                FrontScreens(app, front) { front = it }
            }
        }
    }
}
