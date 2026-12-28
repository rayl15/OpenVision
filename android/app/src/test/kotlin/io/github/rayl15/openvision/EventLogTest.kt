package io.github.rayl15.openvision

import java.time.LocalTime
import org.junit.Assert.assertEquals
import org.junit.Test

class EventLogTest {
    private fun log(capacity: Int = 300) =
        EventLog(capacity, now = { LocalTime.of(9, 5, 7, 42_000_000) }, mirror = {})

    @Test
    fun `lines carry the time`() {
        val log = log()
        log.add("Camera on")
        assertEquals(listOf("09:05:07.042  Camera on"), log.lines.value)
    }

    @Test
    fun `old lines are dropped once it is full`() {
        val log = log(capacity = 2)
        listOf("one", "two", "three").forEach(log::add)
        assertEquals(listOf("two", "three"), log.lines.value.map { it.substringAfter("  ") })
    }

    @Test
    fun `export starts with the header`() {
        val log = log()
        log.add("Camera on")
        assertEquals("Pixel\n\n09:05:07.042  Camera on", log.export("Pixel"))
    }
}
