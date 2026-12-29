package com.odak3927lab.belge_tarayici

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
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
                    ) { save(folder, it) }
                    // Some apps do not know the type of a zip file.
                    "load" -> chooseFile(
                        Intent(Intent.ACTION_OPEN_DOCUMENT).setType("*/*"),
                        result,
                    ) { file ->
                        contentResolver.openInputStream(file)!!.use {
                            BackupFile.read(it, folder)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        val images = PhoneImages()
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

    /** Answers with false when no file was chosen, or true after [work] is done. */
    private fun chooseFile(
        intent: Intent,
        result: MethodChannel.Result,
        work: (Uri) -> Unit,
    ) {
        if (onFile != null) return result.error("backup", "busy", null)
        onFile = { file ->
            if (file == null) {
                result.success(false)
            } else {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                imageWorkers.execute {
                    val error = runCatching { work(file) }.exceptionOrNull()
                    runOnUiThread {
                        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        if (error == null) {
                            result.success(true)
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
        "open" -> images.open(call.argument("path")!!, call.argument("smallHeight")!!)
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

    private companion object {
        /** Unlike any number that the libraries use. */
        const val CHOOSE_FILE = 0x4245
    }
}
