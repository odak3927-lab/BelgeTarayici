package com.odak3927lab.belge_tarayici

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()
    private val reader by lazy { LineReader(applicationContext) }

    /** Two, because the front is still being cut when the back is taken. */
    private val imageWorkers = Executors.newFixedThreadPool(2)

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
}
