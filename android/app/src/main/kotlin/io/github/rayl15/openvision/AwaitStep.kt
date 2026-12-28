package io.github.rayl15.openvision

import kotlin.time.Duration
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.filter
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.merge
import kotlinx.coroutines.withTimeoutOrNull

/** A failure with a message that can be shown to the user as it is. */
class GlassesException(message: String) : Exception(message)

/**
 * Waits until [states] emits a value that [done] accepts. Fails as soon as [errors] emits, and
 * after [timeout] if nothing happens, because the glasses can also just go quiet.
 */
suspend fun <T : Any> awaitStep(
    name: String,
    timeout: Duration,
    states: Flow<T>,
    errors: Flow<String>,
    done: (T) -> Boolean,
): T =
    withTimeoutOrNull(timeout) {
        merge(
            states.filter(done).map { Result.success(it) },
            errors.map { Result.failure(GlassesException("$name: $it")) },
        ).first().getOrThrow()
    } ?: throw GlassesException("$name: no answer after ${timeout.inWholeSeconds} seconds")
