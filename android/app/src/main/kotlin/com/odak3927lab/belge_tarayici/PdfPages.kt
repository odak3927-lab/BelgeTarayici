package com.odak3927lab.belge_tarayici

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import java.io.File
import java.io.IOException
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** Turns the pages of a PDF from somewhere else into pictures. */
object PdfPages {
    /** Sharp enough to read small print, as in a scan. */
    private const val DOTS_PER_INCH = 200f

    /** Of the longer side, so that a poster does not use up the memory. */
    private const val MOST_PIXELS = 3500f

    /** Whether the file says that it is a PDF, whatever its name or type. */
    fun isPdf(file: File): Boolean = file.inputStream().use {
        val start = ByteArray(1024)
        val length = it.read(start)
        length > 0 && "%PDF-" in String(start, 0, length, Charsets.ISO_8859_1)
    }

    fun count(pdf: File): Int = open(pdf) { it.pageCount }

    /** Saves the page at [index], counted from zero, as a JPEG file at [target]. */
    fun save(pdf: File, index: Int, target: File) = open(pdf) { all ->
        all.openPage(index).use { page ->
            val scale = min(DOTS_PER_INCH / 72, MOST_PIXELS / max(page.width, page.height))
            val picture = Bitmap.createBitmap(
                max(1, (page.width * scale).roundToInt()),
                max(1, (page.height * scale).roundToInt()),
                Bitmap.Config.ARGB_8888,
            )
            try {
                // The paper itself is not part of a PDF.
                picture.eraseColor(Color.WHITE)
                page.render(picture, null, null, PdfRenderer.Page.RENDER_MODE_FOR_PRINT)
                target.outputStream().use {
                    if (!picture.compress(Bitmap.CompressFormat.JPEG, 90, it)) {
                        throw IOException("Not saved: $target")
                    }
                }
            } finally {
                picture.recycle()
            }
        }
    }

    /** Throws a SecurityException when the PDF needs a password. */
    private fun <T> open(pdf: File, work: (PdfRenderer) -> T): T =
        ParcelFileDescriptor.open(pdf, ParcelFileDescriptor.MODE_READ_ONLY).use { file ->
            PdfRenderer(file).use(work)
        }
}
