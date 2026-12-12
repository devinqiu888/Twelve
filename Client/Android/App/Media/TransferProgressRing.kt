package com.example.twelve

import androidx.compose.foundation.layout.*
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.colorResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp

@Composable
internal fun TransferProgressRing(transfers: AlbumTransfers, upload: Boolean, compact: Boolean = false) {
    val count: String
    val fraction: Float?
    if (upload) {
        val total = transfers.uploadTotal
        val done = total - transfers.uploadQueue.size
        count = if (total == 0) L10n.text(R.string.ui_preparing_upload) else L10n.text(R.string.ui_uploaded_1_2, done, total)
        fraction = if (transfers.stopUpload) null else transfers.uploadFraction?.let { (done + it) / total.coerceAtLeast(1) }
    } else {
        val progress by transfers.batch.progress.collectAsState()
        count = L10n.text(R.string.ui_saved_1_2, transfers.batch.batchDone, transfers.batch.targetCount)
        fraction = if (transfers.batch.stopping || progress.waiting || progress.size <= 0) null else
            (transfers.batch.batchDone + transfers.batch.batchFailed + progress.bytes.toFloat() / progress.size) / transfers.batch.targetCount.coerceAtLeast(1)
    }
    val color = colorResource(if (upload) R.color.album_upload else R.color.album_download)
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
        val ring = Modifier.size(if (compact) 16.dp else 22.dp)
        if (fraction == null) CircularProgressIndicator(modifier = ring, color = color, strokeWidth = 2.5.dp, trackColor = color.copy(alpha = .24f))
        else CircularProgressIndicator(progress = { fraction.coerceIn(0f, 1f) }, modifier = ring,
            color = color, strokeWidth = 2.5.dp, trackColor = color.copy(alpha = .24f))
        Text(count, maxLines = 1, overflow = TextOverflow.Ellipsis,
            style = if (compact) MaterialTheme.typography.bodySmall else MaterialTheme.typography.titleSmall)
    }
}
