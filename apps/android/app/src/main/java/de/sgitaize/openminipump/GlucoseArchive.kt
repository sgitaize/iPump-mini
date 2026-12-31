// SPDX-License-Identifier: GPL-3.0-or-later
// Values of the last 90 days in a file of their own. The data store keeps 14 days and writes its
// file with every change; the archive only takes over from it now and then, for the report.
package de.sgitaize.openminipump

import de.sgitaize.minimedkit.GlucoseReading
import de.sgitaize.minimedkit.Treatment
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.time.Duration
import java.time.Instant
import java.util.concurrent.Callable
import java.util.concurrent.ExecutorService

class GlucoseArchive(private val file: File, private val executor: ExecutorService) {
    data class Content(val readings: List<GlucoseReading> = emptyList(), val treatments: List<Treatment> = emptyList()) {
        /**
         * Everything before the first live value stays, the rest is replaced by the live values.
         * So corrections in the store (merged or re-read history) reach the archive as well.
         */
        fun merged(live: List<GlucoseReading>, liveTreatments: List<Treatment>, now: Instant): Content {
            val cutoff = now.minus(RETENTION)
            fun <T> join(old: List<T>, new: List<T>, date: (T) -> Instant): List<T> {
                val first = new.firstOrNull()?.let(date) ?: Instant.MAX
                return old.filter { date(it) >= cutoff && date(it) < first } + new.filter { date(it) >= cutoff }
            }
            return Content(join(readings, live) { it.date }, join(treatments, liveTreatments) { it.date })
        }
    }

    private var lastSaved: Instant? = if (file.exists()) Instant.ofEpochMilli(file.lastModified()) else null

    /** Called with every change of the store; writes at most twice a day. */
    fun saveIfDue(readings: List<GlucoseReading>, treatments: List<Treatment>, now: Instant = Instant.now()) {
        if (readings.isEmpty() || lastSaved?.let { Duration.between(it, now).abs() < INTERVAL } == true) return
        lastSaved = now
        executor.execute {
            // An existing file that cannot be read is not overwritten with 14 days: that would throw
            // away what may still be readable later.
            val new = (read() ?: return@execute).merged(readings, treatments, now)
            runCatching {
                file.writeAtomically(
                    JSONObject().put("readings", JSONArray(new.readings.map(::readingJson)))
                        .put("treatments", JSONArray(new.treatments.map(::treatmentJson))),
                )
            }
        }
    }

    /** Waits for a running save; not on the main thread. */
    fun load(): Content = executor.submit(Callable { read() }).get() ?: Content()

    private fun read(): Content? {
        if (!file.exists()) return Content()
        return runCatching {
            val json = JSONObject(file.readText())
            Content(json.getJSONArray("readings").objects().map(::readingFrom), json.getJSONArray("treatments").objects().mapNotNull(::treatmentFrom))
        }.getOrNull()
    }

    companion object {
        /** A little more than the longest report. */
        private val RETENTION: Duration = Duration.ofDays(92)
        private val INTERVAL: Duration = Duration.ofHours(12)
    }
}
