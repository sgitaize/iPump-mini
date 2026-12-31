// SPDX-License-Identifier: GPL-3.0-or-later
// Statistics over the last days: time in range, mean, GMI, insulin and carbs per day and the
// typical day (median with the usual spread). Same code as the Swift package.
package de.sgitaize.minimedkit

import java.time.Instant
import java.time.ZoneId
import kotlin.math.min

data class GlucoseStatistics(
    val count: Int,
    /** Share of the readings that should be there, 0…100. */
    val coverage: Int,
    /** Percent; the three always add up to 100. */
    val below: Int,
    val inRange: Int,
    val above: Int,
    val mean: Double,
    /** Average per day; null as long as less than a day of pump history is stored. */
    val insulin: Insulin?,
    val carbs: Double?,
    /** Days behind [insulin] and [carbs]. */
    val treatmentDays: Double,
    val typicalDay: List<Slot>,
) {
    /** Glucose management indicator in percent (Bergenstal 2018). */
    val gmi: Double get() = 3.31 + 0.02392 * mean

    /** Values of the same time of day; [minute]: middle of the slot since midnight, [lower]…[upper]: half of all values. */
    data class Slot(val minute: Int, val median: Double, val lower: Double, val upper: Double)

    /** [basal]: profile basal while SmartGuard was off. */
    data class Insulin(val bolus: Double, val autoCorrection: Double, val autoBasal: Double, val basal: Double) {
        val total: Double get() = bolus + autoCorrection + autoBasal + basal
    }

    companion object {
        private const val SLOT_MINUTES = 30

        /** [readings] and [treatments] sorted by date. Null without readings in the period. */
        fun of(
            readings: List<GlucoseReading>, treatments: List<Treatment>, days: Int, low: Int, high: Int,
            now: Instant, zone: ZoneId = ZoneId.systemDefault(),
        ): GlucoseStatistics? {
            val from = now.minusSeconds(days * 86400L)
            val values = readings.filter { it.date in from..now }
            if (values.isEmpty()) return null
            fun percent(n: Int) = rounded(n.toDouble() / values.size * 100)
            val below = percent(values.count { it.mgdl < low })
            val above = min(percent(values.count { it.mgdl > high }), 100 - below)

            // A new user has less history than the chosen period: divide by what is really there.
            val start = maxOf(from, treatments.firstOrNull()?.date ?: now)
            val span = now.since(start) / 86400
            var insulin: Insulin? = null
            var carbs: Double? = null
            if (span >= 0.95) {
                val sums = treatments.filter { it.date in start..now }.groupBy { it.kind }
                    .mapValues { (_, t) -> t.sumOf { it.value ?: 0.0 } / span }
                insulin = Insulin(
                    sums[Treatment.Kind.BOLUS] ?: 0.0, sums[Treatment.Kind.AUTO_CORRECTION] ?: 0.0,
                    sums[Treatment.Kind.AUTO_BASAL] ?: 0.0, BasalTimeline(treatments).units(start, now) / span,
                )
                carbs = sums[Treatment.Kind.CARBS] ?: 0.0
            }

            val slots = values.groupBy { val t = it.date.atZone(zone); (t.hour * 60 + t.minute) / SLOT_MINUTES }.toSortedMap()
            val typical = slots.mapNotNull { (slot, readingsOfSlot) ->
                val v = readingsOfSlot.map { it.mgdl }.sorted()
                if (v.size < 3) return@mapNotNull null
                fun quantile(q: Double): Double {
                    val pos = q * (v.size - 1)
                    val i = pos.toInt()
                    return if (i + 1 < v.size) v[i] + (pos - i) * (v[i + 1] - v[i]) else v[i].toDouble()
                }
                Slot(slot * SLOT_MINUTES + SLOT_MINUTES / 2, quantile(0.5), quantile(0.25), quantile(0.75))
            }
            return GlucoseStatistics(
                values.size, min(100, rounded(values.size.toDouble() / (days * 288) * 100)),
                below, 100 - below - above, above, values.sumOf { it.mgdl }.toDouble() / values.size,
                insulin, carbs, span, typical,
            )
        }
    }
}
