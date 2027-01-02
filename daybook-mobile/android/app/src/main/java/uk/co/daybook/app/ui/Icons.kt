package uk.co.daybook.app.ui

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.addPathNodes
import androidx.compose.ui.unit.dp

/** The few icons the app needs, drawn here so it doesn't carry an icon library. */
object Icons {
    val Home = icon("M4 11 12 4l8 7", "M6 10v10h12V10", "M10 20v-6h4v6")
    val Books = icon("M4 5c3-1.200 5.500-1.200 8 .8 2.500-2 5-2 8-.8v13c-3-1.200-5.500-1.200-8 .8-2.500-2-5-2-8-.8z", "M12 5.800v13")
    val Ai = icon("M12 3.500 13.900 10 20.500 12 13.900 14 12 20.500 10.100 14 3.500 12 10.100 10z")
    val Returns = icon("M6 3.500h8.500L18.500 7.500V20.500H6z", "M9 11h6.500", "M9 14h6.500", "M9 17h4")
    val More = icon("M5 7h14", "M5 12h14", "M5 17h14")
    val Back = icon("M19 12H5", "M11 6l-6 6 6 6")
    val Next = icon("M9.500 6l6 6-6 6")
    val Refresh = icon("M19 12a7 7 0 1 1-2.100-5", "M19 4v4h-4")
    val Done = icon("M5 12.500 10 17.500 19 7")
}

private fun icon(vararg paths: String): ImageVector =
    ImageVector.Builder(defaultWidth = 24.dp, defaultHeight = 24.dp, viewportWidth = 24f, viewportHeight = 24f).apply {
        for (path in paths) {
            addPath(
                pathData = addPathNodes(path),
                stroke = SolidColor(Color.Black),
                strokeLineWidth = 1.8f,
                strokeLineCap = StrokeCap.Round,
                strokeLineJoin = StrokeJoin.Round,
            )
        }
    }.build()
