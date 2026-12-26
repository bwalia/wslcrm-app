package uk.co.daybook.app

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import uk.co.daybook.app.core.ApiError
import uk.co.daybook.app.core.LoginResult
import uk.co.daybook.app.core.MemoryVault
import uk.co.daybook.app.core.Session
import uk.co.daybook.app.core.SignedIn
import uk.co.daybook.app.core.User
import uk.co.daybook.app.core.Workspace
import uk.co.daybook.app.data.Demo
import uk.co.daybook.app.data.openDemo
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class SessionTest {
    private val server = MockWebServer()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val requests = CopyOnWriteArrayList<RecordedRequest>()
    private val refreshes = AtomicInteger()
    private var answer: (RecordedRequest) -> MockResponse = { ok("""{"data":[]}""") }

    private val me = User("u1", "me@example.test")
    private val shop = Workspace("w1", "Shop", "shop")
    private val old = SignedIn("old", "r1", me, listOf(shop, Workspace("w2", "Other", "other")), shop)

    private fun ok(body: String) = MockResponse().setBody(body)
    private fun status(code: Int, body: String = """{"error":"no"}""") = MockResponse().setResponseCode(code).setBody(body)

    @Before
    fun start() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                requests += request
                return answer(request)
            }
        }
        server.start()
    }

    @After
    fun stop() {
        scope.cancel()
        server.shutdown()
    }

    private fun session(vault: MemoryVault = MemoryVault(), start: SignedIn? = old) =
        Session(server.url("/").toString(), vault, scope, pause = {}).also { s -> start?.let(s::start) }

    /** Accepts only the newest token, as the server does. */
    private fun rotating(delayMs: Long = 0) {
        answer = { request ->
            when (request.path) {
                "/auth/refresh" -> {
                    val n = refreshes.incrementAndGet()
                    ok("""{"token":"new$n","refresh_token":"r${n + 1}"}""").setBodyDelay(delayMs, TimeUnit.MILLISECONDS)
                }
                "/auth/logout" -> ok("{}")
                else -> if (request.getHeader("Authorization")!!.startsWith("Bearer new")) ok("fresh") else status(401)
            }
        }
    }

    @Test
    fun `sign-in is form-encoded and hands back the workspaces`() = runBlocking {
        answer = { ok(fixture("login")) }
        val result = session(start = null).login(" demo@daybook.co.uk ", "a&b=c") as LoginResult.Done
        val sent = requests.single()
        assertTrue(sent.getHeader("Content-Type")!!.startsWith("application/x-www-form-urlencoded"))
        assertEquals("username=demo%40daybook.co.uk&password=a%26b%3Dc&app_name=Daybook", sent.body.readUtf8())
        assertEquals("daybook-demo", result.session.workspace!!.slug)
    }

    @Test
    fun `an account with an emailed code goes through the second step`() = runBlocking {
        answer = {
            if (it.path == "/auth/login") ok("""{"requires_2fa":true,"session_token":"s1","email":"m***@example.test"}""") else ok(fixture("login"))
        }
        val session = session(start = null)
        val step = session.login("me@example.test", "x") as LoginResult.CodeNeeded
        assertNull(session.current.value)
        session.verifyCode(step.sessionToken, "012345")
        assertEquals("""{"session_token":"s1","code":"012345"}""", requests.last().body.readUtf8())
    }

    @Test
    fun `every read names its workspace`() = runBlocking {
        val session = session()
        session.get("/api/v2/tax/statements", mapOf("tax_year" to "2025-26"))
        assertEquals("w1", requests.last().getHeader("X-Namespace-Id"))
        assertEquals("Bearer old", requests.last().getHeader("Authorization"))
        assertEquals("/api/v2/tax/statements?tax_year=2025-26", requests.last().path)
    }

    @Test
    fun `ten requests with an old token cause one refresh`() = runBlocking {
        rotating(delayMs = 100)
        val vault = MemoryVault()
        val session = session(vault)
        val answers = List(10) { async(Dispatchers.Default) { session.get("/api/v2/x") } }.awaitAll()
        assertTrue(answers.all { it == "fresh" })
        assertEquals(1, refreshes.get())
        assertEquals("r2", vault.load()!!.refreshToken)
    }

    @Test
    fun `closing the screen that asked doesn't lose the new token`() = runBlocking {
        val asked = CountDownLatch(1)
        rotating(delayMs = 200)
        val inner = answer
        answer = { if (it.path == "/auth/refresh") asked.countDown(); inner(it) }
        val session = session()
        val screen = launch(Dispatchers.Default) { session.get("/api/v2/x") }
        asked.await(5, TimeUnit.SECONDS)
        screen.cancelAndJoin()
        assertEquals("fresh", session.get("/api/v2/x"))
        assertEquals(1, refreshes.get())
    }

    @Test
    fun `a refresh that lands after signing out doesn't sign back in`() = runBlocking {
        val asked = CountDownLatch(1)
        rotating(delayMs = 200)
        val inner = answer
        answer = { if (it.path == "/auth/refresh") asked.countDown(); inner(it) }
        val vault = MemoryVault()
        val session = session(vault)
        val read = async(Dispatchers.Default) { runCatching { session.get("/api/v2/x") } }
        asked.await(5, TimeUnit.SECONDS)
        session.signOut()
        assertTrue(read.await().exceptionOrNull() is ApiError.SignedOut)
        assertNull(session.current.value)
        assertNull(vault.load())
    }

    @Test
    fun `a refused refresh signs out, a server hiccup doesn't`() = runBlocking {
        val session = session()
        answer = { if (it.path == "/auth/refresh") status(503) else status(401) }
        expect<ApiError.Busy> { session.get("/api/v2/x") }
        assertEquals("old", session.current.value!!.token)

        answer = { status(401) }
        expect<ApiError.SignedOut> { session.get("/api/v2/x") }
        assertNull(session.current.value)
    }

    @Test
    fun `a read is retried through a 503, a sign-in isn't`() = runBlocking {
        answer = { if (requests.size < 3) status(503, "<html>") else ok("there") }
        assertEquals("there", session().get("/api/v2/x"))
        assertEquals(3, requests.size)

        requests.clear()
        answer = { status(503, "<html>") }
        expect<ApiError.Busy> { session(start = null).login("a", "b") }
        assertEquals(1, requests.size)
    }

    @Test
    fun `errors are plain English`() = runBlocking {
        val session = session()
        answer = { status(403, """{"error":"Permission denied","required":{"module":"payroll"}}""") }
        assertFalse(expect<ApiError.NotAllowed> { session.get("/api/v2/x") }.message!!.contains("Permission denied"))
        answer = { status(409, """{"error":{"code":"X","message":"Add your VAT registration first"}}""") }
        assertEquals("Add your VAT registration first", expect<ApiError.Refused> { session.get("/api/v2/x") }.message)
        server.shutdown()
        assertTrue(expect<ApiError.Offline> { session.get("/api/v2/x") }.message!!.contains("offline"))
    }

    @Test
    fun `opening, using and closing a demo never touches the person's own session`() = runBlocking {
        val vault = MemoryVault()
        val mine = session(vault)
        val before = mine.current.value
        answer = { if (it.path == "/auth/login") ok(fixture("login")) else ok("demo data") }
        val demo = Demo(slug = "landlords", title = "", namespace = "daybook-landlords", login = "landlord@daybook.co.uk")
        val open = openDemo(server.url("/").toString(), demo, "pw", scope)
        assertEquals("daybook-landlords", open.current.value!!.workspace!!.slug)

        open.get("/api/v2/x")
        assertEquals("Bearer access-1", requests.last().getHeader("Authorization"))
        mine.get("/api/v2/x")
        assertEquals("Bearer old", requests.last().getHeader("Authorization"))

        open.forget()
        assertNull(open.current.value)
        assertEquals(before, mine.current.value)
        assertEquals(before, vault.load())
        assertTrue(requests.none { it.path == "/auth/logout" })
    }

    @Test
    fun `a demo whose session has ended signs in again by itself`() = runBlocking {
        answer = {
            when {
                it.path == "/auth/login" -> ok(fixture("login").replace("access-1", "access-${refreshes.incrementAndGet()}"))
                it.path == "/auth/refresh" -> status(401)
                it.getHeader("Authorization") == "Bearer access-2" -> ok("back")
                else -> status(401)
            }
        }
        val demo = Demo(slug = "practice", title = "", namespace = "daybook-landlords", login = "demo@daybook.co.uk")
        val open = openDemo(server.url("/").toString(), demo, "pw", scope)
        assertEquals("back", open.get("/api/v2/x"))
        assertEquals("daybook-landlords", open.current.value!!.workspace!!.slug)
    }

    @Test
    fun `tokens don't appear when a session is printed`() {
        val text = "$old ${LoginResult.Done(old)} ${LoginResult.CodeNeeded("s1", null)}"
        assertFalse(text.contains("old") || text.contains("r1") || text.contains("s1"))
    }

    private suspend inline fun <reified E : ApiError> expect(crossinline work: suspend () -> Any): E {
        try {
            work()
        } catch (error: ApiError) {
            if (error is E) return error
            fail("Expected ${E::class.simpleName}, got ${error::class.simpleName}")
        }
        throw AssertionError("Nothing was thrown")
    }
}
