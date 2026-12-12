package com.example.twelve

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ShortInviteCodeTest {
    @Test fun acceptsAsciiCaseAndEdgeWhitespace() {
        assertEquals("2AC7Z", ShortInviteCode.normalize(" \t2ac7z\r\n"))
        assertEquals("2A", ShortInviteCode.normalize("2a"))
        assertEquals("", ShortInviteCode.normalize(""))
        assertEquals(3, ShortInviteCode.selectionOffset("\t 2ac7z ", 5, 5))
    }

    @Test fun rejectsTheEntireInvalidEdit() {
        listOf("2AB 7Z", "２AC7Z", "2AC7Z\u00a0", "2AC7ZZ", "20C7Z", "2OC7Z", "21C7Z",
            "2IC7Z", "2LC7Z", "2ıC7Z", "2-C7Z").forEach { assertNull(it, ShortInviteCode.normalize(it)) }
    }
}
