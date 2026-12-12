package com.example.twelve

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.util.Size
import android.graphics.Bitmap
import java.io.File
import java.io.RandomAccessFile
import java.net.URI
import java.security.MessageDigest
import javax.net.ssl.HttpsURLConnection
import org.json.JSONObject

internal data class UploadEntry(val uri:Uri,val id:String=java.util.UUID.randomUUID().toString(), val paired:Uri?=null)

internal class AlbumUploads(private val ctx:Context,private val session:Session) {
    fun send(album:RemoteAlbum,item:UploadEntry,active:()->Unit,progress:(Long,Long)->Unit){
        active()
        require(!album.locked && album.access=="contribute") { L10n.text(R.string.ui_this_album_does_not_accept_unencrypted_originals) }
        val pinned = session.keys.pinnedID(album.id)
        val keyID = if (session.instance.api == AlbumServer.official || pinned != null) session.protection(album.id) else null
        val key = keyID?.let { requireNotNull(session.keys.key(album.id,it)) { L10n.text(R.string.ui_the_album_owner_needs_to_authorize_this_device) } }
        val resolver=ctx.contentResolver
        val mime = resolver.getType(item.uri).orEmpty()
        val kind = when {
            mime.startsWith("image/") && item.paired != null -> "livePhoto"
            mime.startsWith("image/") -> "photo"
            mime.startsWith("video/") && item.paired == null -> "video"
            else -> throw IllegalArgumentException(L10n.text(R.string.ui_choose_photos_or_videos))
        }
        val temporary = mutableListOf<File>()
        fun part(name:String,n:Long,hash:ByteArray)=JSONObject().put("filename",name).put("size",n)
            .put("sha256",hash.joinToString(""){"%02x".format(it)})
        val manifest = JSONObject()
        val files = linkedMapOf<String,File>()
        fun prepare(slot: String, uri: Uri, limit: Long) {
            require(uri.scheme == "content")
            val name = resolver.query(uri,arrayOf(OpenableColumns.DISPLAY_NAME),null,null,null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            } ?: throw java.io.IOException(L10n.text(R.string.ui_couldnt_read_the_original_file_name))
            require(name.isNotBlank() && name.length <= 255 && name.none { it == '/' || it == '\\' || it.code < 32 })
            val file = File.createTempFile("album-upload-",null,ctx.cacheDir)
            temporary.add(file)
            val digest = MessageDigest.getInstance("SHA-256")
            var size = 0L
            requireNotNull(resolver.openInputStream(uri)).use { input -> file.outputStream().use { out ->
                val buffer = ByteArray(128*1024)
                while (true) {
                    active()
                    val n = input.read(buffer)
                    if (n < 0) break
                    size += n
                    require(size <= limit) { L10n.text(R.string.ui_original_exceeds_the_service_size_limit) }
                    digest.update(buffer,0,n)
                    out.write(buffer,0,n)
                }
            } }
            require(size > 0) { L10n.text(R.string.ui_original_is_empty) }
            manifest.put(slot,part(name,size,digest.digest()))
            files[slot] = file
        }
        try {
            prepare("original",item.uri,(if (kind == "video") 1024L else 100L)*1024*1024)
            item.paired?.let { prepare("paired",it,1024L*1024*1024) }
            val motion = kind == "photo" && mime in setOf("image/jpeg", "image/heic", "image/heif") &&
                NativeLivePhoto.hasMotionTrack(ctx, files.getValue("original"))
            try {
                val bmp=resolver.loadThumbnail(item.uri,Size(320,320),null)
                try {
                    val f=File.createTempFile("album-preview-",null,ctx.cacheDir);temporary.add(f)
                    if(f.outputStream().use{bmp.compress(Bitmap.CompressFormat.JPEG,74,it)} && f.length() in 1L..262144L){
                        manifest.put("thumbnail",part("thumbnail.jpg",f.length(),MessageDigest.getInstance("SHA-256").digest(f.readBytes())));files["thumbnail"]=f
                    }
                } finally {bmp.recycle()}
            }catch(_:Exception){ /* Preview generation is optional; the original is not. */ }
            if (key != null) {
                for ((component, plain) in files.toMap()) {
                    val encrypted = File.createTempFile("album-sealed-",null,ctx.cacheDir)
                    temporary.add(encrypted)
                    plain.inputStream().use { input -> encrypted.outputStream().use { out ->
                        AlbumCipher.transform(input,plain.length(),out,key,session.keys.mediaContext(album.id,item.id,component),false,active)
                    } }
                    val sha = MessageDigest.getInstance("SHA-256")
                    encrypted.inputStream().use { input ->
                        val buffer = ByteArray(65536)
                        while (true) { active(); val size = input.read(buffer); if (size < 0) break; sha.update(buffer,0,size) }
                    }
                    val filename = manifest.getJSONObject(component).getString("filename")
                    manifest.put(component,part(filename,encrypted.length(),sha.digest()).put("keyID",keyID))
                    files[component] = encrypted
                }
            }
            val draft=JSONObject().put("id",item.id).put("kind",kind).put("components",manifest)
            if (motion) NativeLivePhoto.rememberMotion(ctx, manifest.getJSONObject("original").getString("sha256"))
            active()
            val grant=JSONObject(session.call("/"+album.id+"/uploads","POST",draft))
            if(grant.getBoolean("ready"))return
            val token=grant.getString("token");require(token.isNotBlank())
            val base=session.instance.files+"/"+album.id+"/"+item.id
            active()
            val state=JSONObject(AlbumHTTP.json(base+"/status",bearer=token))
            val step=state.getInt("partSize");require(step in 1..32*1024*1024)
            val total=files.values.sumOf { it.length() };var done=0L
            for((component,f) in files){
                val sent=state.getJSONObject("parts").optJSONArray(component)
                val known=(0 until (sent?.length()?:0)).map{sent!!.getInt(it)}.toSet()
                RandomAccessFile(f,"r").use { input ->
                    var offset=0L;var num=1
                    while(offset<f.length()){
                        active()
                        val len=minOf(step.toLong(),f.length()-offset).toInt()
                        if(num !in known){
                            val c=URI(base+"/"+component+"/parts/"+num).toURL().openConnection() as HttpsURLConnection
                            try{
                                c.instanceFollowRedirects=false;c.connectTimeout=12000;c.readTimeout=120000;c.requestMethod="PUT"
                                c.setRequestProperty("Authorization","Bearer "+token);c.doOutput=true;c.setFixedLengthStreamingMode(len);input.seek(offset)
                                c.outputStream.use { out ->
                                    val buf=ByteArray(128*1024);var left=len
                                    while(left>0){active();val k=minOf(left,buf.size);input.readFully(buf,0,k);out.write(buf,0,k);left-=k}
                                }
                                if(c.responseCode !in 200..299)throw java.io.IOException(L10n.text(R.string.ui_couldnt_upload_part_of_the_original)+c.responseCode+L10n.text(R.string.ui_close_paren))
                            } finally {c.disconnect()}
                        }
                        offset+=len;num++;done+=len;progress(done,total)
                    }
                }
            }
            active()
            AlbumHTTP.json(base+"/complete","POST",token)
        }finally{temporary.forEach { it.delete() }}
    }
}
