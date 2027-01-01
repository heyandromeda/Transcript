package app.transcript.android

import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.view.LayoutInflater
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilledIconButton
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Slider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.FileProvider
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.Tracks
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import java.io.File
import kotlinx.coroutines.delay

/** The line being typed in, and where the cursor should start. */
private data class Editing(val id: String, val offset: Int)

@OptIn(UnstableApi::class)
@kotlin.OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun EditorScreen(model: AppModel, session: Session) {
    val context = LocalContext.current
    val focus = LocalFocusManager.current
    val document = session.document
    val transcript = document.transcript
    val phase = session.phase

    val player = remember { ExoPlayer.Builder(context).setHandleAudioBecomingNoisy(true).build() }
    var isPlaying by remember { mutableStateOf(false) }
    var position by remember { mutableLongStateOf(0L) }
    var length by remember { mutableLongStateOf(0L) }
    var videoShape by remember { mutableStateOf<Float?>(null) }
    var mediaIsMissing by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<Editing?>(null) }
    var showsTimes by rememberSaveable { mutableStateOf(true) }

    DisposableEffect(player) {
        val listener = object : Player.Listener {
            override fun onIsPlayingChanged(value: Boolean) { isPlaying = value }
            // The size is only reported once there's somewhere to draw, so the track decides whether to show the video.
            override fun onTracksChanged(tracks: Tracks) {
                val format = tracks.groups.firstOrNull { it.type == C.TRACK_TYPE_VIDEO }?.getTrackFormat(0) ?: return
                if (format.width <= 0 || format.height <= 0) return
                val shape = format.width * format.pixelWidthHeightRatio / format.height
                videoShape = if (format.rotationDegrees % 180 == 0) shape else 1 / shape
            }
            override fun onVideoSizeChanged(size: VideoSize) { if (size.height > 0) videoShape = size.width * size.pixelWidthHeightRatio / size.height }
            override fun onPlaybackStateChanged(state: Int) { if (state == Player.STATE_READY) length = player.duration.coerceAtLeast(0) }
            override fun onPlayerError(error: PlaybackException) { mediaIsMissing = true }
        }
        player.addListener(listener)
        player.setMediaItem(MediaItem.fromUri(Uri.parse(document.uri)))
        player.prepare()
        onDispose { player.release() }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { player.pause() }
    LaunchedEffect(isPlaying) { while (true) { position = player.currentPosition; if (!isPlaying) break; delay(50) } }

    fun seek(ms: Long) { player.seekTo(ms); position = ms }

    val active = transcript.cueAt(position / 1000.0 + 0.02)?.id
    val list = rememberLazyListState()
    LaunchedEffect(active, isPlaying) {
        // Follows playback, but never moves text away from someone typing.
        val i = active?.let(transcript::indexOf) ?: return@LaunchedEffect
        if (!isPlaying || editing != null) return@LaunchedEffect
        val visible = list.layoutInfo.visibleItemsInfo
        if (visible.none { it.index == i } || visible.lastOrNull()?.index == i) list.animateScrollToItem((i - 1).coerceAtLeast(0))
    }

    Scaffold(
        topBar = { EditorBar(model, session, showsTimes, { showsTimes = it }) { focus.clearFocus(); model.close() } },
    ) { padding ->
        val shape = videoShape
        // The keyboard and a video leave a narrow screen no room for the text being edited.
        val hidesVideo = WindowInsets.isImeVisible && !isWide()
        PlayerLayout(
            shape.takeUnless { hidesVideo }, Modifier.fillMaxSize().padding(padding).consumeWindowInsets(padding).imePadding(),
            video = {
                AndroidView({ (LayoutInflater.from(it).inflate(R.layout.player, null) as PlayerView).apply { this.player = player } }, Modifier.clip(MaterialTheme.shapes.extraLarge))
            },
            controls = {
                if (mediaIsMissing) {
                    Surface(shape = MaterialTheme.shapes.large, color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                        Text("The original recording can’t be found. You can still edit and share the transcript.", Modifier.padding(16.dp))
                    }
                } else if (length > 0) {
                    Surface(shape = CircleShape, color = MaterialTheme.colorScheme.surfaceContainerHigh, shadowElevation = 3.dp) {
                        Row(Modifier.fillMaxWidth().padding(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            FilledIconButton({
                                if (isPlaying) player.pause() else { focus.clearFocus(); if (player.playbackState == Player.STATE_ENDED) player.seekTo(0); player.play() }
                            }, Modifier.size(48.dp)) { Icon(painterResource(if (isPlaying) R.drawable.ic_pause else R.drawable.ic_play), if (isPlaying) "Pause" else "Play") }
                            Slider(position.toFloat().coerceIn(0f, length.toFloat()), { seek(it.toLong()) }, Modifier.weight(1f).padding(start = 12.dp).semantics { contentDescription = "Playback position" },
                                valueRange = 0f..length.toFloat())
                            Text("${Timecode.short(position / 1000.0)} / ${Timecode.short(length / 1000.0)}", Modifier.padding(horizontal = 12.dp), style = MaterialTheme.typography.labelLarge)
                        }
                    }
                }
            },
        ) {
            if (transcript.cues.isNotEmpty() && phase == Phase.Idle) {
                LazyColumn(Modifier.fillMaxSize().fadeUnderControls(), list, contentPadding = PaddingValues(top = 4.dp, bottom = if (separatingFold() == null) 104.dp else 16.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    itemsIndexed(transcript.cues, key = { _, cue -> cue.id }) { index, cue ->
                        CueRow(
                            cue, isActive = cue.id == active, showsTime = showsTimes, isFirst = index == 0, cursor = editing?.takeIf { it.id == cue.id }?.offset,
                            onPlay = { seek((cue.start * 1000).toLong()); player.play() },
                            onEdit = { editing = Editing(cue.id, cue.text.length); if (!isPlaying) seek((cue.start * 1000).toLong()) },
                            onType = { model.type(session, cue.id, it) },
                            onSplit = { offset -> model.split(session, cue.id, offset)?.let { editing = Editing(it, 0) } },
                            onMerge = { model.mergeUp(session, cue.id)?.let { (id, at) -> if (editing != null) editing = Editing(id, at) } },
                            onDelete = { if (editing?.id == cue.id) editing = null; model.deleteCue(session, cue.id) },
                            onRestore = { editing = null; model.restore(session, cue.id) },
                            onDone = { if (editing?.id == cue.id) editing = null },
                        )
                    }
                }
            } else Status(model, session)
        }
    }
}

@kotlin.OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
@Composable
private fun EditorBar(model: AppModel, session: Session, showsTimes: Boolean, setShowsTimes: (Boolean) -> Unit, onBack: () -> Unit) {
    val context = LocalContext.current
    var showsMenu by remember { mutableStateOf(false) }
    var isRenaming by remember { mutableStateOf(false) }
    var isExporting by remember { mutableStateOf(false) }
    var exportFormat by rememberSaveable { mutableStateOf(ExportFormat.entries.first()) }
    var saving by remember { mutableStateOf<ExportFormat?>(null) }
    val title = session.document.title
    val hasText = session.document.transcript.cues.isNotEmpty() && !session.phase.isWorking

    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("*/*")) { uri ->
        val format = saving ?: return@rememberLauncherForActivityResult
        if (uri != null) runCatching {
            context.contentResolver.openOutputStream(uri, "wt")!!.use { it.write(format.render(session.document.transcript, title).toByteArray()) }
        }.onFailure { model.problem = "The transcript couldn’t be saved there." }
    }

    fun share(format: ExportFormat) {
        runCatching {
            val folder = File(context.cacheDir, "exports").apply { deleteRecursively(); mkdirs() }
            val file = File(folder, title.replace(Regex("[/\\\\:*?\"<>|\\p{Cntrl}]"), "-").take(100) + "." + format.extension)
            file.writeText(format.render(session.document.transcript, title))
            val uri = FileProvider.getUriForFile(context, context.packageName + ".files", file)
            val intent = Intent(Intent.ACTION_SEND).setType(format.mime).putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            intent.clipData = ClipData.newRawUri(null, uri)
            context.startActivity(Intent.createChooser(intent, null))
        }.onFailure { model.problem = "The transcript couldn’t be shared." }
    }

    TopAppBar(
        title = { Text(title, Modifier.clip(RoundedCornerShape(8.dp)).clickable(onClickLabel = "Rename") { isRenaming = true }, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        navigationIcon = { IconButton(onBack) { Icon(painterResource(R.drawable.ic_back), "Back") } },
        actions = {
            // Only once there's something to undo, so an untouched transcript stays calm.
            if (hasText && (session.undo.isNotEmpty() || session.redo.isNotEmpty())) {
                IconButton({ model.undo(session) }, enabled = session.undo.isNotEmpty()) { Icon(painterResource(R.drawable.ic_undo), "Undo") }
                IconButton({ model.redo(session) }, enabled = session.redo.isNotEmpty()) { Icon(painterResource(R.drawable.ic_redo), "Redo") }
            }
            if (hasText) IconButton({ isExporting = true }) { Icon(painterResource(R.drawable.ic_share), "Export") }
            IconButton({ showsMenu = true }) { Icon(painterResource(R.drawable.ic_more), "More") }
            DropdownMenu(showsMenu, { showsMenu = false }) {
                if (hasText) {
                    DropdownMenuItem({ Text("Autocorrect transcript") }, { showsMenu = false; model.autocorrect(session) })
                    DropdownMenuItem({ Text(if (showsTimes) "Hide times" else "Show times") }, { showsMenu = false; setShowsTimes(!showsTimes) })
                }
                DropdownMenuItem({ Text("Rename") }, { showsMenu = false; isRenaming = true })
                if (!session.phase.isWorking && session.document.isTranscribed) DropdownMenuItem({ Text("Transcribe again") }, { showsMenu = false; model.transcribe(session) })
            }
        },
    )
    if (isRenaming) RenameDialog(title, { isRenaming = false }) { model.rename(session, it) }
    // On a half-open phone the sheet stays on the right page, clear of the fold.
    val page = separatingFold()?.takeIf { it.isBook }?.let { with(LocalDensity.current) { it.bounds.right.toDp() } } ?: 0.dp
    if (isExporting) ModalBottomSheet({ isExporting = false }, Modifier.padding(start = page)) {
        Column(Modifier.padding(start = 24.dp, end = 24.dp, bottom = 24.dp)) {
            Text("Export", style = MaterialTheme.typography.headlineSmall)
            FlowRow(Modifier.padding(vertical = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for (format in ExportFormat.entries) FilterChip(format == exportFormat, { exportFormat = format }, { Text(format.label) })
            }
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FilledTonalButton({ isExporting = false; saving = exportFormat; save.launch("$title.${exportFormat.extension}") }, Modifier.weight(1f)) { Text("Save") }
                Button({ isExporting = false; share(exportFormat) }, Modifier.weight(1f)) { Text("Share") }
            }
        }
    }
}

@kotlin.OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
private fun CueRow(
    cue: Cue, isActive: Boolean, showsTime: Boolean, isFirst: Boolean, cursor: Int?,
    onPlay: () -> Unit, onEdit: () -> Unit, onType: (String) -> Unit, onSplit: (Int) -> Unit, onMerge: () -> Unit,
    onDelete: () -> Unit, onRestore: () -> Unit, onDone: () -> Unit,
) {
    var showsMenu by remember { mutableStateOf(false) }
    val background by animateColorAsState(if (isActive) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0f), label = "line")
    val style = MaterialTheme.typography.bodyLarge.copy(color = if (isActive) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurface)
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp).clip(RoundedCornerShape(16.dp)).background(background)) {
        if (showsTime) {
            Text(
                (if (cue.startIsEstimated) "~" else "") + Timecode.short(cue.start),
                Modifier.clickable(onClickLabel = "Play from here", onClick = onPlay).width(64.dp).padding(vertical = 12.dp).padding(end = 8.dp),
                style = MaterialTheme.typography.bodyMedium, color = if (isActive) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.End, maxLines = 1,
            )
        }
        Box(Modifier.weight(1f)) {
            if (cursor != null) CueField(cue, cursor, style, isFirst, onType, onSplit, onMerge, onDone)
            else Text(cue.text, Modifier.fillMaxWidth().combinedClickable(onClickLabel = "Edit", onLongClickLabel = "More", onLongClick = { showsMenu = true }, onClick = onEdit)
                .padding(horizontal = 8.dp, vertical = 11.dp), style = style)
            DropdownMenu(showsMenu, { showsMenu = false }) {
                if (!isFirst) DropdownMenuItem({ Text("Merge with line above") }, { showsMenu = false; onMerge() })
                if (cue.isEdited) DropdownMenuItem({ Text("Restore recognized text") }, { showsMenu = false; onRestore() })
                DropdownMenuItem({ Text("Delete line") }, { showsMenu = false; onDelete() })
            }
        }
    }
}

