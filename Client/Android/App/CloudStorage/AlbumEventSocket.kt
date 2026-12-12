package com.example.twelve

import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import org.json.JSONObject

internal object AlbumEventSocket {
    private val client = OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
        .pingInterval(30, TimeUnit.SECONDS).build()

    suspend fun listen(session: Session, receive: (String) -> Unit, disconnected: () -> Unit) {
        val request = Request.Builder().url(session.instance.api + "/events")
            .header("Authorization", "Bearer " + session.bearer)
            .apply { session.pass?.let { header("X-Twelve-Connection", it) } }.build()
        var backoff = 1000L
        while (currentCoroutineContext().isActive) {
            val events = Channel<String>(Channel.CONFLATED)
            val unsupported = java.util.concurrent.atomic.AtomicBoolean(false)
            val socket = client.newWebSocket(request, object : WebSocketListener() {
                override fun onMessage(webSocket: WebSocket, text: String) {
                    if (text.length > 2048) return
                    val type = runCatching { JSONObject(text).getString("type") }.getOrNull()
                    if (type == "ready" || type == "photo" || type == "members") events.trySend(type)
                }
                override fun onClosing(webSocket: WebSocket, code: Int, reason: String) { events.close() }
                override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                    unsupported.set(response?.code in setOf(404, 405, 501))
                    events.close()
                }
            })
            try {
                withTimeoutOrNull(240_000) {
                    for (type in events) { backoff = 1000; receive(type) }
                }
            } finally { socket.cancel(); events.cancel(); disconnected() }
            if (unsupported.get()) return
            delay(backoff + kotlin.random.Random.nextLong(501))
            backoff = (backoff * 2).coerceAtMost(60_000)
        }
    }
}
