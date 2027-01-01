package app.transcript.android

import androidx.compose.foundation.layout.Box
import androidx.compose.material3.adaptive.collectFoldingFeaturesAsState
import androidx.compose.material3.adaptive.currentWindowAdaptiveInfoV2
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.layoutId
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInWindow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.round
import androidx.window.layout.FoldingFeature

/** The fold of a half-open phone, or the hinge between two screens. Nothing when the phone lies flat. */
@Composable
fun separatingFold(): FoldingFeature? = collectFoldingFeaturesAsState().value.firstOrNull { it.isSeparating }

val FoldingFeature.isBook get() = orientation == FoldingFeature.Orientation.VERTICAL

/** Wide enough for two panes: an unfolded phone, a tablet, or a phone on its side. */
@Composable
fun isWide() = currentWindowAdaptiveInfoV2().windowSizeClass.isWidthAtLeastBreakpoint(600)

/**
 * Places the video, its controls and the transcript for the shape of the window. One layout for every pose,
 * so folding the phone moves things without resetting playback, scrolling or an edit in progress.
 *
 * - Narrow: video above the transcript, controls floating at the bottom.
 * - Wide: video beside the transcript, controls floating below both.
 * - Half open like a book: video and controls on the left page, transcript on the right.
 * - Half open like a laptop: video above the fold, controls and transcript below.
 */
@Composable
fun PlayerLayout(videoShape: Float?, modifier: Modifier, video: @Composable () -> Unit, controls: @Composable () -> Unit, transcript: @Composable () -> Unit) {
    val fold = separatingFold()
    var origin by remember { mutableStateOf(IntOffset.Zero) }
    Layout({
        if (videoShape != null) Box(Modifier.layoutId("video"), propagateMinConstraints = true) { video() }
        Box(Modifier.layoutId("transcript"), propagateMinConstraints = true) { transcript() }
        Box(Modifier.layoutId("controls")) { controls() }
    }, modifier.onGloballyPositioned { origin = it.positionInWindow().round() }) { measurables, constraints ->
        val w = constraints.maxWidth; val h = constraints.maxHeight
        val edge = 16.dp.roundToPx(); val gap = 12.dp.roundToPx(); val shape = videoShape ?: 1f
        fun measurable(id: String) = measurables.firstOrNull { it.layoutId == id }
        fun measureControls(width: Int) = measurable("controls")!!.measure(Constraints(maxWidth = width.coerceIn(0, 720.dp.roundToPx()), maxHeight = h))
        fun measureVideo(maxWidth: Int, maxHeight: Int) = measurable("video")?.let {
            val width = minOf(maxWidth.toFloat(), maxHeight * shape).coerceAtLeast(0f)
            it.measure(Constraints.fixed(width.toInt(), (width / shape).toInt()))
        }
        fun measureText(width: Int, height: Int) = measurable("transcript")!!.measure(Constraints.fixed(width.coerceAtLeast(0), height.coerceAtLeast(0)))

        val before = fold?.let { if (it.isBook) it.bounds.left - origin.x else it.bounds.top - origin.y } ?: 0
        val after = fold?.let { if (it.isBook) it.bounds.right - origin.x else it.bounds.bottom - origin.y } ?: 0
        when {
            fold != null && fold.isBook && before > 0 && after < w -> {
                val page = before - gap
                val bar = measureControls(page - edge * 2)
                val picture = measureVideo(page - edge * 2, h - bar.height - gap * 3)
                val text = measureText(w - after - gap, h)
                val used = bar.height + (picture?.let { it.height + gap } ?: 0)
                val top = (h - used) / 2
                layout(w, h) {
                    picture?.placeRelative((page - picture.width) / 2, top)
                    bar.placeRelative((page - bar.width) / 2, top + used - bar.height)
                    text.placeRelative(after + gap, 0)
                }
            }
            fold != null && !fold.isBook && before > 0 && after < h -> {
                val picture = measureVideo(w - edge * 2, before - gap)
                val bar = measureControls(w - edge * 2)
                val below = after + gap + bar.height
                val text = measureText(w, h - below)
                layout(w, h) {
                    picture?.placeRelative((w - picture.width) / 2, (before - gap - picture.height) / 2)
                    bar.placeRelative((w - bar.width) / 2, after + gap)
                    text.placeRelative(0, below)
                }
            }
            w >= 600.dp.roundToPx() -> {
                val bar = measureControls(w - edge * 2)
                val pane = if (videoShape == null) 0 else (w * .42f).toInt()
                val room = h - bar.height - gap
                val picture = measureVideo(pane - edge, room)
                val text = measureText(w - pane, h)
                layout(w, h) {
                    picture?.placeRelative(edge + (pane - edge - picture.width) / 2, (room - picture.height) / 2)
                    text.placeRelative(pane, 0)
                    bar.placeRelative((w - bar.width) / 2, h - bar.height - gap)
                }
            }
            else -> {
                val bar = measureControls(w - edge * 2)
                // A tall video gets less room, to leave some for the words.
                val picture = measureVideo(w - edge * 2, (h * if (shape > 1) .42f else .36f).toInt())
                val top = picture?.let { it.height + gap / 2 } ?: 0
                val text = measureText(w, h - top)
                layout(w, h) {
                    picture?.placeRelative((w - picture.width) / 2, 0)
                    text.placeRelative(0, top)
                    bar.placeRelative((w - bar.width) / 2, h - bar.height - gap)
                }
            }
        }
    }
}
