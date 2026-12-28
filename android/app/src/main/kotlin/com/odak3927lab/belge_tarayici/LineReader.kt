package com.odak3927lab.belge_tarayici

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.system.Os
import com.googlecode.tesseract.android.TessBaseAPI
import com.googlecode.tesseract.android.TessBaseAPI.PageIteratorLevel.RIL_WORD
import java.io.File
import java.io.IOException
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference
import kotlin.concurrent.thread

/**
 * Reads single lines of a page with Tesseract, which knows Turkish words.
 *
 * Several readers share the lines. They and the page stay in memory until
 * [close], because the same page is read more than once.
 */
class LineReader(private val context: Context) {
    private val threads = (Runtime.getRuntime().availableProcessors() / 2)
        .coerceIn(1, if (hasMuchMemory(context)) 4 else 2)
    private val readers = mutableListOf<TessBaseAPI>()
    private var page: Bitmap? = null
    private var pagePath: String? = null

    /** Gets everything ready, so that [read] need not wait for it. */
    fun open(imagePath: String) {
        if (pagePath != imagePath) {
            page?.recycle()
            page = null
            pagePath = null
            page = BitmapFactory.decodeFile(imagePath) ?: throw IOException("Unreadable page")
            pagePath = imagePath
        }
        val folder = dataFolder().path
        // By itself, Tesseract splits up the work on every single line, and its
        // threads mostly wait for each other. One thread for each reader is
        // quicker. This only counts before Tesseract is used for the first time.
        Os.setenv("OMP_THREAD_LIMIT", "1", true)
        while (readers.size < threads) {
            val api = TessBaseAPI()
            if (!api.init(folder, "tur", TessBaseAPI.OEM_LSTM_ONLY)) {
                api.recycle()
                // Fewer readers are slower, but read just as well.
                check(readers.isNotEmpty()) { "Tesseract did not start" }
                break
            }
            api.setPageSegMode(TessBaseAPI.PageSegMode.PSM_SINGLE_LINE)
            readers += api
        }
    }

    fun close() {
        readers.forEach { it.recycle() }
        readers.clear()
        page?.recycle()
        page = null
        pagePath = null
    }

    /**
     * [boxes] holds left, top, right and bottom of every line in pixels. The
     * answer holds, for every line, its words with a confidence from 0 to 100.
     * A [tight] cut gives another reading of a line that was unclear.
     */
    fun read(imagePath: String, boxes: List<List<Int>>, tight: Boolean): List<List<Map<String, Any>>> {
        open(imagePath)
        val image = page!!
        val lines = arrayOfNulls<List<Map<String, Any>>>(boxes.size)
        val next = AtomicInteger()
        val failure = AtomicReference<Throwable>()
        val workers = readers.map { api ->
            thread {
                try {
                    while (failure.get() == null) {
                        val index = next.getAndIncrement()
                        if (index >= boxes.size) break
                        val (left, top, right, bottom) = boxes[index]
                        lines[index] = readLine(api, image, left, top, right, bottom, tight)
                    }
                } catch (error: Throwable) {
                    failure.set(error)
                }
            }
        }
        workers.forEach { it.join() }
        failure.get()?.let { throw it }
        return lines.map { it!! }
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
