package uk.co.daybook.app.core

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Call
import okhttp3.Callback
import okhttp3.FormBody
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

@Serializable
data class User(val uuid: String, val email: String = "", @SerialName("first_name") val firstName: String? = null, @SerialName("last_name") val lastName: String? = null) {
    val name: String get() = listOfNotNull(firstName, lastName).joinToString(" ").ifBlank { email }
}

@Serializable
data class Workspace(val uuid: String, val name: String = "", val slug: String? = null)

/** Everything needed to stay signed in. Never logged; the text form hides the tokens. */
@Serializable
data class SignedIn(
    val token: String,
    val refreshToken: String?,
    val user: User,
    val workspaces: List<Workspace>,
    val workspace: Workspace?,
) {
    override fun toString() = "SignedIn(user=${user.uuid})"
}

/** Where a session is kept. The person's own is encrypted on the phone; a demo's is memory only. */
interface SessionVault {
    fun load(): SignedIn?
    fun save(session: SignedIn?)
}

class MemoryVault : SessionVault {
    private var held: SignedIn? = null
    override fun load() = held
    override fun save(session: SignedIn?) {
        held = session
    }
}

sealed interface LoginResult {
    data class Done(val session: SignedIn) : LoginResult

    /** The server emailed a code. [sessionToken] lasts five minutes. */
    data class CodeNeeded(val sessionToken: String, val email: String?) : LoginResult {
        override fun toString() = "CodeNeeded"
    }
}

/**
 * One signed-in person on one server. The person's own account and an open demo are two separate
 * instances with separate vaults, so nothing one does can touch the other.
 */
