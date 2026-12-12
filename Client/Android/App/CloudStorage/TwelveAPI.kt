package com.example.twelve

import java.io.ByteArrayOutputStream
import com.google.android.gms.tasks.Tasks
import com.google.android.play.core.integrity.StandardIntegrityManager.PrepareIntegrityTokenRequest
import com.google.android.play.core.integrity.StandardIntegrityManager.StandardIntegrityTokenRequest
import java.util.Base64
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import java.util.concurrent.TimeUnit
import java.io.IOException
import java.net.URI
import java.net.URLEncoder
import javax.net.ssl.HttpsURLConnection
import org.json.JSONArray
import org.json.JSONObject

internal class AlbumFailure(val status: Int, val code: String, val retry: Long, detail: String? = null,
    val retryAfter: Long = retry) : IOException(detail ?: when (code) {
    "CREATE_FORBIDDEN" -> L10n.text(R.string.ui_only_administrators_can_create_albums_on_this_service)
    "CREATE_LIMIT" -> L10n.text(R.string.ui_album_creation_limit_reached)
    "INVITATION_NOT_FOUND" -> L10n.text(R.string.ui_this_invitation_has_expired_contact_the_album_administrator)
    "LOGIN_REQUIRED" -> L10n.text(R.string.ui_your_session_has_expired_sign_in_again)
    "ANDROID_DEVICE_BOUND" -> L10n.text(R.string.ui_this_device_already_has_access_use_its_original_invitation_code)
    "ADMISSION_REQUIRED" -> L10n.text(R.string.ui_this_device_needs_an_invitation_code)
    "CONNECTION_REQUIRED" -> L10n.text(R.string.ui_verify_the_service_connection_password_again)
    "MEDIA_PERMISSION", "MEMBERSHIP_CHANGED" -> L10n.text(R.string.ui_this_member_cannot_save_this_original)
    else -> L10n.text(R.string.ui_request_failed_1, status)
})
internal val AlbumFailure.admissionDenied get() = status == 403 && code == "ADMISSION_REQUIRED"

/** Keep the failed operation visible without displaying a host, response body or credential. */
internal class OfficialConnectionFailure(stage: String, cause: Exception) : IOException(
    stage + "：" + when (cause) {
        is java.net.UnknownHostException -> L10n.text(R.string.ui_couldnt_resolve_the_domain_check_your_connection_and_try_again)
        is java.net.SocketTimeoutException -> L10n.text(R.string.ui_connection_timed_out_try_again)
        is javax.net.ssl.SSLException -> L10n.text(R.string.ui_secure_connection_failed_check_your_network_and_device_time)
        is java.net.ConnectException -> L10n.text(R.string.ui_couldnt_connect_check_your_network_and_try_again)
        is AlbumFailure -> L10n.text(R.string.ui_the_server_returned_http_1_try_again_later, cause.status)
        is IOException -> L10n.text(R.string.ui_request_interrupted_check_your_connection_and_try_again)
        else -> L10n.text(R.string.ui_unexpected_service_response_format_try_again)
    }, cause)

internal inline fun <T> officialOperation(stage: String, block: () -> T): T = try {
    block()
} catch (cancelled: kotlinx.coroutines.CancellationException) {
    throw cancelled
} catch (failure: OfficialConnectionFailure) {
    throw failure
} catch (error: Exception) {
    throw OfficialConnectionFailure(stage, error)
}

