package uk.co.daybook.app.data

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import okhttp3.OkHttpClient
import okhttp3.Request
import uk.co.daybook.app.core.ApiError
import uk.co.daybook.app.core.DaybookJson
import uk.co.daybook.app.core.LoginResult
import uk.co.daybook.app.core.MemoryVault
import uk.co.daybook.app.core.Session
import uk.co.daybook.app.core.SignedIn
import java.io.IOException

/** The list at daybook.co.uk/demos.json. The copy in the app has no password. */
@Serializable
data class DemoList(
    val version: Int = 1,
    val resetMinutes: Int = 30,
    val password: String? = null,
    val demos: List<Demo> = emptyList(),
) {
    val canOpen: Boolean get() = !password.isNullOrBlank()

    override fun toString() = "DemoList(${demos.size} demos, canOpen=$canOpen)"
}

@Serializable
data class Demo(
    val slug: String,
    val title: String,
    val short: String = "",
    val workspace: String = "",
    val namespace: String,
    val login: String,
    val tour: List<String> = emptyList(),
) {
    /** The website's steps start with signing in, which the app has already done. */
    val steps: List<TourStep>
        get() = tour.filterNot { it.startsWith("Sign in", true) || it.startsWith("If you're asked", true) }
            .map { TourStep(it, tourRoute(it)) }
}

/** One line of a tour, and the screen it is about. */
data class TourStep(val text: String, val route: String)

/** Finds the screen a step is about from its words, so new demos work without an app update. */
fun tourRoute(step: String): String {
    val text = step.lowercase()
    fun has(vararg words: String) = words.any { it in text }
    return when {
        has("this is a demo", "try to change", "try to approve") -> Routes.READ_ONLY
        has("filing queue", "filing request", "client is at") -> Routes.QUEUE
        has("paid run") -> Routes.EMPLOYERS
        has("payslip", "my pay") -> Routes.PAYSLIPS
        has("pay run", "payroll", "employers", "november run") -> Routes.EMPLOYERS
        has("vat return", "vat ") -> Routes.VAT_CLIENTS
        has("corporation tax", "computation", "company", "companies", "northgate", "harbour street") -> Routes.COMPANIES
        has("tax estimate", "tax credit") -> Routes.ESTIMATE
        has("category report", "kept out", "personal spending") -> Routes.CATEGORIES
        has("flagged", "review queue", "wasn't sure") -> Routes.TO_CHECK
        else -> Routes.TRANSACTIONS
    }
}

class DemoCatalogue(private val listUrl: String, private val http: OkHttpClient, bundled: String) {
    val offline: DemoList = DaybookJson.decodeFromString<DemoList>(bundled).copy(password = null)

    /** The published list, or null if it can't be reached or isn't usable. */
    suspend fun published(): DemoList? = withContext(Dispatchers.IO) {
        try {
            http.newCall(Request.Builder().url(listUrl).header("Accept", "application/json").build()).execute().use { response ->
                if (!response.isSuccessful) return@use null
                DaybookJson.decodeFromString<DemoList>(response.body?.string().orEmpty()).takeIf { it.demos.isNotEmpty() }
            }
        } catch (_: IOException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
    }
}

/**
 * Signs in to a demo with a brand new, memory-only session. The server address comes from the app,
 * never from the list, and the person's own session isn't involved at all.
 */
suspend fun openDemo(api: String, demo: Demo, password: String, scope: CoroutineScope, http: OkHttpClient = Session.defaultHttp()): Session {
    val session = Session(api, MemoryVault(), scope, http, signInAgain = { signInToDemo(it, demo, password) })
    session.start(signInToDemo(session, demo, password))
    return session
}

private suspend fun signInToDemo(session: Session, demo: Demo, password: String): SignedIn {
    val done = session.login(demo.login, password) as? LoginResult.Done ?: throw ApiError.Busy()
    val workspace = done.session.workspaces.firstOrNull { it.slug == demo.namespace } ?: throw ApiError.Gone()
    return done.session.copy(workspace = workspace)
}
