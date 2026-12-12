package com.example.twelve

import android.graphics.Bitmap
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
        Box(Modifier.fillMaxWidth().aspectRatio(1f).clip(MaterialTheme.shapes.extraLarge).background(colors.primaryContainer), contentAlignment = Alignment.Center) {
            val bitmap = cover
            if (bitmap != null) Image(bitmap.asImageBitmap(), null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            else Icon(if (album.locked) Icons.Rounded.Lock else Icons.Rounded.PhotoAlbum, null,
                Modifier.size(40.dp), tint = colors.onPrimaryContainer)
        }
        Column(Modifier.padding(horizontal=4.dp,vertical=8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(album.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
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
