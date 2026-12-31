package com.odak3927lab.belge_tarayici

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.Shader
import android.media.ExifInterface
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Reads, bends and writes large pictures with Android's own code, which is many
 * times faster than doing it pixel by pixel in Dart.
 */
class PhoneImages {
    /** The photo that is being cut; the front and the back may overlap in time. */
    private val photos = mutableMapOf<Int, Bitmap>()
    private var last = 0

    /**
     * Opens a photo, upright, and returns its size and a small grey copy in which
     * the height of the photo is [smallHeight] pixels; with [colour] also in colour.
     */
    fun open(path: String, smallHeight: Int, colour: Boolean): Map<String, Any?> {
        val photo = upright(path)
        // Halved step by step, so that every pixel counts.
        var small = photo
        while (small.height >= smallHeight * 2) {
            val half = Bitmap.createScaledBitmap(small, max(1, small.width / 2), small.height / 2, true)
            if (small !== photo) small.recycle()
            small = half
        }
        val width = (photo.width.toDouble() / photo.height * smallHeight).roundToInt()
        val exact = Bitmap.createScaledBitmap(small, width, smallHeight, true)
        val pixels = IntArray(exact.width * exact.height)
        exact.getPixels(pixels, 0, exact.width, 0, 0, exact.width, exact.height)
        val grey = ByteArray(pixels.size) { i ->
            val p = pixels[i]
            ((Color.red(p) * 77 + Color.green(p) * 150 + Color.blue(p) * 29) shr 8).toByte()
        }
        val id = synchronized(photos) {
            last++
            photos[last] = photo
            last
        }
        return mapOf(
            "id" to id,
            "width" to photo.width,
            "height" to photo.height,
            "smallWidth" to exact.width,
            "smallHeight" to exact.height,
            "grey" to grey,
            "rgba" to if (colour) bytes(exact) else null,
        )
    }

    /** Saves the picture at [from], whatever its format, as an upright JPEG page. */
    fun savePage(from: File, to: File) {
        val picture = upright(from.path)
        val scale = min(1f, min(3000f / picture.width, 4000f / picture.height))
        val page = Bitmap.createBitmap(
            max(1, (picture.width * scale).roundToInt()),
            max(1, (picture.height * scale).roundToInt()),
            Bitmap.Config.ARGB_8888,
        )
        // Some pictures have parts that are clear.
        page.eraseColor(Color.WHITE)
        val whole = Rect(0, 0, page.width, page.height)
        Canvas(page).drawBitmap(picture, null, whole, Paint(Paint.FILTER_BITMAP_FLAG))
        picture.recycle()
        to.outputStream().use { page.compress(Bitmap.CompressFormat.JPEG, 92, it) }
        page.recycle()
    }

    /** The area between four [corners] of the photo, as if seen from above. */
    fun flat(id: Int, corners: List<Double>, width: Int, height: Int): ByteArray {
        val area = cut(id, corners, width, height)
        return bytes(area).also { area.recycle() }
    }

    /** A part of the photo, exactly as it is. */
    fun part(id: Int, left: Int, top: Int, width: Int, height: Int): ByteArray {
        val photo = synchronized(photos) { photos[id] } ?: throw IOException("Photo is closed")
        val area = Bitmap.createBitmap(photo, left, top, width, height)
        return bytes(area).also { if (area !== photo) area.recycle() }
    }

    /** Writes the whole photo to a JPEG file, upright. */
    fun save(id: Int, path: String, quality: Int) {
        val photo = synchronized(photos) { photos[id] } ?: throw IOException("Photo is closed")
        File(path).outputStream().use {
            if (!photo.compress(Bitmap.CompressFormat.JPEG, quality, it)) throw IOException("Not written")
        }
    }

    /** Writes a picture to a JPEG file. */
    fun write(picture: Map<String, Any>, path: String) {
        val image = bitmap(picture)
        File(path).outputStream().use { image.compress(Bitmap.CompressFormat.JPEG, 95, it) }
        image.recycle()
    }

