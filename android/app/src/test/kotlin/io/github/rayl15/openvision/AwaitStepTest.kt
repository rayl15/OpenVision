package io.github.rayl15.openvision

import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.flow.flow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class AwaitStepTest {
    @Test
    fun `returns the first accepted state`() = runTest {
        val states = MutableStateFlow("idle")
        launch { delay(1.seconds); states.value = "started" }
        assertEquals("started", awaitStep("Starting", 5.seconds, states, emptyFlow()) { it == "started" })
    }

    @Test
    fun `fails as soon as an error arrives`() {
        val error = assertThrows(GlassesException::class.java) {
            runTest {
                val errors = flow { delay(1.seconds); emit("battery low") }
                try {
                    awaitStep("Starting", 60.seconds, MutableStateFlow("idle"), errors) { it == "started" }
                } finally {
                    assertEquals(1_000, currentTime)
                }
            }
        }
        assertEquals("Starting: battery low", error.message)
    }

    @Test
    fun `fails when nothing happens`() {
        val error = assertThrows(GlassesException::class.java) {
            runTest { awaitStep("Starting", 5.seconds, MutableStateFlow("idle"), emptyFlow()) { it == "started" } }
        }
        assertEquals("Starting: no answer after 5 seconds", error.message)
    }
}
