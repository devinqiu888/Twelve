package com.example.twelve

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.Alignment
import androidx.compose.ui.semantics.Role

@OptIn(ExperimentalLayoutApi::class, ExperimentalMaterial3ExpressiveApi::class)
@Composable internal fun AlbumCreationSettings(vm:AlbumLibrary) {
    var encrypted by rememberSaveable { mutableStateOf(false) }
    var title by rememberSaveable { mutableStateOf("") }
    var mode by rememberSaveable { mutableStateOf("approval") }
    var days by rememberSaveable { mutableIntStateOf(0) }; var custom by rememberSaveable { mutableStateOf(false) }
    var total by rememberSaveable { mutableIntStateOf(4) }; var per by rememberSaveable { mutableIntStateOf(2) }
    AlbumPageTitle(L10n.text(R.string.ui_create_album))
    AlbumGroup {
        OutlinedTextField(title, { title = it.replace('\n', ' ').take(120) },
            modifier = Modifier.fillMaxWidth(), label = { Text(L10n.text(R.string.ui_album_name)) }, enabled = !vm.busy,
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done))
    }
    Button({ vm.create(title, mode, days, total.takeIf { custom }, per, encrypted) },
        modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp), enabled = title.isNotBlank() && !vm.busy, shapes = ButtonDefaults.shapes()) { Text(if (vm.busy) L10n.text(R.string.ui_creating) else L10n.text(R.string.ui_create)) }
    AlbumSectionTitle(L10n.text(R.string.ui_invitation_settings))
    AlbumGroup {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { for((value,label) in listOf("approval" to L10n.text(R.string.ui_require_my_approval),"link" to L10n.text(R.string.ui_anyone_with_the_link_can_join))) {
            FilterChip(mode==value,{mode=value},label={Text(label)},enabled=!vm.busy)
        } }
        AlbumSectionTitle(L10n.text(R.string.ui_invitation_link_expiry))
        FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) { for(d in listOf(0,1,7,30)){ FilterChip(days==d,{days=d},label={Text(if(d==0)L10n.text(R.string.ui_no_expiry) else L10n.text(R.string.ui_1_days, d))},enabled=!vm.busy) } }
    }
    AlbumGroup {
        Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(custom, enabled = !vm.busy, role = Role.Switch) { custom = it },
            verticalAlignment = Alignment.CenterVertically) {
            Text(L10n.text(R.string.ui_custom_simultaneous_download_limits), Modifier.weight(1f))
            Switch(custom, onCheckedChange = null, enabled = !vm.busy)
        }
        if (custom) {
            DownloadLimitStepper(L10n.text(R.string.ui_per_album), total, 128, !vm.busy) {
                total = it
                per = per.coerceAtMost(it)
            }
            DownloadLimitStepper(L10n.text(R.string.ui_per_member), per, total, !vm.busy) { per = it }
        }
    }
    AlbumGroup {
        if (vm.instance?.api == AlbumServer.official) {
            Row(Modifier.fillMaxWidth().heightIn(min = 48.dp).toggleable(encrypted, enabled = !vm.busy, role = Role.Switch) { encrypted = it },
                verticalAlignment = Alignment.CenterVertically) {
                Text(L10n.text(R.string.ui_end_to_end_encryption), Modifier.weight(1f))
                Switch(encrypted, onCheckedChange = null, enabled = !vm.busy)
            }
            Text(L10n.text(R.string.ui_encryption_cannot_be_turned_off_the_owner_must_scan_to), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else Text(L10n.text(R.string.ui_standard_album_end_to_end_encryption_off),style=MaterialTheme.typography.bodySmall)
    }
}
