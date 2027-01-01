package app.transcript.android

import android.content.Context
import android.content.Intent
import android.os.Build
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
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ExperimentalMaterial3ExpressiveApi
import androidx.compose.material3.ExtendedFloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LargeTopAppBar
import androidx.compose.material3.MaterialExpressiveTheme
import androidx.compose.material3.MaterialShapes
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.MotionScheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.material3.toShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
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

/** Colors from the person's wallpaper where Android offers them, otherwise teal from the app icon. */
@OptIn(ExperimentalMaterial3ExpressiveApi::class)
@Composable
fun AppTheme(content: @Composable () -> Unit) {
    val context = LocalContext.current
    val isDark = isSystemInDarkTheme()
    val colors = when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> if (isDark) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        isDark -> darkColorScheme(
            primary = Color(0xFF5FDBC6), onPrimary = Color(0xFF00382F), primaryContainer = Color(0xFF005045), onPrimaryContainer = Color(0xFF7DF8E2),
            secondaryContainer = Color(0xFF23504A), onSecondaryContainer = Color(0xFFC9EBE3), background = Color(0xFF0E1513), surface = Color(0xFF0E1513),
            surfaceContainer = Color(0xFF1A211F), surfaceContainerHigh = Color(0xFF252B29), surfaceContainerHighest = Color(0xFF303634), surfaceBright = Color(0xFF343B38),
        )
        else -> lightColorScheme(
            primary = Color(0xFF006B5D), onPrimary = Color.White, primaryContainer = Color(0xFFB4F2E6), onPrimaryContainer = Color(0xFF00201B),
            secondaryContainer = Color(0xFFCDE8E1), onSecondaryContainer = Color(0xFF07201B), background = Color(0xFFF4FBF8), surface = Color(0xFFF4FBF8),
            surfaceContainer = Color(0xFFE9EFEC), surfaceContainerHigh = Color(0xFFE3EAE7), surfaceContainerHighest = Color(0xFFDDE4E1), surfaceBright = Color(0xFFF4FBF8),
        )
    }
    MaterialExpressiveTheme(colorScheme = colors, motionScheme = MotionScheme.expressive(), content = content)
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

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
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

    val page = MaterialTheme.colorScheme.surfaceContainer
    val columns = if (isWide()) 2 else 1
    val isBook = separatingFold()?.isBook == true

    Scaffold(
        modifier = Modifier.nestedScroll(scroll.nestedScrollConnection), containerColor = page,
        topBar = {
            LargeTopAppBar(title = { Text("Transcript") }, scrollBehavior = scroll, colors = TopAppBarDefaults.topAppBarColors(containerColor = page, scrolledContainerColor = page), actions = {
                IconButton({ showsMenu = true }) { Icon(painterResource(R.drawable.ic_more), "More") }
                DropdownMenu(showsMenu, { showsMenu = false }) {
                    DropdownMenuItem({ Text("Choose from files") }, { showsMenu = false; files.launch(arrayOf("video/*", "audio/*")) }, leadingIcon = { Icon(painterResource(R.drawable.ic_folder), null) })
                    DropdownMenuItem({ Text("Settings") }, { showsMenu = false; showsSettings = true })
                    DropdownMenuItem({ Text("About") }, { showsMenu = false; showsAbout = true })
                }
            })
        },
        floatingActionButton = {
            ExtendedFloatingActionButton(
                onClick = { videos.launch(arrayOf("video/*")) },
                // The button hides its text from screen readers, so the icon carries the label.
                icon = { Icon(painterResource(R.drawable.ic_add), "Choose a video") }, text = { Text("Choose a video") },
            )
        },
    ) { padding ->
        if (model.documents.isEmpty()) {
            // On a half-open phone, the message takes the right page rather than sitting in the fold.
            Row(Modifier.fillMaxSize().padding(padding)) {
                if (isBook) Spacer(Modifier.weight(1f))
                Column(Modifier.weight(1f).fillMaxHeight().padding(32.dp), Arrangement.Center, Alignment.CenterHorizontally) {
                    Box(Modifier.size(112.dp).background(MaterialTheme.colorScheme.primaryContainer, MaterialShapes.Cookie9Sided.toShape()), Alignment.Center) { QuoteMark(Modifier.size(52.dp)) }
                    Text("No transcripts yet", Modifier.padding(top = 24.dp), style = MaterialTheme.typography.headlineSmall)
                    Text("Choose a video to turn its speech into text. Everything stays on this device.", Modifier.padding(top = 8.dp).widthIn(max = 320.dp),
                        color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center)
                }
            }
        } else {
            val count = model.documents.size
            // Two even columns divide at the fold.
            LazyVerticalGrid(
                GridCells.Fixed(columns), Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = padding.calculateTopPadding() + 8.dp, bottom = padding.calculateBottomPadding() + 104.dp),
                verticalArrangement = Arrangement.spacedBy(if (columns == 1) 2.dp else 12.dp), horizontalArrangement = Arrangement.spacedBy(24.dp),
            ) {
                itemsIndexed(model.documents, key = { _, it -> it.id }) { index, document ->
                    val top = if (columns > 1 || index == 0) 24.dp else 6.dp
                    val bottom = if (columns > 1 || index == count - 1) 24.dp else 6.dp
                    DocumentCard(document, RoundedCornerShape(top, top, bottom, bottom), { model.open(document) }, { renaming = document }, { deleting = document })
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

/** One transcript. Neighbors share a group: large corners at its ends, small ones between. */
@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable
private fun DocumentCard(document: Document, shape: Shape, onOpen: () -> Unit, onRename: () -> Unit, onDelete: () -> Unit) {
    val date = remember(document.created) { DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT).format(Date(document.created)) }
    var showsActions by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier.fillMaxWidth().clip(shape).background(MaterialTheme.colorScheme.surfaceBright)
                .combinedClickable(onLongClickLabel = "More", onLongClick = { showsActions = true }, onClick = onOpen).padding(16.dp),
            Arrangement.spacedBy(16.dp), Alignment.CenterVertically,
        ) {
            Box(Modifier.size(44.dp).background(MaterialTheme.colorScheme.primaryContainer, MaterialShapes.Cookie9Sided.toShape()), Alignment.Center) { QuoteMark(Modifier.size(20.dp)) }
            Column(Modifier.weight(1f)) {
                Text(document.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(if (document.duration > 0) "$date · ${Timecode.short(document.duration)}" else date, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        DropdownMenu(showsActions, { showsActions = false }, offset = DpOffset(16.dp, 0.dp)) {
            DropdownMenuItem({ Text("Rename") }, { showsActions = false; onRename() })
            DropdownMenuItem({ Text("Delete") }, { showsActions = false; onDelete() })
        }
    }
}
