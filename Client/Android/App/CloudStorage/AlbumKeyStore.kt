package com.example.twelve

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import org.json.JSONObject

internal class AlbumKeyStore(context: Context, api: String) {
    val scope = AlbumCipher.fingerprint(api.toByteArray())
    private val prefs = context.getSharedPreferences("album-keys-v1", Context.MODE_PRIVATE)
    private val alias = "twelve-album-storage-v1"
    private companion object { val lock = Any() }
    private fun master(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        return store.getKey(alias,null) as? SecretKey ?: KeyGenerator.getInstance("AES","AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias,KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }
    private fun read(slot: String): ByteArray? {
        val raw = prefs.getString(slot,null) ?: return null
        val data = Base64.decode(raw,Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE,master(),GCMParameterSpec(128,data,0,12))
        cipher.updateAAD(slot.toByteArray())
        return cipher.doFinal(data,12,data.size-12)
    }
    private fun put(slot: String, value: ByteArray) {
        read(slot)?.let { require(it.contentEquals(value)) { L10n.text(R.string.ui_the_album_key_or_encryption_state_does_not_match) }; return }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE,master()); cipher.updateAAD(slot.toByteArray())
        val bytes = cipher.iv + cipher.doFinal(value)
        check(prefs.edit().putString(slot,Base64.encodeToString(bytes,Base64.NO_WRAP)).commit())
    }
    fun pinnedID(album: String): String? = synchronized(lock) {
        read("$scope/$album/pin")?.toString(Charsets.UTF_8)?.also {
            require(it.matches(Regex("[a-f0-9]{64}"))) { L10n.text(R.string.ui_invalid_album_key_record) }
        }
    }
    fun verify(album: String, id: String?) = synchronized(lock) {
        val slot = "$scope/$album/pin"
        if (id == null) require(read(slot) == null) { L10n.text(R.string.ui_encryption_state_changed_transfer_stopped) }
        else { require(id.matches(Regex("[a-f0-9]{64}"))); put(slot,id.toByteArray()) }
    }
    fun key(album: String, id: String): ByteArray? = synchronized(lock) {
        verify(album,id)
        read("$scope/$album/$id")?.also { require(AlbumCipher.fingerprint(it) == id) }
    }
    fun install(album: String, id: String, key: ByteArray) = synchronized(lock) {
        require(key.size == 32 && AlbumCipher.fingerprint(key) == id)
        verify(album,id)
        put("$scope/$album/$id",key)
    }
    fun prepare(album: String): String = synchronized(lock) {
        val slot = "$scope/$album"
        val pin = read("$slot/pin")?.toString(Charsets.UTF_8)
        if (pin != null) { require(key(album,pin) != null); return@synchronized pin }
        val candidate = read("$slot/candidate") ?: ByteArray(32).also { SecureRandom().nextBytes(it); put("$slot/candidate",it) }
        AlbumCipher.fingerprint(candidate).also { put("$slot/$it",candidate) }
    }
    fun mediaContext(album: String, item: String, part: String) = "media/$scope/$album/$item/$part"
}

internal fun Session.protection(album: String): String? {
    val state = JSONObject(call("/$album/encryption"))
    require(state.getInt("version") == 1 && state.has("keyID"))
    val id = state.optString("keyID").takeUnless { state.isNull("keyID") }
    keys.verify(album,id)
    return id
}

internal fun Session.readProtection(album: RemoteAlbum, item: RemoteItem): AlbumReadProtection {
    val pinned = keys.pinnedID(album.id)
    val policy = pinned ?: if (instance.api == AlbumServer.official) protection(album.id) else album.keyID
    return AlbumReadProtection.authorize(policy, listOfNotNull(item.original, item.thumbnail, item.paired).map { it.keyID }) {
        keys.key(album.id, it)
    }
}
