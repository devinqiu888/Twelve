package com.example.twelve

import android.content.Context
import android.os.Build
import android.provider.Settings
import android.security.keystore.KeyInfo
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.google.android.gms.auth.blockstore.Blockstore
import com.google.android.gms.auth.blockstore.RetrieveBytesRequest
import com.google.android.gms.auth.blockstore.StoreBytesData
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailabilityLight
import com.google.android.gms.tasks.Tasks
import java.security.KeyFactory
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.PrivateKey
import java.security.Signature
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.util.UUID
import java.security.SecureRandom
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Store the authorization credential separately from the public, service-scoped device identifier. */
internal class AlbumDeviceIdentity(private val context: Context, private val server: Instance) {
    private val scope = server.api
    private val slot get() = if (server.deviceInvite) tag() else scope
    private val preferences = context.getSharedPreferences(alias, Context.MODE_PRIVATE)
    private val blockKey = "twelve.device.v1." + AlbumCipher.fingerprint(scope.toByteArray())
    private val androidId get() = Settings.Secure.getString(context.contentResolver, Settings.Secure.ANDROID_ID)

    private fun localKey(): SecretKey {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        return store.getKey(alias,null) as? SecretKey ?: KeyGenerator.getInstance("AES","AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }

    private fun local(slot: String = this.slot): String? {
        val value = preferences.getString(slot,null) ?: return null
        val data = Base64.decode(value, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE,localKey(),GCMParameterSpec(128,data,0,12))
        cipher.updateAAD(slot.toByteArray())
        return String(cipher.doFinal(data,12,data.size-12), Charsets.US_ASCII).also { require(tokenFormat.matches(it)) }
    }

    fun install(token: String): Unit = synchronized(lock) { store(slot, token) }

    private fun store(slot: String, token: String) {
        require(tokenFormat.matches(token))
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE,localKey())
        cipher.updateAAD(slot.toByteArray())
        val bytes = cipher.iv + cipher.doFinal(token.toByteArray(Charsets.US_ASCII))
        check(preferences.edit().putString(slot,Base64.encodeToString(bytes,Base64.NO_WRAP)).commit())
    }

    fun pendingShortToken(registeredBearer: String? = null): String = synchronized(lock) {
        val pending = "short-v2:" + slot
        local(pending)?.takeIf { registeredBearer == null || it == registeredBearer } ?: (
            registeredBearer ?: ByteArray(32).also(SecureRandom()::nextBytes).joinToString("") { "%02x".format(it) }
        ).also { store(pending, it) }
    }

    fun tag(): String = AndroidAdmission.tag(androidId,context.packageName,scope)

    fun savedToken(): String? = synchronized(lock) {
        local() ?: systemCopy()?.also(::install)
    }

    fun token(): String = synchronized(lock) {
        local()?.let { return it }
        val recovered = if (server.deviceInvite) systemCopy() else null
        val token = recovered ?: ByteArray(32).also(SecureRandom()::nextBytes).joinToString("") { "%02x".format(it) }
        // An unadmitted probe must not prevent a later retry of system recovery.
        if (!server.deviceInvite || recovered != null) install(token)
        token
    }

    private fun playAvailable() = GoogleApiAvailabilityLight.getInstance()
        .isGooglePlayServicesAvailable(context) == ConnectionResult.SUCCESS

    private fun systemRecord(): ByteArray? {
        val request = RetrieveBytesRequest.Builder().setKeys(listOf(blockKey)).build()
        return Tasks.await(Blockstore.getClient(context).retrieveBytes(request),5,TimeUnit.SECONDS)
            .blockstoreDataMap[blockKey]?.bytes
    }

    private fun systemCopy(): String? {
        if (!playAvailable()) return null
        return try {
            systemRecord()?.let { AndroidAdmission.fromSystemRecord(tag(),it) }
        } catch (e: InterruptedException) { Thread.currentThread().interrupt(); throw e }
        catch (_: Exception) { null }
    }

    /** Only called after the service authorizes this bearer. A stale session cannot overwrite its replacement. */
    fun retain(token: String): Boolean = synchronized(lock) {
        try {
            if (local() != token || !playAvailable()) return false
            val deviceTag = tag()
            val previous = systemRecord()
            if (previous != null && AndroidAdmission.fromSystemRecord(deviceTag,previous) == token) return true
            val bytes = AndroidAdmission.systemRecord(deviceTag,token)
            val request = StoreBytesData.Builder().setKey(blockKey).setBytes(bytes).setShouldBackupToCloud(false).build()
            Tasks.await(Blockstore.getClient(context).storeBytes(request),5,TimeUnit.SECONDS) == bytes.size
        } catch (e: InterruptedException) { Thread.currentThread().interrupt(); throw e }
        catch (_: Exception) { false }
    }

    companion object {
        private const val alias = "twelve-device-v2"
        private val lock = Any()
        internal val tokenFormat = Regex("[0-9a-f]{64}")
    }
}

internal object AndroidAdmission {
    private val hex64 = Regex("[a-f0-9]{64}")

