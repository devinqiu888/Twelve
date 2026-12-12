package com.example.twelve

import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLHandshakeException
import kotlinx.coroutines.CancellationException
import org.junit.Assert.*
import org.junit.Test

class OfficialConnectionFailureTest : LocalizedResourceTest() {
    @Test fun englishResourcesFormatDownloadErrorsAndAppName() {
        useResources("values-en", java.util.Locale.US)
        assertEquals("Twelve", L10n.text(R.string.app_name))
        assertEquals("Request failed (503)", L10n.text(R.string.ui_request_failed_1, 503))
    }

    @Test fun retainsInnerStageAndHidesTransportDetails() {
        val failure = assertThrows(OfficialConnectionFailure::class.java) {
            officialOperation("发现官方相册服务") {
                officialOperation("发现官方文件服务") { throw UnknownHostException("private.invalid") }
            }
        }
        assertEquals("发现官方文件服务：域名解析失败，请检查网络后重试。", failure.message)
    }

    @Test fun distinguishesTimeoutCertificateHttpAndProtocolFailures() {
        val cases = listOf(SocketTimeoutException() to "超时", SSLHandshakeException("private") to "安全连接",
            AlbumFailure(503, "", 1, "private") to "HTTP 503", IllegalArgumentException("private") to "格式异常")
        for ((cause, expected) in cases) {
            val message = OfficialConnectionFailure("获取设备证明挑战", cause).message.orEmpty()
            assertTrue(message.contains(expected))
            assertFalse(message.contains("private"))
        }
        assertThrows(CancellationException::class.java) {
            officialOperation("发现官方相册服务") { throw CancellationException() }
        }
    }
}
