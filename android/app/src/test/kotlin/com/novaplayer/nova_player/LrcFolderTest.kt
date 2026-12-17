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

    @Test
    fun saveKeyKeepsAlbumsApart() {
        val tree = "primary:Music"
        fun key(path: String?, name: String) = "${LrcFolder.saveDir(path, tree).lowercase()}/${LrcFolder.keyOf(name)}"
        // Two albums' "01" covers no longer share a key.
        assertEquals("primary:music/album a/01.jpg", key("/storage/emulated/0/Music/Album A/01.flac", "01.jpg"))
        assertEquals("primary:music/album b/01.jpg", key("/storage/emulated/0/Music/Album B/01.flac", "01.jpg"))
        assertEquals("primary:music/album a/01.en", key("/storage/emulated/0/Music/Album A/01.flac", "01.en.lrc"))
        // Songs outside the folder, or with no path, save at its top.
        assertEquals("primary:music/01.jpg", key("/storage/3738-3432/Other/01.flac", "01.jpg"))
        assertEquals("primary:music/01.jpg", key(null, "01.jpg"))
        // A whole volume as the folder saves next to the song, not at the root.
        assertEquals("primary:X", LrcFolder.saveDir("/storage/emulated/0/X/01.flac", "primary:"))
        assertEquals("primary:", LrcFolder.saveDir("/storage/emulated/0/01.flac", "primary:"))
        assertEquals("3738-3432:Music/A", LrcFolder.saveDir("/storage/3738-3432/Music/A/1.flac", "3738-3432:"))
    }
}
