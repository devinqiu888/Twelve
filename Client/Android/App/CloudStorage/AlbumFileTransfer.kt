package com.example.twelve

import android.content.ContentValues
import android.content.Context
import android.os.Environment
import android.os.SystemClock
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.security.MessageDigest
import java.util.concurrent.CancellationException

// Filesystems used by the gallery and cache limit each filename component to 255 UTF-8 bytes.
internal fun downloadFilename(source: String, suffix: String? = null): String {
    val name = source.substringAfterLast('/').substringAfterLast('\\').filterNot { it.isISOControl() }
    require(name.isNotBlank() && !name.startsWith('.')) { L10n.text(R.string.ui_invalid_original_file_name) }
    val dot = name.lastIndexOf('.').takeIf { it > 0 } ?: name.length
    val extension = suffix ?: name.substring(dot)
    val budget = 255 - extension.toByteArray(Charsets.UTF_8).size
    val stem = name.substring(0, dot)
    var end = stem.length
    var bytes = stem.toByteArray(Charsets.UTF_8).size
    while (bytes > budget && end > 0) {
        val previous = stem.offsetByCodePoints(end, -1)
        bytes -= stem.substring(previous, end).toByteArray(Charsets.UTF_8).size
        end = previous
    }
    require(end > 0) { L10n.text(R.string.ui_invalid_original_file_name) }
    return stem.substring(0, end) + extension
}

