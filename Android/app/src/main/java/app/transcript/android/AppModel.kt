package app.transcript.android

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.text.DateFormat
import java.util.Date

/** Names an app or the system made up, such as "export_1798748098526", which mean nothing to a person. */
fun isGenerated(name: String) = Regex(
    "(export|video|trim|tmp|file)?[-_. ]?[0-9]{5,}|[0-9]+|[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}|export|trim|tmp", RegexOption.IGNORE_CASE,
).matches(name)

sealed interface Phase {
    data object Idle : Phase
    data object NeedsModel : Phase
    data class Downloading(val fraction: Double) : Phase
    data class Preparing(val fraction: Double) : Phase
    data object Waiting : Phase
    data object Loading : Phase
    data class Transcribing(val fraction: Double) : Phase
    data object NoSpeech : Phase
    data class Failed(val message: String) : Phase

    val isWorking get() = this is Downloading || this is Preparing || this == Waiting || this == Loading || this is Transcribing
}

/** One transcript that is open or being worked on. */
class Session(document: Document) {
    var document by mutableStateOf(document)
    var phase by mutableStateOf<Phase>(Phase.Idle)
    var preview by mutableStateOf<List<Cue>>(emptyList())
    val undo = mutableStateListOf<Transcript>()
    val redo = mutableStateListOf<Transcript>()
    var job: Job? = null
    var saving: Job? = null
    var lastTyping = 0L
}

class AppModel(app: Application) : AndroidViewModel(app) {
    private val store = Store(app)
    private val sessions = HashMap<String, Session>()
    private val work = Mutex()
    private var recognizer: Recognizer? = null

    val documents = mutableStateListOf<Document>()
    var current by mutableStateOf<Session?>(null)
        private set
    var problem by mutableStateOf<String?>(null)

    private val preferences = app.getSharedPreferences("settings", android.content.Context.MODE_PRIVATE)
    var autocorrects by mutableStateOf(preferences.getBoolean("autocorrect", false))
        private set

    fun setAutocorrect(on: Boolean) {
        autocorrects = on
        preferences.edit().putBoolean("autocorrect", on).apply()
    }

    var isModelInstalled by mutableStateOf(Model.isInstalled(app))
        private set

    init { documents.addAll(store.loadAll()) }

    // Library

