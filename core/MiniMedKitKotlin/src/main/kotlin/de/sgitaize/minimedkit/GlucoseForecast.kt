// SPDX-FileCopyrightText: 2026 Morten Fyhn Amundsen
// SPDX-FileCopyrightText: 2026 Pal Marci
// SPDX-License-Identifier: Apache-2.0
//
// 30-minute glucose forecast, ported from OpenMinimed/PebbleOS minimed_predict.c. Changed for
// iPump-mini: Kotlin, and the score is calculated from the stored readings.
//
// Research only: not a medical device, no basis for therapy decisions. Never feed it into alarms.
package de.sgitaize.minimedkit

import java.time.Instant
import java.time.ZoneId
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.sqrt

object GlucoseForecast {
    const val HORIZON_SECONDS = 30 * 60L

    data class Value(val date: Instant, val mgdl: Int)

    /**
     * Forecast for 30 minutes after the newest reading, in mg/dL. Null with too many gaps or if
     * that reading is older than 10 minutes.
     */
    fun latest(readings: List<GlucoseReading>, treatments: List<Treatment>, now: Instant, zone: ZoneId = ZoneId.systemDefault()): Value? {
        val w = InsightWindow.latest(readings, treatments, zone) ?: return null
        if (!w.isComplete || abs(now.since(w.newest)) >= 10 * 60) return null
        return Value(w.newest.plusSeconds(HORIZON_SECONDS), rounded(clamped(predict(w)).toDouble()))
    }

    private fun clamped(v: Float): Float = v.coerceIn(40f, 400f)

    /** One 5-minute step of the decaying insulin and carb sums. */
    internal fun step(ema: FloatArray, insulin: Float, carbs: Float) {
        val d = PredictModel.emaDecay
        ema[0] = ema[0] * d[0] + insulin
        ema[1] = ema[1] * d[1] + insulin
        ema[2] = ema[2] * d[2] + carbs
        ema[3] = ema[3] * d[3] + carbs
    }

    internal fun predict(w: InsightWindow): Float {
        val ema = w.ema.copyOf()
        for (k in 0 until InsightWindow.CELLS - 1) step(ema, w.insulin[k], w.carbs[k])
        return net(w.bg.copyOfRange(w.bg.size - 13, w.bg.size), w.todSin, w.todCos, ema)
    }

    /** [b]: 13 readings, oldest first. [ema]: sums including the last finished cell. */
    private fun net(b: FloatArray, todSin: Float, todCos: Float, ema: FloatArray): Float {
        val now = b[12]
        val d5 = now - b[11]
        val d10 = now - b[10]
        val d30 = now - b[6]
        var mean = 0f
        for (i in 1..12) mean += b[i]
        mean /= 12
        var variance = 0f
        for (i in 1..12) variance += (b[i] - mean) * (b[i] - mean)
        variance /= 12
        val t = floatArrayOf(
            d5, d10, now - b[9], d30, now - b[0],
            d5 - (b[11] - b[10]), now - 120, max(0f, 70 - now), max(0f, now - 180), abs(d5),
            d5 * d10 / 10, (now - 120) * d5 / 100, (now - 120) * d30 / 100, sqrt(variance),
            todSin, todCos, ema[0], ema[1], ema[2], ema[3],
        )
        val m = PredictModel
        var out = m.b2
        for (j in m.b1.indices) {
            var acc = 0f
            for (i in t.indices) acc += m.w1[j * t.size + i] * ((t[i] - m.mu[i]) * m.isd[i])
            acc = acc * m.sW1 + m.b1[j] * m.sB1
            if (acc > 0) out += acc * m.w2[j] * m.sW2
        }
        return out * m.ys + m.ym + now
    }

    /** Typical error (RMSE) of past forecasts against "the value stays as it is". */
    data class Score(val count: Int, val error: Double, val unchangedError: Double)

    /**
     * Repeats the forecast for the stored readings (at most one per 15 minutes) and compares it
     * with what the sensor showed 30 minutes later. Slow for two weeks: not on the main thread.
     */
    fun score(
        readings: List<GlucoseReading>, treatments: List<Treatment>, minimum: Int = 50, zone: ZoneId = ZoneId.systemDefault(),
    ): Score? {
        val basal = BasalTimeline(treatments)
        var sum = 0.0
        var flat = 0.0
        var count = 0
        var next = Instant.EPOCH
        for (end in readings.indices) {
            val r = readings[end]
            if (r.date < next) continue
            val due = r.date.plusSeconds(HORIZON_SECONDS)
            val i = readings.partitionIndex { it.date >= due.minusSeconds(150) }
            if (i >= readings.size || readings[i].date > due.plusSeconds(150)) continue
            val w = InsightWindow.of(readings, end, treatments, basal, zone)
            if (!w.isComplete) continue
            next = r.date.plusSeconds(15 * 60 - 30)
            val actual = readings[i].mgdl.toDouble()
            val e = clamped(predict(w)) - actual
            val f = r.mgdl - actual
            sum += e * e
            flat += f * f
            count += 1
        }
        if (count < max(1, minimum)) return null
        return Score(count, sqrt(sum / count), sqrt(flat / count))
    }
}
