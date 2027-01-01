package io.github.rayl15.openvision

import android.util.Log
import java.time.LocalTime
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/**
 * The last few hundred events, shown on screen and shareable by testers. Never add personal data:
 * no glasses names (they often contain the owner's name), no photos and no keys.
 */
class EventLog(
    private val capacity: Int = 300,
    private val now: () -> LocalTime = LocalTime::now,
    private val mirror: (String) -> Unit = { Log.i("OpenVision", it) },
) {
    private val _lines = MutableStateFlow<List<String>>(emptyList())
    val lines: StateFlow<List<String>> = _lines.asStateFlow()

    fun add(message: String) {
        mirror(message)
        val line = "${now().format(TIME)}  $message"
        _lines.update { (it + line).takeLast(capacity) }
    }

    fun export(header: String): String = (listOf(header, "") + lines.value).joinToString("\n")

    private companion object {
        val TIME: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm:ss.SSS")
    }
}
