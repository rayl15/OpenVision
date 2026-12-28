package io.github.rayl15.openvision

import android.content.Context

/** Release builds have no simulated glasses. See the debug version of this file. */
object SimulatedGlasses {
    const val AVAILABLE = false

    @Suppress("UNUSED_PARAMETER", "RedundantSuspendModifier")
    suspend fun connect(context: Context): Unit = error("Only available in debug builds")
}
