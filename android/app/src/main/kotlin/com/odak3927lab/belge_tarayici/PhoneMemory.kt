package com.odak3927lab.belge_tarayici

import android.app.ActivityManager
import android.content.Context

/**
 * Whether the phone has enough memory to work on several large pictures at
 * once. A phone sold with 4 GB reports a little less than that.
 */
fun hasMuchMemory(context: Context): Boolean {
    val memory = ActivityManager.MemoryInfo()
    (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(memory)
    return memory.totalMem > 3_300_000_000L
}
