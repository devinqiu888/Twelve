package com.example.twelve

import org.junit.Assert.*
import org.junit.Test

class DownloadFilenameTest : LocalizedResourceTest() {
    @Test fun preservesLongOriginalExtensions() {
        for (extension in listOf(".jpeg", ".mp4", ".HEIC")) {
            val name = "a".repeat(247) + extension
            assertEquals(name, downloadFilename(name))
        }
    }

    @Test fun truncatesMultibyteNamesAtAWholeCharacterAndKeepsMotionSuffix() {
        val source = "📷".repeat(124) + ".HEIC"
        assertEquals("📷".repeat(62) + ".HEIC", downloadFilename(source))
        assertEquals("📷".repeat(62) + ".MP.jpg", downloadFilename(source, ".MP.jpg"))
        assertEquals("a".repeat(248) + ".MP.jpg", downloadFilename("a".repeat(251) + ".jpg", ".MP.jpg"))
    }

    @Test fun discardsDirectoriesAndRejectsHiddenPaths() {
        assertEquals("IMG.jpg", downloadFilename("folder/IMG.jpg"))
        assertThrows(IllegalArgumentException::class.java) { downloadFilename("../..") }
    }
}
