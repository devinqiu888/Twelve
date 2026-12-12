package com.example.twelve

import org.bouncycastle.crypto.hpke.HPKE
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.Base64

class AlbumCipherTest : LocalizedResourceTest() {
    private val key = ByteArray(32) { it.toByte() }
    private val context = "media/interop/a/b/original"
    private fun transform(bytes: ByteArray, opening: Boolean, scope: String = context): ByteArray {
        val result = ByteArrayOutputStream()
        AlbumCipher.transform(bytes.inputStream(),bytes.size.toLong(),result,key,scope,opening)
        return result.toByteArray()
    }
    @Test fun framesMatchIPhone() {
        val plain = ByteArray(1048577) { 0x6a }
        val sealed = transform(plain,false)
        // Produced by Client/iOS/App/CloudStorage/AlbumCipher.swift with these inputs.
        assertEquals("379b7e75d4bc19e029143a6d7efcd6f3cce2e008580415ccfa613ded43c1f4ae", AlbumCipher.fingerprint(sealed))
        assertArrayEquals(plain,transform(sealed,true))
        assertThrows(Exception::class.java) { transform(sealed,true,"other album") }
        assertThrows(Exception::class.java) { transform(sealed.copyOf(sealed.size-1),true) }
        sealed[sealed.lastIndex] = (sealed.last().toInt() xor 1).toByte()
        assertThrows(Exception::class.java) { transform(sealed,true) }
    }
    @Test fun protectedPlaintextRequiresAuthorizationAndCannotBeCached() {
        val id = AlbumCipher.fingerprint(key)
        val legacy = AlbumReadProtection.authorize(id, listOf(null, null)) { key }
        assertTrue(legacy.protected)
        assertNull(legacy.decryptionKey)
        assertThrows(IllegalArgumentException::class.java) {
            AlbumReadProtection.authorize(id, listOf(null, null)) { null }
        }
        val regular = AlbumReadProtection.authorize(null, listOf(null)) { error("No key expected") }
        assertFalse(regular.protected)
        assertNull(regular.decryptionKey)
    }

    @Test fun rejectsMixedOrUnexpectedComponentProtection() {
        val id = AlbumCipher.fingerprint(key)
        assertArrayEquals(key, AlbumReadProtection.authorize(id, listOf(id, id, id)) { key }.decryptionKey)
        for (headers in listOf(listOf(id, null), listOf(id, "other"), emptyList())) {
            assertThrows(IllegalArgumentException::class.java) {
                AlbumReadProtection.authorize(id, headers) { key }
            }
        }
        assertThrows(IllegalArgumentException::class.java) {
            AlbumReadProtection.authorize(null, listOf(id)) { null }
        }
    }

    @Test fun opensIPhoneDeviceGrant() {
        val publicKey = Base64.getDecoder().decode("NYBy1jZYgNGu6jKa35EhODhR7SGijjt16WXQ0s0WYlQ=")
        val privateKey = ByteArray(32) { (32+it).toByte() }
        val hpke = HPKE(HPKE.mode_base,HPKE.kem_X25519_SHA256,HPKE.kdf_HKDF_SHA256,HPKE.aead_CHACHA20_POLY1305)
        val pair = hpke.deserializePrivateKey(privateKey,publicKey)
        val info = "grant/interop".toByteArray()
        // CryptoKit HPKE.Sender with the public key above and the same info bytes.
        val envelope = Base64.getDecoder().decode("P34KPgnZAjJmpkpwS9svW+L/cw1uiCQzIaUAwRO6dxkyEsZiaUhY59W/2mO2UG5FBn6a+KmJhwztjVgbB8i2DjG4LZYD4PDUKMJJ7Hs5Rr0=")
        assertArrayEquals(key,AlbumCipher.unwrap(envelope,pair,info,AlbumCipher.fingerprint(key)))
        val generated = AlbumCipher.wrap(key,publicKey,info)
        assertEquals(80,generated.size)
        assertArrayEquals(key,AlbumCipher.unwrap(generated,pair,info,AlbumCipher.fingerprint(key)))
        assertThrows(Exception::class.java) { AlbumCipher.unwrap(envelope,pair,"other".toByteArray(),AlbumCipher.fingerprint(key)) }
    }
}
