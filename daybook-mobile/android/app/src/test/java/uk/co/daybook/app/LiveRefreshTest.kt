package uk.co.daybook.app

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import uk.co.daybook.app.core.LoginResult
import uk.co.daybook.app.core.MemoryVault
import uk.co.daybook.app.core.Session

/** Checks the refresh against the real demo server, with this test's own sign-in. Opt-in, like LiveDemosTest. */
class LiveRefreshTest {
    @Test
    fun `an unusable access token is swapped once for five requests`() = runBlocking {
        val password = System.getenv("DAYBOOK_DEMO_PASSWORD")
        assumeTrue("Set DAYBOOK_DEMO_PASSWORD to run this", !password.isNullOrBlank())
        val session = Session(BuildConfig.DEMO_API, MemoryVault(), CoroutineScope(SupervisorJob() + Dispatchers.IO))
        val signedIn = (session.login("plumber@daybook.co.uk", password!!) as LoginResult.Done).session
        session.start(signedIn.copy(token = "not-a-token"))

        val answers = List(5) { async(Dispatchers.IO) { session.get("/api/v2/tax/statements") } }.awaitAll()

        assertTrue(answers.all { it.contains("Starling") })
        // The server accepts a refresh token once, so a second refresh would have signed this out.
        assertNotEquals("not-a-token", session.current.value!!.token)
        assertNotEquals("The server gives a new refresh token each time", signedIn.refreshToken, session.current.value!!.refreshToken)
        println("refresh: 5 requests answered after one refresh")
    }
}