internal object AlbumHTTP {
    fun <T> request(url: String, method: String = "GET", bearer: String? = null, pass: String? = null,
                    body: JSONObject? = null, headers: Map<String, String> = emptyMap(),
                    read: (HttpsURLConnection) -> T): T {
        val c = URI(url).toURL().openConnection() as HttpsURLConnection
        try {
            c.instanceFollowRedirects = false; c.useCaches = false; c.connectTimeout = 12000; c.readTimeout = 25000
            c.requestMethod = method
            bearer?.let { c.setRequestProperty("Authorization", "Bearer $it") }
            pass?.let { c.setRequestProperty("X-Twelve-Connection", it) }
            headers.forEach { (name, value) -> c.setRequestProperty(name, value) }
            if (body != null) {
                c.doOutput = true; c.setRequestProperty("Content-Type", "application/json")
                c.outputStream.use { it.write(body.toString().toByteArray()) }
            } else if (method == "POST") { c.doOutput = true; c.setFixedLengthStreamingMode(0); c.outputStream.close() }
            val status = c.responseCode
            if (status !in 200..299) {
                val error = runCatching { c.errorStream?.use { JSONObject(String(bounded(it, 8192), Charsets.UTF_8)) } }.getOrNull()
                val retryAfter = c.getHeaderField("Retry-After")?.toLongOrNull()?.coerceAtLeast(1) ?: 2
                throw AlbumFailure(status, error?.optString("code").orEmpty(),
                    retryAfter.coerceAtMost(30),
                    error?.optString("error")?.takeIf { it.isNotBlank() }, retryAfter)
            }
            return read(c)
        } finally { c.disconnect() }
    }
    private fun bounded(input: java.io.InputStream, max: Int): ByteArray {
        val out = ByteArrayOutputStream(); val buf = ByteArray(8192)
        while (true) {
            val n = input.read(buf); if (n < 0) break
            if (out.size() + n > max) throw IOException(L10n.text(R.string.ui_service_response_too_large))
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }
    fun json(url: String, method: String = "GET", bearer: String? = null, pass: String? = null,
             body: JSONObject? = null, limit: Int = 4*1024*1024,
             headers: Map<String, String> = emptyMap(), expectedStatus: Int? = null) =
        request(url, method, bearer, pass, body, headers) { c ->
            if (expectedStatus != null && c.responseCode != expectedStatus) throw IOException(L10n.text(R.string.ui_invalid_service_confirmation))
            c.inputStream.use { String(bounded(it, limit), Charsets.UTF_8) }
        }
}
internal data class RemoteAlbum(val id: String, val title: String, val access: String, val keyID: String?, val manage: Boolean,
    val shared: Boolean, val mediaVersion: String?, val handoffID: String?, val unlocked: Boolean, val pendingCount: Int = 0, val serverMembership: Boolean? = null,
    val canDeletePhotos: Boolean = false, val membershipETag: String? = null, val revision: Long? = null) {
    val locked get() = keyID != null && !unlocked
    val download get() = !locked && access in setOf("contribute", "download")
}
internal data class ComponentInfo(val name: String, val size: Long, val hash: String, val keyID: String?) { val encrypted get() = keyID != null }
internal data class RemoteItem(val id: String, val kind: String, val original: ComponentInfo, val added: Long, val thumbnail: ComponentInfo?, val paired: ComponentInfo?) {
    val components get() = if (kind == "livePhoto" && paired != null)
        listOf("original" to original, "paired" to paired) else listOf("original" to original)
    val transferSize get() = components.sumOf { it.second.size }
    val supported get() = kind in setOf("photo","video") || (kind == "livePhoto" && paired != null)
}
internal data class Session(val instance: Instance, val bearer: String, val pass: String?, val keys: AlbumKeyStore, val member: String? = null) {
    @Volatile var onAdmissionDenied: ((AlbumFailure) -> Unit)? = null

    fun call(path: String = "", method: String = "GET", body: JSONObject? = null): String = try {
        AlbumHTTP.json(instance.api + path, method, bearer, pass, body).also {
            val album = path.removePrefix("/").substringBefore("/")
            if (instance.installationProof && member != null &&
                runCatching { uuid(album) }.isSuccess) AlbumInstallationProof.report(this, album)
        }
    } catch (failure: AlbumFailure) {
        if (failure.admissionDenied && instance.deviceInvite) onAdmissionDenied?.invoke(failure)
        throw failure
    }

    fun delete(album: RemoteAlbum, action: AlbumDestructiveAction, operation: java.util.UUID) {
        val headers = mutableMapOf("Idempotency-Key" to operation.toString())
        action.condition?.let { headers["If-Match"] = it }
        val data = AlbumHTTP.json(instance.api + "/" + album.id + action.path, "DELETE", bearer, pass,
            headers = headers, expectedStatus = 200, limit = 8192)
        val receipt = runCatching { JSONObject(data) }.getOrNull()
        val revision = receipt?.opt("revision")
        val member = receipt?.opt("memberID") as? String
        if (receipt?.opt("albumID") != album.id ||
            (revision !is Int && revision !is Long) || (revision as Number).toLong() <= 0 ||
            receipt.opt("state") != action.state ||
            (if (action.photoID == null) !receipt.isNull("photoID") else receipt.opt("photoID") != action.photoID) ||
            (if (action.condition == null) !receipt.isNull("memberID") else member.isNullOrBlank())) {
            throw IOException(L10n.text(R.string.ui_invalid_service_confirmation_try_again))
        }
    }

