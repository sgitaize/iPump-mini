// SPDX-License-Identifier: GPL-3.0-or-later
// Reservoir forecast (beta): learns a consumption profile from the stored reservoir history and
// simulates when it runs out. Pure logic without UI; uses only values the app already reads
// (no additional pump requests). The battery has its own model: `BatteryModel` in minimedkit.
package de.sgitaize.openminipump

import java.time.DayOfWeek
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.temporal.ChronoUnit
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

/** One stored measurement point: reservoir in units (null: none attached or unknown), pump battery in percent. */
data class SupplySample(val date: Instant, val reservoir: Double?, val battery: Double?)

/** Size limits and sampling interval of the persisted history. */
object SupplyHistory {
    private const val MIN_INTERVAL = 14 * 60L
    private const val RETENTION = 30 * 86400L
    private const val MAX_SAMPLES = 3000

    /** The history with the sample added, if the last one is old enough; trimmed by age and count. */
    fun record(sample: SupplySample, history: List<SupplySample>): List<SupplySample> {
        if (sample.reservoir == null && sample.battery == null) return history
        val last = history.lastOrNull()
        if (last != null && Duration.between(last.date, sample.date).seconds < MIN_INTERVAL) return history
        val cutoff = sample.date.minusSeconds(RETENTION)
        return (history + sample).filter { it.date >= cutoff }.takeLast(MAX_SAMPLES)
    }
}

data class SupplyEstimate(val date: Instant, val earliest: Instant, val latest: Instant) {
    /** Half width of the uncertainty range in seconds. */
    val margin: Double get() = Duration.between(earliest, latest).seconds / 2.0
}

data class SupplyPrediction(
    val current: Double,
    /** Time of the last sample the simulation starts from. */
    val basis: Instant,
    /** Supply at 0 (null: not within the horizon). */
    val empty: SupplyEstimate?,
    /** Supply below the alarm threshold (null: not within the horizon). */
    val alarm: SupplyEstimate?,
    /** 0…1 */
    val confidence: Double,
    val daysOfData: Double,
)

sealed class SupplyOutcome {
    /** No current value. */
    object NoData : SupplyOutcome()

    /** Not enough data yet: [days] covered of [needed]. */
    data class Learning(val days: Double, val needed: Double) : SupplyOutcome()
    data class Ready(val prediction: SupplyPrediction) : SupplyOutcome()
}

class SupplyForecaster(private val zone: ZoneId = ZoneId.systemDefault()) {
    /** Units per hour for each hour of the day; [cv]: relative day-to-day spread of the daily consumption. */
    class Profile(val weekday: List<Double>, val weekend: List<Double>, val separated: Boolean, val daysCovered: Double, val cv: Double) {
        fun rate(hour: Int, isWeekend: Boolean): Double = (if (isWeekend) weekend else weekday)[hour]
    }

    private class Bucket { var consumed = 0.0; var covered = 0.0; val perHour get() = consumed / covered * 3600 }
    private data class Key(val day: LocalDate, val hour: Int)

    private fun seconds(a: Instant, b: Instant): Double = Duration.between(a, b).toMillis() / 1000.0
    private fun isWeekend(d: LocalDate) = d.dayOfWeek == DayOfWeek.SATURDAY || d.dayOfWeek == DayOfWeek.SUNDAY
    private fun hourEnd(t: Instant): Instant = t.atZone(zone).truncatedTo(ChronoUnit.HOURS).plusHours(1).toInstant()

