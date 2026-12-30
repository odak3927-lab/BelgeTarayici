package com.odak3927lab.belge_tarayici

import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.io.IOException

/** Copies pictures into the phone's gallery. */
object GalleryFile {
    /** Up to Android 9 the user has to allow it; from then on nobody has to. */
    val needsPermission get() = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q

    /** Returns where the copy is, for [instead] the next time. */
    fun save(context: Context, from: File, album: String, name: String, instead: String?): String =
        if (needsPermission) {
            saveAsFile(context, from, safeName(album), safeName(name), instead)
        } else {
            saveInStore(context, from, safeName(album), safeName(name), instead)
        }

    /** A name that every file system accepts. */
    fun safeName(name: String): String =
        name.replace(Regex("""[\\/:*?"<>|\u0000-\u001f]"""), "-").trim().trim('.').take(80).ifEmpty { "Fotoğraf" }

    private fun saveInStore(context: Context, from: File, album: String, name: String, instead: String?): String {
        val resolver = context.contentResolver
        if (instead != null) {
            try {
                resolver.openOutputStream(Uri.parse(instead), "wt")?.use { to ->
                    from.inputStream().use { it.copyTo(to) }
                    return instead
                }
            } catch (_: Exception) {
                // Deleted in the gallery, or the app was installed anew.
            }
        }
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, "$name.jpg")
            put(MediaStore.MediaColumns.MIME_TYPE, "image/jpeg")
            put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/$album")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val images = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val entry = resolver.insert(images, values) ?: throw IOException("The gallery takes no picture")
        try {
            val to = resolver.openOutputStream(entry) ?: throw IOException("The gallery takes no picture")
            to.use { from.inputStream().use { source -> source.copyTo(it) } }
            // Not visible to others before all of it is there.
            values.clear()
            values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(entry, values, null, null)
        } catch (error: Throwable) {
            resolver.delete(entry, null, null)
            throw error
        }
        return ContentUris.withAppendedId(images, ContentUris.parseId(entry)).toString()
    }

    private fun saveAsFile(context: Context, from: File, album: String, name: String, instead: String?): String {
        @Suppress("DEPRECATION")
        val pictures = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)
        val folder = File(pictures, album)
        if (!folder.isDirectory && !folder.mkdirs()) throw IOException("No folder: $folder")
        val target = instead?.let(::File)?.takeIf { it.isFile } ?: freeFile(folder, name)
        val temporary = File(folder, ".${target.name}.tmp")
        try {
            from.copyTo(temporary, overwrite = true)
            if (!temporary.renameTo(target)) throw IOException("Cannot write $target")
        } finally {
            temporary.delete()
        }
        MediaScannerConnection.scanFile(context, arrayOf(target.path), arrayOf("image/jpeg"), null)
        return target.path
    }

    fun freeFile(folder: File, name: String): File =
        generateSequence(1) { it + 1 }
            .map { File(folder, if (it == 1) "$name.jpg" else "$name ($it).jpg") }
            .first { !it.exists() }
}