    fun encode(picture: Map<String, Any>, quality: Int): ByteArray {
        val image = bitmap(picture)
        return jpeg(image, quality).also { image.recycle() }
    }

    fun close(id: Int) {
        synchronized(photos) { photos.remove(id) }?.recycle()
    }

    fun decode(path: String): Map<String, Any> {
        val image = upright(path)
        val result = mapOf("width" to image.width, "height" to image.height, "rgba" to bytes(image))
        image.recycle()
        return result
    }

    /**
     * Writes every picture in [sides] as a JPEG, and a white page of [width] by
     * [height] with the pictures in [prints] on it.
     */
    fun compose(
        width: Int,
        height: Int,
        sides: List<Map<String, Any>>,
        prints: List<Map<String, Any>>,
    ): Map<String, Any> {
        val pictures = sides.map { side ->
            val image = bitmap(side)
            jpeg(image, 95).also { image.recycle() }
        }
        val page = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        page.eraseColor(Color.WHITE)
        val canvas = Canvas(page)
        for (print in prints) {
            val image = bitmap(print)
            canvas.drawBitmap(image, (print["left"] as Int).toFloat(), (print["top"] as Int).toFloat(), null)
            image.recycle()
        }
        val result = mapOf("sides" to pictures, "page" to jpeg(page, 92))
        page.recycle()
        return result
    }

    private fun cut(id: Int, corners: List<Double>, width: Int, height: Int): Bitmap {
        val photo = synchronized(photos) { photos[id] } ?: throw IOException("Photo is closed")
        // The corners are the centres of the outermost pixels.
        val from = FloatArray(8) { (corners[it] + .5).toFloat() }
        val right = width - .5f
        val bottom = height - .5f
        val to = floatArrayOf(.5f, .5f, right, .5f, .5f, bottom, right, bottom)
        val matrix = Matrix()
        if (!matrix.setPolyToPoly(from, 0, to, 0, 4)) throw IOException("Impossible corners")
        val shader = BitmapShader(photo, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        shader.setLocalMatrix(matrix)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG)
        paint.shader = shader
        val area = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        Canvas(area).drawPaint(paint)
        return area
    }

    private fun upright(path: String): Bitmap {
        val size = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(path, size)
        val options = BitmapFactory.Options()
        // Phones with very many pixels: more than this does not show.
        while (max(size.outWidth, size.outHeight) / options.inSampleSize.coerceAtLeast(1) > 6000) {
            options.inSampleSize = options.inSampleSize.coerceAtLeast(1) * 2
        }
        val stored = BitmapFactory.decodeFile(path, options) ?: throw IOException("Unreadable picture")
        val turn = Matrix()
        when (ExifInterface(path).getAttributeInt(ExifInterface.TAG_ORIENTATION, 1)) {
            2 -> turn.setScale(-1f, 1f)
            3 -> turn.setRotate(180f)
            4 -> turn.setScale(1f, -1f)
            5 -> turn.apply { setRotate(90f); postScale(-1f, 1f) }
            6 -> turn.setRotate(90f)
            7 -> turn.apply { setRotate(-90f); postScale(-1f, 1f) }
            8 -> turn.setRotate(-90f)
            else -> return stored
        }
        val image = Bitmap.createBitmap(stored, 0, 0, stored.width, stored.height, turn, false)
        if (image !== stored) stored.recycle()
        return image
    }

    private fun bitmap(picture: Map<String, Any>): Bitmap {
        val image = Bitmap.createBitmap(
            picture["width"] as Int,
            picture["height"] as Int,
            Bitmap.Config.ARGB_8888,
        )
        image.copyPixelsFromBuffer(ByteBuffer.wrap(picture["rgba"] as ByteArray))
        return image
    }

    private fun bytes(image: Bitmap): ByteArray {
        val out = ByteArray(image.width * image.height * 4)
        image.copyPixelsToBuffer(ByteBuffer.wrap(out))
        return out
    }

    private fun jpeg(image: Bitmap, quality: Int): ByteArray =
        ByteArrayOutputStream().also { image.compress(Bitmap.CompressFormat.JPEG, quality, it) }.toByteArray()
}