    fun profile(samples: List<SupplySample>, now: Instant): Profile? {
        val pts = samples.mapNotNull { s -> s.reservoir?.let { s.date to it } }.sortedBy { it.first }
        if (pts.size < 2) return null

        val all = mutableMapOf<Key, Bucket>()
        var covered = 0.0
        // `ref` is the lowest level since the last change: small upward jitter (noise, rounding)
        // is ignored instead of counted twice; a large rise is a change and starts a new segment.
        var ref = pts[0].second
        for ((a, b) in pts.zipWithNext()) {
            val dt = seconds(a.first, b.first)
            if (dt <= 0) continue
            if (dt > MAX_GAP || b.second > ref + CHANGE_TOLERANCE) { // gap or reservoir change: nothing to evaluate
                ref = b.second
                continue
            }
            val rate = max(0.0, ref - b.second) / dt
            ref = min(ref, b.second)
            covered += dt
            var t = a.first
            while (t < b.first) {
                val end = minOf(b.first, hourEnd(t))
                val piece = seconds(t, end)
                val local = t.atZone(zone)
                all.getOrPut(Key(local.toLocalDate(), local.hour)) { Bucket() }.run { consumed += rate * piece; this.covered += piece }
                t = end
            }
        }
        val buckets = all.filterValues { it.covered >= 600 }
        if (buckets.isEmpty()) return null

        // Winsorise per hour slot: spikes (glitches, one-off events) are capped. Floor of the cap:
        // coarse values would otherwise clip every step to 0.
        val capFloor = max(2 * median(buckets.values.map { it.perHour }), 2 * RESOLUTION)
        val capped = mutableMapOf<Key, Double>()
        for ((_, slot) in buckets.entries.groupBy { it.key.hour }) {
            val rates = slot.map { it.value.perHour }
            val cap = if (rates.size >= 4) {
                val med = median(rates)
                val mad = median(rates.map { abs(it - med) }) * 1.4826
                maxOf(med + 5 * mad, 2.5 * med, capFloor)
            } else {
                Double.POSITIVE_INFINITY
            }
            for ((k, b) in slot) capped[k] = min(b.perHour, cap)
        }

        fun decay(t: Instant) = 0.5.pow(max(0.0, seconds(t, now)) / 86400 / HALF_LIFE_DAYS)
        fun rates(filter: (Key) -> Boolean): List<Double?> {
            val num = DoubleArray(24)
            val den = DoubleArray(24)
            for ((k, r) in capped) {
                if (!filter(k)) continue
                val mid = k.day.atStartOfDay(zone).toInstant().plusSeconds(k.hour * 3600L + 1800)
                val w = decay(mid) * buckets.getValue(k).covered
                num[k.hour] += w * r
                den[k.hour] += w
            }
            return List(24) { if (den[it] > 0) num[it] / den[it] else null }
        }

        // Days with at least 6 h of data count as "days with data" for the weekday/weekend split.
        val perDay = buckets.entries.groupBy({ it.key.day }, { it.value.covered }).mapValues { it.value.sum() }
        val fullDays = perDay.filterValues { it >= 6 * 3600 }.keys
        val weekendDays = fullDays.count(::isWeekend)
        val separated = weekendDays >= 2 && fullDays.size - weekendDays >= 3

        val common = rates { true }
        val known = common.filterNotNull()
        if (known.isEmpty()) return null
        val mean = known.average()
        fun filled(r: List<Double?>) = List(24) { r[it] ?: common[it] ?: mean }
        val weekday = if (separated) filled(rates { !isWeekend(it.day) }) else filled(common)
        val weekend = if (separated) filled(rates { isWeekend(it.day) }) else filled(common)

        // Spread of the daily totals (days with >= 20 h of data; missing hours use the profile).
        class Total(val total: Double, val weekend: Boolean, val weight: Double)
        val totals = perDay.filterValues { it >= 20 * 3600 }.keys.map { day ->
            val fallback = if (isWeekend(day)) weekend else weekday
            Total((0 until 24).sumOf { capped[Key(day, it)] ?: fallback[it] }, separated && isWeekend(day), decay(day.atStartOfDay(zone).toInstant()))
        }
        var cv = 0.3
        if (totals.size >= 2) {
            var sq = 0.0
            var sw = 0.0
            var sum = 0.0
            for (group in totals.groupBy { it.weekend }.values) {
                val gw = group.sumOf { it.weight }
                if (gw <= 0 || group.size < 2) continue
                val m = group.sumOf { it.total * it.weight } / gw
                sq += group.sumOf { it.weight * (it.total - m) * (it.total - m) }
                sw += gw
                sum += m * gw
            }
            if (sw > 0 && sum > 0) cv = max(0.03, sqrt(sq / sw) / (sum / sw))
        }
        return Profile(weekday, weekend, separated, covered / 86400, cv)
    }

