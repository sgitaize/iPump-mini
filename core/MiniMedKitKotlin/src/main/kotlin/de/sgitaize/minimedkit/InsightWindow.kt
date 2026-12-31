// SPDX-License-Identifier: GPL-3.0-or-later
// Input of the meal and forecast nets: the last four hours in 5-minute cells. Window layout after
// OpenMinimed/PebbleOS minimed_predict.c, but built from the stored readings and treatments.
// Same code as the Swift package (InsightWindow.swift).
package de.sgitaize.minimedkit

import java.time.Instant
import java.time.ZoneId
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** Seconds from [other] to this time. */
internal fun Instant.since(other: Instant): Double = (toEpochMilli() - other.toEpochMilli()) / 1000.0
internal fun Instant.plusSec(seconds: Double): Instant = plusMillis((seconds * 1000).toLong())

/** Rounds halves away from zero, like Swift. */
internal fun rounded(v: Double): Int = (floor(abs(v) + 0.5) * if (v < 0) -1 else 1).toInt()

/** First index for which [after] is true; the list must be ordered by it. */
internal inline fun <T> List<T>.partitionIndex(after: (T) -> Boolean): Int {
    var lo = 0
    var hi = size
    while (lo < hi) {
        val mid = (lo + hi) / 2
        if (after(this[mid])) hi = mid else lo = mid + 1
    }
    return lo
}

/**
 * Basal insulin delivered by the pump's own profile. While SmartGuard runs, the basal insulin
 * comes as micro boluses (AUTO_BASAL) and this is 0. Unknown before the first rate change.
 * `treatments` sorted by date.
 */
internal class BasalTimeline(treatments: List<Treatment>) {
    private class Step(val date: Instant, val rate: Double)

    private val steps = mutableListOf<Step>()
    private val automatic = treatments.filter { it.kind == Treatment.Kind.AUTO_BASAL }.map { it.date }

    init {
        var rate = 0.0
        var suspended = false
        for (t in treatments) {
            when (t.kind) {
                Treatment.Kind.BASAL_CHANGE -> rate = max(0.0, t.value ?: 0.0)
                Treatment.Kind.SUSPEND -> suspended = true
                Treatment.Kind.RESUME -> suspended = false
                else -> continue
            }
            steps.add(Step(t.date, if (suspended) 0.0 else rate))
        }
    }

    /** Units per hour at [date]. */
    fun rate(date: Instant): Double {
        val i = steps.partitionIndex { it.date > date }
        if (i == 0 || steps[i - 1].rate <= 0) return 0.0
        val a = automatic.partitionIndex { it > date }
        if (a > 0 && date.since(automatic[a - 1]) < 30 * 60) return 0.0
        return steps[i - 1].rate
    }

    /** Units between two times, in 5-minute steps. */
    fun units(from: Instant, to: Instant): Double {
        if (steps.none { it.rate > 0 }) return 0.0
        var sum = 0.0
        var t = from
        while (t < to) {
            sum += rate(t) * min(300.0, to.since(t)) / 3600
            t = t.plusSeconds(300)
        }
        return sum
    }
}

class InsightWindow internal constructor(
    /** Oldest first; the last cell is the newest reading. */
    internal val bg: FloatArray,
    internal val insulin: FloatArray,
    internal val carbs: FloatArray,
    internal val todSin: Float,
    internal val todCos: Float,
    /** Decaying insulin (2) and carb (2) sums at the start of the window. */
    internal val ema: FloatArray,
    /** Time of the newest reading. */
    val newest: Instant = Instant.EPOCH,
    /** Cells with a real reading: whole window and last hour. */
    val filled: Int = CELLS,
    val filledLastHour: Int = 12,
) {
    /** Few enough gaps for the nets. */
    val isComplete: Boolean get() = filled >= 40 && filledLastHour >= 10

    companion object {
        const val CELLS = 48
        internal const val CELL_SECONDS = 300.0

        /** Insulin and carbs before the window still count: the slowest sum fades with 180 min. */
        private const val WARM_UP = 288

        /** Window that ends at `readings[end]`. Both lists sorted by date, oldest first. */
        internal fun of(
            readings: List<GlucoseReading>, end: Int, treatments: List<Treatment>, basal: BasalTimeline, zone: ZoneId,
        ): InsightWindow {
            val n = CELLS
            val last = readings[end].date
            fun cell(date: Instant) = n - 1 + rounded(date.since(last) / CELL_SECONDS)

            val seen = arrayOfNulls<Float>(n)
            var i = end
            while (i >= 0) {
                val k = cell(readings[i].date)
                if (k < 0) break
                if (seen[k] == null) seen[k] = readings[i].mgdl.toFloat() // newest value of a cell
                i -= 1
            }
            var fill = seen.firstOrNull { it != null } ?: 0f
            val bg = FloatArray(n) { k -> fill = seen[k] ?: fill; fill }

            val total = WARM_UP + n
            val ins = FloatArray(total)
            val carb = FloatArray(total)
            val start = last.plusSec(-(total - 0.5) * CELL_SECONDS)
            for (index in treatments.partitionIndex { it.date >= start } until treatments.size) {
                val t = treatments[index]
                val k = cell(t.date) + WARM_UP
                if (k >= total) break
                val v = t.value ?: continue
                if (k < 0 || v <= 0) continue
                if (t.kind.isInsulin) ins[k] += v.toFloat() else if (t.kind == Treatment.Kind.CARBS) carb[k] += v.toFloat()
            }
            for (k in 0 until total) {
                ins[k] += (basal.rate(last.plusSec((k - total + 1) * CELL_SECONDS)) * CELL_SECONDS / 3600).toFloat()
            }
            val sums = FloatArray(4)
            for (k in 0 until WARM_UP) GlucoseForecast.step(sums, ins[k], carb[k])

            val time = last.atZone(zone)
            val angle = 2 * PI * (time.hour * 60 + time.minute) / 1440
            return InsightWindow(
                bg, ins.copyOfRange(WARM_UP, total), carb.copyOfRange(WARM_UP, total),
                sin(angle).toFloat(), cos(angle).toFloat(), sums, last,
                seen.count { it != null }, seen.takeLast(12).count { it != null },
            )
        }

        /** Window of the newest reading; null without readings. */
        fun latest(readings: List<GlucoseReading>, treatments: List<Treatment>, zone: ZoneId = ZoneId.systemDefault()): InsightWindow? =
            if (readings.isEmpty()) null else of(readings, readings.size - 1, treatments, BasalTimeline(treatments), zone)
    }
}
