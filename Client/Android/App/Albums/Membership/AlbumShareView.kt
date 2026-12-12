package com.example.twelve
import android.content.Intent
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.ui.Modifier
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalContext

@Composable internal fun AlbumShareView(vm:AlbumLibrary){
    val ctx=LocalContext.current
    fun share() {
        val intent = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, vm.link)
        ctx.startActivity(Intent.createChooser(intent, null))
    }
    LaunchedEffect(vm.link, vm.busy, vm.systemShareRequested) {
        if (vm.systemShareRequested && vm.link.isNotBlank() && !vm.busy) {
            vm.consumeSystemShare()
            share()
            vm.back()
        }
    }
    AlbumPageTitle(L10n.text(if (vm.systemShareRequested) R.string.ui_share_album_invitation else R.string.ui_invitation_qr))
    if (vm.link.isBlank()) {
        if (vm.busy) LinearProgressIndicator()
        else TextButton({ vm.inviteLink(vm.systemShareRequested) }) { Text(L10n.text(R.string.ui_get_a_new_invitation_link)) }
        return
    }
    val instance = requireNotNull(vm.instance)
    val inferred = AlbumLink.parse(android.net.Uri.parse(vm.link))
    val qr = if (inferred?.api == instance.api) vm.link else android.net.Uri.Builder()
        .scheme("friendalbum").authority("join").appendQueryParameter("url", vm.link)
        .appendQueryParameter("server", instance.api).build().toString()
    AlbumGroup {
        AlbumQRCode(qr)
        if (instance.api != AlbumServer.official) SelectionContainer { Text(vm.link) }
        var copied by androidx.compose.runtime.remember { androidx.compose.runtime.mutableStateOf(false) }
        OutlinedButton(modifier = Modifier.fillMaxWidth(), onClick = {
            val clipboard = ctx.getSystemService(android.content.ClipboardManager::class.java)
            clipboard.setPrimaryClip(android.content.ClipData.newPlainText(L10n.text(R.string.ui_album_invitation), vm.link))
            copied = true
        }) { Text(if (copied) L10n.text(R.string.ui_link_copied) else L10n.text(R.string.ui_copy_invitation_link)) }
        Button(modifier = Modifier.fillMaxWidth(), onClick = ::share) { Text(L10n.text(R.string.ui_share_invitation_link)) }
    }
}