internal class AlbumFileTransfer(private val ctx: Context, private val session: Session) {
    fun save(album: RemoteAlbum, item: RemoteItem, stopped: () -> Boolean, writing: () -> Unit = {}, progress: (Long, Boolean) -> Unit) {
        require(album.download && item.supported) { L10n.text(R.string.ui_you_dont_have_permission_to_read_this_original) }
        if (stopped()) throw CancellationException()
        if (item.kind == "livePhoto") {
            val work = File(ctx.cacheDir, "motion-export/" + java.util.UUID.randomUUID())
            val resolver = ctx.contentResolver
            var pending: android.net.Uri? = null
            try {
                val (still, video) = read(album, item, work, stopped, progress)
                if (stopped()) throw CancellationException()
                writing()
                val columns = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, downloadFilename(still.name, ".MP.jpg"))
                    put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
                    put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Twelve")
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                }
                val uri = checkNotNull(resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, columns))
                pending = uri
                android.os.ParcelFileDescriptor.AutoCloseOutputStream(checkNotNull(resolver.openFileDescriptor(uri, "w"))).use {
                    NativeLivePhoto.writeMotionPhoto(still, video, work, it.channel)
                }
                if (stopped()) throw CancellationException()
                check(resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null) == 1)
                pending = null
            } finally {
                try { pending?.let { resolver.delete(it, null, null) } } finally { work.deleteRecursively() }
            }
            return
        }
        val name = downloadFilename(item.original.name)
        val video = item.kind == "video"
        val expectedType = if (video) "video/" else "image/"
        val types = MimeTypeMap.getSingleton()
        val mime = when (val ext = name.substringAfterLast('.', "").lowercase()) {
            "mov" -> "video/quicktime"
            "heic" -> "image/heic"
            "heif" -> "image/heif"
            else -> types.getMimeTypeFromExtension(ext)
        }
        fun publish(displayName: String, mime: String, write: (OutputStream) -> Unit) {
            val collection = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
            val directory = if (video) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES
            val resolver = ctx.contentResolver
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                put(MediaStore.MediaColumns.MIME_TYPE, mime)
                put(MediaStore.MediaColumns.RELATIVE_PATH, "$directory/Twelve")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = checkNotNull(resolver.insert(collection, values))
            var complete = false
            try {
                checkNotNull(resolver.openOutputStream(uri)).use(write)
                if (stopped()) throw CancellationException()
                writing()
                check(resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null) == 1)
                complete = true
            } finally {
                if (!complete) resolver.delete(uri, null, null)
            }
        }
        if (mime?.startsWith(expectedType) == true) {
            val key = session.readProtection(album, item).decryptionKey
            download(album, item, "original", item.original, key, stopped, progress) { write -> publish(name, mime, write) }
            return
        }
        // Content providers can upload a valid image or video with no usable filename extension.
        val work = File(ctx.cacheDir, "gallery-export/" + java.util.UUID.randomUUID())
        try {
            val file = read(album, item, work, stopped, progress).single()
            val detected = if (video) {
                val retriever = android.media.MediaMetadataRetriever()
                try {
                    retriever.setDataSource(file.path)
                    retriever.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_MIMETYPE)
                } finally { retriever.release() }
            } else {
                android.graphics.BitmapFactory.Options().apply {
                    inJustDecodeBounds = true
                    android.graphics.BitmapFactory.decodeFile(file.path, this)
                }.outMimeType
            }
            require(detected?.startsWith(expectedType) == true) { L10n.text(R.string.ui_the_system_gallery_does_not_support_this_original_format) }
            val extension = requireNotNull(types.getExtensionFromMimeType(detected)) { L10n.text(R.string.ui_the_system_gallery_does_not_support_this_original_format) }
            publish(downloadFilename(name, ".$extension"), detected) { output ->
                file.inputStream().use { it.copyTo(output) }
            }
        } finally { work.deleteRecursively() }
    }

    fun read(album: RemoteAlbum, item: RemoteItem, folder: File, stopped: () -> Boolean, progress: (Long, Boolean) -> Unit): List<File> {
        require(album.download && item.supported) { L10n.text(R.string.ui_you_dont_have_permission_to_read_this_original) }
        if (stopped()) throw CancellationException()
        val key = session.readProtection(album, item).decryptionKey
        val files = mutableListOf<File>()
        var offset = 0L
        try {
            for ((part, info) in item.components) {
                val dir = File(folder,part)
                check(dir.mkdirs() || dir.isDirectory)
                val file = File(dir,downloadFilename(info.name))
                files.add(file)
                download(album,item,part,info,key,stopped,{ n, waiting -> progress(offset+n,waiting) }) { writeVerified ->
                    file.outputStream().use(writeVerified)
                }
                offset += info.size
            }
            return files
        } catch (error: Exception) {
            files.forEach { it.delete() }
            throw error
        }
    }

    private fun download(
        album: RemoteAlbum, item: RemoteItem, part: String, info: ComponentInfo, key: ByteArray?,
        stopped: () -> Boolean, progress: (Long, Boolean) -> Unit,
        receive: ((OutputStream) -> Unit) -> Unit
    ) {
        fun active() { if (stopped()) throw CancellationException() }
        fun ticket(): String {
            active()
            return JSONObject(session.call("/${album.id}/items/${item.id}/$part", "POST")).getString("token")
        }
        var token = ticket()
        var renewed = false
        while (true) {
            active()
            try {
                AlbumHTTP.request("${session.instance.files}/${album.id}/${item.id}/files/$part", bearer = token) { connection ->
                    require(connection.responseCode == 200) { L10n.text(R.string.ui_the_response_did_not_contain_the_complete_original) }
                    if (connection.contentLengthLong >= 0 && connection.contentLengthLong != info.size) throw IOException(L10n.text(R.string.ui_original_file_size_verification_failed))
                    val sealed = key?.let { File.createTempFile("album-read-", null, ctx.cacheDir) }
                    try {
                        fun writeVerified(output: OutputStream) {
                            val sha = MessageDigest.getInstance("SHA-256")
                            var count = 0L
                            var last = 0L
                            progress(0, false)
                            connection.inputStream.use { input ->
                                val buffer = ByteArray(65536)
                                while (true) {
                                    active()
                                    val n = input.read(buffer)
                                    if (n < 0) break
                                    count += n
                                    if (count > info.size) throw IOException(L10n.text(R.string.ui_original_exceeds_the_size_listed_in_the_manifest))
                                    output.write(buffer, 0, n)
                                    sha.update(buffer, 0, n)
                                    val now = SystemClock.elapsedRealtime()
                                    if (now - last >= 100) { progress(count, false); last = now }
                                }
                            }
                            val digest = sha.digest().joinToString("") { "%02x".format(it) }
                            if (count != info.size || digest != info.hash) throw IOException(L10n.text(R.string.ui_the_original_failed_size_or_sha_256_verification_and_was))
                            active()
                            progress(count, false)
                        }
                        if (sealed == null) receive(::writeVerified)
                        else {
                            sealed.outputStream().use(::writeVerified)
                            receive { out -> sealed.inputStream().use { input ->
                                AlbumCipher.transform(input,sealed.length(),out,key,session.keys.mediaContext(album.id,item.id,part),true,::active)
                            } }
                        }
                    } finally { sealed?.delete() }
                }
                return
            } catch (error: AlbumFailure) {
                if (error.status == 401 && error.code == "TRANSFER_UNAUTHORIZED" && !renewed) {
                    renewed = true
                    token = ticket()
                    continue
                }
                if (error.status != 429 || error.code != "DOWNLOAD_BUSY") throw error
                progress(0, true)
                renewed = false
                var remaining = error.retry * 1000 + kotlin.random.Random.nextLong(501)
                while (remaining > 0) {
                    active()
                    val interval = minOf(remaining, 200)
                    Thread.sleep(interval)
                    remaining -= interval
                }
            }
        }
    }
}
