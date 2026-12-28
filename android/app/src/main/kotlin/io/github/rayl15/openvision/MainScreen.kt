package io.github.rayl15.openvision

import androidx.compose.foundation.Image
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import com.meta.wearable.dat.core.types.RegistrationState

@Composable
fun MainScreen(
    state: MainUiState,
    log: List<String>,
    onAllowBluetooth: () -> Unit,
    onConnect: () -> Unit,
    onTakePhoto: () -> Unit,
    onUseSimulated: (() -> Unit)?,
    onShareLog: () -> Unit,
) {
    val connected = state.registration == RegistrationState.REGISTERED
    MaterialTheme(if (isSystemInDarkTheme()) darkColorScheme() else lightColorScheme()) {
        Surface(Modifier.fillMaxSize()) {
            Column(
                Modifier
                    .safeDrawingPadding()
                    .verticalScroll(rememberScrollState())
                    .padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(stringResource(R.string.app_name), style = MaterialTheme.typography.headlineMedium)
                Text(stringResource(R.string.intro))
                Text(
                    stringResource(statusText(state)),
                    Modifier.testTag("status"),
                    style = MaterialTheme.typography.titleMedium,
                )

                if (!state.bluetoothAllowed) {
                    Button(onAllowBluetooth, Modifier.fillMaxWidth()) {
                        Text(stringResource(R.string.allow_bluetooth))
                    }
                } else if (connected) {
                    Button(
                        onTakePhoto,
                        Modifier.fillMaxWidth().testTag("take_photo"),
                        enabled = !state.isTakingPhoto,
                    ) {
                        Text(stringResource(if (state.isTakingPhoto) R.string.taking_photo else R.string.take_photo))
                    }
                } else {
                    Button(
                        onConnect,
                        Modifier.fillMaxWidth().testTag("connect"),
                        // Stays enabled when Meta AI looks unavailable: trying gives a clearer error.
                        enabled = state.registration != RegistrationState.REGISTERING,
                    ) {
                        Text(stringResource(R.string.connect))
                    }
                    if (onUseSimulated != null) {
                        OutlinedButton(onUseSimulated, Modifier.fillMaxWidth().testTag("use_simulated")) {
                            Text(stringResource(R.string.use_simulated))
                        }
                    }
                }

                state.error?.let {
                    Text(it, Modifier.testTag("error"), color = MaterialTheme.colorScheme.error)
                }
                state.photo?.let {
                    Image(
                        it.asImageBitmap(),
                        stringResource(R.string.photo_description),
                        Modifier.fillMaxWidth().heightIn(max = 420.dp).testTag("photo"),
                    )
                }

                Text(stringResource(R.string.log_title), style = MaterialTheme.typography.titleMedium)
                TextButton(onShareLog) { Text(stringResource(R.string.share_log)) }
                Text(
                    log.takeLast(40).joinToString("\n"),
                    fontFamily = FontFamily.Monospace,
                    style = MaterialTheme.typography.bodySmall,
                )
            }
        }
    }
}

private fun statusText(state: MainUiState): Int = when {
    !state.bluetoothAllowed -> R.string.status_no_bluetooth
    else -> when (state.registration) {
        RegistrationState.REGISTERED -> R.string.status_connected
        RegistrationState.REGISTERING, RegistrationState.UNREGISTERING -> R.string.status_connecting
        RegistrationState.AVAILABLE -> R.string.status_not_connected
        RegistrationState.UNAVAILABLE -> R.string.status_unavailable
    }
}
