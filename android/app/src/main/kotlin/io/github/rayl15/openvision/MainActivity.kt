package io.github.rayl15.openvision

import android.Manifest.permission.BLUETOOTH_CONNECT
import android.content.Intent
import android.content.pm.PackageManager.PERMISSION_GRANTED
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts.RequestPermission
import androidx.activity.viewModels
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.meta.wearable.dat.core.Wearables
import com.meta.wearable.dat.core.types.Permission
import com.meta.wearable.dat.core.types.PermissionStatus
import kotlinx.coroutines.CompletableDeferred

class MainActivity : ComponentActivity() {
    private val viewModel: MainViewModel by viewModels()

    private val bluetoothPermission =
        registerForActivityResult(RequestPermission()) { viewModel.onBluetoothPermission(it) }

    private var cameraAnswer: CompletableDeferred<PermissionStatus>? = null
    private val cameraPermission =
        registerForActivityResult(Wearables.RequestPermissionContract()) { result ->
            cameraAnswer?.complete(result.getOrDefault(PermissionStatus.Denied))
            cameraAnswer = null
        }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent {
            MainScreen(
                state = viewModel.state.collectAsStateWithLifecycle().value,
                log = viewModel.log.lines.collectAsStateWithLifecycle().value,
                onAllowBluetooth = { bluetoothPermission.launch(BLUETOOTH_CONNECT) },
                onConnect = { Wearables.startRegistration(this) },
                onTakePhoto = { viewModel.takePhoto(::requestCameraPermission) },
                onUseSimulated = viewModel::useSimulatedGlasses.takeIf { SimulatedGlasses.AVAILABLE },
                onShareLog = ::shareLog,
            )
        }
        if (savedInstanceState == null && !hasBluetoothPermission()) {
            bluetoothPermission.launch(BLUETOOTH_CONNECT)
        }
    }

    override fun onStart() {
        super.onStart()
        // Also covers the user changing the permission in Settings and coming back.
        viewModel.onBluetoothPermission(hasBluetoothPermission())
    }

    override fun onDestroy() {
        // The answer can't reach a destroyed activity, so don't leave the photo waiting for it.
        cameraAnswer?.complete(PermissionStatus.Denied)
        super.onDestroy()
    }

    /** Android 11 and older grant Bluetooth at install time. */
    private fun hasBluetoothPermission() =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            checkSelfPermission(BLUETOOTH_CONNECT) == PERMISSION_GRANTED

    private suspend fun requestCameraPermission(): PermissionStatus {
        val answer = CompletableDeferred<PermissionStatus>()
        cameraAnswer = answer
        cameraPermission.launch(Permission.CAMERA)
        return try {
            answer.await()
        } finally {
            // After a timeout, a late answer must not be taken for the next request's.
            if (cameraAnswer === answer) cameraAnswer = null
        }
    }

    private fun shareLog() {
        val send = Intent(Intent.ACTION_SEND)
            .setType("text/plain")
            .putExtra(Intent.EXTRA_TEXT, viewModel.exportLog())
        startActivity(Intent.createChooser(send, getString(R.string.share_log)))
    }
}
