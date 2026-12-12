@file:OptIn(androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class)
package com.example.twelve

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp

@Composable
internal fun AlbumAccountLoginView(vm: AlbumLibrary, s: Instance) {
    var phone by remember(s) { mutableStateOf("") }; var code by remember(s,vm.stage) { mutableStateOf("") }
    var password by remember(s,vm.stage) { mutableStateOf("") }
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()),verticalArrangement=Arrangement.spacedBy(12.dp)) {
        AlbumPageTitle(when (vm.stage) {
            "admit" -> L10n.text(R.string.ui_verify_device_invitation_code)
            "password" -> L10n.text(R.string.ui_service_connection_password)
            else -> L10n.text(R.string.ui_sign_in_to_album_service)
        })
        Surface(shape=MaterialTheme.shapes.medium,color=MaterialTheme.colorScheme.surfaceContainerLow) {
            Text(s.description,Modifier.fillMaxWidth().padding(14.dp),style=MaterialTheme.typography.bodyMedium)
        }
        if (vm.pendingInvitation != null) AlbumNotice(L10n.text(R.string.official_invitation_pending))
        AlbumGroup {
            if(vm.stage=="admit") {
                DeviceAdmissionView(vm, s)
            } else if (vm.stage == "password") {
                SecretField(L10n.text(R.string.ui_service_connection_password), password, { password = it }, !vm.busy)
                Button({ vm.unlockConnection(password) }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp),
                    enabled = !vm.busy && password.isNotBlank(), shapes = ButtonDefaults.shapes()) { Text(L10n.text(R.string.ui_continue)) }
            } else {
                OfficialSignInButtons(s,vm.busy) { token -> vm.login("","",token) }
                if(s.auth=="feedmebro-v1") {
                    OutlinedTextField(phone,{phone=it},singleLine=true,label={Text(L10n.text(R.string.ui_phone_number_with_country_code_2))},enabled=!vm.busy, modifier=Modifier.fillMaxWidth())
                    FilledTonalButton(onClick={vm.sms(phone)},enabled=!vm.busy) { Text(L10n.text(R.string.ui_send_sms_code)) }
                }
                if (s.auth == "album-account-v1") AlbumSectionTitle(L10n.text(R.string.ui_sign_in_to_a_self_hosted_account))
                if(s.auth!=null) SecretField(if(s.auth=="feedmebro-v1") L10n.text(R.string.ui_sms_verification_code) else L10n.text(R.string.ui_personal_sign_in_code),code,{code=it},!vm.busy)
                Button(onClick={vm.login(phone.trim(),code.trim())},modifier=Modifier.fillMaxWidth().heightIn(min=48.dp),enabled = !vm.busy && (s.auth != "album-account-v1" || AlbumAccountService.acceptsLoginCode(code)),
                    shapes = ButtonDefaults.shapes()) { Text(L10n.text(R.string.ui_open_my_albums)) }
                if (s.auth == "album-account-v1") Text(L10n.text(R.string.ui_paste_the_full_fac_sign_in_code_your_administrator_sent),
                    style = MaterialTheme.typography.bodySmall)
            }
        }
        if(vm.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (vm.notice.isNotEmpty()) AlbumNotice(vm.notice)
    }
}
@Composable private fun SecretField(label:String,value:String,change:(String)->Unit,enabled:Boolean) {
    OutlinedTextField(value,change,modifier=Modifier.fillMaxWidth(),enabled=enabled,singleLine=true,
        label={Text(label)},visualTransformation=PasswordVisualTransformation())
}
