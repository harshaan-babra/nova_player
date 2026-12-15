package com.novaplayer.nova_player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LrcFolderTest {
    @Test
    fun folderInsideTree() {
        assertTrue(LrcFolder.inside("primary:music", "primary:music"))
        assertTrue(LrcFolder.inside("primary:music/a", "primary:music"))
        assertFalse(LrcFolder.inside("primary:musicvideos", "primary:music"))
        // A whole volume picked as the folder.
        assertTrue(LrcFolder.inside("primary:music/a", "primary:"))
        assertFalse(LrcFolder.inside("3738-3432:music", "primary:"))
    }

    @Test
    fun pathOfDocumentId() {
        assertEquals("/storage/emulated/0/music/a", LrcFolder.pathOf("primary:music/a"))
        assertEquals("/storage/emulated/0", LrcFolder.pathOf("primary:"))
        assertEquals("/storage/3738-3432/music", LrcFolder.pathOf("3738-3432:music"))
    }
}
