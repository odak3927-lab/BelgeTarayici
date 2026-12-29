package com.odak3927lab.belge_tarayici

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class BackupFileTest {
    @get:Rule
    val temp = TemporaryFolder()

    private val picture = ByteArray(300_000) { (it * it / 7).toByte() }

    private fun backup(): ByteArray {
        val root = temp.newFolder()
        for (id in listOf("1766000000000001", "1766000000000002")) {
            val folder = File(root, id).apply { mkdir() }
            File(folder, "belge.pdf").writeText("pdf $id")
            File(folder, "sayfa_0001.jpg").writeBytes(picture)
            File(folder, "duzgun.metin12.txt").writeText("yazı")
            File(folder, "bilgi.json.tmp").writeText("half")
        }
        File(root, ".yeni-5").mkdir()
        File(root, "son-yedek.txt").writeText("2026")
        val out = ByteArrayOutputStream()
        assertEquals(2, BackupFile.write(root, out))
        return out.toByteArray()
    }

    @Test
    fun givesBackEveryDocument() {
        val target = temp.newFolder()
        BackupFile.read(ByteArrayInputStream(backup()), target)
        val names = target.walk().filter { it.isFile }.map { it.name }.sorted().toList()
        val each = listOf("belge.pdf", "duzgun.metin12.txt", "sayfa_0001.jpg")
        assertEquals(each.flatMap { listOf(it, it) }, names)
        assertArrayEquals(
            picture,
            File(target, "1766000000000002/sayfa_0001.jpg").readBytes(),
        )
    }

    @Test
    fun refusesAFileThatWasCutShort() {
        val whole = backup()
        for (part in listOf(0, 10, whole.size / 3, whole.size / 2, whole.size * 3 / 4)) {
            val short = ByteArrayInputStream(whole.copyOf(part))
            assertThrows(IOException::class.java) {
                BackupFile.read(short, temp.newFolder())
            }
        }
    }

    @Test
    fun refusesOtherFiles() {
        val outside = temp.newFolder()
        for (name in listOf("../9/kotu.txt", "1/../../kotu.txt", "rapor.docx", "/1/a.txt")) {
            val out = ByteArrayOutputStream()
            ZipOutputStream(out).use {
                it.putNextEntry(ZipEntry(name))
                it.write(1)
            }
            assertThrows(IOException::class.java) {
                BackupFile.read(
                    ByteArrayInputStream(out.toByteArray()),
                    File(outside, "ic").apply { mkdirs() },
                )
            }
        }
        assertFalse(outside.walk().any { it.isFile })
        assertThrows(IOException::class.java) {
            BackupFile.read(ByteArrayInputStream("resim".toByteArray()), temp.newFolder())
        }
    }
}
