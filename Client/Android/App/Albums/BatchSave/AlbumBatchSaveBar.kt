@file:OptIn(androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class)
package com.example.twelve

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.colorResource
import androidx.compose.ui.unit.dp

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun AlbumBatchSaveBar(vm: AlbumLibrary,album: RemoteAlbum) {
    val p by vm.progress.collectAsState()
    if(vm.running) {
        Text(when { vm.stopping -> L10n.text(R.string.ui_stopping_download); p.waiting -> L10n.text(R.string.original_wait); p.writing -> L10n.text(R.string.ui_saving_original); else -> L10n.text(R.string.ui_download_and_verify_original) },style=MaterialTheme.typography.titleMedium)
        Text("${vm.batchDone}/${vm.targetCount} · ${p.name} · ${p.bytes} / ${p.size} B")
        val download = colorResource(R.color.album_download)
        if (vm.stopping || p.waiting || p.size <= 0) LinearWavyProgressIndicator(color=download,modifier=Modifier.fillMaxWidth())
        else LinearWavyProgressIndicator(color=download,progress={((vm.batchDone + vm.transfers(album.id).batch.batchFailed + p.bytes.toFloat() / p.size) / vm.targetCount.coerceAtLeast(1)).coerceIn(0f, 1f)},modifier=Modifier.fillMaxWidth())
        TextButton(onClick=vm::stop, enabled = !vm.stopping) { Text(L10n.text(R.string.ui_stop_downloading)) }
    } else if(vm.items.isNotEmpty()) {
        if (vm.selecting) {
            var confirming by remember(album.id) { mutableStateOf<List<RemoteItem>?>(null) }
            val selected = vm.items.filter { it.id in vm.selected }
            val deletable = selected.filter { vm.photoDeletion(it) != null }
            val savable = selected.filter(vm::canSave)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = vm::all, enabled = !vm.busy) {
                    Text(if (vm.allSelected) L10n.text(R.string.ui_deselect_all) else L10n.text(R.string.ui_select_all))
                }
                if (album.download) Button(onClick = { vm.download(vm.selected) },
                    shapes = ButtonDefaults.shapes(), enabled = !vm.busy && savable.isNotEmpty()) {
                    Text(L10n.text(R.string.ui_save_selected_1, savable.size))
                }
                if (deletable.isNotEmpty()) TextButton({ confirming = deletable }, enabled = !vm.busy) {
                    Text(L10n.text(R.string.ui_delete_selected_1, deletable.size), color = MaterialTheme.colorScheme.error)
                }
            }
            confirming?.let { photos ->
                AlbumPhotoDeletionDialog(vm, album, photos, fromSelection = true) { confirming = null }
            }
        }
        if(album.download && vm.failed.isNotEmpty()) FilledTonalButton(onClick={vm.download(vm.failed.keys)}) { Text(L10n.text(R.string.ui_retry_failed_items_1, vm.failed.size)) }
    }
    vm.failed.values.firstOrNull()?.let { Text(it,color=MaterialTheme.colorScheme.error) }
    if (vm.transferMessage.isNotBlank() && !vm.running) Text(vm.transferMessage)
    if (vm.notice.isNotBlank() && !(vm.mediaLoadFailed && vm.items.isNotEmpty())) {
        Text(vm.notice, style = MaterialTheme.typography.bodyMedium)
    }
}
