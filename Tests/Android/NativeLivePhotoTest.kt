package com.example.twelve

import org.junit.Assert.assertEquals
import org.junit.Test

class NativeLivePhotoTest {
    @Test fun readsMatchingAppleContentIdentifiers() {
        // The stills were encoded with ImageIO's Apple MakerNote 17; the movie uses QuickTime mdta.
        val identifier = "13A5AB0B-6132-484B-80F9-9C371450116F"
        for (name in listOf("still.jpeg", "still.heic", "paired.mov")) {
            val stream = requireNotNull(javaClass.getResourceAsStream("/live/$name"))
            assertEquals(name,identifier,stream.use { NativeLivePhoto.identifier(it,name.endsWith(".mov")) })
        }
    }
}
