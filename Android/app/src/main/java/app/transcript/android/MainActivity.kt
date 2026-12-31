package app.transcript.android

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.provider.DocumentsContract
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LargeTopAppBar
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.DpOffset
import androidx.compose.ui.unit.dp
import java.text.DateFormat
import java.util.Date

class MainActivity : ComponentActivity() {
    private val model: AppModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            AppTheme {
                val session = model.current
                val isWorking = session?.phase?.isWorking == true
                LaunchedEffect(isWorking) {
                    if (isWorking) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                if (session == null) HomeScreen(model) else {
                    BackHandler { model.close() }
                    androidx.compose.runtime.key(session) { EditorScreen(model, session) }
                }
                model.problem?.let { message ->
                    AlertDialog(onDismissRequest = { model.problem = null }, text = { Text(message) },
                        confirmButton = { TextButton({ model.problem = null }) { Text("OK") } })
                }
            }
        }
    }

    override fun onStop() {
        super.onStop()
        model.saveAll()
        if (!isChangingConfigurations) model.releaseModel()
    }
}

/** Teal, from the app icon. */
@Composable
fun AppTheme(content: @Composable () -> Unit) {
    val colors = if (isSystemInDarkTheme()) darkColorScheme(
        primary = Color(0xFF5FDBC6), onPrimary = Color(0xFF00382F), primaryContainer = Color(0xFF005045), onPrimaryContainer = Color(0xFF7DF8E2),
        secondaryContainer = Color(0xFF23504A), onSecondaryContainer = Color(0xFFC9EBE3),
    ) else lightColorScheme(
        primary = Color(0xFF006B5D), onPrimary = Color.White, primaryContainer = Color(0xFFB4F2E6), onPrimaryContainer = Color(0xFF00201B),
        secondaryContainer = Color(0xFFCDE8E1), onSecondaryContainer = Color(0xFF07201B),
    )
    MaterialTheme(colorScheme = colors, content = content)
}

/** The system's file picker, opened at the device's videos. */
private object OpenVideo : ActivityResultContracts.OpenDocument() {
    override fun createIntent(context: Context, input: Array<String>): Intent = super.createIntent(context, input)
        .putExtra(DocumentsContract.EXTRA_INITIAL_URI, DocumentsContract.buildRootUri("com.android.providers.media.documents", "videos_root"))
}

