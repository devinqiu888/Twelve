@file:OptIn(androidx.compose.material3.ExperimentalMaterial3ExpressiveApi::class,
    androidx.compose.foundation.layout.ExperimentalLayoutApi::class)

package com.example.twelve

import android.content.ClipData
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.widget.MediaController
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.res.stringResource
import androidx.core.content.FileProvider
import kotlinx.coroutines.CancellationException
import java.io.File
import java.util.UUID
import android.net.Uri
import android.widget.VideoView
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.rememberTransformableState
import androidx.compose.foundation.gestures.transformable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.geometry.center
import androidx.compose.ui.geometry.isSpecified
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.painter.BitmapPainter
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.min

internal fun Modifier.swipeMedia(onPage: (Int) -> Unit): Modifier = composed {
    val latestOnPage by rememberUpdatedState(onPage)
    var multiplePointers by remember { mutableStateOf(false) }
    pointerInput(Unit) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            multiplePointers = false
            do {
                val event = awaitPointerEvent(PointerEventPass.Initial)
                if (event.changes.count { it.pressed } > 1) multiplePointers = true
            } while (event.changes.any { it.pressed })
        }
    }.pointerInput(Unit) {
        val threshold = 56.dp.toPx()
        var distance = 0f
        detectHorizontalDragGestures(
            onDragStart = { distance = 0f },
            onDragEnd = {
                if (!multiplePointers) {
                    if (distance <= -threshold) latestOnPage(1)
                    if (distance >= threshold) latestOnPage(-1)
                }
            }
        ) { _, delta -> distance += delta }
    }
}

@Composable
private fun ZoomableMediaPhoto(painter: Painter, description: String, modifier: Modifier) {
    var viewport by remember { mutableStateOf(Size.Zero) }
    var scale by remember { mutableFloatStateOf(1f) }
    var offset by remember { mutableStateOf(Offset.Zero) }
    val transform = rememberTransformableState { centroid, zoom, pan, _ ->
        val nextScale = (scale * zoom).coerceIn(1f, 4f)
        val center = viewport.center
        val anchor = if (centroid.isSpecified) centroid - center else Offset.Zero
        val nextOffset = anchor + (offset - anchor) * (nextScale / scale) + pan
        val intrinsicSize = painter.intrinsicSize
        val fitted = if (intrinsicSize.isSpecified && !intrinsicSize.isEmpty()) {
            val fit = min(viewport.width / intrinsicSize.width, viewport.height / intrinsicSize.height)
            intrinsicSize * fit
        } else viewport
        val maxX = ((fitted.width * nextScale - viewport.width) / 2).coerceAtLeast(0f)
        val maxY = ((fitted.height * nextScale - viewport.height) / 2).coerceAtLeast(0f)
        offset = Offset(nextOffset.x.coerceIn(-maxX, maxX), nextOffset.y.coerceIn(-maxY, maxY))
        scale = nextScale
    }
    Image(painter, description, modifier.clipToBounds()
        .onSizeChanged { viewport = Size(it.width.toFloat(), it.height.toFloat()) }
        .transformable(transform, canPan = { scale > 1f })
        .graphicsLayer {
            scaleX = scale
            scaleY = scale
            translationX = offset.x
            translationY = offset.y
        }, contentScale = ContentScale.Fit)
}

