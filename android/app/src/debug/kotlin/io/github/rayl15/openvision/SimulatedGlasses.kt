package io.github.rayl15.openvision

import android.content.Context
import android.net.Uri
import com.meta.wearable.dat.mockdevice.MockDeviceKit
import com.meta.wearable.dat.mockdevice.api.GlassesModel
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Meta's simulated glasses, so the app can be tried on an emulator or without glasses. */
object SimulatedGlasses {
    const val AVAILABLE = true

    /** Replaces the real connection until the app is closed. */
    suspend fun connect(context: Context) {
        val (video, photo) = withContext(Dispatchers.IO) {
            context.copyAsset("simulated.mp4") to context.copyAsset("simulated.jpg")
        }
        val kit = MockDeviceKit.getInstance(context)
        if (kit.isEnabled) return
        kit.enable()
        val glasses = kit.pairGlasses(GlassesModel.RAYBAN_META).getOrThrow()
        glasses.powerOn()
        glasses.unfold()
        glasses.don()
        glasses.services.camera.setCameraFeed(video)
        glasses.services.camera.setCapturedImage(photo)
    }

    private fun Context.copyAsset(name: String): Uri {
        val file = File(cacheDir, name)
        assets.open(name).use { input -> file.outputStream().use { input.copyTo(it) } }
        return Uri.fromFile(file)
    }
}
