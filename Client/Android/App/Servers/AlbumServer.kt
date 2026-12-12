package com.example.twelve

import android.content.Context
import java.net.URI
import org.json.JSONObject

internal data class DeletionCapabilities(val dissolve: Boolean, val deletePhoto: Boolean, val leave: Boolean)

internal data class Instance(val api: String, val files: String, val invites: String, val name: String,
    val auth: String?, val authBase: String?, val password: Boolean, val deviceInvite: Boolean = false, val installationProof: Boolean = false,
    val deletionCapabilities: DeletionCapabilities? = null, val shortDeviceAdmission: Boolean = false, val playProject: Long? = null) {
    val label get() = if(api == AlbumServer.official) L10n.text(R.string.ui_twelve_official_service) else name
    val description get() = if(api == AlbumServer.official) label else L10n.text(R.string.ui_1_albums_2_files_3_authentication_4, name, api, files, authBase ?: L10n.text(R.string.ui_device_identity))
}
internal object AlbumServer {
    const val official = "https://twelve.example.com/friend-albums"
    const val officialInvites = "https://twelve.example.com/a"
    fun endpoint(input: String, defaultPath: String = ""): String {
        val uri = URI(input.trim())
        val host = requireNotNull(uri.host).lowercase().trimEnd('.')
        require(uri.scheme.equals("https", true) && uri.userInfo == null && uri.rawQuery == null && uri.rawFragment == null)
        require(listOf("icloud.com", "icloud.com.cn").none { host == it || host.endsWith(".$it") })
        val path = uri.rawPath.orEmpty()
        require('%' !in path && "//" !in path && path.split('/').none { it == "." || it == ".." })
        return "https://${uri.rawAuthority}" + path.trimEnd('/').ifEmpty { defaultPath }
    }
    private fun albumServerInfo(api: String): JSONObject {
        val channel = if (BuildConfig.GITHUB_ADMISSION) GithubAdmission.protocol else "play-integrity-v1"
        val headers = if (api == official) mapOf("X-Twelve-Admission" to channel) else emptyMap()
        return JSONObject(AlbumHTTP.json("$api/server-info", limit = 16384, headers = headers)).also {
            require(it.getString("service") == "friend-album" && it.getInt("version") == 1)
        }
    }

    private fun JSONObject.deletionCapabilities(): DeletionCapabilities {
        val capabilities = optJSONObject("capabilities")
        return DeletionCapabilities(capabilities?.opt("dissolveAlbum") == true,
            capabilities?.opt("deletePhoto") == true, capabilities?.opt("leaveAlbum") == true)
    }

    fun deletionCapabilities(api: String) = albumServerInfo(api).deletionCapabilities()

    fun inspect(input: String, qaOfficial: String? = null): Instance {
        val api = endpoint(input, "/friend-albums")
        return if (api == official || api == qaOfficial) officialOperation(L10n.text(R.string.ui_discovering_official_album_service)) {
            inspectEndpoints(api, qaOfficial)
        } else inspectEndpoints(api, qaOfficial)
    }

    private fun inspectEndpoints(api: String, qaOfficial: String?): Instance {
        fun info(base: String, service: String) = JSONObject(AlbumHTTP.json("$base/server-info", limit = 16384)).also {
            require(it.getString("service") == service && it.getInt("version") == 1)
        }
        val doc = albumServerInfo(api)
        val name = doc.getString("name").trim()
        require(name.length in 1..80 && doc.getString("storage").trim().length in 1..80)
        fun inspectFiles(): String = endpoint(doc.getString("transferBaseURL")).also {
            info(it, "friend-album-transfer")
        }
        val files = if (api == official || api == qaOfficial) {
            officialOperation(L10n.text(R.string.ui_discovering_official_file_service)) { inspectFiles() }
        } else inspectFiles()
        val invites = endpoint(doc.getString("invitationBaseURL"))
        val auth = doc.optString("authentication").takeIf { !doc.isNull("authentication") }
        val authBase = when (auth) {
            "feedmebro-v1" -> "https://api.example.com"
            "album-account-v1" -> endpoint(doc.getString("authenticationBaseURL")).also { require(URI(it).path.isEmpty()) }
            null -> null
            else -> error(L10n.text(R.string.ui_unsupported_sign_in_method))
        }
        val deviceInvite = auth == null && doc.optString("admission") == "device-invite-50"
        val playProject = doc.optString("androidIntegrityProject").toLongOrNull()?.takeIf {
            !BuildConfig.GITHUB_ADMISSION && api == official && deviceInvite && it > 0
        }
        val shortAdmission = if (BuildConfig.GITHUB_ADMISSION) {
            api == official && deviceInvite && doc.opt("androidGithubAdmission") == GithubAdmission.protocol
        } else {
            playProject != null || BuildConfig.ALBUM_QA && api == qaOfficial && deviceInvite &&
                doc.opt("deviceAdmissionCode") == "short-v2" && doc.opt("deviceAdmissionPolicy") == "short-only"
        }
        return Instance(api, files, invites, name, auth, authBase, doc.optInt("connectionPassword") == 1,
            deviceInvite, doc.optInt("installationProof") == 1, doc.deletionCapabilities(), shortAdmission, playProject)
    }
}

/** Credentials provisioned by the local Worker fixture into the private QA app directory. */
internal class ShortAdmissionFixture private constructor(
    val api: String,
    val bearer: String,
    val androidDevice: String
) {
    val invites get() = api.removeSuffix("/friend-albums") + "/a"

    companion object {
        fun load(context: Context): ShortAdmissionFixture? {
            if (!BuildConfig.ALBUM_QA) return null
            return runCatching {
                val data = JSONObject(context.openFileInput("short-admission-fixture.json")
                    .bufferedReader().use { it.readText() })
                val api = AlbumServer.endpoint(data.getString("api"))
                val origin = URI(api)
                require(origin.host == "localhost" && origin.port in 1024..65535 && origin.path == "/friend-albums")
                val bearer = data.getString("bearer")
                val tag = data.getString("androidDevice")
                require(AlbumDeviceIdentity.tokenFormat.matches(bearer) && AlbumDeviceIdentity.tokenFormat.matches(tag))
                ShortAdmissionFixture(api, bearer, tag)
            }.getOrNull()
        }
    }
}
