// SPDX-FileCopyrightText: 2026 Pal Marci
// SPDX-License-Identifier: Apache-2.0
//
// Forgotten meal detector: features, net and conditions ported from OpenMinimed/PebbleOS
// minimed_meal.c. Changed for iPump-mini: Kotlin, and extra conditions (gaps, recent manual bolus,
// a clear rise) in `check`.
package de.sgitaize.minimedkit

import java.time.Instant
import java.time.ZoneId
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.ln1p
import kotlin.math.max
import kotlin.math.sqrt

/** How early the hint comes; [percent] is the threshold. */
enum class MealSensitivity(val percent: Int) { LOW(21), MEDIUM(15), HIGH(12), VERY_HIGH(10) }

data class MealHint(
    /** Time of the reading that triggered the hint. */
    val date: Instant,
    val mgdl: Int,
    /** Rise within the last 30 minutes, mg/dL. */
    val rise: Int,
    /** Output of the net in percent, for the log. */
    val percent: Double,
)

object MealDetector {
    /** Time between two hints. */
    const val PAUSE_SECONDS = 2 * 3600L
    private const val MANUAL_BOLUS_PAUSE = 3600L
    private const val MINIMUM_RISE = 10f
    private const val NEW = InsightWindow.CELLS - 1

    /**
     * Hint if the newest reading looks like a meal nobody entered. [readings] and [treatments]
     * sorted by date; the pump history must have been read completely right before.
     */
    fun check(
        readings: List<GlucoseReading>, treatments: List<Treatment>, sensitivity: MealSensitivity,
        lastHint: Instant?, now: Instant, zone: ZoneId = ZoneId.systemDefault(),
    ): MealHint? {
        val last = readings.lastOrNull() ?: return null
        if (abs(now.since(last.date)) >= 10 * 60) return null
        if (lastHint != null && now.since(lastHint) < PAUSE_SECONDS) return null
        // Someone who just gave insulin by hand has the meal in mind.
        if (treatments.any { it.kind == Treatment.Kind.BOLUS && it.date > now.minusSeconds(MANUAL_BOLUS_PAUSE) }) return null
        val w = InsightWindow.latest(readings, treatments, zone) ?: return null
        if (!w.isComplete || !gateOpen(w)) return null
        val rise = w.bg[47] - w.bg[41]
        val percent = 100 / (1 + exp(-score(w).toDouble()))
        // One high reading alone may be a sensor jump: the one before must have risen too.
        if (rise < MINIMUM_RISE || w.bg[46] - w.bg[41] < MINIMUM_RISE / 2 || percent < sensitivity.percent) return null
        return MealHint(last.date, last.mgdl, rise.toInt(), percent)
    }

    /** The rise is not explained by an entry, a treated low or a normal morning rise. */
    private fun gateOpen(w: InsightWindow): Boolean {
        if (w.bg[NEW] < 126) return false
        for (k in 0..NEW) if (w.carbs[k] > 15 || (w.carbs[k] > 0 && k >= NEW - 9)) return false
        return (NEW - 6..NEW).none { w.bg[it] < 70 }
    }

    internal fun score(w: InsightWindow): Float {
        val h1 = dense(MealModel.w1, MealModel.s1, MealModel.b1, features(w), relu = true)
        val h2 = dense(MealModel.w2, MealModel.s2, MealModel.b2, h1, relu = true)
        return dense(MealModel.w3, MealModel.s3, MealModel.b3, h2, relu = false)[0]
    }

    private fun dense(w: ByteArray, scale: Float, b: FloatArray, x: FloatArray, relu: Boolean) = FloatArray(b.size) { o ->
        var acc = 0f
        for (i in x.indices) acc += w[o * x.size + i] * x[i]
        val y = acc * scale + b[o]
        if (relu) max(0f, y) else y
    }

    private fun features(w: InsightWindow): FloatArray {
        val lag = 9
        val g = w.bg[NEW]
        fun rise(k: Int): Float = g - w.bg[NEW - k]
        fun ins(j: Int): Float = w.insulin[NEW - lag - j].coerceIn(0f, 20f)

        val f = mutableListOf((g - 120) / 60)
        for (k in listOf(1, 2, 3, 4, 6, 9, 12)) f += rise(k) / 30
        f += (2 * rise(2) - rise(4)) / 20
        f += (2 * rise(3) - rise(6)) / 30
        f += (2 * rise(6) - rise(12)) / 40

        // The last two hours against the newest reading: highest, lowest, age of the lowest.
        var hi = -1e9f
        var lo = 1e9f
        var lowest = 1
        for (k in 1..24) {
            val d = -rise(k)
            hi = max(hi, d)
            if (d < lo) { lo = d; lowest = k }
        }
        f += listOf(hi / 60, -lo / 60, lowest.toFloat() / 24)

        // Four hours: mean and standard deviation of the difference to the newest reading.
        var mean = 0f
        for (k in 1..NEW) mean += -rise(k)
        mean /= NEW
        var variance = 0f
        for (k in 1..NEW) variance += (-rise(k) - mean) * (-rise(k) - mean)
        f += listOf(mean / 60, sqrt(variance / NEW) / 60)

        // Insulin 45–60, 60–90, 90–120, 120–180 and more than 180 minutes ago.
        for ((a, b) in listOf(0 to 3, 3 to 9, 9 to 15, 15 to 27, 27 to 39)) {
            var sum = 0f
            for (j in a until b) sum += ins(j)
            f += ln1p(sum * 2) / 2
        }
        val first = (0 until 39).firstOrNull { ins(it) >= 0.5f } ?: 39
        val biggest = (0 until 39).maxOf { ins(it) }
        f += listOf((first + lag).toFloat() / 48, ln1p(biggest * 2) / 2, w.todSin, w.todCos)
        return f.toFloatArray()
    }
}
