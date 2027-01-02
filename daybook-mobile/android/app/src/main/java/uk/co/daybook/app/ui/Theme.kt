package uk.co.daybook.app.ui

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import uk.co.daybook.app.BuildConfig as B

/** The website's colours, from daybook.properties. */
@Immutable
data class Palette(
    val bg: Color, val surface: Color, val surface2: Color,
    val ink: Color, val ink2: Color, val ink3: Color, val line: Color,
    val accent: Color, val onAccent: Color, val accentTint: Color,
    val gold: Color, val goldTint: Color,
    val amber: Color, val amberTint: Color,
    val red: Color, val redTint: Color,
    val band: Color, val bandInk: Color, val bandAccent: Color,
    val chartIn: Color, val chartOut: Color,
)

private val light = Palette(
    Color(B.LIGHT_BG), Color(B.LIGHT_SURFACE), Color(B.LIGHT_SURFACE2),
    Color(B.LIGHT_INK), Color(B.LIGHT_INK2), Color(B.LIGHT_INK3), Color(B.LIGHT_LINE),
    Color(B.LIGHT_ACCENT), Color(B.LIGHT_ON_ACCENT), Color(B.LIGHT_ACCENT_TINT),
    Color(B.LIGHT_GOLD), Color(B.LIGHT_GOLD_TINT),
    Color(B.LIGHT_AMBER), Color(B.LIGHT_AMBER_TINT),
    Color(B.LIGHT_RED), Color(B.LIGHT_RED_TINT),
    Color(B.LIGHT_BAND), Color(B.LIGHT_BAND_INK), Color(B.LIGHT_BAND_ACCENT),
    Color(B.LIGHT_CHART_IN), Color(B.LIGHT_CHART_OUT),
)

private val dark = Palette(
    Color(B.DARK_BG), Color(B.DARK_SURFACE), Color(B.DARK_SURFACE2),
    Color(B.DARK_INK), Color(B.DARK_INK2), Color(B.DARK_INK3), Color(B.DARK_LINE),
    Color(B.DARK_ACCENT), Color(B.DARK_ON_ACCENT), Color(B.DARK_ACCENT_TINT),
    Color(B.DARK_GOLD), Color(B.DARK_GOLD_TINT),
    Color(B.DARK_AMBER), Color(B.DARK_AMBER_TINT),
    Color(B.DARK_RED), Color(B.DARK_RED_TINT),
    Color(B.DARK_BAND), Color(B.DARK_BAND_INK), Color(B.DARK_BAND_ACCENT),
    Color(B.DARK_CHART_IN), Color(B.DARK_CHART_OUT),
)

val LocalPalette = staticCompositionLocalOf { light }

private val base = Typography()

/** Serif headings like the website, in the phone's own serif font. */
private val type = base.copy(
    displaySmall = base.displaySmall.copy(fontFamily = FontFamily.Serif, fontWeight = FontWeight.SemiBold),
    headlineMedium = base.headlineMedium.copy(fontFamily = FontFamily.Serif, fontWeight = FontWeight.SemiBold),
    headlineSmall = base.headlineSmall.copy(fontFamily = FontFamily.Serif, fontWeight = FontWeight.SemiBold),
    titleLarge = base.titleLarge.copy(fontFamily = FontFamily.Serif, fontWeight = FontWeight.SemiBold),
    titleMedium = base.titleMedium.copy(fontWeight = FontWeight.SemiBold),
)

private val corners = RoundedCornerShape(4.dp)

@Composable
fun DaybookTheme(darkTheme: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val p = if (darkTheme) dark else light
    val scheme = (if (darkTheme) darkColorScheme() else lightColorScheme()).copy(
        primary = p.accent, onPrimary = p.onAccent, primaryContainer = p.accentTint, onPrimaryContainer = p.ink,
        secondary = p.gold, onSecondary = p.onAccent, secondaryContainer = p.accentTint, onSecondaryContainer = p.ink,
        background = p.bg, onBackground = p.ink, surface = p.surface, onSurface = p.ink,
        surfaceVariant = p.surface2, onSurfaceVariant = p.ink2,
        surfaceContainerLowest = p.surface, surfaceContainerLow = p.surface, surfaceContainer = p.surface,
        surfaceContainerHigh = p.surface2, surfaceContainerHighest = p.surface2, surfaceTint = p.surface,
        outline = p.ink3, outlineVariant = p.line,
        error = p.red, onError = p.onAccent, errorContainer = p.redTint, onErrorContainer = p.ink,
    )
    CompositionLocalProvider(LocalPalette provides p) {
        MaterialTheme(
            colorScheme = scheme,
            typography = type,
            shapes = Shapes(corners, corners, corners, RoundedCornerShape(8.dp), RoundedCornerShape(8.dp)),
        ) {
            // Text drawn straight on the page, outside a card, needs the ink colour too.
            CompositionLocalProvider(LocalContentColor provides p.ink, content = content)
        }
    }
}
