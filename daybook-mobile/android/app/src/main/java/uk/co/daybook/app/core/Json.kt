package uk.co.daybook.app.core

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement

val DaybookJson = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    coerceInputValues = true
}

inline fun <reified T> decode(text: String): T = try {
    DaybookJson.decodeFromJsonElement<T>(withoutEmpties(DaybookJson.parseToJsonElement(text)))
} catch (_: IllegalArgumentException) {
    // The parser's own message can quote the data, so it isn't passed on.
    throw ApiError.Unreadable()
}

/**
 * The server can't tell an empty list from an empty object: a pay run with no totals yet arrives as
 * `"totals": []`, and an empty list can arrive as `{}`. Leaving out both lets each field use its default.
 */
fun withoutEmpties(json: JsonElement): JsonElement = when (json) {
    is JsonObject -> JsonObject(json.mapValues { withoutEmpties(it.value) }.filterValues { !it.isEmptyBox() })
    is JsonArray -> JsonArray(json.map(::withoutEmpties))
    else -> json
}

private fun JsonElement.isEmptyBox() = (this is JsonObject && isEmpty()) || (this is JsonArray && isEmpty())