    private fun median(values: List<Double>): Double {
        val s = values.sorted()
        return if (s.size % 2 == 1) s[s.size / 2] else (s[s.size / 2 - 1] + s[s.size / 2]) / 2
    }

    fun forecast(samples: List<SupplySample>, now: Instant): SupplyOutcome {
        val last = samples.lastOrNull { it.reservoir != null && it.date <= now.plusSeconds(300) } ?: return SupplyOutcome.NoData
        val level = last.reservoir!!
        if (seconds(last.date, now) > MAX_STALENESS) return SupplyOutcome.NoData
        val p = profile(samples, now) ?: return SupplyOutcome.Learning(0.0, MIN_DAYS)
        if (p.daysCovered < MIN_DAYS) return SupplyOutcome.Learning(p.daysCovered, MIN_DAYS)
        if ((p.weekday + p.weekend).average() <= 1e-9) {
            return SupplyOutcome.Ready(SupplyPrediction(level, last.date, null, null, 0.0, p.daysCovered))
        }
        fun estimate(threshold: Double): SupplyEstimate? {
            if (level <= threshold) return SupplyEstimate(last.date, last.date, last.date)
            fun at(scale: Double) = simulate(p, last.date, level - threshold, scale)
            val mid = at(1.0) ?: return null
            val days = max(1.0, seconds(last.date, mid) / 86400)
            val f = min(0.9, sqrt(p.cv * p.cv / days + p.cv * p.cv / max(1.0, p.daysCovered)))
            return SupplyEstimate(mid, at(1 + f) ?: mid, at(1 - f) ?: mid.plusSeconds(HORIZON_DAYS * 86400))
        }
        val confidence = min(1.0, p.daysCovered / 7) * max(0.0, 1 - min(1.0, 2 * p.cv))
        return SupplyOutcome.Ready(SupplyPrediction(level, last.date, estimate(0.0), estimate(ALARM_THRESHOLD), confidence, p.daysCovered))
    }

    /** Hour by hour until [amount] is used up; null beyond the horizon. */
    private fun simulate(p: Profile, start: Instant, amount: Double, scale: Double): Instant? {
        var t = start
        var left = amount
        val limit = start.plusSeconds(HORIZON_DAYS * 86400)
        while (t < limit) {
            val end = hourEnd(t)
            val length = seconds(t, end)
            val local = t.atZone(zone)
            val r = p.rate(local.hour, isWeekend(local.toLocalDate())) * scale * length / 3600
            if (r >= left && r > 0) return t.plusMillis((left / r * length * 1000).toLong())
            left -= r
            t = end
        }
        return null
    }

    companion object {
        /** Level at which a warning is useful, in units. */
        const val ALARM_THRESHOLD = 20.0

        /** A rise above this is a reservoir change; smaller rises are noise. */
        private const val CHANGE_TOLERANCE = 0.5

        /** Smallest step the value can show. */
        private const val RESOLUTION = 0.1

        /** Days until a day's weight is halved. */
        private const val HALF_LIFE_DAYS = 2.0
        private const val MIN_DAYS = 2.0
        private const val HORIZON_DAYS = 30L

        /** Gaps in the history longer than this are not evaluated. */
        private const val MAX_GAP = 3 * 3600

        /** The last sample must not be older than this. */
        private const val MAX_STALENESS = 12 * 3600
    }
}
