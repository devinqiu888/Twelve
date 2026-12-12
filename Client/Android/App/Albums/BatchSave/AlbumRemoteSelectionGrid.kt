package com.example.twelve

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp

internal data class AlbumPreview(val image: android.graphics.Bitmap? = null, val loading: Boolean = true)

@Composable
private fun gridPreview(vm: AlbumLibrary, album: RemoteAlbum, item: RemoteItem): AlbumPreview {
    if (album.locked) return AlbumPreview(loading = false)
    return key(album.keyID) {
        val cover by produceState(AlbumPreview(), album.id, item.id, item.thumbnail) {
            value = AlbumPreview()
            val image = try { vm.thumbnail(album, item) }
            catch (cancelled: kotlinx.coroutines.CancellationException) { throw cancelled }
            catch (_: Exception) { null }
            value = AlbumPreview(image, loading = false)
        }
        cover
    }
}

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable internal fun AlbumRemoteSelectionGrid(vm:AlbumLibrary,album:RemoteAlbum) {
    var opened by remember(album.id) { mutableStateOf<String?>(null) }
    var confirming by remember(album.id) { mutableStateOf<RemoteItem?>(null) }
    var sharing by remember(album.id) { mutableStateOf(false) }
    var shareError by remember(album.id) { mutableStateOf<String?>(null) }
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    fun share(item: RemoteItem) {
        sharing = true
        scope.launch {
            try {
                shareAlbumOriginal(context, vm, album, item)
            } catch (cancelled: CancellationException) {
                throw cancelled
            } catch (failure: Exception) {
                shareError = failure.localizedMessage ?: context.getString(R.string.original_failed)
            } finally {
                sharing = false
            }
        }
    }
    confirming?.let { photo ->
        AlbumPhotoDeletionDialog(vm, album, listOf(photo)) { confirming = null }
    }
    androidx.compose.material3.pulltorefresh.PullToRefreshBox(isRefreshing=vm.refreshingMedia,onRefresh=vm::refreshMedia,modifier=Modifier.fillMaxSize()) {
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val columns=(maxWidth.value / 90).toInt().coerceAtLeast(2)
        LazyVerticalGrid(GridCells.Fixed(columns),modifier=Modifier.fillMaxSize(),
            horizontalArrangement=Arrangement.spacedBy(2.dp),verticalArrangement=Arrangement.spacedBy(2.dp)) {
            items(vm.items,key={it.id}) { item ->
                val live = item.kind == "livePhoto" || (item.kind == "photo" && NativeLivePhoto.known(context, item.original.hash))
                val label=(if(item.kind=="video") L10n.text(R.string.original_video) else if(live) L10n.text(R.string.original_live) else L10n.text(R.string.original_photo))+L10n.text(R.string.ui_comma)+item.original.name
                val selected=item.id in vm.selected
                val selectable = vm.canSelect(item)
                var menu by remember { mutableStateOf(false) }
                val idle = !vm.running && !vm.busy && !sharing
                val canShare = vm.canReadOriginal(item)
                val canSave = vm.canSave(item)
                val deletion = vm.photoDeletion(item)
                val hasActions = canShare || canSave || deletion != null
                val action = if (vm.selecting) Modifier.toggleable(selected, enabled = idle && selectable,
                    role = Role.Checkbox) { vm.toggle(item.id) }
                else Modifier.combinedClickable(enabled = idle, role = Role.Button,
                    onLongClickLabel = if (hasActions) L10n.text(R.string.ui_photo_actions) else null,
                    onLongClick = { if (hasActions) menu = true },
                    onClick = { opened = item.id })
                Box(Modifier.fillMaxWidth().aspectRatio(1f).clipToBounds().background(MaterialTheme.colorScheme.surfaceContainerHigh)
                    .then(action).semantics { contentDescription=label }) {
                    val cover=gridPreview(vm,album,item).image
                    if(cover!=null) Image(cover.asImageBitmap(),null,Modifier.matchParentSize(),contentScale=ContentScale.Crop)
                    else Icon(Icons.Rounded.Photo,null,Modifier.align(Alignment.Center),tint=MaterialTheme.colorScheme.onSurfaceVariant)
                    DropdownMenu(menu && idle && !vm.selecting && hasActions, { menu = false }) {
                        if (canShare) DropdownMenuItem(
                            text = { Text(stringResource(R.string.original_share)) },
                            leadingIcon = { Icon(Icons.Rounded.IosShare, null) },
                            onClick = { menu = false; share(item) }
                        )
                        if (canSave) DropdownMenuItem(
                            text = { Text(stringResource(R.string.original_save)) },
                            leadingIcon = { Icon(Icons.Rounded.Download, null) },
                            onClick = { menu = false; vm.download(setOf(item.id)) }
                        )
                        deletion?.let { PhotoDeleteMenuItem(it) { menu = false; confirming = item } }
                    }
                    if(album.keyID != null && !item.original.encrypted) Text(L10n.text(R.string.ui_unencrypted),Modifier.align(Alignment.TopStart).background(Color.Black.copy(alpha=.72f)).padding(horizontal=3.dp),color=Color.White,style=MaterialTheme.typography.labelSmall)
                    if(item.kind=="video" || live) Icon(if(item.kind=="video") Icons.Rounded.Videocam else Icons.Rounded.MotionPhotosOn,null,
                        Modifier.align(Alignment.BottomEnd).padding(4.dp).background(Color.Black.copy(alpha=.55f),CircleShape).padding(3.dp).size(16.dp),tint=Color.White)
                    if(vm.selecting && selectable) {
                        if(selected) Spacer(Modifier.matchParentSize().background(Color.Black.copy(alpha=.26f)))
                        Icon(if(selected) Icons.Rounded.CheckCircle else Icons.Rounded.RadioButtonUnchecked,null,
                            Modifier.align(Alignment.TopEnd).padding(4.dp).background(Color.Black.copy(alpha=.5f),CircleShape).size(22.dp),tint=Color.White)
                    }
                }
            }
        }
    }
    }
    val item = vm.items.firstOrNull { it.id == opened }
    if (item != null) {
        Dialog(onDismissRequest = { opened = null }, properties = DialogProperties(
            usePlatformDefaultWidth = false, decorFitsSystemWindows = false,
            dismissOnClickOutside = false
        )) {
            key(album.id, album.keyID, album.locked, album.download, item) {
                MediaDetailView(vm, album, item, gridPreview(vm, album, item), sharing,
                    share = { share(item) }, close = { opened = null }, modifier = Modifier.swipeMedia { offset ->
                        val items = vm.items
                        val current = items.indexOfFirst { it.id == opened }
                        if (current >= 0) items.getOrNull(current + offset)?.let { opened = it.id }
                    })
            }
        }
    } else if (opened != null) {
        LaunchedEffect(opened) { opened = null }
    }
    shareError?.let { error ->
        AlertDialog(onDismissRequest = { shareError = null }, title = { Text(L10n.text(R.string.ui_couldnt_share_original)) },
            text = { Text(error) }, confirmButton = { TextButton({ shareError = null }) { Text(L10n.text(R.string.ui_ok)) } })
    }
}
