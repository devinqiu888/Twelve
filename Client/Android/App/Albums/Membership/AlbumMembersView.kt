package com.example.twelve

import androidx.compose.foundation.layout.*
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.material3.*
import androidx.compose.runtime.*

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun AlbumMembersView(vm:AlbumLibrary){
    val listedAlbum = vm.listedAlbum
    val action = AlbumDestructiveAction.forAlbum(listedAlbum, vm.deletionCapabilities)
    var confirming by remember(listedAlbum?.id) { mutableStateOf<AlbumDestructiveAction?>(null) }
    AlbumPageTitle(L10n.text(R.string.ui_album_settings_2))
    if (vm.instance?.api == AlbumServer.official) {
        AlbumSectionTitle(L10n.text(R.string.ui_security))
        AlbumGroup {
            OutlinedButton(vm::encryptionSettings, enabled = !vm.busy) {
                Text(L10n.text(R.string.ui_end_to_end_encryption_2) + if (listedAlbum?.keyID == null) L10n.text(R.string.ui_off) else L10n.text(R.string.ui_on))
            }
        }
    }
    vm.membership?.let { membership ->
        key(vm.album?.id, membership.owner) { AlbumMembershipControls(vm, membership) }
    }
    if (action != null && listedAlbum != null) {
        HorizontalDivider()
        TextButton({ confirming = action }, enabled = !vm.busy) {
            Text(action.title, color = MaterialTheme.colorScheme.error)
        }
    }
    if (listedAlbum != null) confirming?.let { selection ->
        AlbumActionConfirmation(vm, selection, action, listedAlbum) { confirming = null }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun AlbumMembershipControls(vm: AlbumLibrary, m: Membership) {
    var removing by remember { mutableStateOf<Applicant?>(null) }
    AlbumSectionTitle(L10n.text(R.string.ui_management))
    AlbumGroup {
        AlbumDataRow(L10n.text(R.string.ui_my_role), if (m.owner) L10n.text(R.string.ui_album_owner) else L10n.text(R.string.ui_co_manager))
        AlbumDataRow(L10n.text(R.string.ui_authentication_method), when (vm.instance?.auth) {
            "feedmebro-v1" -> L10n.text(R.string.ui_legacy_authentication_service)
            "album-account-v1" -> L10n.text(R.string.ui_self_hosted_account)
            else -> L10n.text(R.string.ui_this_device)
        })

        if (m.owner && vm.instance?.auth != null) {
            OutlinedButton({ vm.authority(AuthorityAction("verify", L10n.text(R.string.ui_verify_administrator_identity), "0")) }, enabled = !vm.busy) { Text(L10n.text(R.string.ui_verify_administrator_identity)) }
            m.offeredTo?.let { name ->
                AlbumDataRow(L10n.text(R.string.ui_pending_ownership_transfer), name)
                TextButton({ vm.review(mapOf("action" to "cancelOffer")) }, enabled = !vm.busy) { Text(L10n.text(R.string.ui_withdraw_transfer_invitation)) }
            }
        }
    }
    HorizontalDivider()
    if (m.requests.isNotEmpty()) AlbumSectionTitle(L10n.text(R.string.ui_pending_requests) + m.requests.size)
    m.requests.forEach { p->
        AlbumGroup {
            Text(p.name, style = MaterialTheme.typography.titleSmall)
            if (p.note.isNotBlank()) Text(p.note, style = MaterialTheme.typography.bodyMedium)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FilledTonalButton({ vm.review(mapOf("action" to "approve", "id" to p.id)) }, enabled = !vm.busy) {
                    Text(L10n.text(R.string.ui_approve))
                }
                OutlinedButton({ vm.review(mapOf("action" to "deny", "id" to p.id)) }, enabled = !vm.busy,
                    colors = ButtonDefaults.outlinedButtonColors(contentColor = MaterialTheme.colorScheme.error)) {
                    Text(L10n.text(R.string.ui_decline))
                }
            }
        }
    }
    HorizontalDivider()
    var expandedMembers by androidx.compose.runtime.saveable.rememberSaveable { mutableStateOf(false) }
    TextButton({ expandedMembers = !expandedMembers }) {
        Text(L10n.text(R.string.ui_members) + (m.members.size + 1))
    }
    if (expandedMembers) AlbumDataRow(L10n.text(R.string.ui_owner), if (m.owner) L10n.text(R.string.ui_me) else L10n.text(R.string.ui_album_owner))
    if (expandedMembers) m.members.forEach { p->
        Text(p.name, style = MaterialTheme.typography.titleSmall)
        if (p.assistant) Text(L10n.text(R.string.ui_co_manager), style = MaterialTheme.typography.bodyMedium)
        if(m.owner){
            var expanded by remember(p.id){mutableStateOf(false)}
            Box {TextButton({expanded=true},enabled=!vm.busy){Text(L10n.text(R.string.ui_member_permissions)+when(p.access){"view"->L10n.text(R.string.ui_view_only_2);"download"->L10n.text(R.string.ui_can_save);else->L10n.text(R.string.ui_can_upload_and_save)})}
                DropdownMenu(expanded,{expanded=false}){
                    for((value,label) in listOf("view" to L10n.text(R.string.ui_preview_only),"download" to L10n.text(R.string.ui_can_save_originals),"contribute" to L10n.text(R.string.ui_can_upload_and_save))){
                        DropdownMenuItem({Text(label)},{expanded=false;vm.review(mapOf("action" to "access","id" to p.id,"access" to value))})
                    }
                    if (vm.instance?.auth != null) {
                        val role = if (p.assistant) AuthorityAction("undelegate",L10n.text(R.string.ui_remove_co_manager_role),p.id,p.name)
                            else AuthorityAction("delegate",L10n.text(R.string.ui_make_co_manager),p.id,p.name)
                        DropdownMenuItem({Text(role.label)}, { expanded=false; vm.authority(role) })
                        DropdownMenuItem({Text(L10n.text(R.string.ui_invite_to_take_ownership))}, { expanded=false; vm.authority(AuthorityAction("offer",L10n.text(R.string.ui_invite_to_take_ownership),p.id,p.name)) })
                    }
                    DropdownMenuItem({Text(L10n.text(R.string.ui_remove_member))},{expanded=false;removing=p})
                }
            }
        }
    }
    if(m.owner){
        HorizontalDivider()
        AlbumSectionTitle(L10n.text(R.string.ui_resource_limits))
        OutlinedButton({ vm.storage() }, enabled = !vm.busy) { Text(L10n.text(R.string.ui_storage_and_uploads)) }
        OutlinedButton({ vm.downloadSettings() }, enabled = !vm.busy) { Text(L10n.text(R.string.ui_simultaneous_download_limits)) }
        HorizontalDivider()
        AlbumSectionTitle(L10n.text(R.string.ui_how_members_join))
        if (vm.instance?.let(vm::isOfficialDeviceService) == true) {
            Text(stringResource(R.string.official_album_device_limit))
        }
        var resetting by remember { mutableStateOf(false) }
        TextButton({ resetting = true }, enabled = !vm.busy) { Text(L10n.text(R.string.ui_reset_invitation_link_2)) }
        if (resetting) AlertDialog(onDismissRequest = { resetting = false }, title = { Text(L10n.text(R.string.ui_reset_invitation_link)) },
            text = { Text(L10n.text(R.string.ui_previously_shared_links_will_stop_working_existing_members_will_keep)) },
            confirmButton = { TextButton({ resetting=false; vm.resetInvitation() }) { Text(L10n.text(R.string.ui_reset)) } },
            dismissButton = { TextButton({ resetting=false }) { Text(L10n.text(R.string.ui_cancel)) } })
        Text(L10n.text(R.string.ui_friends_with_an_invitation_link))
        for((value,label) in listOf("approval" to L10n.text(R.string.ui_require_my_approval),"link" to L10n.text(R.string.ui_join_directly),"paused" to L10n.text(R.string.ui_pause_new_invitations))){
            FilterChip(m.mode==value,{vm.review(mapOf("action" to "mode","mode" to value))},{Text(label)},enabled=!vm.busy)
        }
        AlbumDataRow(L10n.text(R.string.ui_invitation_expires), if (m.expires > 0) java.text.DateFormat.getDateInstance().format(java.util.Date(m.expires)) else L10n.text(R.string.ui_never_expires))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp)) {for(days in listOf(0,1,7,30)){TextButton({vm.review(mapOf("action" to "expiry","days" to days.toString()))},enabled=!vm.busy){Text(if(days==0)L10n.text(R.string.ui_no_expiry) else L10n.text(R.string.ui_1_days, days))}}}
    }
    removing?.let {p->AlertDialog(onDismissRequest={removing=null},title={Text(L10n.text(R.string.ui_remove_member_2))},text={Text(p.name)},confirmButton={TextButton({removing=null;vm.review(mapOf("action" to "remove","id" to p.id))}){Text(L10n.text(R.string.ui_remove_2))}},dismissButton={TextButton({removing=null}){Text(L10n.text(R.string.ui_cancel))}})}
}
