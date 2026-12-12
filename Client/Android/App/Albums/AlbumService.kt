package com.example.twelve

import org.json.JSONArray
import org.json.JSONObject

internal data class Invitation(val code:String,val title:String,val mode:String,val status:String,val legacy:Boolean=false)
internal data class ApplicationStatus(val id:String,val title:String,val label:String)
internal data class Applicant(val id:String,val name:String,val note:String,val access:String="contribute",val assistant:Boolean=false)
internal data class Membership(val owner:Boolean,val mode:String,val expires:Long,val requests:List<Applicant>,val members:List<Applicant>,val offeredTo:String?)
internal class AlbumService(private val s:Session) {
    private fun post(path:String, vararg values:Pair<String,String>) = JSONObject(s.call(path,"POST",JSONObject(values.toMap())))
    fun applications():List<ApplicationStatus> {
        val rows=JSONArray(s.call("/applications"))
        return (0 until rows.length()).mapNotNull { index ->
            val row=rows.getJSONObject(index)
            val label=when(row.getString("status")) {"pending"->L10n.text(R.string.ui_waiting_for_administrator_approval);"denied"->L10n.text(R.string.ui_request_declined);"removed"->L10n.text(R.string.ui_removed_from_album);else->return@mapNotNull null}
            ApplicationStatus(row.getString("id"),row.getString("title"),label)
        }
    }
    fun mayCreate() = JSONObject(s.call("/instance")).getBoolean("canCreate")
    fun create(id:String,title:String,mode:String,encrypted:Boolean):RemoteAlbum {
        require(title.isNotBlank() && title.length<=120 && mode in setOf("approval","link"))
        if(mode=="approval") try {
            JSONArray(s.call("/applications"))
        } catch (e: AlbumFailure) {
            if (e.status != 404) throw e
            throw IllegalArgumentException(L10n.text(R.string.ui_update_the_service_to_use_approval_for_join_requests))
        }
        val body = JSONObject().put("id",id).put("title",title).put("joinMode",mode)
        val key = if (encrypted) {
            require(s.instance.api == AlbumServer.official)
            s.keys.prepare(id).also { s.keys.verify(id,it); body.put("keyID",it) }
        } else null
        val a = s.albumDTO(JSONObject(s.call(if (encrypted) "/encrypted" else "", "POST", body)))
        require(a.id==id && a.title==title && a.keyID == key) { L10n.text(R.string.ui_couldnt_confirm_the_new_album_go_back_and_refresh_the) }
        return a
    }
    fun configure(a:RemoteAlbum,mode:String,days:Int,total:Int?,per:Int):String {
        val warnings=mutableListOf<String>()
        if(days>0) try {
            val path="/"+a.id+"/members"
            require(post(path,"action" to "expiry","days" to days.toString()).getLong("expires")>0)
            if(mode=="link") require(post(path,"action" to "mode","mode" to mode).getString("mode")==mode)
        } catch(_:Exception){ warnings+=L10n.text(R.string.ui_couldnt_verify_the_invitation_settings_check_them_before_sharing_the)}
        if(total!=null) try {
            val result=JSONObject(s.call("/"+a.id+"/download-settings","PATCH",JSONObject().put("albumLimit",total).put("memberLimit",per)))
            require(result.getInt("albumLimit")==total && result.getInt("memberLimit")==per)
        } catch(_:Exception){ warnings+=L10n.text(R.string.ui_couldnt_verify_the_simultaneous_download_limit_2)}
        return if(warnings.isEmpty()) "" else L10n.text(R.string.ui_album_already_created)+warnings.joinToString(" ")
    }
    private fun code(link:String):String {
        val base=s.instance.invites.trimEnd('/')+"/"
        val id=link.trim().removePrefix(base)
        require(link.trim()==base+id && id.matches(Regex("(?i)[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}"))) { L10n.text(R.string.ui_paste_the_https_album_invitation_link_for_this_service_a) }
        return id
    }
    fun share(a:RemoteAlbum)=JSONObject(s.call("/"+a.id+"/invite")).getString("url").also { code(it) }
    private fun invitation(id:String,r:JSONObject)=Invitation(id,r.getString("title"),r.getString("mode"),r.getString("status"))
    fun preview(link:String):Invitation {
        val id=code(link)
        return try {
            invitation(id,post("/invitation","invitation" to id))
        } catch (e: AlbumFailure) {
            if (e.status != 404 || e.code == "INVITATION_NOT_FOUND") throw e
            Invitation(id, L10n.text(R.string.ui_album_shared_by_a_friend), "link", "new", legacy = true)
        }
    }
    fun apply(i:Invitation,name:String,note:String):Invitation {
        require(name.isNotBlank() && name.length<=40 && note.length<=200)
        return invitation(i.code,post("/applications","invitation" to i.code,"name" to name.trim(),"note" to note.trim()))
    }
    fun joined(i:Invitation):RemoteAlbum {
        require(i.status=="joined" || i.legacy); return s.albumDTO(post("/join","invitation" to i.code))
    }
    fun membership(a:RemoteAlbum,fields:Map<String,String>):Membership {
        val path="/"+a.id+"/members"
        val doc=if(fields.isEmpty()) JSONObject(s.call(path)) else JSONObject(s.call(path,"POST",JSONObject(fields)))
        fun people(key:String):List<Applicant> {
            val rows=doc.getJSONArray(key)
            return (0 until rows.length()).map { rows.getJSONObject(it) }.map { Applicant(it.getString("id"),it.getString("name"),it.optString("note"),it.optString("access","contribute"),it.optInt("assistant")==1) }
        }
        return Membership(doc.optBoolean("isOwner"),doc.getString("mode"),doc.optLong("expires"),people("requests"),people("members"),doc.optString("offeredTo").takeUnless { doc.isNull("offeredTo") })
    }
}
