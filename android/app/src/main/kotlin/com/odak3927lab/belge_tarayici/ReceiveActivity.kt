package com.odak3927lab.belge_tarayici

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle

/**
 * Gets pictures and PDFs that the user sends here from another app, by "share" or
 * "open with", and hands them to the one window of this app. Shows nothing.
 */
class ReceiveActivity : Activity() {
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        // Only what another app offers; never a path, which could be a private file.
        val files = filesOf(intent).filter { it.scheme == "content" }
        if (files.isNotEmpty()) {
            val clip = ClipData.newRawUri(null, files.first())
            files.drop(1).forEach { clip.addItem(ClipData.Item(it)) }
            startActivity(
                Intent(this, MainActivity::class.java)
                    .setAction(MainActivity.RECEIVED)
                    // Passes on the right to read the files.
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    // The window that is open already, not a second one.
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                    .apply { clipData = clip },
            )
        }
        finish()
    }

    private fun filesOf(intent: Intent): List<Uri> = when (intent.action) {
        Intent.ACTION_VIEW -> listOfNotNull(intent.data)
        Intent.ACTION_SEND -> listOfNotNull(
            if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
            },
        )
        Intent.ACTION_SEND_MULTIPLE -> (
            if (Build.VERSION.SDK_INT >= 33) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
            }
        ).orEmpty().filterNotNull()
        else -> emptyList()
    }
}
