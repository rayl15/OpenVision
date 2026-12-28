package io.github.rayl15.openvision

import android.app.Application
import android.graphics.Bitmap
import android.os.Build
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.meta.wearable.dat.core.Wearables
import com.meta.wearable.dat.core.types.Permission
import com.meta.wearable.dat.core.types.PermissionStatus
import com.meta.wearable.dat.core.types.RegistrationState
import com.meta.wearable.dat.core.types.WearablesError
import kotlin.time.Duration.Companion.minutes
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

data class MainUiState(
    val bluetoothAllowed: Boolean = false,
    val registration: RegistrationState = RegistrationState.UNAVAILABLE,
    val isTakingPhoto: Boolean = false,
    val photo: Bitmap? = null,
    val error: String? = null,
)

class MainViewModel(application: Application) : AndroidViewModel(application) {
    val log = EventLog()
    private val camera = GlassesCamera(log)
    private var started = false

    private val _state = MutableStateFlow(MainUiState())
    val state: StateFlow<MainUiState> = _state.asStateFlow()

    /** Meta's toolkit may only be used after the Bluetooth permission is granted. */
    fun onBluetoothPermission(granted: Boolean) {
        _state.update { it.copy(bluetoothAllowed = granted) }
        if (!granted || started) return
        started = true

        Wearables.initialize(getApplication<Application>()).onFailure { error, _ ->
            // Simulated glasses initialize the toolkit themselves.
            if (error != WearablesError.ALREADY_INITIALIZED) fail("Starting Meta's toolkit: ${error.description}")
        }
        viewModelScope.launch {
            Wearables.registrationState.collect { registration ->
                log.add("Registration: $registration")
                _state.update { it.copy(registration = registration) }
            }
        }
        viewModelScope.launch {
            Wearables.registrationErrorStream.collect { fail("Connecting: ${it.description}") }
        }
        viewModelScope.launch {
            Wearables.devices.collect { log.add("Paired glasses: ${it.size}") }
        }
    }

    /** [requestPermission] asks for the glasses camera through the Meta AI app. */
    fun takePhoto(requestPermission: suspend () -> PermissionStatus) {
        if (_state.value.isTakingPhoto) return
        _state.update { it.copy(isTakingPhoto = true, error = null) }
        viewModelScope.launch {
            try {
                val current = Wearables.checkPermissionStatus(Permission.CAMERA).getOrNull()
                val status = if (current == PermissionStatus.Granted) {
                    current
                } else {
                    // Generous, because the user has to read and answer in the Meta AI app.
                    withTimeoutOrNull(2.minutes) { requestPermission() }
                        ?: throw GlassesException("The Meta AI app didn't answer the camera request. Try again")
                }
                if (status != PermissionStatus.Granted) {
                    throw GlassesException("Camera access was not allowed in the Meta AI app")
                }
                val photo = camera.takePhoto()
                _state.update { it.copy(photo = photo) }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                fail(e.message ?: e.javaClass.simpleName)
            } finally {
                _state.update { it.copy(isTakingPhoto = false) }
            }
        }
    }

    fun useSimulatedGlasses() {
        viewModelScope.launch {
            try {
                SimulatedGlasses.connect(getApplication())
                log.add("Using simulated glasses")
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                fail("Simulated glasses: ${e.message}")
            }
        }
    }

    fun exportLog(): String = log.export(
        "OpenVision ${BuildConfig.VERSION_NAME} (${BuildConfig.BUILD_TYPE}), " +
            "Android ${Build.VERSION.RELEASE}, ${Build.MANUFACTURER} ${Build.MODEL}",
    )

    private fun fail(message: String) {
        log.add("Failed: $message")
        _state.update { it.copy(error = message) }
    }
}
