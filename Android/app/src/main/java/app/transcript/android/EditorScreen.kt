package app.transcript.android

import android.content.ClipData
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.annotation.OptIn
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.isImeVisible
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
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
import kotlinx.coroutines.delay
import java.io.File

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
        bottomBar = {
            if (mediaIsMissing) {
                Surface(tonalElevation = 3.dp) {
                    Text("The original recording can’t be found. You can still edit and share the transcript.", Modifier.fillMaxWidth().navigationBarsPadding().padding(16.dp))
                }
            } else if (length > 0) {
                Surface(tonalElevation = 3.dp) {
                    Row(Modifier.fillMaxWidth().navigationBarsPadding().imePadding().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                        IconButton({
                            if (isPlaying) player.pause() else { focus.clearFocus(); if (player.playbackState == Player.STATE_ENDED) player.seekTo(0); player.play() }
                        }) { Icon(painterResource(if (isPlaying) R.drawable.ic_pause else R.drawable.ic_play), if (isPlaying) "Pause" else "Play") }
                        Slider(position.toFloat().coerceIn(0f, length.toFloat()), { seek(it.toLong()) }, Modifier.weight(1f).semantics { contentDescription = "Playback position" },
                            valueRange = 0f..length.toFloat())
                        Text("${Timecode.short(position / 1000.0)} / ${Timecode.short(length / 1000.0)}", Modifier.padding(horizontal = 12.dp), style = MaterialTheme.typography.labelMedium)
                    }
                }
            }
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)) {
            val shape = videoShape
            // The keyboard and a video leave no room for the text being edited.
            if (shape != null && !WindowInsets.isImeVisible) {
                Box(Modifier.fillMaxWidth().heightIn(max = 260.dp).background(Color.Black), Alignment.Center) {
                    AndroidView({ PlayerView(it).apply { useController = false; this.player = player } }, Modifier.aspectRatio(shape))
                }
            }
            if (transcript.cues.isNotEmpty() && phase == Phase.Idle) {
                LazyColumn(Modifier.fillMaxSize(), list, contentPadding = PaddingValues(vertical = 8.dp)) {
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
        title = { Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
        navigationIcon = { IconButton(onBack) { Icon(painterResource(R.drawable.ic_back), "Back") } },
        actions = {
            if (hasText) {
                IconButton({ model.undo(session) }, enabled = session.undo.isNotEmpty()) { Icon(painterResource(R.drawable.ic_undo), "Undo") }
                IconButton({ model.redo(session) }, enabled = session.redo.isNotEmpty()) { Icon(painterResource(R.drawable.ic_redo), "Redo") }
            }
            IconButton({ showsMenu = true }) { Icon(painterResource(R.drawable.ic_more), "More") }
            DropdownMenu(showsMenu, { showsMenu = false }) {
                if (hasText) {
                    for (format in ExportFormat.entries) DropdownMenuItem({ Text("Share ${format.label}") }, { showsMenu = false; share(format) })
                    HorizontalDivider()
                    for (format in ExportFormat.entries) DropdownMenuItem({ Text("Save ${format.label}") }, { showsMenu = false; saving = format; save.launch("$title.${format.extension}") })
                    HorizontalDivider()
                    DropdownMenuItem({ Text("Autocorrect transcript") }, { showsMenu = false; model.autocorrect(session) })
                    DropdownMenuItem({ Text(if (showsTimes) "Hide times" else "Show times") }, { showsMenu = false; setShowsTimes(!showsTimes) })
                }
                DropdownMenuItem({ Text("Rename") }, { showsMenu = false; isRenaming = true })
                if (!session.phase.isWorking && session.document.isTranscribed) DropdownMenuItem({ Text("Transcribe again") }, { showsMenu = false; model.transcribe(session) })
            }
        },
    )
    if (isRenaming) {
        var name by remember { mutableStateOf(title) }
        AlertDialog(
            onDismissRequest = { isRenaming = false }, title = { Text("Rename") }, text = { OutlinedTextField(name, { name = it }, singleLine = true) },
            confirmButton = { TextButton({ model.rename(session, name); isRenaming = false }) { Text("Rename") } },
            dismissButton = { TextButton({ isRenaming = false }) { Text("Cancel") } },
        )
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
    val background = if (isActive) MaterialTheme.colorScheme.primaryContainer else Color.Transparent
    val style = MaterialTheme.typography.bodyLarge.copy(color = if (isActive) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurface)
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp).clip(RoundedCornerShape(12.dp)).background(background)) {
        if (showsTime) {
            Text(
                (if (cue.startIsEstimated) "~" else "") + Timecode.short(cue.start),
                Modifier.clickable(onClickLabel = "Play from here", onClick = onPlay).width(64.dp).padding(vertical = 12.dp).padding(end = 8.dp),
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.End, maxLines = 1,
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

/** Everything between choosing a file and having a transcript. */
@Composable
private fun Status(model: AppModel, session: Session) {
    val phase = session.phase
    Column(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxWidth().padding(24.dp), Arrangement.spacedBy(16.dp), Alignment.CenterHorizontally) {
            when (phase) {
                Phase.Idle, Phase.NoSpeech -> {
                    if (phase == Phase.NoSpeech || session.document.isTranscribed) Text("No speech found.")
                    Button({ model.transcribe(session) }) { Text(if (session.document.isTranscribed) "Try again" else "Transcribe") }
                }
                Phase.NeedsModel -> {
                    Text("${Model.NAME} needs to be downloaded once. After that, everything works offline. It understands English and 24 other European languages.", textAlign = TextAlign.Center)
                    Button({ model.downloadAndTranscribe(session) }) { Text("Download (${Model.size / 1_000_000} MB)") }
                }
                is Phase.Failed -> {
                    Text(phase.message, textAlign = TextAlign.Center)
                    // Files already downloaded are kept, so this carries on from there.
                    Button({ if (model.isModelInstalled) model.transcribe(session) else model.downloadAndTranscribe(session) }) { Text("Try again") }
                }
                is Phase.Downloading -> Progress("Downloading ${Model.NAME}…", phase.fraction)
                is Phase.Preparing -> Progress("Preparing audio…", phase.fraction)
                Phase.Waiting -> Progress("Waiting for another transcription…", null)
                Phase.Loading -> Progress("Loading ${Model.NAME}…", null)
                is Phase.Transcribing -> Progress("Transcribing…", phase.fraction)
            }
            if (phase.isWorking) TextButton({ model.cancel(session) }) { Text("Cancel") }
        }
        val preview = session.preview
        val list = rememberLazyListState()
        LaunchedEffect(preview.size) { if (preview.isNotEmpty()) list.animateScrollToItem(preview.size - 1) }
        LazyColumn(Modifier.fillMaxSize(), list) {
            itemsIndexed(preview) { i, cue ->
                Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp).clip(RoundedCornerShape(12.dp))
                    .background(if (i == preview.lastIndex) MaterialTheme.colorScheme.primaryContainer else Color.Transparent).padding(vertical = 11.dp)) {
                    Text(Timecode.short(cue.start), Modifier.width(64.dp).padding(end = 8.dp), color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.End, style = MaterialTheme.typography.bodyMedium)
                    Text(cue.text, Modifier.weight(1f).padding(horizontal = 8.dp))
                }
            }
        }
    }
}

@Composable
private fun Progress(label: String, fraction: Double?) {
    Text(if (fraction != null) "$label ${(fraction * 100).toInt()}%" else label)
    if (fraction != null) LinearProgressIndicator({ fraction.toFloat() }, Modifier.fillMaxWidth()) else LinearProgressIndicator(Modifier.fillMaxWidth())
}
