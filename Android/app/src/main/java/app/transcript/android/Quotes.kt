package app.transcript.android

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.scale
import androidx.compose.ui.graphics.drawscope.translate
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.vector.PathParser
import androidx.compose.ui.geometry.Offset
import kotlin.math.PI
import kotlin.math.cos

/** The front mark of the app icon. The one behind is the same shape, moved left. */
private const val MARK = "M898 440A264 264 0 1 0 570.6 696.3C581.2 735.7 554.8 777.9 502 809.6C470.3 829.4 483.5 870.3 523.1 866.4C744.9 846.6 898 667 898 440Z"

private fun DrawScope.quotes(mark: Path, color: Color, back: Float, front: Float) {
    val s = minOf(size.width / 772f, size.height / 690f)
    translate((size.width - 772 * s) / 2, (size.height - 690 * s) / 2) {
        scale(s, s, Offset.Zero) {
            translate(-126f, -176f) {
                translate(-244f, 0f) { drawPath(mark, color, back) }
                drawPath(mark, color, front)
            }
        }
    }
}

/** The app icon's quotation mark, one half fading in after the other. Shown while the app is working. */
@Composable
fun QuoteLoader(modifier: Modifier = Modifier, color: Color = MaterialTheme.colorScheme.primary) {
    val mark = remember { PathParser().parsePathString(MARK).toPath() }
    val time by rememberInfiniteTransition(label = "quotes").animateFloat(0f, 1f, infiniteRepeatable(tween(1800, easing = LinearEasing)), label = "time")
    Canvas(modifier) {
        fun wave(delay: Float) = (.5 - .5 * cos(2 * PI * (time - delay))).toFloat()
        quotes(mark, color, back = .12f + .38f * wave(0f), front = .2f + .8f * wave(.22f))
    }
}

@Composable
fun QuoteMark(modifier: Modifier = Modifier, color: Color = MaterialTheme.colorScheme.onPrimaryContainer) {
    val mark = remember { PathParser().parsePathString(MARK).toPath() }
    Canvas(modifier) { quotes(mark, color, back = .45f, front = 1f) }
}
