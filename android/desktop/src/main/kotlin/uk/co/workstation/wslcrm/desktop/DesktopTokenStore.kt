package uk.co.workstation.wslcrm.desktop

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.github.javakeyring.Keyring
import com.github.javakeyring.PasswordAccessException
import uk.co.workstation.wslcrm.core.auth.AuthTokens
import uk.co.workstation.wslcrm.core.auth.TokenStore
import uk.co.workstation.wslcrm.core.networking.OpsJson
import uk.co.workstation.wslcrm.core.platform.PlatformLog

/**
 * The JWT pair in the operating system's credential store, as iOS keeps it in the Keychain and
 * Android in the Keystore: Windows Credential Manager, the macOS login Keychain, or the Linux
 * Secret Service. Never a file. Kept in parts ([ChunkedSecret]), because a token pair can be bigger
 * than one Windows credential holds. Failures are logged, never thrown: a lost token means "sign in
 * again", and [saveProblem] says so on screen. The entry is per API address, so int and a local
 * stack don't share a session.
 */
class DesktopTokenStore(apiBaseUrl: String) : TokenStore {
    private val service = "uk.co.workstation.wslcrm"
    private val account = "auth.tokens@" + apiBaseUrl.trimEnd('/')

    /** Why the last save didn't work, in plain words; null when it did. Compose state, so the screen updates. */
    var saveProblem by mutableStateOf<String?>(null)
        private set

    override fun load(): AuthTokens? = try {
        Keyring.create().use { keyring ->
            ChunkedSecret(KeyringSecrets(keyring, service), account).read()
                ?.let { OpsJson.storage.decodeFromString(AuthTokens.serializer(), it) }
        }
    } catch (e: Exception) {
        PlatformLog.i(TAG, "No stored session: ${e.javaClass.simpleName}")
        null
    }

    override fun save(tokens: AuthTokens?) {
        saveProblem = try {
            Keyring.create().use { keyring ->
                ChunkedSecret(KeyringSecrets(keyring, service), account)
                    .write(tokens?.let { OpsJson.storage.encodeToString(AuthTokens.serializer(), it) })
            }
            null
        } catch (e: Exception) {
            PlatformLog.e(TAG, "Failed to write tokens to the credential store: ${e.javaClass.simpleName}")
            if (tokens == null) SIGN_OUT_PROBLEM else SAVE_PROBLEM
        }
    }

    companion object {
        private const val TAG = "WSLCRM.auth"
        const val SAVE_PROBLEM = "This computer couldn't save your sign-in, so you'll be asked to sign in again " +
            "next time you open the app. Everything else works as normal."
        const val SIGN_OUT_PROBLEM = "You've signed out, but this computer couldn't remove your saved sign-in. " +
            "If the app signs you in next time you open it, sign out again."
    }
}

/** [SecretStore] over java-keyring, which reports a missing entry as an exception. */
private class KeyringSecrets(private val keyring: Keyring, private val service: String) : SecretStore {
    override fun get(name: String): String? = try {
        keyring.getPassword(service, name)
    } catch (e: PasswordAccessException) {
        null
    }

    override fun set(name: String, value: String) = keyring.setPassword(service, name, value)

    override fun delete(name: String): Boolean = try {
        keyring.deletePassword(service, name)
        true
    } catch (e: PasswordAccessException) {
        false
    }
}
