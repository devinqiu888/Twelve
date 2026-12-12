@file:OptIn(androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class)

package com.example.twelve

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

@Composable
internal fun AlbumServerSettingsView(history: List<Instance>, switching: Boolean, standalone: Boolean = true, connect: (Instance) -> Unit) {
    var verified by remember { mutableStateOf<Instance?>(null) }
    var address by rememberSaveable { mutableStateOf("") }
    var message by rememberSaveable { mutableStateOf("") }
    var failed by rememberSaveable { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    val scope = rememberCoroutineScope()
    val colors = MaterialTheme.colorScheme
    val keyboard = LocalSoftwareKeyboardController.current
    if (standalone) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.size(54.dp).background(colors.primaryContainer, MaterialShapes.Clover4Leaf.toShape()), contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Storage, null, tint = colors.onPrimaryContainer)
            }
            AlbumPageTitle(L10n.text(R.string.ui_manual_connection))
        }
    }
    if (history.isNotEmpty()) AlbumSectionTitle(L10n.text(R.string.ui_service_history))
    history.forEach { server ->
        OutlinedButton(onClick = { connect(server) }, enabled = !busy && !switching) { Text(server.label) }
    }
    if (!standalone) AlbumSectionTitle(L10n.text(R.string.ui_connect_to_a_new_self_hosted_service))
    Text(L10n.text(R.string.ui_manual_hint), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
    OutlinedTextField(value = address, onValueChange = { address = it; message = ""; verified=null; failed = false }, enabled = !busy && !switching,
        singleLine = true, label = { Text(L10n.text(R.string.ui_https_album_service_address)) }, placeholder = { Text("https://albums.example.com") },
        modifier = Modifier.fillMaxWidth(), shape = MaterialTheme.shapes.medium, isError = failed,
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri))
    Button(enabled = address.isNotBlank() && !busy && !switching, shapes = ButtonDefaults.shapes(), modifier = Modifier.heightIn(min = 52.dp), onClick = {
        keyboard?.hide()
        busy = true; failed = false; message = ""; verified=null
        scope.launch {
            try { val s = withContext(Dispatchers.IO) { AlbumServer.inspect(address) }; verified=s; message=s.description }
            catch (e: kotlinx.coroutines.CancellationException) { throw e }
            catch (_: Exception) { failed = true; message = L10n.text(R.string.ui_verification_failed_check_the_https_address_and_your_connection_then) }
            finally { busy = false }
        }
    }) {
        if (busy) LoadingIndicator(Modifier.size(24.dp)) else Icon(Icons.Rounded.Link, null)
        Spacer(Modifier.width(8.dp)); Text(if (busy) L10n.text(R.string.ui_checking_2) else L10n.text(R.string.ui_verify_service_address))
    }
    if (message.isNotEmpty()) {
        Surface(shape = MaterialTheme.shapes.medium, color = if (failed) colors.errorContainer else colors.primaryContainer) {
            Text(message, Modifier.fillMaxWidth().padding(16.dp).semantics { liveRegion = LiveRegionMode.Polite }, style = MaterialTheme.typography.bodyMedium)
        }
    }
    verified?.let { s -> Button(onClick={connect(s)}, enabled = !switching) { Text(L10n.text(R.string.ui_use_this_service)) } }
}