    fun albums(): List<RemoteAlbum> {
        val list = JSONArray(call())
        return (0 until list.length()).map { albumDTO(list.getJSONObject(it)) }
    }
    fun albumDTO(o: JSONObject): RemoteAlbum {
        val id = uuid(o.getString("id"))
        val keyID = o.optString("keyID").takeUnless { o.isNull("keyID") }
        val hosted = instance.api == AlbumServer.official
        if (hosted) keys.verify(id, keyID)
        return RemoteAlbum(id,o.getString("title"),
        if(o.isNull("access")) "contribute" else o.getString("access"),keyID,
        !o.optBoolean("shared",true) || o.optBoolean("assistant"),
        o.optBoolean("shared",true),o.optString("mediaVersion").takeUnless { o.isNull("mediaVersion") },
        o.optString("handoffID").takeUnless { o.isNull("handoffID") },
        keyID == null || (hosted && keys.key(id, keyID) != null), o.optInt("pendingCount").coerceAtLeast(0), o.opt("shared") as? Boolean,
        o.opt("canDeletePhotos") == true, o.opt("membershipETag") as? String,
        o.optLong("revision").takeIf { it > 0 })
    }
    fun items(album: RemoteAlbum, coverOnly: Boolean = false): List<RemoteItem> {
        val rows = linkedMapOf<String, RemoteItem>(); val seen = mutableSetOf<String>(); var after = ""
        do {
            val suffix = if (after.isEmpty()) "" else "?after=" + URLEncoder.encode(after,"UTF-8")
            val doc = JSONObject(call("/${album.id}/items$suffix")); val items = doc.getJSONArray("items")
            for (i in 0 until items.length()) {
                val item = items.getJSONObject(i); val parts = item.getJSONObject("components")
                fun component(j: JSONObject) = ComponentInfo(j.getString("filename"), j.getLong("size"), j.getString("sha256"), j.optString("keyID").takeUnless { j.isNull("keyID") }).also {
                    require(it.size >= 0 && it.hash.matches(Regex("[a-f0-9]{64}")))
                }
                val c = component(parts.getJSONObject("original"))
                val id = uuid(item.getString("id"))
                rows[id] = RemoteItem(id,item.getString("kind"),c,item.getLong("added"),parts.optJSONObject("thumbnail")?.let(::component),
                    parts.optJSONObject("paired")?.let(::component))
            }
            if (coverOnly) {
                val cover = rows.values.filter { it.thumbnail != null }.maxByOrNull { it.added }
                if (cover != null) return listOf(cover)
                rows.clear()
            }
            after = if (doc.isNull("after")) "" else doc.getString("after")
            check(after.isEmpty() || seen.add(after)) { L10n.text(R.string.ui_repeated_pagination_cursor) }
        } while (after.isNotEmpty())
        return rows.values.sortedByDescending { it.added }
    }
    private fun uuid(value: String) = value.also { require(it.matches(Regex("(?i)[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"))) }
}

internal class ShortAdmissionFailure(val failure: AlbumFailure, val stage: String? = null) : IOException(failure)

internal fun Session.redeemShortAdmission(code: String, tag: String, context: android.content.Context) {
    val headers = instance.playProject?.let { project ->
        val manager = com.google.android.play.core.integrity.IntegrityManagerFactory.createStandard(context)
        val prepare = PrepareIntegrityTokenRequest.builder().setCloudProjectNumber(project).build()
        val provider = Tasks.await(manager.prepareIntegrityToken(prepare), 60, TimeUnit.SECONDS)
        val message = listOf("POST", instance.api + "/admission/v2", bearer, tag, code).joinToString("\n")
        val digest = java.security.MessageDigest.getInstance("SHA-256").digest(message.toByteArray(Charsets.UTF_8))
        val hash = java.util.Base64.getUrlEncoder().withoutPadding().encodeToString(digest)
        val request = StandardIntegrityTokenRequest.builder().setRequestHash(hash).build()
        mapOf("X-Twelve-Play-Integrity" to Tasks.await(provider.request(request), 60, TimeUnit.SECONDS).token())
    }.orEmpty()
    val proof = JSONObject().put("code", code).put("androidDevice", tag)
    val response = try {
        AlbumHTTP.json(instance.api + "/admission/v2", "POST", bearer, pass, proof,
            limit = 4096, expectedStatus = 200, headers = headers)
    } catch (error: AlbumFailure) {
        throw ShortAdmissionFailure(error)
    }
    if (JSONObject(response).opt("admitted") != true) throw java.io.IOException(L10n.text(R.string.ui_invalid_device_access_confirmation_try_again))
}

internal object GithubAdmission {
    const val protocol = "github-key-v1"
    private val base64 = Base64.getUrlEncoder().withoutPadding()
    private val hex64 = Regex("[a-f0-9]{64}")

