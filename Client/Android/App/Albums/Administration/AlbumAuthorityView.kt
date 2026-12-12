package com.example.twelve

import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.text.input.PasswordVisualTransformation

internal data class AuthorityAction(val operation: String, val label: String, val member: String, val name: String = "")

@Composable internal fun AlbumAuthorityView(vm: AlbumLibrary, action: AuthorityAction) {
    var phone by remember(action) { mutableStateOf("+86") }
    var code by remember(action) { mutableStateOf("") }
    val sms = vm.instance?.auth == "feedmebro-v1"
    AlbumPageTitle(action.label)
    Text(vm.album?.title.orEmpty())
    if (action.name.isNotEmpty()) Text(action.name)
    vm.instance?.let { server -> OfficialSignInButtons(server,vm.busy) { vm.authorize(action,"","",it) } }
    if (sms) {
        OutlinedTextField(phone, { phone = it }, label = { Text(L10n.text(R.string.ui_phone_number_with_country_code)) }, singleLine = true)
        TextButton({ vm.sms(phone) }, enabled = !vm.busy && phone.matches(Regex("\\+[1-9][0-9]{6,14}"))) { Text(L10n.text(R.string.ui_send_verification_code)) }
    }
    OutlinedTextField(code, { code = it }, label = { Text(if (sms) L10n.text(R.string.ui_six_digit_code) else L10n.text(R.string.ui_personal_sign_in_code)) },
        visualTransformation = PasswordVisualTransformation(), singleLine = true, enabled = !vm.busy)
    Button({ vm.authorize(action, phone.trim(), code.trim()) }, enabled = !vm.busy && (if (sms) code.matches(Regex("[0-9]{6}")) else AlbumAccountService.acceptsLoginCode(code))) { Text(action.label) }
}
