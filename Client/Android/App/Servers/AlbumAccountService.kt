package com.example.twelve

import android.content.Context
import org.json.JSONObject

internal object AlbumAccountService {
    fun acceptsLoginCode(code: String) = code.trim().matches(Regex("fac_[a-f0-9]{64}"))

    fun sendCode(instance: Instance, phone: String) {
        require(instance.auth == "feedmebro-v1" && phone.matches(Regex("\\+[1-9][0-9]{6,14}")))
        check(JSONObject(AlbumHTTP.json("https://api.example.com/api/auth/phone/send-code","POST",
            body=JSONObject().put("phoneNumber",phone))).getBoolean("success"))
    }
    private fun credential(s: Instance, phone: String, code: String, googleIDToken: String?): String {
        if (googleIDToken != null) {
            require(s.auth == "feedmebro-v1" && s.authBase == "https://api.example.com" && googleIDToken.isNotBlank())
            return JSONObject(AlbumHTTP.json(s.authBase + "/api/auth/friend-album/login/google", "POST",
                body = JSONObject().put("id_token",googleIDToken))).getString("token")
        }
        return if (s.auth == "feedmebro-v1") {
                require(phone.matches(Regex("\\+[1-9][0-9]{6,14}")) && code.matches(Regex("[0-9]{6}")))
                JSONObject(AlbumHTTP.json("https://api.example.com/api/auth/phone/verify","POST",
                    body=JSONObject().put("phoneNumber",phone).put("code",code))).getString("token")
            } else code.also { require(acceptsLoginCode(it)) { L10n.text(R.string.ui_invalid_personal_sign_in_code_format) } }
    }
    fun adminProof(s: Instance, scope: String, phone: String, code: String, googleIDToken: String? = null): String {
        require(s.auth != null)
        val login = credential(s, phone, code, googleIDToken)
        val body = JSONObject().put("audience",s.api).put("scope",scope)
        return JSONObject(AlbumHTTP.json(s.authBase + "/api/auth/friend-album/admin-proof", "POST", login, body = body)).getString("proof")
    }

    fun restoreMember(session: Session): String {
        val server = session.instance
        val authBase = requireNotNull(server.authBase)
        val result = JSONObject(AlbumHTTP.json(authBase + "/api/auth/friend-album/verify", "POST",
            session.bearer, body = JSONObject().put("audience", server.api), limit = 4096))
        return result.getString("member").also { require(it.matches(Regex("[a-f0-9]{64}"))) }
    }

    fun connect(s: Instance, password: String): String =
        JSONObject(AlbumHTTP.json(s.api + "/connection", "POST",
            body = JSONObject().put("password", password))).getString("token")

    fun login(ctx: Context, s: Instance, phone: String, code: String, pass: String?, googleIDToken: String? = null): Session {
        require(!s.password || !pass.isNullOrBlank())
        var member: String? = null
        val bearer = if (s.auth == null) AlbumDeviceIdentity(ctx,s).token() else {
            val login = credential(s, phone, code, googleIDToken)
            val grant = JSONObject(AlbumHTTP.json(s.authBase+"/api/auth/friend-album/session","POST",login,
                body=JSONObject().put("audience",s.api)))
            require(grant.getDouble("expiresAt") > System.currentTimeMillis()/1000.0 && grant.getString("member").matches(Regex("[a-f0-9]{64}")))
            member = grant.getString("member")
            grant.getString("token").also { require(it.matches(Regex("fa1\\.[a-f0-9]{64}"))) }
        }
        return Session(s,bearer,pass,AlbumKeyStore(ctx,s.api),member)
    }
}
