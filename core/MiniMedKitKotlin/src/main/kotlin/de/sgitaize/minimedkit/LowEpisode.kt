// SPDX-License-Identifier: GPL-3.0-or-later
// Counts lows as events: ten values below the limit in a row are one low, not ten.
package de.sgitaize.minimedkit

import java.time.Instant
import kotlin.math.min

/** [end]: first value back at or above the limit, or the last low value if the data ends there. */
data class LowEpisode(val start: Instant, val end: Instant, val lowest: Int) {
    val minutes: Int get() = rounded(end.since(start) / 60)

    companion object {
        /** Clock jitter: three values five minutes apart span a few seconds less than 15 minutes. */
        private const val DURATION = 14.5 * 60
        private const val MAX_GAP = 30 * 60

        /**
         * A low starts with at least 15 minutes below [low] and ends with at least 15 minutes back at
         * or above it (international consensus on CGM metrics). After a gap in the data of more than
         * 30 minutes nothing is known, so a low never spans one. [readings] sorted by date.
         */
        fun find(readings: List<GlucoseReading>, low: Int): List<LowEpisode> {
            val out = mutableListOf<LowEpisode>()
            var start: Instant? = null
            var last = Instant.EPOCH
            var back: Instant? = null
            var lowest = Int.MAX_VALUE
            fun close(at: Instant) {
                start?.let { if (at.since(it) >= DURATION) out += LowEpisode(it, at, lowest) }
                start = null
                back = null
                lowest = Int.MAX_VALUE
            }
            for (r in readings) {
                if (start != null && r.date.since(last) > MAX_GAP) close(back ?: last)
                if (r.mgdl < low) {
                    if (start == null) start = r.date
                    back = null
                    lowest = min(lowest, r.mgdl)
                } else if (start != null) {
                    val since = back ?: r.date
                    back = since
                    if (r.date.since(since) >= DURATION) close(since)
                }
                last = r.date
            }
            if (start != null) close(back ?: last)
            return out
        }
    }
}