/** Invisible first character. On-screen keyboards don't report Delete at the start of a field, but they do delete this. */
private const val GUARD = "\u200B"

@Composable
private fun CueField(cue: Cue, cursor: Int, style: androidx.compose.ui.text.TextStyle, isFirst: Boolean,
                     onType: (String) -> Unit, onSplit: (Int) -> Unit, onMerge: () -> Unit, onDone: () -> Unit) {
    val requester = remember { FocusRequester() }
    var hadFocus by remember { mutableStateOf(false) }
    var value by remember(cue.id, cursor) { mutableStateOf(TextFieldValue(GUARD + cue.text, TextRange(cursor.coerceIn(0, cue.text.length) + 1))) }
    // Undo, redo and restore change the text from outside.
    if (value.text != GUARD + cue.text) value = TextFieldValue(GUARD + cue.text, TextRange(value.selection.end.coerceIn(1, cue.text.length + 1)))
    LaunchedEffect(cue.id, cursor) { requester.requestFocus() }
    BasicTextField(
        value,
        { new ->
            val text = new.text.replace(GUARD, "")
            val newline = text.indexOf('\n')
            when {
                newline >= 0 && text.length == cue.text.length + 1 -> onSplit(newline)
                !new.text.startsWith(GUARD) && text == cue.text -> if (!isFirst) onMerge()
                else -> {
                    // Pasted line breaks become spaces: a line is one cue.
                    val clean = text.replace('\n', ' ')
                    val shift = if (new.text.startsWith(GUARD)) 0 else 1
                    value = new.copy(text = GUARD + clean, selection = TextRange((new.selection.start + shift).coerceIn(1, clean.length + 1), (new.selection.end + shift).coerceIn(1, clean.length + 1)))
                    onType(clean)
                }
            }
        },
        Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 11.dp).focusRequester(requester)
            .onFocusChanged { if (hadFocus && !it.isFocused) onDone(); hadFocus = it.isFocused }.semantics { contentDescription = "Transcript line" },
        textStyle = style, cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
    )
}

