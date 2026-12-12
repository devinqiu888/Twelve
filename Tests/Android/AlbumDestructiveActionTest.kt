package com.example.twelve

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class AlbumDestructiveActionTest : LocalizedResourceTest() {
    private val owned = RemoteAlbum("album", "Fixture", "contribute", null, true,
        false, null, null, true, serverMembership = false, canDeletePhotos = true)
    private val shared = owned.copy(shared = true, manage = false, serverMembership = true, membershipETag = "\"generation\"")
    private val photo = RemoteItem("photo", "photo", ComponentInfo("fixture.jpg", 1, "hash", null), 0, null, null)

    @Test fun eachActionRequiresItsOwnCapabilityAndAuthority() {
        val dissolve = DeletionCapabilities(dissolve = true, deletePhoto = false, leave = false)
        val delete = dissolve.copy(dissolve = false, deletePhoto = true)
        val leave = dissolve.copy(dissolve = false, leave = true)

        assertEquals(AlbumDestructiveAction.Dissolve, AlbumDestructiveAction.forAlbum(owned, dissolve))
        assertNull(AlbumDestructiveAction.forAlbum(owned, leave))
        assertNull(AlbumDestructiveAction.forAlbum(shared, dissolve))
        assertNull(AlbumDestructiveAction.forAlbum(owned, null))
        assertNull(AlbumDestructiveAction.forPhoto(shared, dissolve, photo))
        assertNull(AlbumDestructiveAction.forPhoto(shared.copy(canDeletePhotos = false), delete, photo))
        assertNull(AlbumDestructiveAction.forPhoto(shared.copy(serverMembership = null), delete, photo))
        assertNull(AlbumDestructiveAction.forPhoto(shared, delete, photo.copy(kind = "video")))
        assertEquals(AlbumDestructiveAction.DeletePhoto(photo.id), AlbumDestructiveAction.forPhoto(shared, delete, photo))
        assertEquals(AlbumDestructiveAction.DeletePhoto(photo.id), AlbumDestructiveAction.forPhoto(shared, delete, photo.copy(kind = "livePhoto")))
    }

    @Test fun leaveRequiresAnUnmodifiedStrongMembershipTag() {
        val leave = DeletionCapabilities(dissolve = false, deletePhoto = false, leave = true)
        val tag = "\"member:generation#1\""
        assertEquals(AlbumDestructiveAction.Leave(tag),
            AlbumDestructiveAction.forAlbum(shared.copy(membershipETag = tag), leave))
        for (invalid in listOf(null, "W/\"generation\"", "generation", "\"invalid value\"", "\"tag\"\n", "\"a\",\"b\"")) {
            assertNull(AlbumDestructiveAction.forAlbum(shared.copy(membershipETag = invalid), leave))
        }
    }
}
