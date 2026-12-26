package uk.co.daybook.app.data

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import uk.co.daybook.app.core.ApiError
import uk.co.daybook.app.core.Session

/** What a screen has right now. An old [value] stays on show while it's refreshed or if that fails. */
data class Loaded<out T>(val value: T? = null, val error: ApiError? = null, val loading: Boolean = true)

/**
 * One open workspace: its session, what has been read from it, and (for a demo) the tour. Held in
 * memory only, and thrown away when the workspace is closed or changed.
 */
class Place(val session: Session, val demo: Demo?, parent: CoroutineScope) {
    private val scope = CoroutineScope(parent.coroutineContext + SupervisorJob(parent.coroutineContext[Job]))
    private val entries = HashMap<String, MutableStateFlow<Loaded<Any>>>()
    private val jobs = HashMap<String, Job>()
    private val doneSteps = MutableStateFlow(emptySet<Int>())

    val books = Books(session)
    val isDemo: Boolean get() = demo != null
    val stepsDone: StateFlow<Set<Int>> = doneSteps

    fun markStep(index: Int) = doneSteps.update { it + index }

    // Called from the main thread only.

    @Suppress("UNCHECKED_CAST")
    fun <T : Any> watch(key: String): StateFlow<Loaded<T>> = entry(key) as StateFlow<Loaded<T>>

    /** Reads [key] unless it's already here. [read] is given the old value, so a list can grow. */
    @Suppress("UNCHECKED_CAST")
    fun <T : Any> load(key: String, again: Boolean = false, read: suspend Books.(T?) -> T) {
        val entry = entry(key)
        if (jobs[key]?.isActive == true) return
        if (!again && entry.value.value != null) return
        entry.update { it.copy(loading = true, error = null) }
        jobs[key] = scope.launch {
            entry.value = try {
                Loaded(books.read(entry.value.value as T?), null, false)
            } catch (error: ApiError) {
                Loaded(entry.value.value, error, false)
            }
        }
    }

    /** Forgets everything read so far. Screens on show read again. */
    fun clear() {
        jobs.values.forEach { it.cancel() }
        jobs.clear()
        books.forgetBasics()
        entries.values.forEach { it.value = Loaded() }
        generation.update { it + 1 }
    }

    /** Changes when [clear] is called, so screens on show know to read again. */
    val generation = MutableStateFlow(0)

    fun close() {
        scope.cancel()
        entries.clear()
    }

    private fun entry(key: String) = entries.getOrPut(key) { MutableStateFlow(Loaded()) }
}
