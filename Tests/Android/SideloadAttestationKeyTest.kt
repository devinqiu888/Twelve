package com.example.twelve

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.assertThrows
import org.junit.Test

class SideloadAttestationKeyTest {
    @Test fun rejectsInvalidChallengeBeforeOpeningKeystore() {
        for (size in listOf(0, 31, 33, 129)) {
            assertThrows(IllegalArgumentException::class.java) {
                SideloadAttestationKey.create(ByteArray(size))
            }
        }
    }

    @Test fun challengeMustBeCanonicalUnpaddedBase64Url() {
        val bytes = ByteArray(32) { it.toByte() }
        val expected = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8"
        assertArrayEquals(bytes, GithubAdmission.challengeBytes(expected))
        assertEquals(expected, GithubAdmission.encode(bytes))
        for (bad in listOf(expected + "=", expected.dropLast(1), expected.dropLast(1) + "9")) {
            assertThrows(IllegalArgumentException::class.java) { GithubAdmission.challengeBytes(bad) }
        }
    }

    @Test fun possessionSignatureBindsExactlyTheServerTranscript() {
        val url = "https://twelve.example.com/friend-albums/admission/github/v1/redeem"
        val challenge = GithubAdmission.encode(ByteArray(32) { it.toByte() })
        val bearer = "0".repeat(64)
        val tag = "1".repeat(64)
        val message = GithubAdmission.message(url, bearer, challenge, tag, "AB234")
        val digest = "60e05bd1b195af2f94112fa7197a5c88289058840ce7c6df9693756bc6250f55"
        val expected = listOf("github-key-v1", "POST", url, digest, challenge, tag, "AB234").joinToString("\n")
        assertArrayEquals(expected.toByteArray(Charsets.UTF_8), message)
        val key = java.security.KeyPairGenerator.getInstance("EC").apply {
            initialize(java.security.spec.ECGenParameterSpec("secp256r1"))
        }.generateKeyPair()
        val verifier = java.security.Signature.getInstance("SHA256withECDSA")
        verifier.initSign(key.private)
        verifier.update(message)
        val signature = java.util.Base64.getUrlDecoder().decode(GithubAdmission.encode(verifier.sign()))
        verifier.initVerify(key.public)
        verifier.update(expected.toByteArray(Charsets.UTF_8))
        assertTrue(verifier.verify(signature))
        verifier.update((expected + "\n").toByteArray(Charsets.UTF_8))
        assertFalse(verifier.verify(signature))
    }
}