@Composable
internal fun MediaDetailView(
    vm: AlbumLibrary, album: RemoteAlbum, item: RemoteItem, preview: AlbumPreview,
    sharing: Boolean, share: () -> Unit, close: () -> Unit, modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val canRead = vm.canReadOriginal(item)
    val video = item.kind == "video"
    val listedAlbum = vm.listedAlbum
    val deletion = vm.photoDeletion(item)
    var confirming by remember { mutableStateOf(false) }
    var details by remember { mutableStateOf(false) }
    var loadOriginal by remember { mutableStateOf(false) }
    var still by remember { mutableStateOf<Bitmap?>(null) }
    var movie by remember { mutableStateOf<File?>(null) }
    var motionPhoto by remember(item.id) { mutableStateOf<File?>(null) }
    val live = item.kind == "livePhoto" || motionPhoto != null
    LaunchedEffect(item.id, canRead) {
        if (canRead && item.kind == "photo" && (NativeLivePhoto.known(context, item.original.hash) ||
            item.original.name.matches(Regex("(?i).*MP[.](jpe?g|heic|heif)")))) loadOriginal = true
    }
    var replays by remember { mutableIntStateOf(0) }
    var error by remember { mutableStateOf<String?>(null) }
    var progress by remember { mutableStateOf(TransferState()) }
    val folder = remember { File(context.cacheDir, "view-originals/" + UUID.randomUUID()) }
    val transferring = vm.running || sharing || loadOriginal

    LaunchedEffect(loadOriginal) {
        if (!loadOriginal) return@LaunchedEffect
        progress = TransferState()
        try {
            val files = vm.readOriginal(album, item, folder) { bytes, waiting ->
                progress = TransferState(item.original.name, bytes, item.transferSize, waiting)
            }
            if (video) movie = files.first()
            else still = withContext(Dispatchers.IO) {
                if (item.kind == "photo" && NativeLivePhoto.hasMotionTrack(context, files.first())) {
                    NativeLivePhoto.rememberMotion(context, item.original.hash)
                    motionPhoto = files.first()
                }
                ImageDecoder.decodeBitmap(ImageDecoder.createSource(files.first())) { decoder, info, _ ->
                    val largest = maxOf(info.size.width, info.size.height)
                    decoder.setTargetSampleSize(((largest.toLong() + 4095) / 4096).toInt().coerceAtLeast(1))
                }
            }
        } catch (cancelled: CancellationException) {
            throw cancelled
        } catch (failure: Exception) {
            error = failure.localizedMessage ?: context.getString(R.string.original_failed)
        } finally {
            loadOriginal = false
        }
    }

    Surface(color = Color.Black, contentColor = Color.White) {
        Box(modifier.fillMaxSize().clipToBounds(), contentAlignment = Alignment.Center) {
            val playback = movie
            val image = still ?: preview.image
            if (playback != null) {
                AndroidView(factory = { ctx ->
                    VideoView(ctx).apply {
                        setMediaController(MediaController(ctx).also { it.setAnchorView(this) })
                        setVideoPath(playback.absolutePath)
                        setOnErrorListener { _, _, _ ->
                            error = ctx.getString(R.string.original_failed)
                            movie = null
                            true
                        }
                        start()
                    }
                }, modifier = Modifier.matchParentSize(), onRelease = {
                    it.setMediaController(null)
                    it.stopPlayback()
                })
            } else {
                if (image != null) {
                    if (video) Image(image.asImageBitmap(), item.original.name, Modifier.matchParentSize(),
                        contentScale = ContentScale.Fit)
                    else ZoomableMediaPhoto(BitmapPainter(image.asImageBitmap()), item.original.name,
                        Modifier.matchParentSize())
                } else if (preview.loading) CircularProgressIndicator()
                else Text(L10n.text(R.string.ui_no_preview_available_2), Modifier.semantics { liveRegion = LiveRegionMode.Polite })
                if (live && canRead && !details) {
                    key(replays) { LivePhotoPressView(vm, album, item, Modifier.matchParentSize(),
                        autoplay = replays > 0, embedded = motionPhoto, failed = { error = it }) }
                }
            }

            Row(Modifier.align(Alignment.TopCenter).fillMaxWidth().statusBarsPadding().padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(item.original.name, Modifier.weight(1f).background(Color.Black.copy(alpha = .62f), MaterialTheme.shapes.large)
                    .padding(horizontal = 16.dp, vertical = 10.dp), style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                TextButton(close, colors = ButtonDefaults.textButtonColors(
                    containerColor = Color.Black.copy(alpha = .72f),
                    contentColor = Color.White)) { Text(L10n.text(R.string.ui_done_2)) }
            }
            Column(Modifier.align(Alignment.BottomCenter).navigationBarsPadding().padding(12.dp)
                .background(Color.Black.copy(alpha = .72f), MaterialTheme.shapes.extraLarge).padding(horizontal = 12.dp, vertical = 4.dp),
                horizontalAlignment = Alignment.CenterHorizontally) {
                if (album.locked) Text(L10n.text(R.string.ui_unlock_this_album_first))
                else if (!canRead) Text(stringResource(R.string.original_preview_only))
                if (vm.running) {
                    val saveProgress by vm.progress.collectAsState()
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                    Text(if (saveProgress.waiting) L10n.text(R.string.original_wait) else L10n.text(R.string.ui_saving_original))
                } else {
                    vm.failed[item.id]?.let { Text(it) }
                    if (item.id in vm.saved && canRead) Text(stringResource(R.string.original_saved))
                }
                if (sharing || loadOriginal) {
                    LinearProgressIndicator(Modifier.fillMaxWidth())
                    Text(stringResource(if (loadOriginal && progress.waiting) R.string.original_wait else R.string.original_loading))
                }
                error?.let { Text(it, Modifier.semantics { liveRegion = LiveRegionMode.Polite }) }
                FlowRow(horizontalArrangement = Arrangement.Center) {
                    val enabled = !transferring && !vm.busy
                    val colors = IconButtonDefaults.iconButtonColors(contentColor = Color.White)
                    if (canRead) {
                        when {
                            live -> IconButton({ replays++ }, enabled = enabled, colors = colors) {
                                Icon(Icons.Rounded.MotionPhotosOn, stringResource(R.string.original_pair_play))
                            }
                            playback == null && still == null -> IconButton({ error = null; loadOriginal = true },
                                enabled = enabled, colors = colors) {
                                Icon(if (video) Icons.Rounded.PlayArrow else Icons.Rounded.Photo,
                                    stringResource(if (video) R.string.original_play else R.string.original_view))
                            }
                        }
                        IconButton(share, enabled = enabled, colors = colors) {
                            Icon(Icons.Rounded.IosShare, stringResource(R.string.original_share))
                        }
                        if (vm.canSave(item)) IconButton({ vm.download(setOf(item.id)) }, enabled = enabled, colors = colors) {
                            Icon(Icons.Rounded.Download, L10n.text(R.string.ui_save_original) + item.original.name)
                        }
                        IconButton({ details = true }, colors = colors) {
                            Icon(Icons.Rounded.Info, stringResource(R.string.original_info))
                        }
                    }
                    if (deletion != null && listedAlbum != null) {
                        IconButton({ confirming = true }, enabled = enabled, colors = colors) {
                            Icon(Icons.Rounded.DeleteOutline, deletion.title)
                        }
                    }
                }
            }
        }
    }
    if (confirming && listedAlbum != null) {
        AlbumPhotoDeletionDialog(vm, listedAlbum, listOf(item)) { confirming = false }
    }
    if (details) AlertDialog(onDismissRequest = { details = false },
        title = { Text(item.original.name) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(stringResource(when (item.kind) {
                    "video" -> R.string.original_video
                    "livePhoto" -> R.string.original_live
                    else -> R.string.original_photo
                }))
                AlbumDataRow(stringResource(R.string.original_size),
                    android.text.format.Formatter.formatFileSize(context, item.original.size))
                item.paired?.let { paired ->
                    AlbumDataRow(stringResource(R.string.original_pair_info), paired.name)
                    AlbumDataRow(stringResource(R.string.original_pair_size),
                        android.text.format.Formatter.formatFileSize(context, paired.size))
                    Text(stringResource(R.string.original_pair_save))
                }
                AlbumDataRow(stringResource(R.string.original_date),
                    java.text.DateFormat.getDateTimeInstance().format(java.util.Date(item.added)))
            }
        }, confirmButton = { TextButton({ details = false }) { Text(L10n.text(R.string.ui_ok)) } }
    )
    // Playback releases before removing the temporary file on leaving this page.
    DisposableEffect(folder) { onDispose { folder.deleteRecursively() } }
}

