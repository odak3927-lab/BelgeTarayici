package com.odak3927lab.belge_tarayici

import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.zip.Deflater
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/** All documents in one zip file. */
object BackupFile {
    /** The last entry. A file without it was cut short, or is something else. */
    private const val END = "yedek-sonu.txt"

    /** Files that are still being written end like this. */
    private const val TEMPORARY = ".tmp"

    /** Writes every document folder in [root] and returns how many there are. */
    fun write(root: File, to: OutputStream): Int {
        val folders = (root.listFiles() ?: emptyArray())
            .filter { it.isDirectory && FOLDER.matches(it.name) }
            .sortedBy { it.name }
        ZipOutputStream(to.buffered(BUFFER)).use { zip ->
            // The pictures are compressed already.
            zip.setLevel(Deflater.BEST_SPEED)
            for (folder in folders) {
                val files = folder.listFiles() ?: throw FileNotFoundException(folder.path)
                for (file in files.sortedBy { it.name }) {
                    val name = "${folder.name}/${file.name}"
                    if (!NAME.matches(name) || name.endsWith(TEMPORARY)) continue
                    zip.putNextEntry(ZipEntry(name))
                    file.inputStream().use { it.copyTo(zip, BUFFER) }
                    zip.closeEntry()
                }
            }
            zip.putNextEntry(ZipEntry(END))
            zip.write("${folders.size}".toByteArray())
            zip.closeEntry()
        }
        return folders.size
    }

    /** Unpacks the document folders into [target]. Fails unless all are there. */
    fun read(from: InputStream, target: File) {
        var complete = false
        val folders = HashSet<String>()
        ZipInputStream(from.buffered(BUFFER)).use { zip ->
            while (!complete) {
                val entry = zip.nextEntry ?: break
                if (entry.name == END) {
                    complete = zip.readBytes().decodeToString().toIntOrNull() == folders.size
                    break
                }
                val parts = NAME.matchEntire(entry.name)
                    ?: throw IOException("Not a backup: ${entry.name}")
                val (folder, name) = parts.destructured
                folders += folder
                val to = File(target, folder)
                if (!to.isDirectory && !to.mkdirs()) throw IOException("No folder: $to")
                File(to, name).outputStream().use { zip.copyTo(it, BUFFER) }
            }
        }
        if (!complete) throw IOException("Not a complete backup")
    }

    /** One folder and one file, and nothing that leads outside of them. */
    private val FOLDER = Regex("""\d{1,20}""")
    private val NAME = Regex("""(\d{1,20})/([A-Za-z0-9_][A-Za-z0-9_.]{0,80})""")

    private const val BUFFER = 1 shl 16
}