    fun tag(id: String?, app: String, scope: String): String {
        require(id != null && id.matches(Regex("[0-9a-fA-F]{1,16}")) && id.any { it != '0' } &&
            !id.equals("9774d56d682e549c",ignoreCase=true)) { L10n.text(R.string.ui_the_system_did_not_provide_a_valid_device_identifier) }
        return AlbumCipher.fingerprint(listOf("Twelve/android-device/v1",app,scope,id.lowercase()).joinToString("\u0000").toByteArray())
    }

    fun credential(tag: String, invite: String): String {
        require(hex64.matches(tag) && invite.matches(Regex("[0-9a-f]{32}"))) { L10n.text(R.string.ui_enter_the_full_32_character_device_invitation_code) }
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(invite.toByteArray(Charsets.US_ASCII),"HmacSHA256"))
        return mac.doFinal(("Twelve/android-admission/v1/" + tag).toByteArray()).joinToString("") { "%02x".format(it) }
    }

    // Block Store is app/signature restricted. Check the tag before accepting a device-to-device transfer.
    fun systemRecord(tag: String, bearer: String): ByteArray {
        require(hex64.matches(tag) && hex64.matches(bearer))
        return (tag + bearer).toByteArray(Charsets.US_ASCII)
    }

    fun fromSystemRecord(tag: String, bytes: ByteArray): String? {
        if (bytes.size != 128) return null
        val record = String(bytes,Charsets.US_ASCII)
        return record.takeIf { it.startsWith(tag) && hex64.matches(tag) }?.substring(64)?.takeIf(hex64::matches)
    }
}


/** Optional account access reporting, independent of device-mode admission. */
internal object AlbumInstallationProof {
    private val nextReport = mutableMapOf<String, Long>()
    private val queue = java.util.concurrent.ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS,
        java.util.concurrent.ArrayBlockingQueue(16))

    fun report(session: Session, album: String) {
        val account = AlbumCipher.fingerprint((session.instance.api + "/" + session.member).toByteArray())
        val slot = "$account/$album"
        val now = android.os.SystemClock.elapsedRealtime()
        synchronized(nextReport) {
            if ((nextReport[slot] ?: 0L) > now) return
            nextReport.entries.removeAll { it.value <= now }
            nextReport[slot] = now + 60_000
        }
        try {
            queue.execute {
                runCatching {
                    val alias = "twelve-installation-$account"
                    val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                    val pair = if (store.containsAlias(alias)) {
                        java.security.KeyPair(store.getCertificate(alias).publicKey,
                            store.getKey(alias, null) as java.security.PrivateKey)
                    } else java.security.KeyPairGenerator.getInstance("EC", "AndroidKeyStore").run {
                        initialize(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                            .setAlgorithmParameterSpec(java.security.spec.ECGenParameterSpec("secp256r1"))
                            .setDigests(KeyProperties.DIGEST_SHA256).build())
                        generateKeyPair()
                    }
                    val body = org.json.JSONObject().put("key", Base64.encodeToString(pair.public.encoded, Base64.NO_WRAP))
                    val endpoint = session.instance.api + "/" + album + "/installation"
                    val challenge = AlbumHTTP.json(endpoint, "POST", session.bearer, session.pass, body, limit = 4096)
                    val nonce = org.json.JSONObject(challenge).getString("nonce")
                    val signature = java.security.Signature.getInstance("SHA256withECDSA").run {
                        initSign(pair.private)
                        update(nonce.toByteArray(Charsets.UTF_8))
                        sign()
                    }
                    body.put("signature", Base64.encodeToString(signature, Base64.NO_WRAP))
                    AlbumHTTP.json(endpoint, "POST", session.bearer, session.pass, body, limit = 4096)
                    synchronized(nextReport) { nextReport[slot] = now + 600_000 }
                }
            }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
            // A saturated queue must not delay album access.
        }
    }
}

