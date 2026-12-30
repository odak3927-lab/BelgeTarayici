package com.odak3927lab.belge_tarayici

import java.io.File
import kotlin.io.path.createTempDirectory
import org.junit.Assert.assertEquals
import org.junit.Test

class GalleryFileTest {
    @Test
    fun namesFitIntoAnyFolder() {
        assertEquals("Düğün 26.12.2026 11.05", GalleryFile.safeName("Düğün 26.12.2026 11.05"))
        assertEquals("-gizli", GalleryFile.safeName("../gizli").trimStart('.'))
        assertEquals("Fotoğraf", GalleryFile.safeName(" .. "))
    }

    @Test
    fun neverWritesOverAnotherPicture() {
        val folder = createTempDirectory().toFile()
        assertEquals("a.jpg", GalleryFile.freeFile(folder, "a").name)
        File(folder, "a.jpg").writeText("1")
        assertEquals("a (2).jpg", GalleryFile.freeFile(folder, "a").name)
        folder.deleteRecursively()
    }
}
