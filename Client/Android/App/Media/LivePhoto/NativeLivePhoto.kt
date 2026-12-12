package com.example.twelve

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import androidx.media3.common.MimeTypes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.inspector.MetadataRetriever
import androidx.media3.muxer.MuxerUtil
import java.io.File
import java.nio.channels.WritableByteChannel
import java.io.InputStream
import com.drew.imaging.ImageMetadataReader
import com.drew.metadata.exif.makernotes.AppleMakernoteDirectory
import com.drew.metadata.mov.metadata.QuickTimeMetadataDirectory

internal object NativeLivePhoto {
    private const val INDEX = "motion-photo-types"
    fun known(context: Context, hash: String) = context.getSharedPreferences(INDEX, Context.MODE_PRIVATE).contains(hash)
    fun rememberMotion(context: Context, hash: String) {
        val prefs = context.getSharedPreferences(INDEX, Context.MODE_PRIVATE)
        if (prefs.contains(hash)) return
        val entries = prefs.all
        prefs.edit().apply {
            if (entries.size >= 512) entries.minByOrNull { it.value as Long }?.let { remove(it.key) }
            putLong(hash, System.currentTimeMillis())
        }.apply()
    }

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    fun hasMotionTrack(context: Context, photo: File): Boolean {
        MetadataRetriever.Builder(context, MediaItem.fromUri(Uri.fromFile(photo))).build().use { probe ->
            return try {
                val tracks = probe.retrieveTrackGroups().get(4, java.util.concurrent.TimeUnit.SECONDS)
                (0 until tracks.length).any { tracks[it].type == C.TRACK_TYPE_VIDEO }
            } catch (_: java.util.concurrent.ExecutionException) { false }
            catch (_: java.util.concurrent.TimeoutException) { false }
        }
    }

    @androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
    fun writeMotionPhoto(still: File, video: File, work: File, output: WritableByteChannel) {
        val mime = when (video.extension.lowercase()) {
            "mov" -> MimeTypes.VIDEO_QUICK_TIME
            "mp4", "m4v" -> MimeTypes.VIDEO_MP4
            else -> error(L10n.text(R.string.ui_this_paired_video_cannot_be_saved_as_a_motion_photo))
        }
        // The official muxer accepts JPEG covers. Convert only the gallery copy, never the shared original.
        val jpeg = if (still.extension.lowercase() in setOf("jpg", "jpeg")) still else {
            val cover = File(work, "cover.jpg")
            val bitmap = ImageDecoder.decodeBitmap(ImageDecoder.createSource(still)) { decoder, info, _ ->
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                val pixels = info.size.width.toLong() * info.size.height
                if (pixels > 16_000_000) {
                    val scale = kotlin.math.sqrt(16_000_000.0 / pixels)
                    decoder.setTargetSize((info.size.width * scale).toInt().coerceAtLeast(1),
                        (info.size.height * scale).toInt().coerceAtLeast(1))
                }
            }
            try { cover.outputStream().use { check(bitmap.compress(Bitmap.CompressFormat.JPEG, 95, it)) } }
            finally { bitmap.recycle() }
            cover
        }
        jpeg.inputStream().use { image -> video.inputStream().use { clip ->
            // The album protocol doesn't carry a shutter timestamp; -1 means unspecified in Motion Photo XMP.
            MuxerUtil.createMotionPhotoFromJpegImageAndBmffVideo(image, -1L, clip, mime, output)
        } }
    }

    internal fun identifier(stream: InputStream, movie: Boolean): String? {
        val meta = ImageMetadataReader.readMetadata(stream)
        val id = if (movie) meta.getFirstDirectoryOfType(QuickTimeMetadataDirectory::class.java)
            ?.getString(QuickTimeMetadataDirectory.TAG_CONTENT_IDENTIFIER)
        else meta.getFirstDirectoryOfType(AppleMakernoteDirectory::class.java)
            ?.getString(AppleMakernoteDirectory.TAG_CONTENT_IDENTIFIER)
        return id?.trim()?.takeIf { it.isNotEmpty() }
    }

    /** Preserve both original resources when a multi-selection contains a uniquely matched Apple pair. */
    fun group(resolver: ContentResolver, selected: List<Uri>): List<UploadEntry> {
        val uris = selected.distinct()
        val images = uris.filter { resolver.getType(it)?.startsWith("image/") == true }
        val videos = uris.filter { resolver.getType(it)?.startsWith("video/") == true }
        if (images.isEmpty() || videos.isEmpty()) return uris.map(::UploadEntry)
        fun identifier(uri: Uri, movie: Boolean): String? {
            return try {
                resolver.openInputStream(uri)?.use { identifier(it,movie) }
            } catch (_: Exception) { null }
        }
        val stills = images.groupBy { identifier(it,false) }
        val clips = videos.groupBy { identifier(it,true) }
        val pairs = stills.mapNotNull { (id, matches) ->
            if (id == null || matches.size != 1) return@mapNotNull null
            clips[id]?.singleOrNull()?.let { matches.single() to it }
        }.toMap()
        val pairedVideos = pairs.values.toSet()
        return uris.filterNot { it in pairedVideos }.map { UploadEntry(it,paired = pairs[it]) }
    }
}
