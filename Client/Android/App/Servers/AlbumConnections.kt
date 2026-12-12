package com.example.twelve

import android.content.Context
import android.net.Uri
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The selected service and its issued session. Login codes and entered passwords never enter this record. */
internal class AlbumConnections(private val context: Context) {
    private val prefs = context.getSharedPreferences("album-connections", Context.MODE_PRIVATE)
    private val alias = "twelve-active-session-v1"

    private fun key(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        return store.getKey(alias, null) as? SecretKey ?: KeyGenerator.getInstance("AES", "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }

    private fun encode(s: Instance) = JSONObject().put("api", s.api).put("files", s.files)
        .put("invites", s.invites).put("name", s.name).put("auth", s.auth)
        .put("authBase", s.authBase).put("password", s.password).put("deviceInvite", s.deviceInvite)
        .put("installationProof", s.installationProof)

    private fun decode(data: JSONObject): Instance {
        fun optional(name: String) = data.optString(name).takeIf { !data.isNull(name) }
        return Instance(data.getString("api"), data.getString("files"), data.getString("invites"),
            data.getString("name"), optional("auth"), optional("authBase"),
            data.getBoolean("password"), data.getBoolean("deviceInvite"), data.optBoolean("installationProof"))
    }

    fun history(): List<Instance> {
        val rows = runCatching { org.json.JSONArray(prefs.getString("history", "[]")) }.getOrElse { return emptyList() }
        return (0 until rows.length()).mapNotNull { runCatching { decode(rows.getJSONObject(it)) }.getOrNull() }
    }

    fun remember(instance: Instance) {
        val rows = org.json.JSONArray()
        (listOf(instance) + history().filterNot { it.api == instance.api }).forEach { rows.put(encode(it)) }
        prefs.edit().putString("history", rows.toString()).apply()
    }

    fun select(session: Session) {
        val s = session.instance
        val data = encode(s).put("pass", session.pass).put("member", session.member)
        if (s.auth != null) data.put("bearer", session.bearer)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val bytes = cipher.iv + cipher.doFinal(data.toString().toByteArray(Charsets.UTF_8))
        val record = Base64.encodeToString(bytes, Base64.NO_WRAP)
        remember(s)
        prefs.edit().putString("active", record).putString("session:" + s.api, record).apply()
    }

    fun restore(api: String? = null): Session? {
        val record = prefs.getString(api?.let { "session:" + it } ?: "active", null) ?: return null
        val bytes = Base64.decode(record, Base64.NO_WRAP)
        require(bytes.size > 28)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes, 0, 12))
        val data = JSONObject(String(cipher.doFinal(bytes, 12, bytes.size - 12), Charsets.UTF_8))
        fun optional(name: String) = data.optString(name).takeIf { !data.isNull(name) }
        val instance = decode(data)
        val bearer = if (instance.auth == null) AlbumDeviceIdentity(context,instance).token()
            else data.getString("bearer")
        return Session(instance,bearer,optional("pass"),AlbumKeyStore(context,instance.api),optional("member"))
    }

    fun forget(api: String? = null) {
        val edit = prefs.edit().remove("active")
        api?.let { edit.remove("session:" + it) }
        edit.apply()
    }
}

internal data class AlbumLink(val api: String, val invitation: String?, val pairing: String? = null) {
    companion object {
        private val uuid = Regex("(?i)[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}")

        fun parse(uri: Uri): AlbumLink? = runCatching {
            var invite: String? = null
            var api: String? = null
            var pair: String? = null
            if (uri.scheme == "friendalbum") {
                require(uri.encodedAuthority == uri.host && uri.path.isNullOrEmpty() && uri.fragment == null)
                fun parameter(name: String) = uri.getQueryParameters(name).singleOrNull()
                when (uri.host) {
                    "connect" -> {
                        require(uri.queryParameterNames == setOf("server"))
                        api = AlbumServer.endpoint(requireNotNull(parameter("server")), "/friend-albums")
                    }
                    "claim" -> {
                        require(uri.queryParameterNames == setOf("server", "code"))
                        api = AlbumServer.endpoint(requireNotNull(parameter("server")), "/friend-albums")
                        pair = requireNotNull(parameter("code"))
                        require(pair.matches(Regex("[0-9a-f]{32}")))
                    }
                    "join" -> {
                        require(uri.queryParameterNames.all { it in setOf("url", "server") })
                        invite = AlbumServer.endpoint(requireNotNull(parameter("url")))
                        if ("server" in uri.queryParameterNames) api = AlbumServer.endpoint(requireNotNull(parameter("server")), "/friend-albums")
                    }
                    else -> error(L10n.text(R.string.ui_unknown_link))
                }
            } else {
                val url = AlbumServer.endpoint(uri.toString())
                if (url.endsWith("/connect")) api = AlbumServer.endpoint(url.removeSuffix("/connect"), "/friend-albums")
                else if (Uri.parse(url).path.isNullOrEmpty() || url.endsWith("/friend-albums")) api = AlbumServer.endpoint(url, "/friend-albums")
                else invite = url
            }
            if (invite != null) {
                require(uuid.matches(invite.substringAfterLast('/')))
                val parent = invite.substringBeforeLast('/')
                if (api == null) {
                    val parsed = java.net.URI(invite)
                    val base = if (parent.endsWith("/a")) parent.removeSuffix("/a") else "https://" + parsed.rawAuthority
                    api = AlbumServer.endpoint(base + "/friend-albums")
                }
            }
            AlbumLink(requireNotNull(api), invite, pair)
        }.getOrNull()
    }
}
