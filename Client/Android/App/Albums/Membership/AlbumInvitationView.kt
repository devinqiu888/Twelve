@file:OptIn(androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class)

package com.example.twelve

import androidx.compose.foundation.layout.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.Modifier

import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable

@Composable internal fun AlbumInvitationView(vm:AlbumLibrary) {
    var url by rememberSaveable { mutableStateOf("") }; var name by rememberSaveable { mutableStateOf("") }; var note by rememberSaveable { mutableStateOf("") }
    val i=vm.invitation
    when(vm.stage) {
        "share" -> AlbumShareView(vm)
        "members" -> AlbumMembersView(vm)
        else -> {
            AlbumPageTitle(if (i == null) L10n.text(R.string.ui_join_with_a_link) else L10n.text(R.string.ui_album_invitation))
            if(i==null){
                AlbumGroup {
                    OutlinedTextField(url,{url=it},singleLine=true,label={Text(L10n.text(R.string.ui_album_invitation_link))},enabled=!vm.busy, modifier = Modifier.fillMaxWidth())
                    val address = android.net.Uri.parse(url.trim())
                    val valid = address.scheme.equals("https", ignoreCase = true) && !address.host.isNullOrBlank()
                    Button({ vm.preview(url) }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), enabled = valid && !vm.busy, shapes = ButtonDefaults.shapes()) { Text(L10n.text(R.string.ui_continue)) }
                }
            } else {
                val canApply = !i.legacy && i.status == "new" && i.mode in setOf("link", "approval")
                val closeLabel = if (canApply || i.legacy) L10n.text(R.string.ui_cancel) else L10n.text(R.string.qr_close)
                AlertDialog(
                    onDismissRequest = { if (!vm.busy) vm.back() },
                    title = { Text(L10n.text(R.string.ui_album_invitation)) },
                    text = {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(i.title, style = MaterialTheme.typography.titleMedium)
                            vm.instance?.let { Text(it.label) }
                            if (canApply) {
                                OutlinedTextField(name, { name = it.take(40) }, label = { Text(L10n.text(R.string.ui_your_name)) },
                                    enabled = !vm.busy, singleLine = true)
                                if (i.mode == "approval") OutlinedTextField(note, { note = it.take(200) },
                                    label = { Text(L10n.text(R.string.ui_message_to_the_administrator_optional)) }, enabled = !vm.busy)
                            } else if (!i.legacy) {
                                Text(when (i.status) {
                                    "pending" -> L10n.text(R.string.ui_waiting_for_administrator_approval)
                                    "denied" -> L10n.text(R.string.ui_request_declined)
                                    "removed" -> L10n.text(R.string.ui_removed_from_album)
                                    else -> if (i.mode == "paused") L10n.text(R.string.ui_the_administrator_has_paused_invitations) else L10n.text(R.string.ui_this_invitation_is_not_accepting_new_members)
                                })
                            }
                            if (vm.notice.isNotBlank()) AlbumNotice(vm.notice)
                        }
                    },
                    confirmButton = {
                        if (canApply || i.legacy) TextButton(
                            onClick = { if (i.legacy) vm.joinLegacyInvite() else vm.applyInvite(name, note) },
                            enabled = !vm.busy && (i.legacy || name.isNotBlank())
                        ) { Text(if (canApply && i.mode == "approval") L10n.text(R.string.ui_request_to_join) else L10n.text(R.string.ui_join_album)) }
                    },
                    dismissButton = { TextButton(vm::back, enabled = !vm.busy) { Text(closeLabel) } }
                )
            }
        }
    }
}
