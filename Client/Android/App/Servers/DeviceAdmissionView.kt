package com.example.twelve

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp

@Composable
internal fun DeviceAdmissionView(vm: AlbumLibrary, s: Instance) {
    var code by remember(s) { mutableStateOf("") }
    val requiresHex = s.deviceInvite
    Text(
        if (s.deviceInvite) L10n.text(R.string.ui_enter_the_device_invitation_code_from_your_administrator_and_keep)
        else L10n.text(R.string.ui_enter_the_code_issued_for_this_device_device_invitation_codes),
        style = MaterialTheme.typography.bodyMedium
    )
    OutlinedTextField(
        value = code, onValueChange = { code = it }, modifier = Modifier.fillMaxWidth(),
        enabled = !vm.busy, singleLine = true,
        label = { Text(L10n.text(R.string.ui_device_invitation_code)) },
        visualTransformation = PasswordVisualTransformation(),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
        supportingText = if (requiresHex) ({ Text(L10n.text(R.string.ui_enter_a_32_character_hexadecimal_device_invitation_code)) }) else null
    )
    val valid = if (requiresHex) code.trim().matches(Regex("(?i)[0-9a-f]{32}")) else code.isNotBlank()
    Button(
        onClick = { vm.admit(code.trim()) },
        modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
        enabled = !vm.busy && valid
    ) { Text(L10n.text(R.string.ui_allow_this_device_to_join)) }
}

@Composable
internal fun OfficialDeviceAdmissionPage(vm: AlbumLibrary) {
    var code by rememberSaveable { mutableStateOf("") }
    var options by remember { mutableStateOf(false) }
    val canJoin = !vm.busy && !vm.shortAdmissionCoolingDown && code.length == ShortInviteCode.length
    val submit = { if (canJoin) vm.admitOfficial(code) }
    BackHandler { vm.exitOfficialEntry() }
    Scaffold(containerColor = MaterialTheme.colorScheme.background) { inset ->
        Column(Modifier.fillMaxSize().padding(inset).consumeWindowInsets(inset).imePadding()) {
            Row(
                Modifier.fillMaxWidth().padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                AlbumAction(Icons.AutoMirrored.Rounded.ArrowBack,
                    stringResource(R.string.official_admission_back), !vm.busy, action = vm::exitOfficialEntry)
                Text(stringResource(R.string.official_invite_title), Modifier.weight(1f),
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, style = MaterialTheme.typography.titleMedium)
                if (!vm.officialNeedsCode) {
                    Box {
                        AlbumAction(Icons.Rounded.MoreHoriz, stringResource(R.string.official_device_options), !vm.busy) {
                            options = true
                        }
                        DropdownMenu(expanded = options, onDismissRequest = { options = false }) {
                            DropdownMenuItem(
                                text = { Text(stringResource(R.string.official_connect_authorized)) },
                                onClick = {
                                    options = false
                                    vm.connectAuthorizedOfficialDevice()
                                }
                            )
                        }
                    }
                }
                TextButton(onClick = submit, enabled = canJoin) {
                    Text(stringResource(R.string.official_invite_confirm), maxLines = 1)
                }
            }
            Box(Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                Column(
                    Modifier.widthIn(max = 420.dp).fillMaxWidth().verticalScroll(rememberScrollState())
                        .padding(horizontal = 20.dp, vertical = 20.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(16.dp)
                ) {
                    AlbumGroup {
                        InviteCodeField(code, { code = it }, stringResource(R.string.short_device_invite_label), !vm.busy, submit)
                        Text(stringResource(R.string.short_device_invite_hint),
                            style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        if (vm.officialInvitationPending) {
                            Text(stringResource(R.string.official_invitation_pending),
                                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                    if (vm.busy) {
                        Text(L10n.text(R.string.ui_verifying_2), style = MaterialTheme.typography.bodyMedium)
                        LinearProgressIndicator(Modifier.fillMaxWidth())
                    }
                }
            }
        }
    }
    if (vm.notice.isNotBlank()) {
        AlertDialog(
            onDismissRequest = vm::dismissOfficialNotice,
            shape = MaterialTheme.shapes.large,
            title = { Text(stringResource(R.string.official_admission_error_title)) },
            text = { Text(vm.notice) },
            confirmButton = {
                TextButton(vm::dismissOfficialNotice) {
                    Text(stringResource(R.string.official_admission_acknowledge))
                }
            }
        )
    }
}
