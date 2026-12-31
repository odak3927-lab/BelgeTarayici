package com.odak3927lab.belge_tarayici

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.util.Log
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private val reader by lazy { LineReader(applicationContext) }

    /** Two, because the front is still being cut when the back is taken. */
    private val imageWorkers = Executors.newFixedThreadPool(2)

    /** What to do with the file that the user is choosing; null when they back out. */
    private var onFile: ((Uri?) -> Unit)? = null

    /** What to do once the user has allowed writing to the gallery, or not. */
    private var onPermission: ((Boolean) -> Unit)? = null

    /** What other apps have sent and Dart has not taken yet. */
    private val received = mutableListOf<Uri>()
    private var receiver: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Not again when Android brings back a window that was closed before.
        val old = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !old) receive(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (receive(intent)) receiver?.invokeMethod("came", null)
    }

    private fun receive(intent: Intent): Boolean {
        val clip = intent.clipData
        if (intent.action != RECEIVED || clip == null) return false
        for (i in 0 until clip.itemCount) {
            clip.getItemAt(i).uri?.takeIf { it.scheme == "content" }?.let(received::add)
        }
        return true
    }

    /** Copies [files] into [folder] and says what each one is. */
    private fun take(files: List<Uri>, folder: File, images: PhoneImages) =
        files.mapIndexed { index, file ->
            val copy = File(folder, "gelen_$index")
            try {
                contentResolver.openInputStream(file)!!.use { from ->
                    copy.outputStream().use { from.copyTo(it) }
                }
                if (PdfPages.isPdf(copy)) {
                    mapOf("kind" to "pdf", "path" to copy.path, "name" to nameOf(file))
                } else {
                    val page = File(folder, "gelen_$index.jpg")
                    images.savePage(copy, page)
                    copy.delete()
                    mapOf("kind" to "image", "path" to page.path)
                }
            } catch (error: Throwable) {
                Log.w("belge_tarayici", "Not taken in", error)
                copy.delete()
                mapOf("kind" to "other")
            }
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "belge_tarayici/ocr")
            .setMethodCallHandler { call, result ->
                worker.execute {
                    try {
                        val answer: Any? = when (call.method) {
                            "open" -> {
                                reader.open(call.argument("image")!!)
                                null
                            }
                            "readLines" -> reader.read(
                                call.argument("image")!!,
                                call.argument("boxes")!!,
                                call.argument("tight")!!,
                            )
                            "close" -> {
                                reader.close()
                                null
                            }
                            else -> throw IllegalArgumentException(call.method)
                        }
                        runOnUiThread { result.success(answer) }
                    } catch (error: Throwable) {
                        runOnUiThread { result.error("ocr", error.toString(), null) }
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "belge_tarayici/backup")
            .setMethodCallHandler { call, result ->
                val folder = File(call.argument<String>("folder")!!)
                when (call.method) {
                    "save" -> chooseFile(
                        Intent(Intent.ACTION_CREATE_DOCUMENT)
                            .setType("application/zip")
                            .putExtra(Intent.EXTRA_TITLE, call.argument<String>("name")),
                        result,
                    ) {
                        save(folder, it)
                        true
                    }
                    // Some apps do not know the type of a zip file.
                    "load" -> chooseFile(
                        Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*"),
                        result,
                    ) { file ->
                        contentResolver.openInputStream(file)!!.use {
                            BackupFile.read(it, folder)
                        }
                        true
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "belge_tarayici/pdf")
            .setMethodCallHandler { call, result ->
                val pdf = File(call.argument<String>("path")!!)
                if (call.method == "choose") {
                    chooseFile(
                        Intent(Intent.ACTION_OPEN_DOCUMENT).setType("application/pdf"),
                        result,
                    ) { file ->
                        contentResolver.openInputStream(file)!!.use { from ->
                            pdf.outputStream().use { from.copyTo(it) }
                        }
                        nameOf(file)
                    }
                } else {
                    imageWorkers.execute {
                        try {
                            val answer: Any? = when (call.method) {
                                "count" -> PdfPages.count(pdf)
                                "page" -> {
                                    PdfPages.save(
                                        pdf,
                                        call.argument("index")!!,
                                        File(call.argument<String>("target")!!),
                                    )
                                    null
                                }
                                else -> throw IllegalArgumentException(call.method)
                            }
                            runOnUiThread { result.success(answer) }
                        } catch (error: Throwable) {
                            val code = if (error is SecurityException) "password" else "pdf"
                            runOnUiThread { result.error(code, error.toString(), null) }
                        }
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "belge_tarayici/gallery")
            .setMethodCallHandler { call, result ->
                when {
                    call.method != "save" -> result.notImplemented()
                    !GalleryFile.needsPermission || mayWrite() -> saveInGallery(call, result)
                    onPermission != null -> result.error("gallery", "busy", null)
                    else -> {
                        onPermission = { allowed ->
                            if (allowed) saveInGallery(call, result) else result.error("denied", null, null)
                        }
                        requestPermissions(arrayOf(WRITE), ALLOW_WRITING)
                    }
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "belge_tarayici/screen")
            .setMethodCallHandler { call, result ->
                if (call.arguments == true) {
                    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                } else {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                }
                result.success(null)
            }
        val images = PhoneImages()
        receiver = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "belge_tarayici/received")
        receiver!!.setMethodCallHandler { call, result ->
            when (call.method) {
                "waiting" -> result.success(received.size)
                "take" -> {
                    val files = received.toList()
                    received.clear()
                    val folder = File(call.argument<String>("folder")!!)
                    imageWorkers.execute {
                        val taken = take(files, folder, images)
                        runOnUiThread { result.success(taken) }
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "belge_tarayici/images")
            .setMethodCallHandler { call, result ->
                imageWorkers.execute {
                    try {
                        val answer = answer(images, call)
                        runOnUiThread { result.success(answer) }
                    } catch (error: Throwable) {
                        runOnUiThread { result.error("image", error.toString(), null) }
                    }
                }
            }
    }

    /** The name that the app which keeps [file] shows for it. */
    private fun nameOf(file: Uri): String = runCatching {
        contentResolver.query(file, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }
    }.getOrNull() ?: ""

    private fun mayWrite() = checkSelfPermission(WRITE) == PackageManager.PERMISSION_GRANTED

    private fun saveInGallery(call: MethodCall, result: MethodChannel.Result) = imageWorkers.execute {
        try {
            val place = GalleryFile.save(
                applicationContext,
                File(call.argument<String>("path")!!),
                call.argument("album")!!,
                call.argument("name")!!,
                call.argument("instead"),
            )
            runOnUiThread { result.success(place) }
        } catch (error: Throwable) {
            runOnUiThread { result.error("gallery", error.toString(), null) }
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, results: IntArray) {
        if (requestCode != ALLOW_WRITING) {
            return super.onRequestPermissionsResult(requestCode, permissions, results)
        }
        val waiting = onPermission
        onPermission = null
        waiting?.invoke(results.firstOrNull() == PackageManager.PERMISSION_GRANTED)
    }

    /** Answers with false when no file was chosen, or with what [work] gives back. */
    private fun chooseFile(
        intent: Intent,
        result: MethodChannel.Result,
        work: (Uri) -> Any,
    ) {
        if (onFile != null) return result.error("backup", "busy", null)
        onFile = { file ->
            if (file == null) {
                result.success(false)
            } else {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                imageWorkers.execute {
                    val answer = runCatching { work(file) }
                    val error = answer.exceptionOrNull()
                    runOnUiThread {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        if (error == null) {
                            result.success(answer.getOrNull())
                        } else {
                            result.error("backup", error.toString(), null)
                        }
                    }
                }
            }
        }
        try {
            @Suppress("DEPRECATION")
            startActivityForResult(intent.addCategory(Intent.CATEGORY_OPENABLE), CHOOSE_FILE)
        } catch (error: Exception) {
            onFile = null
            result.error("backup", error.toString(), null)
        }
    }

    private fun save(folder: File, file: Uri) {
        try {
            // "wt" also shortens a longer file that is being replaced.
            contentResolver.openOutputStream(file, "wt")!!.use { BackupFile.write(folder, it) }
        } catch (error: Throwable) {
            // Half a backup would only give a false sense of safety.
            runCatching { DocumentsContract.deleteDocument(contentResolver, file) }
            throw error
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != CHOOSE_FILE) {
            @Suppress("DEPRECATION")
            return super.onActivityResult(requestCode, resultCode, data)
        }
        val waiting = onFile
        onFile = null
        waiting?.invoke(if (resultCode == Activity.RESULT_OK) data?.data else null)
    }

    private fun answer(images: PhoneImages, call: MethodCall): Any? = when (call.method) {
        "open" -> images.open(
            call.argument("path")!!,
            call.argument("smallHeight")!!,
            call.argument("colour") ?: false,
        )
        "flat" -> images.flat(
            call.argument("id")!!,
            call.argument("corners")!!,
            call.argument("width")!!,
            call.argument("height")!!,
        )
        "part" -> images.part(
            call.argument("id")!!,
            call.argument("left")!!,
            call.argument("top")!!,
            call.argument("width")!!,
            call.argument("height")!!,
        )
        "save" -> {
            images.save(call.argument("id")!!, call.argument("path")!!, call.argument("quality")!!)
            null
        }
        "write" -> {
            images.write(call.argument("picture")!!, call.argument("path")!!)
            null
        }
        "close" -> {
            images.close(call.argument("id")!!)
            null
        }
        "hasMuchMemory" -> hasMuchMemory(this)
        "encode" -> images.encode(call.argument("picture")!!, call.argument("quality")!!)
        "decode" -> images.decode(call.argument("path")!!)
        "compose" -> images.compose(
            call.argument("width")!!,
            call.argument("height")!!,
            call.argument("sides")!!,
            call.argument("prints")!!,
        )
        else -> throw IllegalArgumentException(call.method)
    }

    override fun onDestroy() {
        worker.execute { reader.close() }
        worker.shutdown()
        imageWorkers.shutdown()
        super.onDestroy()
    }

    companion object {
        /** The action of files that ReceiveActivity passes on. */
        const val RECEIVED = "com.odak3927lab.belge_tarayici.RECEIVED"

        /** Unlike any number that the libraries use. */
        private const val CHOOSE_FILE = 0x4245
        private const val ALLOW_WRITING = 0x4246
        private const val WRITE = Manifest.permission.WRITE_EXTERNAL_STORAGE
    }
}