/** Lines fade out before they pass under the floating controls. On a half-open phone nothing floats over them. */
@Composable
private fun Modifier.fadeUnderControls(): Modifier {
    val surface = MaterialTheme.colorScheme.surface
    if (separatingFold() != null) return this
    return drawWithContent {
        drawContent()
        val top = size.height - 104.dp.toPx()
        drawRect(Brush.verticalGradient(listOf(surface.copy(alpha = 0f), surface), top, size.height - 48.dp.toPx()), Offset(0f, top))
    }
}

/** Everything between choosing a file and having a transcript. */
@Composable
private fun Status(model: AppModel, session: Session) {
    val phase = session.phase
    val preview = session.preview
    if (phase.isWorking && preview.isNotEmpty()) {
        Column(Modifier.fillMaxSize()) {
            Row(Modifier.fillMaxWidth().padding(start = 24.dp, end = 16.dp, bottom = 8.dp), Arrangement.spacedBy(16.dp), Alignment.CenterVertically) {
                QuoteLoader(Modifier.size(36.dp))
                Text(phase.label + phase.percent, Modifier.weight(1f), style = MaterialTheme.typography.titleMedium)
                TextButton({ model.cancel(session) }) { Text("Cancel") }
            }
            val list = rememberLazyListState()
            LaunchedEffect(preview.size) { list.animateScrollToItem(preview.size - 1) }
            LazyColumn(Modifier.fillMaxSize().fadeUnderControls(), list, contentPadding = PaddingValues(bottom = 104.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                itemsIndexed(preview) { i, cue ->
                    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp).clip(RoundedCornerShape(16.dp))
                        .background(if (i == preview.lastIndex) MaterialTheme.colorScheme.primaryContainer else Color.Transparent).padding(vertical = 11.dp)) {
                        Text(Timecode.short(cue.start), Modifier.width(64.dp).padding(end = 8.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.End, style = MaterialTheme.typography.bodyMedium)
                        Text(cue.text, Modifier.weight(1f).padding(horizontal = 8.dp))
                    }
                }
            }
        }
        return
    }
    Column(Modifier.fillMaxSize().padding(horizontal = 32.dp).padding(bottom = 88.dp), Arrangement.spacedBy(16.dp, Alignment.CenterVertically), Alignment.CenterHorizontally) {
        when (phase) {
            Phase.Idle, Phase.NoSpeech -> {
                if (phase == Phase.NoSpeech || session.document.isTranscribed) Text("No speech found.")
                Button({ model.transcribe(session) }) { Text(if (session.document.isTranscribed) "Try again" else "Transcribe") }
            }
            Phase.NeedsModel -> {
                Text("${Model.NAME} needs to be downloaded once. After that, everything works offline. It understands English and 24 other European languages.", Modifier.widthIn(max = 420.dp), textAlign = TextAlign.Center)
                Button({ model.downloadAndTranscribe(session) }) { Text("Download (${Model.size / 1_000_000} MB)") }
            }
            is Phase.Failed -> {
                Text(phase.message, textAlign = TextAlign.Center)
                // Files already downloaded are kept, so this carries on from there.
                Button({ if (model.isModelInstalled) model.transcribe(session) else model.downloadAndTranscribe(session) }) { Text("Try again") }
            }
            else -> {
                QuoteLoader(Modifier.size(96.dp))
                Text(phase.label + phase.percent, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
                FilledTonalButton({ model.cancel(session) }) { Text("Cancel") }
            }
        }
    }
}

private val Phase.label get() = when (this) {
    is Phase.Downloading -> "Downloading ${Model.NAME}…"
    is Phase.Preparing -> "Preparing audio…"
    Phase.Waiting -> "Waiting for another transcription…"
    Phase.Loading -> "Loading ${Model.NAME}…"
    is Phase.Transcribing -> "Transcribing…"
    else -> ""
}

/** Shown only when the real progress is known. */
private val Phase.percent get() = when (this) {
    is Phase.Downloading -> fraction
    is Phase.Preparing -> fraction
    is Phase.Transcribing -> fraction
    else -> null
}?.let { " ${(it * 100).toInt()}%" } ?: ""
