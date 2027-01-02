package uk.co.daybook.app.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonPrimitive
import java.math.BigDecimal
import java.text.DecimalFormat
import java.text.DecimalFormatSymbols
import java.util.Locale

/** Pounds as the server sent them. Read from the raw JSON text, so no floating point is involved. */
typealias Money = @Serializable(with = MoneySerializer::class) BigDecimal

object MoneySerializer : KSerializer<BigDecimal> {
    override val descriptor = PrimitiveSerialDescriptor("Money", PrimitiveKind.STRING)

    override fun deserialize(decoder: Decoder): BigDecimal {
        val raw = (decoder as JsonDecoder).decodeJsonElement() as? JsonPrimitive
            ?: throw IllegalArgumentException("An amount was not a number")
        return BigDecimal(raw.content.trim())
    }

    override fun serialize(encoder: Encoder, value: BigDecimal) = encoder.encodeString(value.toPlainString())
}

/** "£1,111.10". Pads to pence but never rounds: anything finer than a penny is shown in full. */
fun BigDecimal.pounds(): String {
    val exact = if (scale() < 2) setScale(2) else stripTrailingZeros().let { if (it.scale() < 2) it.setScale(2) else it }
    val format = DecimalFormat("#,##0.00", DecimalFormatSymbols(Locale.UK))
    format.maximumFractionDigits = exact.scale()
    val digits = format.format(exact.abs())
    return if (exact.signum() < 0) "−£$digits" else "£$digits"
}

/** How a screen reader should say it: "1,111 pounds 10 pence". */
fun BigDecimal.spoken(): String {
    val (whole, part) = pounds().removePrefix("−").removePrefix("£").split('.')
    val pence = if (part.length > 2) " point $part" else if (part == "00") "" else " ${part.trimStart('0')} ${if (part == "01") "penny" else "pence"}"
    val pounds = if (whole == "1") "pound" else "pounds"
    return buildString {
        if (signum() < 0) append("minus ")
        if (part.length > 2) append("$whole$pence pounds") else append("$whole $pounds$pence")
    }
}

/** 0.95 becomes "95%". */
fun BigDecimal.percent(): String = movePointRight(2).stripTrailingZeros().toPlainString() + "%"
