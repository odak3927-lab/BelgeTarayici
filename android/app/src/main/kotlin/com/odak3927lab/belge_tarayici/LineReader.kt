package com.odak3927lab.belge_tarayici

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import com.googlecode.tesseract.android.TessBaseAPI
import com.googlecode.tesseract.android.TessBaseAPI.PageIteratorLevel.RIL_WORD
import java.io.File
import java.io.IOException

/** Reads single lines of a page with Tesseract, which knows Turkish words. */
class LineReader(private val context: Context) {
    /**
     * [boxes] holds left, top, right and bottom of every line in pixels. The
     * answer holds, for every line, its words with a confidence from 0 to 100.
     * A [tight] cut gives another reading of a line that was unclear.
     */
    fun read(imagePath: String, boxes: List<List<Int>>, tight: Boolean): List<List<Map<String, Any>>> {
        val page = BitmapFactory.decodeFile(imagePath) ?: throw IOException("Unreadable page")
        val api = TessBaseAPI()
        try {
            check(api.init(dataFolder().path, "tur", TessBaseAPI.OEM_LSTM_ONLY)) {
                "Tesseract did not start"
            }
            api.setPageSegMode(TessBaseAPI.PageSegMode.PSM_SINGLE_LINE)
            return boxes.map { (left, top, right, bottom) -> readLine(api, page, left, top, right, bottom, tight) }
        } finally {
            api.recycle()
            page.recycle()
        }
    }

    private fun readLine(
        api: TessBaseAPI,
        page: Bitmap,
        left: Int,
        top: Int,
        right: Int,
        bottom: Int,
        tight: Boolean,
    ): List<Map<String, Any>> {
        // Some room around the letters, for dots and tails.
        val room = (bottom - top) / (if (tight) 8 else 4)
        val x = (left - room).coerceAtLeast(0)
        val y = (top - room).coerceAtLeast(0)
        val width = (right + room).coerceAtMost(page.width) - x
        val height = (bottom + room).coerceAtMost(page.height) - y
        if (width < 8 || height < 8) return emptyList()

        // Slightly enlarged letters gave the fewest mistakes on real scans.
        val enlarge = Matrix().apply { setScale(1.5f, 1.5f) }
        val line = Bitmap.createBitmap(page, x, y, width, height, enlarge, true)
        try {
            api.setImage(line)
            if (api.utF8Text.isNullOrBlank()) return emptyList()
            val words = mutableListOf<Map<String, Any>>()
            val iterator = api.resultIterator ?: return emptyList()
            try {
                iterator.begin()
                do {
                    val text = iterator.getUTF8Text(RIL_WORD)?.trim()
                    if (!text.isNullOrEmpty()) {
                        words += mapOf("text" to text, "confidence" to iterator.confidence(RIL_WORD).toDouble())
                    }
                } while (iterator.next(RIL_WORD))
            } finally {
                iterator.delete()
            }
            return words
        } finally {
            api.clear()
            if (line !== page) line.recycle()
        }
    }

    /** Tesseract opens its language data from a real folder, not from the APK. */
    private fun dataFolder(): File {
        val root = File(context.noBackupFilesDir, "tesseract")
        val target = File(root, "tessdata/tur.traineddata")
        if (!target.exists()) {
            target.parentFile!!.mkdirs()
            val temp = File(target.path + ".tmp")
            context.assets.open("flutter_assets/assets/tessdata/tur.traineddata").use { input ->
                temp.outputStream().use { input.copyTo(it) }
            }
            if (!temp.renameTo(target)) throw IOException("Language data not saved")
        }
        return root
    }
}
