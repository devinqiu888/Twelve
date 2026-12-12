package com.example.twelve

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp

@OptIn(ExperimentalMaterial3Api::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable internal fun RemoteAlbumView(vm: AlbumLibrary) {
    val album=vm.album ?: return
    val picker=rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()){uris->if(uris.isNotEmpty())vm.upload(uris)}
    val canUpload=!album.locked && album.access=="contribute"
    val idle=!vm.busy && !vm.running
    val transfers = vm.transfers(album.id)
    transfers.uploadFailure?.let { failure ->
        val dismiss = { transfers.uploadFailure = null }
        val retry = canUpload && vm.pendingUploadCount > 0
        AlertDialog(onDismissRequest = dismiss, title = { Text(L10n.text(R.string.ui_upload_failed_try_again)) },
            text = { Text(failure) },
            confirmButton = {
                TextButton(onClick = { dismiss(); if (retry) vm.upload() }, enabled = !vm.busy) {
                    Text(if (retry) L10n.text(R.string.ui_retry_1_remaining_items, vm.pendingUploadCount) else L10n.text(R.string.ui_ok))
                }
            },
            dismissButton = if (retry) ({ TextButton(dismiss) { Text(L10n.text(R.string.ui_later)) } }) else null)
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp), horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment=Alignment.CenterVertically) {
        AlbumAction(Icons.AutoMirrored.Rounded.ArrowBack,L10n.text(R.string.ui_back_to_member_albums),!vm.busy, action = vm::back)
        if (vm.uploading || vm.running) Column(Modifier.weight(1f)) {
            if (vm.uploading) TransferProgressRing(transfers, upload = true)
            if (vm.running) TransferProgressRing(transfers, upload = false)
        } else Spacer(Modifier.weight(1f))
        if(vm.canSelectMedia) AlbumAction(if(vm.selecting) Icons.Rounded.Cancel else Icons.Rounded.CheckCircleOutline,
            if(vm.selecting) L10n.text(R.string.ui_finish_selection) else L10n.text(R.string.ui_select_photos_and_videos),idle && vm.items.isNotEmpty(), action = vm::changeSelection)
        if(!vm.selecting) {
            var inviteMenu by remember(album.id) { mutableStateOf(false) }
            Box {
                AlbumAction(Icons.Rounded.Share, L10n.text(R.string.ui_share_invitation), idle) { inviteMenu = true }
                DropdownMenu(inviteMenu, { inviteMenu = false }) {
                    DropdownMenuItem(text = { Text(L10n.text(R.string.ui_share_invitation_link)) }, onClick = {
                        inviteMenu = false
                        vm.inviteLink(systemShare = true)
                    })
                    DropdownMenuItem(text = { Text(L10n.text(R.string.ui_invitation_qr)) }, onClick = {
                        inviteMenu = false
                        vm.inviteLink()
                    })
                }
            }
            if (vm.listedAlbum?.serverMembership != null || album.manage || vm.instance?.api == AlbumServer.official) {
                AlbumAction(Icons.Rounded.Settings, L10n.text(R.string.ui_album_settings_2), idle, action = vm::albumSettings)
            }
            if (canUpload && !vm.uploading && vm.pendingUploadCount > 0) {
                var showQueue by remember(album.id) { mutableStateOf(false) }
                Box {
                    AlbumAction(Icons.Rounded.Refresh, L10n.text(R.string.ui_pending_uploads), !vm.busy, emphasized = true) { showQueue = true }
                    DropdownMenu(showQueue, { showQueue = false }) {
                        DropdownMenuItem({ Text(L10n.text(R.string.ui_retry_1_remaining_items, vm.pendingUploadCount)) }, { showQueue = false; vm.upload() })
                        DropdownMenuItem(
                            { Text(L10n.text(R.string.ui_discard_remaining_uploads), color = MaterialTheme.colorScheme.error) },
                            { showQueue = false; vm.discardUploads() }
                        )
                    }
                }
            } else if (canUpload) {
                AlbumAction(Icons.Rounded.Add, L10n.text(R.string.ui_add_originals), !vm.busy && !vm.uploading, emphasized = true) {
                    picker.launch(arrayOf("image/*","video/*"))
                }
            }
        }
    }
    AlbumPageTitle(if (vm.selecting) L10n.text(R.string.ui_selected_1, vm.selected.size) else album.title,
        Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp))
    if (album.locked) AlbumNotice(L10n.text(R.string.ui_unlock_this_album_in_album_settings_first))
    album.handoffID?.let { member ->
        Button({ vm.authority(AuthorityAction("accept",L10n.text(R.string.ui_accept_ownership),member)) }, enabled = idle) { Text(L10n.text(R.string.ui_accept_ownership)) }
    }
    if(vm.uploading) TextButton(vm::stopUpload, enabled = !vm.transfers(album.id).stopUpload) { Text(L10n.text(R.string.ui_stop_uploading)) }
    if (vm.uploadStatus.isNotBlank()) AlbumNotice(vm.uploadStatus)
    if (vm.mediaLoadFailed && vm.items.isNotEmpty()) {
        var acknowledged by rememberSaveable(album.id, vm.mediaErrorVersion) { mutableStateOf(false) }
        TextButton(vm::refreshMedia, enabled = idle, modifier = Modifier.padding(horizontal = 8.dp)) {
            Text(L10n.text(R.string.ui_reload_album))
        }
        if (!acknowledged) AlertDialog(
            onDismissRequest = { acknowledged = true },
            title = { Text(L10n.text(R.string.ui_couldnt_load_albums)) },
            text = { Text(vm.notice.ifBlank { L10n.text(R.string.ui_couldnt_reload_the_album_showing_the_previous_results) }) },
            confirmButton = { TextButton({ acknowledged = true; vm.refreshMedia() }, enabled = idle) { Text(L10n.text(R.string.ui_reload)) } },
            dismissButton = { TextButton({ acknowledged = true }) { Text(L10n.text(R.string.ui_later)) } }
        )
    }
    AlbumBatchSaveBar(vm,album)
    if (vm.items.isEmpty()) {
        androidx.compose.material3.pulltorefresh.PullToRefreshBox(
            isRefreshing = vm.refreshingMedia, onRefresh = vm::refreshMedia, modifier = Modifier.fillMaxSize()
        ) {
            androidx.compose.foundation.lazy.LazyColumn(Modifier.fillMaxSize()) {
                item {
                    Column(Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 64.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        when {
                            vm.busy || vm.refreshingMedia -> {
                                CircularProgressIndicator()
                                Text(L10n.text(R.string.ui_loading_albums))
                            }
                            vm.mediaLoadFailed -> {
                                Text(L10n.text(R.string.ui_couldnt_load_album), fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, style = MaterialTheme.typography.titleLarge)
                                OutlinedButton(vm::refreshMedia) { Text(L10n.text(R.string.ui_retry)) }
                            }
                            else -> {
                                Icon(Icons.Rounded.PhotoLibrary, null, Modifier.size(72.dp),
                                    tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                Text(L10n.text(R.string.ui_no_photos_yet), fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, style = MaterialTheme.typography.titleLarge)
                                Text(if (canUpload) L10n.text(R.string.ui_tap_the_plus_button_in_the_top_right_to_add)
                                    else L10n.text(R.string.ui_photos_and_videos_will_appear_here_when_friends_upload_them),
                                    textAlign = androidx.compose.ui.text.style.TextAlign.Center, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                            }
                        }
                    }
                }
            }
        }
    } else AlbumRemoteSelectionGrid(vm, album)
}
