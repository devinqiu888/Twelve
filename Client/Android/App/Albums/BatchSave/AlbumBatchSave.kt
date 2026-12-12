package com.example.twelve

import androidx.compose.runtime.*
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch

internal class AlbumBatchSave {
    var running by mutableStateOf(false); private set
    var targetCount by mutableIntStateOf(0); private set
    var batchDone by mutableIntStateOf(0); private set
    var batchFailed by mutableIntStateOf(0); private set
    var message by mutableStateOf(""); private set
    val progress = MutableStateFlow(TransferState())
    private val stopped = AtomicBoolean()

    var stopping by mutableStateOf(false); private set

    fun stop() {
        stopped.set(true)
        if (running) stopping = true
    }
    fun dismiss() { message = "" }

    fun <T> start(
        scope: CoroutineScope,
        items: List<T>,
        save: suspend (T, () -> Boolean) -> Unit,
        failed: (T, Exception) -> Boolean,
    ) {
        if (running || items.isEmpty()) return
        stopped.set(false)
        stopping = false
        running = true
        targetCount = items.size
        batchDone = 0
        batchFailed = 0
        message = ""
        scope.launch {
            var error: String? = null
            try {
                for (item in items) {
                    if (stopped.get()) break
                    progress.value = TransferState()
                    try {
                        save(item, stopped::get)
                        batchDone++
                    } catch (cancelled: CancellationException) {
                        if (!stopped.get()) throw cancelled
                        break
                    } catch (failure: Exception) {
                        if (stopped.get()) break
                        batchFailed++
                        error = failure.localizedMessage ?: L10n.text(R.string.ui_save_failed_try_again)
                        if (failed(item, failure)) break
                    }
                }
                val count = L10n.text(R.string.ui_saved_1_of_2_items, batchDone, targetCount)
                message = if (stopped.get()) L10n.text(R.string.ui_stopped_1, count) else listOfNotNull(count, error).joinToString("\n")
            } finally {
                progress.value = TransferState()
                stopping = false
                running = false
            }
        }
    }
}
