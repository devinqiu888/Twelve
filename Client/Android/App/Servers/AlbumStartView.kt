@file:OptIn(androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class)
package com.example.twelve

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.QrCodeScanner
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp

@Composable
internal fun AlbumStartView(
    busy: Boolean, notice: String, pendingInvite: Boolean,
    official: () -> Unit, scan: () -> Unit, manual: () -> Unit
) {
    BoxWithConstraints(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val viewport = maxHeight
        Column(
            Modifier.widthIn(max = 480.dp).fillMaxWidth().verticalScroll(rememberScrollState())
                .heightIn(min = viewport).padding(horizontal = 24.dp, vertical = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally
        ) {
            Spacer(Modifier.weight(1f))
            Image(painterResource(R.drawable.twelve_icon), contentDescription = null,
                modifier = Modifier.size(112.dp).shadow(8.dp, MaterialTheme.shapes.large))
            Spacer(Modifier.height(20.dp))
            Text(L10n.text(if (pendingInvite) R.string.ui_join_friends_album else R.string.ui_welcome),
                Modifier.semantics { heading() }, textAlign = TextAlign.Center,
                fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, style = MaterialTheme.typography.headlineLarge)
            Spacer(Modifier.height(12.dp))
            Text(L10n.text(if (pendingInvite) R.string.ui_connect_to_your_friends_album_service_to_join_their_album
                else R.string.ui_welcome_description), textAlign = TextAlign.Center,
                style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.weight(1f))
            Spacer(Modifier.height(32.dp))
            if (notice.isNotBlank()) {
                AlbumNotice(notice, error = true)
                Spacer(Modifier.height(8.dp))
            }
            Button(official, enabled = !busy, modifier = Modifier.fillMaxWidth().heightIn(min = 56.dp)) {
                if (busy) {
                    LoadingIndicator(Modifier.size(24.dp))
                    Spacer(Modifier.width(8.dp))
                }
                Text(L10n.text(R.string.ui_join_the_twelve_official_service), style = MaterialTheme.typography.titleMedium)
            }
            Spacer(Modifier.height(8.dp))
            TextButton(scan, enabled = !busy, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp)) {
                Icon(Icons.Rounded.QrCodeScanner, null)
                Spacer(Modifier.width(8.dp))
                Text(L10n.text(R.string.ui_scan_to_connect))
            }
            TextButton(manual, enabled = !busy) { Text(L10n.text(R.string.ui_manual_connection)) }
        }
    }
}