internal suspend fun shareAlbumOriginal(context: android.content.Context, vm: AlbumLibrary,
    album: RemoteAlbum, item: RemoteItem) {
    val folder = File(context.cacheDir, "shared-originals/" + UUID.randomUUID())
    try {
        val files = vm.readOriginal(album, item, folder) { _, _ -> }
        shareOriginals(context, files, item.kind == "video")
    } catch (failure: Exception) {
        folder.deleteRecursively()
        throw failure
    }
}

private fun shareOriginals(context: android.content.Context, files: List<File>, video: Boolean) {
    val uris = files.mapTo(ArrayList()) {
        FileProvider.getUriForFile(context, context.packageName + ".originals", it)
    }
    val multiple = uris.size > 1
    val intent = Intent(if (multiple) Intent.ACTION_SEND_MULTIPLE else Intent.ACTION_SEND).apply {
        type = if (multiple) "*/*" else context.contentResolver.getType(uris.first())
            ?: if (video) "video/*" else "image/*"
        if (multiple) putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        else putExtra(Intent.EXTRA_STREAM, uris.first())
        clipData = ClipData.newRawUri(files.first().name, uris.first()).also { data ->
            uris.drop(1).forEach { data.addItem(ClipData.Item(it)) }
        }
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(intent, null))
}
