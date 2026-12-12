package com.example.twelve

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.unit.dp

internal sealed class AlbumDestructiveAction(val title: String, val state: String, val path: String) {
    data class DeletePhoto(val id: String) : AlbumDestructiveAction(L10n.text(R.string.ui_delete_photo_from_album), "deleted", "/photos/$id")
    data object Dissolve : AlbumDestructiveAction(L10n.text(R.string.ui_delete_album), "dissolved", "")
    data class Leave(val tag: String) : AlbumDestructiveAction(L10n.text(R.string.ui_leave_album), "left", "/members/me")

    val photoID get() = (this as? DeletePhoto)?.id
    val condition get() = (this as? Leave)?.tag

    fun consequence(albumName: String): String = when (this) {
        is DeletePhoto -> L10n.text(R.string.ui_everyone_in_1_will_lose_access_to_this_photo, albumName)
        Dissolve -> L10n.text(R.string.ui_deleting_1_permanently_removes_access_for_everyone_including_you_the, albumName)
        is Leave -> L10n.text(R.string.ui_if_you_leave_1_other_members_will_still_have_access, albumName)
    }

    companion object {
        private val strongTag = Regex(""""[\x21\x23-\x7E\x80-\xFF]*"""")

        fun forAlbum(album: RemoteAlbum?, capabilities: DeletionCapabilities?): AlbumDestructiveAction? =
            when (album?.serverMembership) {
                false -> Dissolve.takeIf { capabilities?.dissolve == true }
                true -> album.membershipETag?.takeIf { capabilities?.leave == true && strongTag.matches(it) }?.let(::Leave)
                null -> null
            }

        fun forPhoto(album: RemoteAlbum?, capabilities: DeletionCapabilities?, item: RemoteItem): AlbumDestructiveAction? =
            DeletePhoto(item.id).takeIf { capabilities?.deletePhoto == true && album?.serverMembership != null &&
                album.canDeletePhotos && item.kind in setOf("photo", "livePhoto") }

        fun retryable(error: Exception): Boolean =
            error !is AlbumFailure || error.status >= 500 || error.status in setOf(408, 429)
    }
}

@Composable
internal fun AlbumActionConfirmation(vm: AlbumLibrary, action: AlbumDestructiveAction, allowed: AlbumDestructiveAction?,
    album: RemoteAlbum, dismiss: () -> Unit) {
    var submitting by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    var blocked by remember { mutableStateOf(false) }
    AlertDialog(
        onDismissRequest = { if (!submitting) dismiss() },
        title = { Text(action.title) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(action.consequence(album.title))
                if (submitting) LinearProgressIndicator()
                val feedback = failure ?: if (action != allowed) L10n.text(R.string.ui_permissions_or_membership_changed_close_this_window_and_confirm_again) else null
                feedback?.let { Text(it, color = MaterialTheme.colorScheme.error) }
            }
        },
        confirmButton = {
            TextButton(enabled = !vm.busy && !vm.running && !submitting && !blocked && action == allowed,
                onClick = {
                    submitting = true
                    vm.delete(album.id, action) { error ->
                        submitting = false
                        if (error == null) dismiss()
                        else {
                            blocked = !AlbumDestructiveAction.retryable(error)
                            failure = if (error is AlbumFailure && error.status == 412)
                                L10n.text(R.string.ui_membership_changed_close_this_window_and_confirm_again) else error.message ?: L10n.text(R.string.ui_couldnt_complete_the_action_try_again)
                        }
                    }
                }) { Text(if (failure == null) action.title else L10n.text(R.string.ui_retry), color = if (blocked || action != allowed)
                    MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton(dismiss, enabled = !submitting) { Text(L10n.text(R.string.ui_cancel)) } }
    )
}

@Composable
internal fun PhotoDeleteMenuItem(action: AlbumDestructiveAction, confirm: () -> Unit) {
    DropdownMenuItem(
        text = { Text(action.title, color = MaterialTheme.colorScheme.error) },
        onClick = confirm
    )
}

@Composable
internal fun AlbumPhotoDeletionDialog(vm: AlbumLibrary, album: RemoteAlbum, photos: List<RemoteItem>,
    fromSelection: Boolean = false, dismiss: () -> Unit) {
    var submitting by remember { mutableStateOf(false) }
    var failures by remember { mutableStateOf<Map<String, Exception>?>(null) }
    val current = vm.items.associateBy { it.id }
    val allowed = photos.filter { current[it.id]?.let(vm::photoDeletion) != null }
    val errors = failures
    val retry = if (errors == null) allowed else allowed.filter { photo ->
        errors[photo.id]?.let(AlbumDestructiveAction::retryable) == true
    }
    val target = if (fromSelection) L10n.text(R.string.ui_these_1_photos, photos.size) else "「${photos.single().original.name}」"
    AlertDialog(
        onDismissRequest = { if (!submitting) dismiss() },
        title = { Text(when {
            errors != null -> L10n.text(R.string.ui_couldnt_delete_photos)
            fromSelection -> L10n.text(R.string.ui_delete_selected_photos)
            else -> L10n.text(R.string.ui_delete_photo_from_album)
        }) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (errors == null) {
                    Text(L10n.text(R.string.ui_everyone_in_1_will_lose_access_to_2, album.title, target))
                    if (allowed.size != photos.size) Text(L10n.text(R.string.ui_the_photo_or_your_permissions_changed_cancel_and_confirm_again))
                } else {
                    Text(errors.values.first().message ?: L10n.text(R.string.ui_couldnt_complete_the_action_try_again))
                    if (errors.values.any { !AlbumDestructiveAction.retryable(it) }) {
                        Text(L10n.text(R.string.ui_confirm_again_to_retry_deletion_2))
                    }
                }
                if (submitting) LinearProgressIndicator()
            }
        },
        confirmButton = {
            if (errors == null || retry.isNotEmpty()) TextButton(
                enabled = !vm.busy && !vm.running && !submitting && retry.isNotEmpty() &&
                    vm.listedAlbum?.id == album.id && (errors != null || retry.size == photos.size),
                onClick = {
                    submitting = true
                    val ids = retry.map { it.id }.toSet()
                    val retained = errors.orEmpty() - ids
                    vm.deletePhotos(album.id, ids, fromSelection, retained.keys) { result ->
                        submitting = false
                        val remaining = retained + result
                        if (remaining.isEmpty()) dismiss()
                        else failures = remaining
                    }
                }
            ) {
                Text(when {
                    errors != null && fromSelection -> L10n.text(R.string.ui_retry_1_remaining_photos, retry.size)
                    errors != null -> L10n.text(R.string.ui_retry)
                    fromSelection -> L10n.text(R.string.ui_delete_1_photos, photos.size)
                    else -> L10n.text(R.string.ui_delete_photo)
                }, color = MaterialTheme.colorScheme.error)
            }
        },
        dismissButton = { TextButton(dismiss, enabled = !submitting) { Text(if (errors == null) L10n.text(R.string.ui_cancel) else L10n.text(R.string.qr_close)) } }
    )
}
