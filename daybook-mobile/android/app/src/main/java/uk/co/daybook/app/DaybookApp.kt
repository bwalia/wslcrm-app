package uk.co.daybook.app

import android.app.Application
import android.os.SystemClock
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.distinctUntilChangedBy
import kotlinx.coroutines.launch
import uk.co.daybook.app.core.ApiError
import uk.co.daybook.app.core.AppLock
import uk.co.daybook.app.core.KeystoreVault
import uk.co.daybook.app.core.LoginResult
import uk.co.daybook.app.core.Session
import uk.co.daybook.app.core.SignedIn
import uk.co.daybook.app.data.Demo
import uk.co.daybook.app.data.DemoCatalogue
import uk.co.daybook.app.data.DemoList
import uk.co.daybook.app.data.Place
import uk.co.daybook.app.data.openDemo

class DaybookApp : Application() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val http = Session.defaultHttp()

    /** The person's own account. Open demos never go through this. */
    val mine by lazy { Session(BuildConfig.API_URL, KeystoreVault(this), scope, http) }

    val demos by lazy {
        DemoCatalogue(BuildConfig.DEMO_LIST, http, assets.open("demos.json").bufferedReader().use { it.readText() })
    }

    suspend fun openDemo(demo: Demo, password: String): Session = openDemo(BuildConfig.DEMO_API, demo, password, scope)

    val lock by lazy { AppLock(startLocked = mine.current.value != null, now = SystemClock::elapsedRealtime) }
}

class AppViewModel(application: Application) : AndroidViewModel(application) {
    private val app = application as DaybookApp

    val lock: AppLock get() = app.lock

    private val mineState = MutableStateFlow<Place?>(null)
    private val demoState = MutableStateFlow<Place?>(null)
    private val listState = MutableStateFlow(app.demos.offline)
    private val openingState = MutableStateFlow<String?>(null)
    private val messageState = MutableStateFlow<String?>(null)
    private var signingOut = false

    val mine: StateFlow<Place?> = mineState
    val demo: StateFlow<Place?> = demoState
    val demoList: StateFlow<DemoList> = listState

    /** The slug of the demo being opened. */
    val opening: StateFlow<String?> = openingState
    val message: StateFlow<String?> = messageState

    init {
        viewModelScope.launch {
            app.mine.current.distinctUntilChangedBy { it?.user?.uuid to it?.workspace?.uuid }.collect { session ->
                val had = mineState.value
                had?.close()
                mineState.value = session?.let { Place(app.mine, null, viewModelScope) }
                if (session == null && had != null && !signingOut) say(ApiError.SignedOut().message)
                signingOut = false
            }
        }
    }

    fun say(text: String?) {
        messageState.value = text
    }

    // The person's own account

    suspend fun login(email: String, password: String): LoginResult.CodeNeeded? =
        when (val result = app.mine.login(email, password)) {
            is LoginResult.CodeNeeded -> result
            is LoginResult.Done -> null.also { begin(result.session) }
        }

    suspend fun verify(sessionToken: String, code: String) = begin(app.mine.verifyCode(sessionToken, code))

    suspend fun resend(sessionToken: String) = app.mine.resendCode(sessionToken)

    private fun begin(session: SignedIn) {
        lock.unlock()
        say(null)
        app.mine.start(session)
    }

    fun signOut() {
        signingOut = true
        app.mine.signOut()
        lock.unlock()
    }

    // Demos

    fun refreshDemos() {
        viewModelScope.launch { app.demos.published()?.let { listState.value = it } }
    }

    fun open(demo: Demo) {
        if (openingState.value != null) return
        openingState.value = demo.slug
        say(null)
        viewModelScope.launch {
            try {
                if (!listState.value.canOpen) app.demos.published()?.let { listState.value = it }
                val list = listState.value
                val password = list.password
                if (password.isNullOrBlank()) {
                    say("Opening a demo needs an internet connection. You can still read about them here.")
                    return@launch
                }
                val chosen = list.demos.firstOrNull { it.slug == demo.slug } ?: demo
                val session = app.openDemo(chosen, password)
                closeDemo()
                demoState.value = Place(session, chosen, viewModelScope)
            } catch (error: ApiError) {
                say(if (error is ApiError.Offline) "Opening a demo needs an internet connection. You can still read about them here." else "This demo isn't available right now. Try again in a minute.")
            } finally {
                openingState.value = null
            }
        }
    }

    /** Back to where the person was. Their own sign-in was never touched. */
    fun closeDemo() {
        demoState.value?.let {
            it.close()
            it.session.forget()
        }
        demoState.value = null
    }
}