/** A fresh key for one sideload registration. The server must verify the certificate chain,
 * challenge, application identity and signature before accepting it. No transport is implied. */
internal class SideloadAttestationKey private constructor(
    private val store: KeyStore,
    private val alias: String,
    val certificateChain: List<X509Certificate>
) : AutoCloseable {
    /** Signs the exact protocol bytes supplied by the caller. Returns an ASN.1 DER ECDSA signature. */
    @Synchronized
    fun sign(message: ByteArray): ByteArray {
        require(message.isNotEmpty())
        val key = checkNotNull(store.getKey(alias, null) as? PrivateKey)
        return Signature.getInstance("SHA256withECDSA").run {
            initSign(key)
            update(message)
            sign()
        }
    }

    /** Discard only the key generated for this attempt. */
    @Synchronized
    override fun close() {
        store.deleteEntry(alias)
    }

    companion object {
        private const val prefix = "twelve-sideload-attestation-"

        @Synchronized
        fun create(challenge: ByteArray): SideloadAttestationKey {
            require(challenge.size == 32)
            val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            // A killed process cannot run close(). Keys older than the entire challenge lifetime
            // cannot finish a registration and belong exclusively to this temporary namespace.
            val cutoff = System.currentTimeMillis() - 120_000L
            for (old in store.aliases()) {
                if (old.startsWith(prefix) && store.getCreationDate(old)?.let { it.time < cutoff } == true) {
                    store.deleteEntry(old)
                }
            }
            val alias = prefix + UUID.randomUUID()
            check(!store.containsAlias(alias))
            val generator = KeyPairGenerator.getInstance("EC", "AndroidKeyStore")
            generator.initialize(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_SIGN)
                .setAlgorithmParameterSpec(ECGenParameterSpec("secp256r1"))
                .setDigests(KeyProperties.DIGEST_SHA256)
                .setAttestationChallenge(challenge.copyOf())
                .build())
            try {
                val pair = generator.generateKeyPair()
                val info = KeyFactory.getInstance("EC", "AndroidKeyStore")
                    .getKeySpec(pair.private, KeyInfo::class.java)
                @Suppress("DEPRECATION")
                val hardware = if (Build.VERSION.SDK_INT >= 31) {
                    info.securityLevel == KeyProperties.SECURITY_LEVEL_TRUSTED_ENVIRONMENT ||
                        info.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
                } else info.isInsideSecureHardware
                if (!hardware) throw java.io.IOException(L10n.text(R.string.ui_a_hardware_backed_attestation_key_is_required))
                val chain = store.getCertificateChain(alias).orEmpty().map { it as X509Certificate }
                check(chain.size >= 2 && chain.first().publicKey.encoded.contentEquals(pair.public.encoded) &&
                    chain.any { it.getExtensionValue("1.3.6.1.4.1.11129.2.1.17") != null }) {
                    L10n.text(R.string.ui_the_device_did_not_provide_a_key_attestation_chain)
                }
                return SideloadAttestationKey(store, alias, chain)
            } catch (failure: Exception) {
                try {
                    store.deleteEntry(alias)
                } catch (cleanup: Exception) {
                    failure.addSuppressed(cleanup)
                }
                throw failure
            }
        }
    }
}
