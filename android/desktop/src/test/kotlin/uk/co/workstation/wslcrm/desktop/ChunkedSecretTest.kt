package uk.co.workstation.wslcrm.desktop

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The token pair in parts, as Windows Credential Manager (2,560 bytes per credential) needs it. */
class ChunkedSecretTest {
    /** Windows' limit, checked on every write; `failOn` refuses one name, as a full or locked store would. */
    private class FakeStore(var failOn: String? = null) : SecretStore {
        val entries = linkedMapOf<String, String>()
        override fun get(name: String) = entries[name]
        override fun set(name: String, value: String) {
            check(name != failOn) { "refused" }
            check(value.toByteArray(Charsets.UTF_8).size <= 2560) { "CRED_MAX_CREDENTIAL_BLOB_SIZE" }
            entries[name] = value
        }
        override fun delete(name: String) = entries.remove(name) != null
    }

    /** About the size of a token pair whose JWTs carry many workspace permissions. */
    private val big = """{"access_token":"${"a".repeat(5_000)}","refresh_token":"${"r".repeat(1_200)}"}"""

    @Test
    fun splitsAndJoinsBackExactly() {
        for (value in listOf("", "x", "a".repeat(800), "a".repeat(801), big)) {
            val parts = ChunkedSecret.split(value)
            assertEquals(value, parts.joinToString(""))
            assertTrue(parts.all { it.length <= ChunkedSecret.PART_CHARS })
        }
        assertEquals(listOf("abc", "de"), ChunkedSecret.split("abcde", size = 3))
        // A surrogate pair (an emoji) is never cut in half.
        val emoji = "ab😀cd"
        assertEquals(listOf("ab", "😀c", "d"), ChunkedSecret.split(emoji, size = 3))
    }

    @Test
    fun aBigTokenPairIsSavedInPartsAndReadBack() {
        val store = FakeStore()
        val secret = ChunkedSecret(store, "auth")
        secret.write(big)
        assertEquals(big, secret.read())
        assertTrue(store.entries.getValue("auth").startsWith("wslcrm-parts:v1:a:8:"))
        assertEquals(9, store.entries.size) // the header and 8 parts
    }

    @Test
    fun eachSaveUsesTheOtherSlotAndRemovesTheOldParts() {
        val store = FakeStore()
        val secret = ChunkedSecret(store, "auth")
        secret.write(big)
        secret.write("short")
        assertEquals("short", secret.read())
        assertEquals(setOf("auth", "auth#b1"), store.entries.keys)
        secret.write(big)
        assertEquals(big, secret.read())
        assertTrue(store.entries.keys.all { it == "auth" || it.startsWith("auth#a") })
    }

    @Test
    fun anInterruptedSaveLeavesTheOldSecretReadable() {
        val store = FakeStore()
        val secret = ChunkedSecret(store, "auth")
        secret.write("old")
        store.failOn = "auth#b3" // the store refuses part way through the new parts
        val failed = runCatching { secret.write(big) }
        assertTrue(failed.isFailure)
        assertEquals("old", secret.read())

        store.failOn = null
        secret.write(big) // the half-written parts are replaced
        assertEquals(big, secret.read())
    }

    @Test
    fun aMixOfPartsIsNeverReturned() {
        val store = FakeStore()
        val secret = ChunkedSecret(store, "auth")
        secret.write(big)
        store.entries["auth#a2"] = "x".repeat(800)
        assertNull("the checksum doesn't match", secret.read())
        store.entries.remove("auth#a2")
        assertNull("a part is missing", secret.read())
    }

    @Test
    fun aSecretSavedWholeByAnEarlierVersionIsStillRead() {
        val store = FakeStore()
        store.entries["auth"] = """{"access_token":"a","refresh_token":"r"}"""
        val secret = ChunkedSecret(store, "auth")
        assertEquals("""{"access_token":"a","refresh_token":"r"}""", secret.read())
        secret.write(big)
        assertEquals(big, secret.read())
    }

    @Test
    fun signingOutRemovesEveryPart() {
        val store = FakeStore()
        val secret = ChunkedSecret(store, "auth")
        secret.write(big)
        secret.write(null)
        assertTrue(store.entries.isEmpty())
        assertNull(secret.read())
    }

    @Test
    fun aSignOutTheStoreQuietlyRefusesIsReported() {
        val stuck = object : SecretStore {
            override fun get(name: String) = "still here"
            override fun set(name: String, value: String) = Unit
            override fun delete(name: String) = false
        }
        assertTrue(runCatching { ChunkedSecret(stuck, "auth").write(null) }.isFailure)
    }

    @Test
    fun aSecretTooBigToKeepIsRefused() {
        val secret = ChunkedSecret(FakeStore(), "auth")
        val tooBig = "a".repeat(ChunkedSecret.PART_CHARS * ChunkedSecret.MAX_PARTS + 1)
        assertTrue(runCatching { secret.write(tooBig) }.isFailure)
        assertNull(secret.read())
    }

    @Test
    fun anOddHeaderIsNotTakenForParts() {
        assertNull(ChunkedSecret.Header.parse("""{"access_token":"a"}"""))
        assertNull(ChunkedSecret.Header.parse("wslcrm-parts:v1:c:2:abc"))
        assertNull(ChunkedSecret.Header.parse("wslcrm-parts:v1:a:0:abc"))
        assertNull(ChunkedSecret.Header.parse("wslcrm-parts:v1:a:2:"))
        assertEquals(ChunkedSecret.Header('b', 3, "1f"), ChunkedSecret.Header.parse("wslcrm-parts:v1:b:3:1f"))
    }
}
