package com.example.twelve

import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import java.io.IOException

class AlbumBatchSaveTest : LocalizedResourceTest() {
    @Test
    fun keepsSuccessfulItemsAndStopsBeforeNextItem() = runBlocking {
        val batch = AlbumBatchSave()
        val saved = mutableListOf<Int>()
        val failed = mutableListOf<Int>()
        coroutineScope {
            batch.start(this, listOf(1, 2, 3, 4), save = { item, _ ->
                if (item == 2) throw IOException("bad original")
                saved += item
                if (item == 3) batch.stop()
            }, failed = { item, _ -> failed += item; false })
        }
        assertEquals(listOf(1, 3), saved)
        assertEquals(listOf(2), failed)
        assertEquals(2, batch.batchDone)
        assertEquals(4, batch.targetCount)
        assertFalse(batch.running)
        assertFalse(batch.stopping)
    }

    @Test
    fun accessFailureEndsBatchAndAllowsRetry() = runBlocking {
        val batch = AlbumBatchSave()
        val saved = mutableListOf<Int>()
        coroutineScope {
            batch.start(this, listOf(1, 2), save = { _, _ -> throw IOException("denied") },
                failed = { _, _ -> true })
        }
        assertEquals(0, batch.batchDone)
        coroutineScope {
            batch.start(this, listOf(1, 2), save = { item, _ -> saved += item },
                failed = { _, _ -> false })
        }
        assertEquals(listOf(1, 2), saved)
        assertEquals(2, batch.batchDone)
    }
}
