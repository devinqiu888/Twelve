package com.example.twelve

import android.net.Uri
import android.os.SystemClock
import android.util.Base64
import androidx.compose.material3.*
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import org.json.JSONObject
import java.security.SecureRandom

private fun encoded(bytes: ByteArray): String = Base64.encodeToString(bytes, Base64.NO_WRAP)
private data class DeviceCode(val key: ByteArray, val challenge: ByteArray) {
    companion object {
        fun read(uri: Uri, album: String, id: String): DeviceCode? = runCatching {
            require(uri.scheme == "twelve-key" && uri.encodedAuthority == "request" && uri.path == "/$album/$id")
            val query = requireNotNull(uri.encodedQuery)
            require(query.startsWith("pk=") && '&' !in query)
            fun bytes(text: String): ByteArray = Base64.decode(text, Base64.DEFAULT).also {
                require(it.size == 32 && encoded(it) == text)
            }
            DeviceCode(bytes(Uri.decode(query.removePrefix("pk="))),bytes(requireNotNull(uri.fragment)))
        }.getOrNull()
    }
}

@Composable internal fun AlbumEncryptionView(vm: AlbumLibrary, album: RemoteAlbum) {
    val session = vm.activeSession()
    val scope = rememberCoroutineScope()
    var keyID by remember(album.id) { mutableStateOf<String?>(album.keyID) }
    var ready by remember { mutableStateOf(false) }
    var unlocked by remember { mutableStateOf(false) }
    var confirming by remember { mutableStateOf(false) }
    var scanning by remember { mutableStateOf(false) }
    var approving by remember { mutableStateOf<DeviceCode?>(null) }
    var request by remember { mutableStateOf<String?>(null) }
    var generation by remember { mutableIntStateOf(0) }
    var message by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    val keys = session.keys
    fun info(id: String, challenge: ByteArray) = "Twelve/grant/v1/${keys.scope}/${album.id}/$id".toByteArray() + challenge
    suspend fun reload() {
        val (id, hasKey) = withContext(Dispatchers.IO) {
            val id = session.protection(album.id)
            id to (id != null && keys.key(album.id,id) != null)
        }
        keyID = id; unlocked = hasKey; ready = true
        vm.refreshProtection(session, album)
    }
    fun perform(action: suspend () -> Unit) {
        if (busy) return
        busy = true; message = ""
        scope.launch {
            try { action() }
            catch (cancelled: CancellationException) { throw cancelled }
            catch (error: Exception) { message = error.localizedMessage ?: L10n.text(R.string.ui_action_failed_try_again) }
            finally { busy = false }
        }
    }
    LaunchedEffect(album.id) { perform { reload() } }
    LaunchedEffect(generation) {
        if (generation == 0) return@LaunchedEffect
        val id = keyID ?: return@LaunchedEffect
        try {
            val pair = withContext(Dispatchers.Default) { AlbumCipher.keyPair() }
            val publicKey = encoded(AlbumCipher.publicKey(pair))
            val challenge = ByteArray(32).also(SecureRandom()::nextBytes)
            withContext(Dispatchers.IO) {
                session.call("/${album.id}/key-request","POST",JSONObject().put("publicKey",publicKey))
            }
            request = Uri.Builder().scheme("twelve-key").authority("request").appendPath(album.id).appendPath(id)
                .appendQueryParameter("pk",publicKey).fragment(encoded(challenge)).build().toString()
            val deadline = SystemClock.elapsedRealtime() + 300000
            while (SystemClock.elapsedRealtime() < deadline) {
                delay(2000)
                val received = withContext(Dispatchers.IO) {
                    val reply = JSONObject(session.call("/${album.id}/key-request"))
                    if (reply.isNull("envelope")) false else {
                        val key = AlbumCipher.unwrap(Base64.decode(reply.getString("envelope"),Base64.DEFAULT),pair,info(id,challenge),id)
                        ensureActive()
                        keys.install(album.id,id,key)
                        true
                    }
                }
                if (received) { request = null; reload(); return@LaunchedEffect }
            }
            request = null; message = L10n.text(R.string.ui_this_device_code_has_expired_generate_a_new_one)
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (error: Exception) { request = null; message = error.localizedMessage ?: L10n.text(R.string.ui_device_authorization_failed) }
    }
    AlbumPageTitle(L10n.text(R.string.ui_end_to_end_encryption))
    val id = keyID
    if (!ready) {
        if (busy) CircularProgressIndicator() else TextButton({ perform { reload() } }) { Text(L10n.text(R.string.ui_check_encryption_status)) }
    } else if (id == null) {
        Text(L10n.text(R.string.ui_end_to_end_encryption_is_off_once_enabled_it_cannot_2))
        if (!album.shared) Button({ confirming = true }, enabled = !busy) { Text(L10n.text(R.string.ui_encrypt_future_uploads)) }
    } else {
        Text(L10n.text(R.string.ui_end_to_end_encryption_is_on))
        if (unlocked) {
            Text(L10n.text(R.string.ui_this_device_is_authorized))
            if (!album.shared) Button({ scanning = true }, enabled = !busy) { Text(L10n.text(R.string.ui_scan_to_authorize_a_device)) }
        } else {
            Text(L10n.text(R.string.ui_show_the_album_owner_your_device_code_in_person))
            request?.let { AlbumQRCode(it) }
            Button({ message = ""; request = null; generation++ }, enabled = !busy) { Text(if (request == null) L10n.text(R.string.ui_show_device_code) else L10n.text(R.string.ui_generate_a_new_device_code)) }
        }
        if (scanning) AlbumConnectionScanner({ scanning = false }, { approving = DeviceCode.read(it,album.id,id) },
            accepts = { DeviceCode.read(it,album.id,id) != null })
        approving?.let { code ->
            AlertDialog(onDismissRequest={approving=null}, title={Text(L10n.text(R.string.ui_authorize_the_device_in_front_of_you))},
                text={Text(L10n.text(R.string.ui_this_device_will_be_able_to_decrypt_photos_it_has))}, confirmButton={
                    TextButton({ approving=null; perform {
                        withContext(Dispatchers.IO) {
                            val key = requireNotNull(keys.key(album.id,id))
                            val envelope = AlbumCipher.wrap(key,code.key,info(id,code.challenge))
                            session.call("/${album.id}/key-approval","POST",JSONObject()
                                .put("publicKey",encoded(code.key)).put("envelope",encoded(envelope)))
                        }
                        message = L10n.text(R.string.ui_device_authorized)
                    } }) { Text(L10n.text(R.string.ui_authorize)) }
                }, dismissButton={TextButton({approving=null}) { Text(L10n.text(R.string.ui_cancel)) }})
        }
    }
    if (confirming) AlertDialog(onDismissRequest={confirming=false},title={Text(L10n.text(R.string.ui_encryption_cannot_be_turned_off_once_enabled))},
        text={Text(L10n.text(R.string.ui_if_all_devices_with_keys_are_lost_encrypted_photos_cannot))}, confirmButton={
            TextButton({ confirming=false; perform {
                withContext(Dispatchers.IO) {
                    val candidate = keys.prepare(album.id)
                    val response = JSONObject(session.call("/${album.id}/encryption","POST",JSONObject().put("keyID",candidate)))
                    require(response.getInt("version")==1 && response.getString("keyID")==candidate)
                    keys.verify(album.id,candidate)
                }
                reload()
            } }) { Text(L10n.text(R.string.ui_turn_on_encryption)) }
        }, dismissButton={TextButton({confirming=false}) { Text(L10n.text(R.string.ui_cancel)) }})
    if (message.isNotEmpty()) Text(message)
}
