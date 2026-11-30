package uk.co.workstation.wslcrm.desktop

import java.util.zip.CRC32

/** One secret per name in the operating system's credential store. */
internal interface SecretStore {
    /** null when there is none. */
    fun get(name: String): String?
    fun set(name: String, value: String)
    /** false when there was none. */
    fun delete(name: String): Boolean
}

/**
 * A secret too big for one credential, kept as numbered parts. Windows Credential Manager holds at
 * most 2,560 bytes per credential (CRED_MAX_CREDENTIAL_BLOB_SIZE), and an OpsAPI token pair carries
 * the workspace permissions, so it can be bigger.
 *
 * `name` holds a header, `wslcrm-parts:v1:<slot>:<count>:<crc32>`; the parts are `name#a1`, `name#a2`
 * … Each save writes the parts into the slot (`a` or `b`) the header doesn't point at, then the
 * header, then removes the old slot: a reader sees the whole old secret or the whole new one, never
 * a mix, and the checksum turns anything else into "no secret". A value saved whole by an earlier
 * version (no header) is still read.
 */
internal class ChunkedSecret(private val store: SecretStore, private val name: String) {
    fun read(): String? {
        val main = store.get(name) ?: return null
        val header = Header.parse(main) ?: return main
        val joined = (1..header.count).map { store.get(part(header.slot, it)) ?: return null }.joinToString("")
        return joined.takeIf { checksum(it) == header.checksum }
    }

    /** Saves `value`, or removes the secret when it is null. Throws when the store refuses. */
    fun write(value: String?) {
        if (value == null) {
            store.delete(name)
            SLOTS.forEach { clear(it, from = 1) }
            // A store that reports "none" for a refusal would otherwise sign the person back in next time.
            check(store.get(name) == null) { "The saved secret couldn't be removed" }
            return
        }
        val parts = split(value)
        require(parts.size <= MAX_PARTS) { "The secret is too big to keep (${value.length} characters)" }
        val slot = if (Header.parse(store.get(name).orEmpty())?.slot == 'a') 'b' else 'a'
        parts.forEachIndexed { i, p -> store.set(part(slot, i + 1), p) }
        clear(slot, from = parts.size + 1) // what's left of a longer or interrupted earlier save
        store.set(name, Header(slot, parts.size, checksum(value)).text) // the switch to the new parts
        SLOTS.filter { it != slot }.forEach { clear(it, from = 1) }
    }

    private fun part(slot: Char, index: Int) = "$name#$slot$index"

    /** Parts are written 1, 2, 3 …, so the leftovers run on from `from` until one is missing. */
    private fun clear(slot: Char, from: Int) {
        var i = from
        while (i <= MAX_PARTS && store.delete(part(slot, i))) i++
    }

    internal data class Header(val slot: Char, val count: Int, val checksum: String) {
        val text get() = "$PREFIX$slot:$count:$checksum"

        companion object {
            private const val PREFIX = "wslcrm-parts:v1:"

            fun parse(text: String): Header? {
                if (!text.startsWith(PREFIX)) return null
                val fields = text.removePrefix(PREFIX).split(':')
                val slot = fields.getOrNull(0)?.singleOrNull()?.takeIf { it in SLOTS } ?: return null
                val count = fields.getOrNull(1)?.toIntOrNull()?.takeIf { it in 1..MAX_PARTS } ?: return null
                val checksum = fields.getOrNull(2)?.takeIf { it.isNotEmpty() && fields.size == 3 } ?: return null
                return Header(slot, count, checksum)
            }
        }
    }

    companion object {
        /** 800 characters is at most 2,400 bytes in UTF-8 and 1,600 in UTF-16: under the limit either way. */
        const val PART_CHARS = 800
        /** 25,600 characters in all. */
        const val MAX_PARTS = 32
        private val SLOTS = listOf('a', 'b')

        fun checksum(value: String): String =
            CRC32().apply { update(value.toByteArray(Charsets.UTF_8)) }.value.toString(16)

        /** `value` in pieces of at most `size` characters, never splitting a surrogate pair. */
        fun split(value: String, size: Int = PART_CHARS): List<String> {
            val parts = mutableListOf<String>()
            var start = 0
            while (start < value.length) {
                var end = minOf(start + size, value.length)
                if (end < value.length && end - 1 > start && value[end - 1].isHighSurrogate()) end--
                parts += value.substring(start, end)
                start = end
            }
            return parts.ifEmpty { listOf("") }
        }
    }
}
