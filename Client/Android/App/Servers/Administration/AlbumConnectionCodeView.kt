package com.example.twelve

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.size
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter

@Composable internal fun AlbumQRCode(url: String) {
    val bitmap = remember(url) {
        runCatching {
            val matrix = QRCodeWriter().encode(url, BarcodeFormat.QR_CODE, 600, 600)
            val pixels = IntArray(matrix.width * matrix.height) { index ->
                if (matrix[index % matrix.width, index / matrix.width]) Color.BLACK else Color.WHITE
            }
            Bitmap.createBitmap(pixels, matrix.width, matrix.height, Bitmap.Config.ARGB_8888)
        }.getOrNull()
    }
    if (bitmap != null) Image(bitmap.asImageBitmap(), L10n.text(R.string.ui_qr_code), Modifier.size(240.dp))
    else Text(L10n.text(R.string.ui_couldnt_display_the_qr_code_use_the_link))
}

@Composable internal fun AlbumConnectionCodeView(instance: Instance, name: String) {
    val context = LocalContext.current
    val link = instance.api.trimEnd('/') + "/connect"
    AlbumPageTitle(name)
    AlbumQRCode(link)
    androidx.compose.foundation.text.selection.SelectionContainer { Text(link) }
    Button({ context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).setType("text/plain")
        .putExtra(Intent.EXTRA_TEXT, link), null)) }) { Text(L10n.text(R.string.ui_share_connection_link)) }
}
