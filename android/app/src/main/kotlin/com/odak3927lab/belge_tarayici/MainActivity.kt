package com.odak3927lab.belge_tarayici

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val worker = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val reader = LineReader(applicationContext)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "belge_tarayici/ocr")
            .setMethodCallHandler { call, result ->
                if (call.method != "readLines") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val image = call.argument<String>("image")!!
                val boxes = call.argument<List<List<Int>>>("boxes")!!
                val tight = call.argument<Boolean>("tight")!!
                worker.execute {
                    try {
                        val lines = reader.read(image, boxes, tight)
                        runOnUiThread { result.success(lines) }
                    } catch (error: Throwable) {
                        runOnUiThread { result.error("ocr", error.toString(), null) }
                    }
                }
            }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }
}