@Composable
fun RenameDialog(title: String, onClose: () -> Unit, onRename: (String) -> Unit) {
    var name by remember { mutableStateOf(TextFieldValue(title, TextRange(0, title.length))) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    AlertDialog(
        onDismissRequest = onClose, title = { Text("Rename") },
        text = { OutlinedTextField(name, { name = it }, Modifier.focusRequester(focus), singleLine = true) },
        confirmButton = { TextButton({ onRename(name.text); onClose() }, enabled = name.text.isNotBlank()) { Text("Rename") } },
        dismissButton = { TextButton(onClose) { Text("Cancel") } },
    )
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
private fun HomeScreen(model: AppModel) {
    // Not the photo picker: it hides the file's name, which the transcript is named after.
    val videos = rememberLauncherForActivityResult(OpenVideo) { if (it != null) model.import(it) }
    val files = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { if (it != null) model.import(it) }
    val scroll = TopAppBarDefaults.exitUntilCollapsedScrollBehavior()
    var showsMenu by remember { mutableStateOf(false) }
    var showsAbout by remember { mutableStateOf(false) }
    var showsSettings by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<Document?>(null) }
    var renaming by remember { mutableStateOf<Document?>(null) }

    Scaffold(
        modifier = Modifier.nestedScroll(scroll.nestedScrollConnection),
        topBar = {
            LargeTopAppBar(title = { Text("Transcript") }, scrollBehavior = scroll, actions = {
                IconButton({ files.launch(arrayOf("video/*", "audio/*")) }) { Icon(painterResource(R.drawable.ic_folder), "Choose from files") }
                IconButton({ showsMenu = true }) { Icon(painterResource(R.drawable.ic_more), "More") }
                DropdownMenu(showsMenu, { showsMenu = false }) {
                    DropdownMenuItem({ Text("Settings") }, { showsMenu = false; showsSettings = true })
                    DropdownMenuItem({ Text("About") }, { showsMenu = false; showsAbout = true })
                }
            })
        },
        floatingActionButton = {
            ExtendedFloatingActionButton(
                onClick = { videos.launch(arrayOf("video/*")) },
                icon = { Icon(painterResource(R.drawable.ic_add), null) }, text = { Text("Choose a video") },
            )
        },
    ) { padding ->
        if (model.documents.isEmpty()) {
            Column(Modifier.fillMaxSize().padding(padding).padding(32.dp), Arrangement.Center, Alignment.CenterHorizontally) {
                Text("No transcripts yet", style = MaterialTheme.typography.titleLarge)
                Text("Choose a video to turn its speech into text. Everything stays on this device.", Modifier.padding(top = 8.dp),
                    color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
            }
        } else {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = androidx.compose.foundation.layout.PaddingValues(
                top = padding.calculateTopPadding(), bottom = padding.calculateBottomPadding() + 96.dp)) {
                items(model.documents, key = { it.id }) { document ->
                    val date = remember(document.created) { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(document.created)) }
                    var showsActions by remember { mutableStateOf(false) }
                    Box {
                        ListItem(
                            headlineContent = { Text(document.title, maxLines = 2, overflow = TextOverflow.Ellipsis) },
                            supportingContent = { Text(if (document.duration > 0) "$date · ${Timecode.short(document.duration)}" else date) },
                            modifier = Modifier.combinedClickable(onLongClickLabel = "More", onLongClick = { showsActions = true }) { model.open(document) },
                        )
                        DropdownMenu(showsActions, { showsActions = false }, offset = DpOffset(16.dp, 0.dp)) {
                            DropdownMenuItem({ Text("Rename") }, { showsActions = false; renaming = document })
                            DropdownMenuItem({ Text("Delete") }, { showsActions = false; deleting = document })
                        }
                    }
                }
            }
        }
    }
    renaming?.let { document -> RenameDialog(document.title, { renaming = null }) { model.rename(document, it) } }
    deleting?.let { document ->
        AlertDialog(
            onDismissRequest = { deleting = null }, title = { Text("Delete “${document.title}”?") },
            text = { Text("This can’t be undone. Your original video isn’t affected.") },
            confirmButton = { TextButton({ model.delete(document); deleting = null }) { Text("Delete") } },
            dismissButton = { TextButton({ deleting = null }) { Text("Cancel") } },
        )
    }
    if (showsSettings) {
        AlertDialog(
            onDismissRequest = { showsSettings = false }, title = { Text("Settings") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(20.dp)) {
                    Row(Modifier.fillMaxWidth().toggleable(model.autocorrects, role = Role.Switch, onValueChange = model::setAutocorrect), verticalAlignment = Alignment.CenterVertically) {
                        Column(Modifier.weight(1f).padding(end = 16.dp)) {
                            Text("Autocorrect", style = MaterialTheme.typography.titleMedium, color = MaterialTheme.colorScheme.onSurface)
                            Text("Tidies new transcripts: removes “um” and accidental repeats, and fixes missing capitals. You can restore any line to exactly what was heard.")
                        }
                        Switch(model.autocorrects, null)
                    }
                    if (model.isModelInstalled) TextButton({ model.removeModel() }, contentPadding = androidx.compose.foundation.layout.PaddingValues(0.dp)) { Text("Remove speech model (${Model.size / 1_000_000} MB)") }
                }
            },
            confirmButton = { TextButton({ showsSettings = false }) { Text("Done") } },
        )
    }
    if (showsAbout) {
        val context = LocalContext.current
        val licenses = remember { context.assets.open("licenses.txt").bufferedReader().readText() }
        AlertDialog(
            onDismissRequest = { showsAbout = false }, title = { Text("About Transcript") },
            text = { LazyColumn { items(licenses.split("\n\n")) { Text(it, Modifier.padding(bottom = 12.dp), style = MaterialTheme.typography.bodySmall) } } },
            confirmButton = { TextButton({ showsAbout = false }) { Text("Done") } },
        )
    }
}