    /** Shows the new transcript at once, named after the file, then starts working. */
    fun import(uri: Uri) {
        val app = getApplication<Application>()
        // Keeps access to the media after a restart. Not every app that shares a file allows it.
        runCatching { app.contentResolver.takePersistableUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION) }
        val name = runCatching {
            app.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
        }.getOrNull() ?: uri.lastPathSegment ?: "Transcript"
        val base = name.substringBeforeLast('.').ifBlank { name }
        val title = if (isGenerated(base)) "Video, " + DateFormat.getDateInstance(DateFormat.MEDIUM).format(Date()) else base
        val document = Document(title = title, uri = uri.toString())
        documents.add(0, document)
        val session = Session(document)
        sessions[document.id] = session
        save(session)
        current = session
        transcribe(session)
    }

    fun open(document: Document) { current = sessions.getOrPut(document.id) { Session(document) } }

    fun close() {
        current?.let { if (!it.phase.isWorking) { saveNow(it); sessions.remove(it.document.id) } }
        current = null
    }

    fun delete(document: Document) {
        sessions.remove(document.id)?.let { it.job?.cancel(); it.saving?.cancel() }
        documents.removeAll { it.id == document.id }
        store.delete(document.id)
        runCatching { getApplication<Application>().contentResolver.releasePersistableUriPermission(Uri.parse(document.uri), Intent.FLAG_GRANT_READ_URI_PERMISSION) }
    }

    fun rename(document: Document, title: String) = rename(sessions.getOrPut(document.id) { Session(document) }, title)

    fun rename(session: Session, title: String) { if (title.isNotBlank()) update(session, session.document.copy(title = title.trim())) }

    private fun update(session: Session, document: Document) {
        session.document = document
        val i = documents.indexOfFirst { it.id == document.id }
        if (i < 0) return // Deleted while a transcription was finishing.
        documents[i] = document
        save(session)
    }

    /** Typing changes the text many times a second; one save covers them all. */
    private fun save(session: Session) {
        session.saving?.cancel()
        session.saving = viewModelScope.launch {
            delay(400)
            val document = session.document
            runCatching { withContext(Dispatchers.IO) { store.save(document) } }.onFailure { if (it !is CancellationException) problem = "The transcript couldn’t be saved." }
        }
    }

    private fun saveNow(session: Session) {
        if (session.saving?.isActive != true) return
        session.saving?.cancel()
        runCatching { store.save(session.document) }.onFailure { problem = "The transcript couldn’t be saved." }
    }

    fun saveAll() = sessions.values.forEach(::saveNow)

    // Transcribing

    fun transcribe(session: Session) = start(session) { run(session) }

    fun downloadAndTranscribe(session: Session) = start(session) {
        session.phase = Phase.Downloading(0.0)
        val job = kotlin.coroutines.coroutineContext[Job]!!
        withContext(Dispatchers.IO) {
            Model.download(getApplication(), { job.ensureActive() }) { session.phase = Phase.Downloading(it) }
        }
        isModelInstalled = true
        run(session)
    }

    private fun start(session: Session, block: suspend () -> Unit) {
        if (session.phase.isWorking) return
        session.phase = Phase.Preparing(0.0)
        session.job = viewModelScope.launch {
            WorkService.begin(getApplication())
            try { block() } catch (e: CancellationException) {
                session.phase = Phase.Idle
                throw e
            } catch (e: Throwable) {
                session.phase = Phase.Failed(if (e is OutOfMemoryError) "This device doesn’t have enough free memory." else e.message ?: "The file couldn’t be transcribed.")
            } finally {
                session.preview = emptyList()
                WorkService.end(getApplication())
            }
        }
    }

    private suspend fun run(session: Session) {
        val app = getApplication<Application>()
        if (!isModelInstalled) { session.phase = Phase.NeedsModel; return }
        session.phase = Phase.Preparing(0.0)
        val job = kotlin.coroutines.coroutineContext[Job]!!
        val audio = File(app.cacheDir, "${session.document.id}.pcm")
        try {
            val words = ArrayList<Word>()
            withContext(Dispatchers.IO) {
                AudioReader.extract(app, Uri.parse(session.document.uri), audio, { job.ensureActive() }) { session.phase = Phase.Preparing(it) }
            }
            if (work.isLocked) session.phase = Phase.Waiting
            work.withLock {
                withContext(Dispatchers.Default) {
                    if (recognizer == null) {
                        session.phase = Phase.Loading
                        recognizer = Recognizer(app)
                    }
                    session.phase = Phase.Transcribing(0.0)
                    AudioWindows(audio).use { windows ->
                        while (true) {
                            job.ensureActive()
                            val window = windows.next() ?: break
                            words.addAll(recognizer!!.words(window))
                            session.preview = CueBuilder.cues(words)
                            session.phase = Phase.Transcribing(windows.position.toDouble() / windows.total)
                        }
                    }
                }
            }
            job.ensureActive()
            session.phase = if (words.isEmpty()) Phase.NoSpeech else Phase.Idle
            val heard = Transcript(CueBuilder.cues(words))
            val transcript = if (autocorrects) Autocorrect.apply(heard) else heard
            if (session.document.transcript.cues.isNotEmpty()) remember(session)
            update(session, session.document.copy(transcript = transcript, isTranscribed = true, duration = audio.length() / 2.0 / SAMPLE_RATE))
        } finally { audio.delete() }
    }

    fun cancel(session: Session) { session.job?.cancel() }

    fun removeModel() {
        viewModelScope.launch {
            work.withLock {
                recognizer?.release()
                recognizer = null
                withContext(Dispatchers.IO) { Model.remove(getApplication()) }
                isModelInstalled = false
            }
        }
    }

    /** Gives back about a gigabyte when the app is out of sight. */
    fun releaseModel() {
        if (!work.tryLock()) return
        recognizer?.release()
        recognizer = null
        work.unlock()
    }

    // Editing

    private fun remember(session: Session) {
        session.undo.add(session.document.transcript)
        if (session.undo.size > 200) session.undo.removeAt(0)
        session.redo.clear()
    }

    private fun change(session: Session, transcript: Transcript?) {
        if (transcript == null || transcript == session.document.transcript) return
        remember(session)
        session.lastTyping = 0
        update(session, session.document.copy(transcript = transcript))
    }

    /** Typing without a long pause is one undo step. It never changes a cue's times. */
    fun type(session: Session, id: String, text: String) {
        val transcript = session.document.transcript.replacing(id) { it.copy(text = text) }
        if (transcript == session.document.transcript) return
        val now = System.currentTimeMillis()
        if (now - session.lastTyping > 2000 || session.redo.isNotEmpty()) remember(session)
        session.lastTyping = now
        update(session, session.document.copy(transcript = transcript))
    }

    fun split(session: Session, id: String, offset: Int): String? {
        val (transcript, second) = session.document.transcript.splitting(id, offset) ?: return null
        change(session, transcript)
        return second
    }

    /** Returns the surviving cue and where the two texts met. */
    fun mergeUp(session: Session, id: String): Pair<String, Int>? {
        val old = session.document.transcript
        val above = old.cues.getOrNull(old.indexOf(id) - 1) ?: return null
        val merged = old.mergingUp(id) ?: return null
        change(session, merged)
        return above.id to merged.cues[merged.indexOf(above.id)].text.length - old.cues[old.indexOf(id)].text.length
    }

    /** Tidies the open transcript once, as a single undo step, whatever the setting says. */
    fun autocorrect(session: Session) = change(session, Autocorrect.apply(session.document.transcript))

    fun deleteCue(session: Session, id: String) = change(session, session.document.transcript.removing(id))

    fun restore(session: Session, id: String) = change(session, session.document.transcript.replacing(id) { it.copy(text = it.recognizedText) })

    fun undo(session: Session) = step(session, session.undo, session.redo)
    fun redo(session: Session) = step(session, session.redo, session.undo)

    private fun step(session: Session, from: MutableList<Transcript>, to: MutableList<Transcript>) {
        val transcript = from.removeLastOrNullCompat() ?: return
        to.add(session.document.transcript)
        session.lastTyping = 0
        update(session, session.document.copy(transcript = transcript))
    }

    // `removeLast` resolves to a method older Android versions don't have.
    private fun <T> MutableList<T>.removeLastOrNullCompat(): T? = if (isEmpty()) null else removeAt(size - 1)

    override fun onCleared() { recognizer?.release() }
}
