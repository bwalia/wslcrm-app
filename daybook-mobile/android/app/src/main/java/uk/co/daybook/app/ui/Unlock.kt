package uk.co.daybook.app.ui

import android.content.Context
import androidx.biometric.BiometricManager
import androidx.biometric.BiometricManager.Authenticators.BIOMETRIC_WEAK
import androidx.biometric.BiometricManager.Authenticators.DEVICE_CREDENTIAL
import androidx.biometric.BiometricPrompt
import androidx.core.content.ContextCompat
import androidx.fragment.app.FragmentActivity

private const val WAYS = BIOMETRIC_WEAK or DEVICE_CREDENTIAL

/** Whether this phone has a fingerprint, face or screen lock to ask for. */
fun canUnlock(context: Context): Boolean =
    BiometricManager.from(context).canAuthenticate(WAYS) == BiometricManager.BIOMETRIC_SUCCESS

fun askToUnlock(activity: FragmentActivity, onUnlocked: () -> Unit) {
    val prompt = BiometricPrompt(
        activity,
        ContextCompat.getMainExecutor(activity),
        object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) = onUnlocked()
        },
    )
    prompt.authenticate(BiometricPrompt.PromptInfo.Builder().setTitle("Unlock Daybook").setAllowedAuthenticators(WAYS).build())
}
