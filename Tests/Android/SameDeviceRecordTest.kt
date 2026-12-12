package com.example.twelve

import org.junit.Assert.*
import org.junit.Test

class SameDeviceRecordTest : LocalizedResourceTest() {
    private val id = "80a3bc579e21f604"
    private val app = "com.example.twelve"
    private val api = "https://albums.example/friend-albums"
    private val invite = "ac".repeat(16)

    @Test fun sameDeviceAndFirstInviteReproduceCredential() {
        val tag = AndroidAdmission.tag(id,app,api)
        val bearer = AndroidAdmission.credential(tag,invite)
        assertEquals(bearer,AndroidAdmission.credential(AndroidAdmission.tag(id.uppercase(),app,api),invite))
        assertNotEquals(tag,bearer)
        assertNotEquals(bearer,AndroidAdmission.credential(tag,"ba".repeat(16)))
        val record = AndroidAdmission.systemRecord(tag,bearer)
        assertEquals(bearer,AndroidAdmission.fromSystemRecord(tag,record))
        assertNull(AndroidAdmission.fromSystemRecord(tag,record.copyOf(8)))
    }

    @Test fun separatesDeviceAppServiceAndRejectsInvalidIds() {
        val tag = AndroidAdmission.tag(id,app,api)
        val bearer = AndroidAdmission.credential(tag,invite)
        for ((device, application, service) in listOf(Triple("91234567890abcde",app,api),
            Triple(id,app+".debug",api),Triple(id,app,api+"/other"))) {
            val other = AndroidAdmission.tag(device,application,service)
            assertNotEquals(tag,other)
            assertNotEquals(bearer,AndroidAdmission.credential(other,invite))
            assertNull(AndroidAdmission.fromSystemRecord(other,AndroidAdmission.systemRecord(tag,bearer)))
        }
        for (invalid in listOf(null,"","0","9774d56d682e549c"))
            assertThrows(IllegalArgumentException::class.java) { AndroidAdmission.tag(invalid,app,api) }
    }
}