class Session(
    baseUrl: String,
    private val vault: SessionVault,
    private val scope: CoroutineScope,
    private val http: OkHttpClient = defaultHttp(),
    private val pause: suspend (Long) -> Unit = { delay(it) },
    /** A demo can simply sign in again when its session ends. */
    private val signInAgain: (suspend (Session) -> SignedIn)? = null,
) {
    private val base = baseUrl.toHttpUrl()
    private val lock = Any()
    private val state = MutableStateFlow(vault.load())
    private var refreshing: Deferred<String>? = null

    /** Goes up on every sign-in and sign-out, so an answer that arrives late can't bring a session back. */
    private var epoch = 0

    val current: StateFlow<SignedIn?> = state

    // Sign in

    /** Form-encoded: the server answers 400 to JSON here. */
    suspend fun login(email: String, password: String): LoginResult {
        val body = post("/auth/login", FormBody.Builder().add("username", email.trim()).add("password", password).add("app_name", APP_NAME).build())
        val answer = decode<LoginAnswer>(body)
        if (answer.token == null && answer.sessionToken != null) return LoginResult.CodeNeeded(answer.sessionToken, answer.email)
        return LoginResult.Done(answer.signedIn())
    }

    /** The code goes as text, so a leading zero survives. */
    suspend fun verifyCode(sessionToken: String, code: String): SignedIn =
        decode<LoginAnswer>(post("/auth/2fa/verify", json("session_token" to sessionToken, "code" to code.trim()))).signedIn()

    suspend fun resendCode(sessionToken: String) {
        post("/auth/2fa/resend", json("session_token" to sessionToken, "app_name" to APP_NAME))
    }

    fun start(session: SignedIn) = synchronized(lock) {
        epoch++
        refreshing = null
        store(session)
    }

    fun choose(workspace: Workspace) = synchronized(lock) {
        state.value?.let { store(it.copy(workspace = workspace)) }
    }

    /** Clears this phone at once, then tells the server to drop the refresh token. */
    fun signOut() {
        val old = synchronized(lock) {
            epoch++
            refreshing = null
            state.value.also { store(null) }
        }
        old?.refreshToken?.let(::revoke)
    }

    /** Drops an open demo from memory. The server isn't told: demo logins are shared and expire. */
    fun forget() = synchronized(lock) {
        epoch++
        refreshing = null
        store(null)
    }

    // Read

    /** The only call that reads data. There is deliberately no way to write business data in this version. */
    suspend fun get(path: String, query: Map<String, String> = emptyMap()): String {
        val session = state.value ?: throw ApiError.SignedOut()
        var answer = read(path, query, session.token, session.workspace)
        if (answer.status == 401) {
            answer = read(path, query, freshToken(session.token), session.workspace)
            if (answer.status == 401) {
                expire(session.user.uuid)
                throw ApiError.SignedOut()
            }
        }
        if (answer.status !in 200..299) throw ApiError.of(answer.status, answer.body)
        return answer.body
    }

    /** Reads are retried: the server's front door sometimes says 503 for a moment. */
    private suspend fun read(path: String, query: Map<String, String>, token: String, workspace: Workspace?): Answer {
        val url = base.newBuilder().addPathSegments(path.trimStart('/'))
            .apply { query.forEach { (key, value) -> addQueryParameter(key, value) } }.build()
        val request = Request.Builder().url(url).header("Accept", "application/json").header("Authorization", "Bearer $token")
            .apply { workspace?.let { header("X-Namespace-Id", it.uuid) } }.build()
        for (wait in RETRY_WAITS) {
            val answer = send(request)
            if (answer.status !in RETRYABLE) return answer
            pause(wait)
        }
        return send(request)
    }

    // Refresh

    /** However many requests ask at once, one refresh is sent. Refresh tokens work only once. */
    private suspend fun freshToken(stale: String): String {
        val task = synchronized(lock) {
            val now = state.value ?: throw ApiError.SignedOut()
            if (now.token != stale) return now.token
            // Runs in the session's scope: closing a screen mustn't lose the new token.
            refreshing ?: scope.async { refresh(now, epoch) }.also { refreshing = it }
        }
        return task.await()
    }

    private suspend fun refresh(from: SignedIn, startedAt: Int): String {
        try {
            val renewed = try {
                if (from.refreshToken == null) throw ApiError.SignedOut()
                val answer = decode<RefreshAnswer>(post("/auth/refresh", json("refresh_token" to from.refreshToken)))
                from.copy(token = answer.token, refreshToken = answer.refreshToken ?: from.refreshToken)
            } catch (error: ApiError) {
                val ended = error is ApiError.Refused || error is ApiError.NotAllowed || error is ApiError.SignedOut
                if (!ended) throw error
                if (signInAgain == null) {
                    synchronized(lock) { if (epoch == startedAt) store(null) }
                    throw ApiError.SignedOut()
                }
                signInAgain.invoke(this)
            }
            synchronized(lock) {
                if (epoch != startedAt) {
                    // Signed out while this was in flight. Don't bring the session back.
                    if (signInAgain == null) renewed.refreshToken?.let(::revoke)
                    throw ApiError.SignedOut()
                }
                // The workspace may have been changed in the meantime: keep that choice.
                store(renewed.copy(workspace = state.value?.workspace ?: renewed.workspace))
            }
            return renewed.token
        } finally {
            synchronized(lock) { if (epoch == startedAt) refreshing = null }
        }
    }

    private fun expire(userUuid: String) = synchronized(lock) {
        if (state.value?.user?.uuid == userUuid) {
            epoch++
            store(null)
        }
    }

    private fun revoke(refreshToken: String) {
        scope.launch { runCatching { post("/auth/logout", json("refresh_token" to refreshToken)) } }
    }

    private fun store(session: SignedIn?) {
        vault.save(session)
        state.value = session
    }

    // Transport

    private class Answer(val status: Int, val body: String)

    private suspend fun post(path: String, body: RequestBody): String {
        val url = base.newBuilder().addPathSegments(path.trimStart('/')).build()
        val answer = send(Request.Builder().url(url).header("Accept", "application/json").post(body).build())
        if (answer.status !in 200..299) throw ApiError.of(answer.status, answer.body)
        return answer.body
    }

    private suspend fun send(request: Request): Answer = suspendCancellableCoroutine { waiting ->
        val call = http.newCall(request)
        waiting.invokeOnCancellation { call.cancel() }
        call.enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (waiting.isActive) waiting.resumeWithException(ApiError.Offline())
            }

            override fun onResponse(call: Call, response: Response) {
                val answer = runCatching { response.use { Answer(it.code, it.body?.string().orEmpty()) } }
                if (waiting.isActive) answer.fold({ waiting.resume(it) }, { waiting.resumeWithException(ApiError.Offline()) })
            }
        })
    }

    private fun json(vararg fields: Pair<String, String>): RequestBody =
        JsonObject(fields.associate { (key, value) -> key to JsonPrimitive(value) }).toString().toRequestBody("application/json".toMediaType())

    @Serializable
    private class LoginAnswer(
        val token: String? = null,
        @SerialName("refresh_token") val refreshToken: String? = null,
        @SerialName("session_token") val sessionToken: String? = null,
        val email: String? = null,
        val user: User? = null,
        val namespaces: List<Workspace> = emptyList(),
        @SerialName("current_namespace") val currentNamespace: Workspace? = null,
    ) {
        fun signedIn(): SignedIn {
            if (token == null || user == null) throw ApiError.Unreadable()
            return SignedIn(token, refreshToken, user, namespaces, currentNamespace ?: namespaces.firstOrNull())
        }
    }

    @Serializable
    private class RefreshAnswer(val token: String, @SerialName("refresh_token") val refreshToken: String? = null)

    companion object {
        private const val APP_NAME = "Daybook"
        private val RETRY_WAITS = longArrayOf(600, 1_500)
        private val RETRYABLE = setOf(502, 503, 504)

        /** No cookies (the server's refresh cookie would be a second, unmanaged session) and no cache. */
        fun defaultHttp(): OkHttpClient = OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .callTimeout(45, TimeUnit.SECONDS)
            .build()
    }
}
