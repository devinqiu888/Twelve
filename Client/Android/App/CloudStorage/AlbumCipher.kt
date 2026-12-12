package com.example.twelve

import org.bouncycastle.crypto.hpke.HPKE
import org.bouncycastle.crypto.AsymmetricCipherKeyPair
import java.io.DataInputStream
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

internal data class AlbumReadProtection(val protected: Boolean, val decryptionKey: ByteArray?) {
    companion object {
        fun authorize(policy: String?, components: List<String?>, key: (String) -> ByteArray?): AlbumReadProtection {
            require(components.isNotEmpty())
            val deviceKey = policy?.let { requireNotNull(key(it)) { L10n.text(R.string.ui_the_album_owner_needs_to_authorize_this_device) } }
            // Historical plaintext still requires an authorized device. The server checks its activation snapshot.
            if (components.all { it == null }) return AlbumReadProtection(policy != null, null)
            require(policy != null && components.all { it == policy }) { L10n.text(R.string.ui_the_media_encryption_does_not_match_the_album_reading_stopped) }
            return AlbumReadProtection(true, deviceKey)
        }
    }
}

internal object AlbumCipher {
    const val block = 1024 * 1024
    const val overhead = 48
    private val hpke get() = HPKE(HPKE.mode_base, HPKE.kem_X25519_SHA256, HPKE.kdf_HKDF_SHA256, HPKE.aead_CHACHA20_POLY1305)

    fun fingerprint(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    fun keyPair(): AsymmetricCipherKeyPair = hpke.generatePrivateKey()
    fun publicKey(pair: AsymmetricCipherKeyPair): ByteArray = hpke.serializePublicKey(pair.public)
    fun wrap(key: ByteArray, recipient: ByteArray, info: ByteArray): ByteArray {
        require(key.size == 32 && recipient.size == 32)
        val suite = hpke
        val sender = suite.setupBaseS(suite.deserializePublicKey(recipient), info)
        return sender.encapsulation + sender.seal(ByteArray(0), key)
    }
    fun unwrap(envelope: ByteArray, pair: AsymmetricCipherKeyPair, info: ByteArray, id: String): ByteArray {
        require(envelope.size == 80)
        return hpke.setupBaseR(envelope.copyOfRange(0,32), pair, info)
            .open(ByteArray(0), envelope.copyOfRange(32,80)).also { require(fingerprint(it) == id) }
    }
    private fun mac(key: ByteArray, vararg parts: ByteArray): ByteArray {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        parts.forEach(mac::update)
        return mac.doFinal()
    }
    // HKDF-SHA256 output is one digest for each 256-bit key in the iPhone v1 format.
    private fun derive(key: ByteArray, salt: ByteArray, info: ByteArray) = mac(mac(salt, key), info, byteArrayOf(1))

    fun transform(input: InputStream, size: Long, output: OutputStream, key: ByteArray, context: String,
                  opening: Boolean, active: () -> Unit = {}) {
        require(key.size == 32 && size in 1..2L*1024*1024*1024)
        val width = if (opening) block + overhead else block
        val frames = ((size + width - 1) / width).toInt()
        val length = if (opening) size - frames.toLong() * overhead else size
        require(length > (frames - 1L) * block)
        val prefix = "Twelve/v1/$context/$length/"
        val content = derive(key, ByteArray(32), (prefix + "content").toByteArray())
        val frame = derive(key, ByteArray(32), (prefix + "frame").toByteArray())
        val stream = DataInputStream(input)
        repeat(frames) { index ->
            active()
            val data = ByteArray(minOf(width.toLong(), size - index.toLong()*width).toInt())
            stream.readFully(data)
            val aad = (prefix + index).toByteArray()
            val salt = if (opening) data.copyOfRange(0,32) else mac(content, aad, data)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(if (opening) Cipher.DECRYPT_MODE else Cipher.ENCRYPT_MODE,
                SecretKeySpec(derive(frame, salt, aad), "AES"), GCMParameterSpec(128, ByteArray(12)))
            cipher.updateAAD(aad)
            if (opening) output.write(cipher.doFinal(data, 32, data.size - 32))
            else { output.write(salt); output.write(cipher.doFinal(data)) }
        }
        require(stream.read() == -1)
    }
}
