package com.example.twelve

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.material3.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.text.input.PasswordVisualTransformation
import org.json.JSONObject

@OptIn(ExperimentalLayoutApi::class)
@Composable internal fun AlbumInstanceView(vm: AlbumLibrary, data: JSONObject) {
    val server = vm.instance ?: return
    val name = data.getString("name")
    val context = LocalContext.current
    fun bytes(value: Long) = android.text.format.Formatter.formatFileSize(context, value)
    AlbumPageTitle(L10n.text(R.string.ui_manage_this_service))
    Text(name, style = MaterialTheme.typography.titleLarge)
    if (data.optBoolean("isAdmin")) {
        val settings = data.getJSONObject("settings")
        InstanceSection(L10n.text(R.string.ui_service_settings)) {
            var title by rememberSaveable(name) { mutableStateOf(name) }
            var policy by rememberSaveable(settings.getString("createPolicy")) { mutableStateOf(settings.getString("createPolicy")) }
            var quota by rememberSaveable(settings.getInt("defaultAlbumMiB")) { mutableStateOf(settings.getInt("defaultAlbumMiB").toString()) }
            OutlinedTextField(title, { title = it.replace('\n', ' ').take(80) },
                modifier = Modifier.fillMaxWidth(), label = { Text(L10n.text(R.string.ui_service_name)) }, enabled = !vm.busy,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Done))
            AlbumSectionTitle(L10n.text(R.string.ui_who_can_create_albums))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                for ((value, label) in listOf("members" to L10n.text(R.string.ui_all_members), "admin" to L10n.text(R.string.ui_administrators_only))) {
                    FilterChip(policy == value, { policy = value }, label = { Text(label) }, enabled = !vm.busy)
                }
            }
            LimitField(L10n.text(R.string.ui_new_album_capacity_mib), quota, { quota = it }, !vm.busy)
            Button({ vm.manageInstance(JSONObject().put("name", title.trim()).put("createPolicy", policy).put("defaultAlbumMiB", quota.toInt())) },
                enabled = !vm.busy && title.isNotBlank() && quota.toIntOrNull() in 1..1048576) { Text(L10n.text(R.string.ui_save_settings)) }
        }
        data.optJSONObject("usage")?.let {
            InstanceSection(L10n.text(R.string.ui_storage_usage)) {
                AlbumDataRow(L10n.text(R.string.ui_saved_originals_and_thumbnails), bytes(it.getLong("storedBytes")))
                AlbumDataRow(L10n.text(R.string.ui_reserved_for_uploads_2), bytes(it.getLong("reservedBytes")))
                AlbumDataRow(L10n.text(R.string.ui_total_instance_quota), if (it.isNull("limitBytes")) L10n.text(R.string.ui_unlimited) else bytes(it.getLong("limitBytes")))
                AlbumDataRow(L10n.text(R.string.ui_album_count), it.getInt("albums").toString())
            }
        }
        InstanceSection(L10n.text(R.string.ui_service_status)) {
            AlbumDataRow(L10n.text(R.string.ui_album_api), if (vm.albumAvailable) L10n.text(R.string.ui_available_2) else L10n.text(R.string.ui_unreachable))
            AlbumDataRow(L10n.text(R.string.ui_file_transfer_api), if (vm.filesAvailable) L10n.text(R.string.ui_available_2) else L10n.text(R.string.ui_unreachable))
            TextButton({ vm.manageInstance() }, enabled = !vm.busy) { Text(L10n.text(R.string.ui_check_again)) }
        }
        if (server.api != AlbumServer.official) {
            TextButton(vm::connectionCode, enabled = !vm.busy) { Text(L10n.text(R.string.ui_share_service_connection_code)) }
        }
    } else if (data.optBoolean("claimable")) {
        var code by remember { mutableStateOf(vm.pairCode.orEmpty()) }
        Text(L10n.text(R.string.ui_claim_this_service), style = MaterialTheme.typography.titleMedium)
        Text(server.description)
        Text(L10n.text(R.string.ui_check_the_service_address_and_signed_in_account_the_code))
        OutlinedTextField(code, { code = it }, label = { Text(L10n.text(R.string.ui_administrator_pairing_code_from_the_terminal)) }, singleLine = true,
            visualTransformation = PasswordVisualTransformation(), enabled = !vm.busy)
        Button({ vm.manageInstance(claim = code.lowercase()) }, enabled = !vm.busy && code.matches(Regex("(?i)[a-f0-9]{32}"))) {
            Text(L10n.text(R.string.ui_link_this_service_to_the_current_account))
        }
    } else Text(L10n.text(R.string.ui_this_account_does_not_have_permission_to_manage_the_service))
}

@Composable
private fun InstanceSection(title: String, content: @Composable ColumnScope.() -> Unit) {
    Surface(color = MaterialTheme.colorScheme.surfaceContainerLow, shape = MaterialTheme.shapes.medium) {
        Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            AlbumSectionTitle(title)
            content()
        }
    }
}