    fun encode(bytes: ByteArray): String = base64.encodeToString(bytes)

    fun challengeBytes(text: String): ByteArray {
        require(text.length == 43)
        return Base64.getUrlDecoder().decode(text).also {
            require(it.size == 32 && encode(it) == text)
        }
    }

    fun message(url: String, bearer: String, challenge: String, tag: String, code: String): ByteArray {
        require(hex64.matches(bearer) && hex64.matches(tag))
        require(code.length == ShortInviteCode.length && ShortInviteCode.normalize(code) == code)
        return listOf(protocol, "POST", url, AlbumCipher.fingerprint(bearer.toByteArray(Charsets.US_ASCII)),
            challenge, tag, code).joinToString("\n").toByteArray(Charsets.UTF_8)
    }
}

internal suspend fun Session.redeemGithubAdmission(code: String, tag: String) {
    check(BuildConfig.GITHUB_ADMISSION && instance.api == AlbumServer.official && instance.shortDeviceAdmission)
    val base = instance.api + "/admission/github/v1"
    val url = "$base/redeem"
    val job = currentCoroutineContext()
    fun post(stage: String, endpoint: String, body: JSONObject? = null): JSONObject {
        val raw = try {
            AlbumHTTP.json(endpoint, "POST", bearer, body = body, limit = 4096, expectedStatus = 200)
        } catch (error: AlbumFailure) {
            throw ShortAdmissionFailure(error, stage)
        } catch (error: IOException) {
            throw OfficialConnectionFailure(stage, error)
        }
        return officialOperation(stage) { JSONObject(raw) }
    }
    job.ensureActive()
    val challengeStage = L10n.text(R.string.ui_requesting_a_device_verification_challenge)
    val ticket = post(challengeStage, "$base/challenge")
    val challenge = officialOperation(challengeStage) { ticket.getString("challenge") }
    val bytes = officialOperation(challengeStage) { GithubAdmission.challengeBytes(challenge) }
    val expires = officialOperation(challengeStage) { ticket.get("expires") as Long }
    require(expires > System.currentTimeMillis()) { L10n.text(R.string.ui_the_device_verification_challenge_expired_try_again) }
    val message = GithubAdmission.message(url, bearer, challenge, tag, code)
    job.ensureActive()
    try {
        SideloadAttestationKey.create(bytes).use { key ->
            val chain = JSONArray(key.certificateChain.map { GithubAdmission.encode(it.encoded) })
            val proof = JSONObject().put("challenge", challenge).put("code", code).put("androidDevice", tag)
                .put("chain", chain).put("signature", GithubAdmission.encode(key.sign(message)))
            job.ensureActive()
            require(expires > System.currentTimeMillis()) { L10n.text(R.string.ui_the_device_verification_challenge_expired_try_again) }
            if (post(L10n.text(R.string.ui_submitting_device_proof), url, proof).opt("admitted") != true) throw IOException(L10n.text(R.string.ui_invalid_device_access_confirmation_try_again))
        }
    } catch (error: java.security.GeneralSecurityException) {
        throw IOException(L10n.text(R.string.ui_couldnt_obtain_hardware_attestation_check_device_compatibility_and_try_again), error)
    }
}
