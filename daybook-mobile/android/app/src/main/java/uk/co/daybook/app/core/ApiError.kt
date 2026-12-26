package uk.co.daybook.app.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull

/** What can go wrong with a request. [message] is only ever written to be read by a person. */
sealed class ApiError(message: String) : Exception(message) {
    class Offline : ApiError("You're offline. Check your connection and try again.")
    class Busy : ApiError("Daybook's server isn't answering right now. Try again in a minute.")
    class SignedOut : ApiError("You've been signed out. Sign in again to carry on.")
    class NotAllowed : ApiError("Your account doesn't have access to this. Ask whoever runs your workspace.")
    class Gone : ApiError("This isn't here any more.")
    class Refused(reason: String) : ApiError(reason)
    class Unreadable : ApiError("Daybook sent something this app can't read. Try updating the app.")

    companion object {
        fun of(status: Int, body: String): ApiError = when (status) {
            401 -> Refused(serverText(body) ?: "That sign-in wasn't accepted.")
            403 -> NotAllowed()
            404, 410 -> Gone()
            429 -> Refused(serverText(body) ?: "Too many tries. Wait a minute, then try again.")
            in 500..599 -> Busy()
            else -> Refused(serverText(body) ?: "That didn't work. Try again.")
        }

        /** `{error: "text"}` or `{error: {code, message}}`; an HTML page gives nothing. */
        private fun serverText(body: String): String? {
            val json = runCatching { Json.parseToJsonElement(body) }.getOrNull() as? JsonObject ?: return null
            val error = json["error"]
            val text = (error as? JsonObject)?.get("message") ?: error ?: json["message"]
            return (text as? JsonPrimitive)?.contentOrNull?.takeIf { it.isNotBlank() && it.length < 200 }
        }
    }
}
