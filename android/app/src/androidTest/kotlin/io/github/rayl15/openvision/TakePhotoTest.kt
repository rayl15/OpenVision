package io.github.rayl15.openvision

import android.graphics.Color
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.ExperimentalTestApi
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.hasTestTag
import androidx.compose.ui.test.isEnabled
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import androidx.test.rule.GrantPermissionRule
import androidx.lifecycle.ViewModelProvider
import com.meta.wearable.dat.core.types.Permission
import com.meta.wearable.dat.core.types.PermissionStatus
import com.meta.wearable.dat.mockdevice.MockDeviceKit
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeFalse
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith

/** Runs the real app against Meta's simulated glasses. Works on an emulator. */
@OptIn(ExperimentalTestApi::class)
@RunWith(AndroidJUnit4::class)
class TakePhotoTest {
    @get:Rule(order = 0)
    val permission: GrantPermissionRule =
        GrantPermissionRule.grant(android.Manifest.permission.BLUETOOTH_CONNECT)

    @get:Rule(order = 1)
    val compose = createAndroidComposeRule<MainActivity>()

    private val kit
        get() = MockDeviceKit.getInstance(
            InstrumentationRegistry.getInstrumentation().targetContext.applicationContext,
        )

    @After
    fun disconnect() = kit.disable()

    @Test
    fun takesTwoPhotosInARow() {
        connectSimulatedGlasses()

        takePhoto()
        assertShowsTestPhoto()

        // The second photo only works if the first one released the glasses.
        takePhoto()
        assertShowsTestPhoto()
        assertEquals(2, logLines("Photo received"))
        assertEquals(2, logLines("Camera off"))
    }

    @Test
    fun explainsWhenCameraAccessIsDenied() {
        connectSimulatedGlasses()
        kit.permissions.set(Permission.CAMERA, PermissionStatus.Denied)
        kit.permissions.setRequestResult(Permission.CAMERA, PermissionStatus.Denied)

        compose.onNodeWithTag("take_photo").performClick()

        compose.waitUntilExactlyOneExists(hasTestTag("error"), 10_000)
        compose.waitUntilExactlyOneExists(hasTestTag("take_photo") and isEnabled(), 10_000)
        assertEquals(0, logLines("Photo received"))
    }

    /** The real connection path, without the simulation. Skipped on phones that have Meta AI. */
    @Test
    fun connectingWithoutMetaAiShowsAnError() {
        assumeFalse("Meta AI is installed", isInstalled("com.facebook.stella"))
        compose.waitUntilExactlyOneExists(hasTestTag("connect") and isEnabled(), 10_000)
        compose.onNodeWithTag("connect").performClick()
        compose.waitUntilExactlyOneExists(hasTestTag("error"), 10_000)
        assertEquals(1, logLines("Failed: Connecting"))
    }

    private fun isInstalled(packageName: String) = runCatching {
        compose.activity.packageManager.getPackageInfo(packageName, 0)
    }.isSuccess

    private fun connectSimulatedGlasses() {
        compose.waitUntilExactlyOneExists(hasTestTag("use_simulated"), 10_000)
        compose.onNodeWithTag("use_simulated").performClick()
        compose.waitUntilExactlyOneExists(hasTestTag("take_photo") and isEnabled(), 10_000)
    }

    private fun takePhoto() {
        val before = logLines("Photo received")
        compose.onNodeWithTag("take_photo").performScrollTo().performClick()
        compose.waitUntil("photo ${before + 1} received", 60_000) {
            logLines("Photo received") > before || logLines("Failed") > 0
        }
        compose.waitUntilExactlyOneExists(hasTestTag("take_photo") and isEnabled(), 10_000)
        assertEquals("log:\n${log().joinToString("\n")}", before + 1, logLines("Photo received"))
    }

    /** The test photo has a red, green, blue and yellow quarter, clockwise from the top left. */
    private fun assertShowsTestPhoto() {
        val image = compose.onNodeWithTag("photo").performScrollTo().captureToImage().asAndroidBitmap()
        val x = image.width / 2
        val y = image.height / 2
        val topLeft = image.getPixel(x - 40, y - 40)
        val topRight = image.getPixel(x + 40, y - 40)
        val bottomLeft = image.getPixel(x - 40, y + 40)
        assertTrue("top left is red", Color.red(topLeft) > 150 && Color.green(topLeft) < 100)
        assertTrue("top right is green", Color.green(topRight) > 120 && Color.red(topRight) < 100)
        assertTrue("bottom left is blue", Color.blue(bottomLeft) > 150 && Color.red(bottomLeft) < 100)
    }

    private fun log(): List<String> {
        var lines = emptyList<String>()
        compose.activityRule.scenario.onActivity {
            lines = ViewModelProvider(it)[MainViewModel::class.java].log.lines.value
        }
        return lines
    }

    private fun logLines(text: String) = log().count { text in it }
}
