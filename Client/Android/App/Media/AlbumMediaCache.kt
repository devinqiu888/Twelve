package com.example.twelve

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import org.json.JSONObject
import java.security.MessageDigest

internal class AlbumMediaCache(cacheDir: java.io.File) {
    private val directory = java.io.File(cacheDir, "album-thumbnails")
    private fun digest(bytes: ByteArray) =
        MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    private var generation = 0L

    private var invalidated = false

    @Synchronized
    fun invalidate() {
        generation++
        cache.evictAll()
        invalidated = true
    }

    @Synchronized
    fun removeInvalidated() {
        if (invalidated && directory.deleteRecursively()) invalidated = false
    }

    @Synchronized
    fun purge(): Boolean {
        generation++
        cache.evictAll()
        return directory.deleteRecursively()
    }

    private fun store(file: java.io.File, bytes: ByteArray) {
        runCatching {
            directory.mkdirs()
            val atomic = android.util.AtomicFile(file)
            val stream = atomic.startWrite()
            try {
                stream.write(bytes)
                atomic.finishWrite(stream)
            } catch (error: java.io.IOException) {
                atomic.failWrite(stream)
                throw error
            }
            directory.listFiles().orEmpty().sortedByDescending { it.lastModified() }
                .drop(96).forEach { it.delete() }
        }
    }

    private val cache = object : LruCache<String,Bitmap>(4*1024*1024) {
        override fun sizeOf(key:String, value:Bitmap) = value.allocationByteCount
    }
    fun clear() = cache.evictAll()
    fun get(session: Session,album: RemoteAlbum,item: RemoteItem): Bitmap? {
        val c=item.thumbnail ?: return null
        if (c.size !in 1L..(262144L + if (c.encrypted) AlbumCipher.overhead else 0)) return null
        val protection = session.readProtection(album, item)
        val secret = protection.decryptionKey
        val key=listOf(session.instance.api,session.bearer,album.id,item.id,c.hash).joinToString("|")
        val disk = java.io.File(directory, digest(key.toByteArray(Charsets.UTF_8)))
        val (ticketGeneration, cached) = synchronized(this) {
            if (!protection.protected) cache.get(key)?.let { return it }
            generation to if (!protection.protected && !invalidated) runCatching {
                if (disk.length() == c.size) disk.readBytes().takeIf { digest(it) == c.hash } else null
            }.getOrNull() else null
        }
        val bytes = cached ?: run {
            val ticket=JSONObject(session.call("/${album.id}/items/${item.id}/thumbnail","POST")).getString("token")
            AlbumHTTP.request("${session.instance.files}/${album.id}/${item.id}/files/thumbnail",bearer=ticket) { conn ->
                conn.inputStream.use { input ->
                    val out=ByteArray(c.size.toInt())
                    java.io.DataInputStream(input).readFully(out)
                    require(input.read()==-1)
                    out
                }
            }
        }
        require(digest(bytes) == c.hash)
        val decoded = if (secret == null) bytes else java.io.ByteArrayOutputStream().use { out ->
            AlbumCipher.transform(bytes.inputStream(), bytes.size.toLong(), out, secret,
                session.keys.mediaContext(album.id,item.id,"thumbnail"), true)
            out.toByteArray()
        }
        val options=BitmapFactory.Options().apply { inJustDecodeBounds=true }
        BitmapFactory.decodeByteArray(decoded,0,decoded.size,options)
        if(options.outWidth<=0 || options.outHeight<=0) return null
        options.inJustDecodeBounds=false; options.inSampleSize=1
        while(maxOf(options.outWidth,options.outHeight)/options.inSampleSize>320) options.inSampleSize*=2
        return BitmapFactory.decodeByteArray(decoded,0,decoded.size,options)?.also {
            if (!protection.protected) synchronized(this) {
                if (ticketGeneration == generation) {
                    cache.put(key, it)
                    if (cached == null && !invalidated) store(disk, bytes)
                }
            }
        }
    }
}
