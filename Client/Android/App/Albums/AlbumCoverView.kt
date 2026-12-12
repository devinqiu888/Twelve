package com.example.twelve

import android.graphics.Bitmap
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.foundation.Image
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.clickable
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException

@Composable
internal fun AlbumCoverView(vm: AlbumLibrary, album: RemoteAlbum) {
    val colors = MaterialTheme.colorScheme
    val cover by produceState<Bitmap?>(null, album.id, album.mediaVersion, album.locked, vm.coverRevision) {
        value = null
        try { value = vm.cover(album) }
        catch (e: CancellationException) { throw e }
        catch (_: Exception) { /* Keep the placeholder when a preview is unavailable. */ }
    }
    Column(Modifier.fillMaxWidth().clip(MaterialTheme.shapes.medium).clickable(enabled=!vm.busy,role=Role.Button){vm.open(album)}) {
        Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(MaterialTheme.shapes.small).background(colors.primaryContainer), contentAlignment = Alignment.Center) {
            val bitmap = cover
            if (bitmap != null) Image(bitmap.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            else if (!album.locked) AlbumLandscape(album.shared, Modifier.fillMaxSize())
            else Icon(Icons.Rounded.Lock, null,
                Modifier.size(40.dp), tint = colors.onPrimaryContainer)
        }
        Column(Modifier.padding(horizontal=4.dp,vertical=8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(album.title, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Text(stringResource(if(album.shared) R.string.album_shared else R.string.album_owned),style=MaterialTheme.typography.bodySmall)
            val transfers = vm.transfers(album.id)
            if (transfers.uploading) TransferProgressRing(transfers, upload = true, compact = true)
            if (transfers.batch.running) TransferProgressRing(transfers, upload = false, compact = true)
            if (album.keyID != null && !album.locked) Text(L10n.text(R.string.album_locked),style=MaterialTheme.typography.bodySmall)
            Text(if (album.locked) L10n.text(R.string.ui_encrypted_album_awaiting_device_authorization) else if (album.download) L10n.text(R.string.ui_can_download_originals) else L10n.text(R.string.ui_view_only),
                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
    }
}

@Composable
internal fun AlbumPrints() {
    BoxWithConstraints(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        val width = minOf(166.dp, maxWidth * .59f)
        Spacer(Modifier.height(width * 1.3f))
        for (dusk in listOf(true, false)) {
            Surface(
                modifier = Modifier.width(width)
                    .offset(width * (if (dusk) -.22f else .17f), width * (if (dusk) -.05f else .06f))
                    .rotate(if (dusk) -13f else 7f),
                shape = RoundedCornerShape(2.dp), shadowElevation = 6.dp,
                color = MaterialTheme.colorScheme.surfaceContainer
            ) {
                AlbumLandscape(dusk, Modifier.padding(7.dp, 7.dp, 7.dp, 19.dp).aspectRatio(152f / 122f))
            }
        }
    }
}

@Composable
private fun AlbumLandscape(dusk: Boolean, modifier: Modifier) {
    Canvas(modifier) {
        val w = size.width
        val h = size.height
        drawRect(if (dusk) Color(0xFFDBAB78) else Color(0xFFF2D9C2))
        drawCircle(Color(0xFFFFE0A3), size.minDimension * .13f, Offset(.72f * w, .29f * h))
        fun ridge(color: Color, vararg points: Float) {
            val path = Path().apply {
                moveTo(0f, h)
                for (i in points.indices step 2) lineTo(w * points[i], h * points[i + 1])
                lineTo(w, h)
                close()
            }
            drawPath(path, color)
        }
        ridge(if (dusk) Color(0xFFA87559) else Color(0xFFCFA885),
            0f,.70f, .18f,.48f, .25f,.53f, .40f,.30f, .58f,.58f, .73f,.42f, 1f,.63f)
        ridge(if (dusk) Color(0xFF7D5442) else Color(0xFFAB8263),
            0f,.72f, .17f,.62f, .36f,.74f, .62f,.57f, .72f,.61f, 1f,.43f)
        ridge(if (dusk) Color(0xFF573D36) else Color(0xFF7D5942),
            0f,.59f, .23f,.68f, .43f,.84f, .66f,.79f, .82f,.85f, 1f,.69f)
    }
}
