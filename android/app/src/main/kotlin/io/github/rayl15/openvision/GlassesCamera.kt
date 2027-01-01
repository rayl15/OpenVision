package io.github.rayl15.openvision

import android.graphics.Bitmap
import android.graphics.ImageDecoder
import com.meta.wearable.dat.camera.Camera
import com.meta.wearable.dat.camera.addCamera
import com.meta.wearable.dat.camera.types.PhotoData
import com.meta.wearable.dat.camera.types.StreamConfiguration
import com.meta.wearable.dat.camera.types.StreamError
import com.meta.wearable.dat.camera.types.StreamState
import com.meta.wearable.dat.camera.types.VideoQuality
import com.meta.wearable.dat.core.Wearables
import com.meta.wearable.dat.core.selectors.AutoDeviceSelector
import com.meta.wearable.dat.core.session.DeviceSession
import com.meta.wearable.dat.core.session.DeviceSessionState
import com.meta.wearable.dat.core.types.DatError
import com.meta.wearable.dat.core.types.DatResult
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull

/**
 * Takes one photo: turns the glasses camera on, captures, and turns it off again. The camera is
 * never left running, because it drains the battery and blocks the glasses' Bluetooth microphone.
 */
class GlassesCamera(private val log: EventLog) {

    suspend fun takePhoto(): Bitmap {
        val selector = AutoDeviceSelector()
        awaitStep("Finding glasses", 10.seconds, selector.activeDeviceFlow().map { it != null }, emptyFlow()) { it }
        log.add("Glasses found")

        val session = Wearables.createSession(selector).orFail("Opening a session")
        var camera: Camera? = null
        try {
            session.start()
            val sessionState = awaitStep(
                "Starting the session", 20.seconds, session.state, session.errors.map { it.logged() },
            ) { it == DeviceSessionState.STARTED || it == DeviceSessionState.STOPPED }
            if (sessionState == DeviceSessionState.STOPPED) throw GlassesException("The glasses ended the session")
            log.add("Session started")

            // The photo is captured from the video stream, so keep the stream itself light.
            val added = session
                .addCamera(StreamConfiguration(videoQuality = VideoQuality.LOW, frameRate = 7))
                .orFail("Adding the camera")
            camera = added
            added.stream.start().orFail("Starting the camera")
            val streamState = awaitStep(
                "Starting the camera",
                20.seconds,
                added.stream.state,
                // Meta documents STREAM_ERROR as informational: the stream carries on.
                added.stream.errorStream.filter { it != StreamError.STREAM_ERROR }.map { it.logged() },
            ) { it == StreamState.STREAMING || it == StreamState.CLOSED }
            if (streamState == StreamState.CLOSED) throw GlassesException("The glasses closed the camera")
            log.add("Camera on")

            val photo = withTimeoutOrNull(15.seconds) { added.stream.capturePhoto() }
                ?: throw GlassesException("Taking the photo: no answer after 15 seconds")
            return decode(photo.orFail("Taking the photo")).also {
                log.add("Photo received, ${it.width}x${it.height}")
            }
        } finally {
            withContext(NonCancellable) { shutDown(session, camera) }
        }
    }

    /** Waits for the session to really end, so the next photo doesn't collide with this one. */
    private suspend fun shutDown(session: DeviceSession, camera: Camera?) {
        camera?.stop()
        session.stop()
        val stopped = withTimeoutOrNull(5.seconds) {
            session.state.first { it == DeviceSessionState.STOPPED }
        }
        log.add(if (stopped != null) "Camera off" else "The session didn't confirm that it stopped")
    }

    private suspend fun decode(photo: PhotoData): Bitmap = when (photo) {
        is PhotoData.Bitmap -> photo.bitmap
        is PhotoData.HEIC -> withContext(Dispatchers.Default) {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(photo.data))
        }
    }

    private fun DatError.logged(): String {
        log.add("Error from the glasses: $this")
        return description
    }

    private fun <T, E : DatError> DatResult<T, E>.orFail(step: String): T = fold(
        onSuccess = { it },
        onFailure = { error, _ -> throw GlassesException("$step: ${error.logged()}") },
    )
}
