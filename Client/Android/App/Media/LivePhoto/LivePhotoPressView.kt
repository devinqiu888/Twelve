package com.example.twelve

import android.net.Uri
import android.view.LayoutInflater
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.ui.PlayerView
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.*
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.CancellationException
import java.io.File
import java.util.UUID

@androidx.annotation.OptIn(androidx.media3.common.util.UnstableApi::class)
@Composable
internal fun AlbumMediaPlayer(file: File, modifier: Modifier, controls: Boolean,
    allowed: Boolean = true, ended: () -> Unit = {}, failed: () -> Unit) {
    val context = LocalContext.current
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val onEnd by rememberUpdatedState(ended)
    val onError by rememberUpdatedState(failed)
    val player = remember(file, lifecycle) { ExoPlayer.Builder(context)
        .setAudioAttributes(androidx.media3.common.AudioAttributes.DEFAULT, true).build() }
    DisposableEffect(player, lifecycle) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) { if (state == Player.STATE_ENDED) onEnd() }
            override fun onPlayerError(error: PlaybackException) { onError() }
        }
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_PAUSE) { player.pause(); if (!controls) onEnd() }
        }
        player.addListener(listener)
        lifecycle.addObserver(observer)
        player.setMediaItem(MediaItem.fromUri(Uri.fromFile(file)))
        player.prepare()
        player.playWhenReady = allowed && lifecycle.currentState.isAtLeast(Lifecycle.State.RESUMED)
        onDispose { lifecycle.removeObserver(observer); player.removeListener(listener); player.release() }
    }
    LaunchedEffect(allowed) { if (!allowed) player.pause() }
    AndroidView(factory = { ctx ->
        (LayoutInflater.from(ctx).inflate(R.layout.album_player, null) as PlayerView).apply {
            useController = controls
        }
    }, update = { it.player = player }, onRelease = { it.player = null }, modifier = modifier)
}

@Composable
internal fun LivePhotoPressView(
    vm: AlbumLibrary, album: RemoteAlbum, item: RemoteItem, modifier: Modifier,
    autoplay: Boolean = false, allowed: Boolean = true, embedded: File? = null,
    originalStill: (suspend (File) -> Unit)? = null,
    open: (() -> Unit)? = null, failed: (String) -> Unit
) {
    val context = LocalContext.current
    val folder = remember(item.id) { File(context.cacheDir, "view-originals/" + UUID.randomUUID()) }
    var playing by remember(item.id) { mutableStateOf(autoplay) }
    var movie by remember(item.id, embedded) { mutableStateOf(embedded) }
    val onOpen by rememberUpdatedState(open)
    val onError by rememberUpdatedState(failed)
    val onStill by rememberUpdatedState(originalStill)
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    DisposableEffect(lifecycle) {
        val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_PAUSE) playing = false }
        lifecycle.addObserver(observer)
        onDispose { lifecycle.removeObserver(observer) }
    }
    DisposableEffect(folder) { onDispose { folder.deleteRecursively() } }
    LaunchedEffect(allowed) { if (!allowed) playing = false }
    LaunchedEffect(playing) {
        if (playing && movie == null) try {
            val files = vm.readOriginal(album, item, folder) { _, _ -> }
            movie = files.last()
            onStill?.invoke(files.first())
        } catch (cancelled: CancellationException) { throw cancelled }
        catch (e: Exception) { playing = false; onError(e.localizedMessage ?: L10n.text(R.string.ui_couldnt_play_live_photo)) }
    }
    Box(modifier, contentAlignment = Alignment.Center) {
        val clip = movie
        if (playing && allowed && clip != null) AlbumMediaPlayer(clip, Modifier.matchParentSize(), controls = false,
            ended = { playing = false }, failed = { playing = false; onError(L10n.text(R.string.ui_the_system_cannot_play_this_live_photo_video)) })
        else if (playing) CircularProgressIndicator(Modifier.size(24.dp))
        Box(Modifier.matchParentSize().pointerInput(item.id) {
            var held = false
            detectTapGestures(
                onPress = {
                    held = false
                    try { tryAwaitRelease() } finally { if (held) playing = false }
                },
                onLongPress = { held = true; playing = true },
                onTap = { onOpen?.invoke() },
                onDoubleTap = if (open == null) ({ playing = true }) else null
            )
        }.semantics {
            role = Role.Button
            if (open == null) contentDescription = item.original.name
            stateDescription = if (playing) L10n.text(R.string.ui_playing_2) else L10n.text(R.string.ui_still)
            onClick(if (open == null) L10n.text(R.string.original_pair_play) else L10n.text(R.string.ui_open_live_photo)) {
                val action = onOpen
                if (action != null) action() else playing = true
                true
            }
        })
    }
}
