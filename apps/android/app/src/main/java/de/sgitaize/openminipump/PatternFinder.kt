// SPDX-License-Identifier: GPL-3.0-or-later
// Patterns: simple, traceable statistics over the last 14 days (no AI, no therapy advice).
// Describes only what happened ("on 4 of 7 days above 180"), never what to do about it.
package de.sgitaize.openminipump

import de.sgitaize.minimedkit.GlucoseReading
import de.sgitaize.minimedkit.Treatment
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import kotlin.math.abs
import kotlin.math.roundToInt

data class PatternHint(
    val kind: Kind,
    val window: Window,
    /** Days on which the condition applied / days that had enough data. */
    val days: Int,
    val ofDays: Int,
    /** Limit (mg/dL) for LOW / HIGH. */
    val limit: Int,
    /** Time in range in percent, this and the previous week, for RANGE_CHANGE. */
    val rangeNow: Int = 0,
    val rangeBefore: Int = 0,
) {
    enum class Kind { RANGE_CHANGE, HIGH, LOW }

    /**
     * Time window of the day (fixed) or after a meal, in hours of the day; for meal windows the
     * typical time of the meal.
     */
    enum class Window(val from: Int, val to: Int, val isMeal: Boolean = false) {
        NIGHT(0, 6), MORNING(6, 10), NOON(11, 14), AFTERNOON(14, 18), EVENING(18, 22),
        AFTER_BREAKFAST(7, 11, true), AFTER_LUNCH(12, 16, true), AFTER_DINNER(18, 23, true);

        fun overlaps(o: Window) = this == o || (from < o.to && o.from < to)
    }

    /** Neutral description, no advice. */
    fun message(mmol: Boolean): String {
        val label = when (window) {
            Window.NIGHT -> L10n.tr("Nachts")
            Window.MORNING -> L10n.tr("Morgens")
            Window.NOON -> L10n.tr("Mittags")
            Window.AFTERNOON -> L10n.tr("Nachmittags")
            Window.EVENING -> L10n.tr("Abends")
            Window.AFTER_BREAKFAST -> L10n.tr("Nach dem Frühstück")
            Window.AFTER_LUNCH -> L10n.tr("Nach dem Mittagessen")
            Window.AFTER_DINNER -> L10n.tr("Nach dem Abendessen")
        }
        return when (kind) {
            Kind.LOW -> L10n.tr("%s an %d von %d Tagen unter %s", label, days, ofDays, Units.format(limit, mmol))
            Kind.HIGH -> L10n.tr("%s an %d von %d Tagen über %s", label, days, ofDays, Units.format(limit, mmol))
            Kind.RANGE_CHANGE -> L10n.tr("%s: Zeit im Bereich %d %% (Vorwoche %d %%)", label, rangeNow, rangeBefore)
        }
    }
}

class PatternFinder(private val low: Int = 70, private val high: Int = 180, private val zone: ZoneId = ZoneId.systemDefault()) {
    private class Slot(val start: Instant, val end: Instant)
    private class Week { var inRange = 0; var total = 0; var days = 0; val percent get() = (inRange.toDouble() / total * 100).roundToInt() }

    fun hints(readings: List<GlucoseReading>, treatments: List<Treatment>, now: Instant): List<PatternHint> {
        val from = now.minusSeconds(LOOKBACK_DAYS * 86400L)
        val sorted = readings.filter { it.date in from..now }.sortedBy { it.date }
        if (sorted.isEmpty()) return emptyList()

        // Fixed time windows and windows after meals, day by day.
        val slots = mutableMapOf<PatternHint.Window, MutableList<Slot>>()
        val today = now.atZone(zone).toLocalDate()
        for (back in 0L..LOOKBACK_DAYS) {
            val day = today.minusDays(back)
            for (w in PatternHint.Window.entries.filter { !it.isMeal }) {
                slots.getOrPut(w) { mutableListOf() } += Slot(day.atTime(w.from, 0).atZone(zone).toInstant(), day.atTime(w.to, 0).atZone(zone).toInstant())
            }
        }
        for ((date, window) in meals(treatments, from, now)) {
            slots.getOrPut(window) { mutableListOf() } += Slot(date.plusSeconds(3600), date.plusSeconds(3 * 3600))
        }

        val candidates = mutableListOf<PatternHint>()
        for ((window, list) in slots) {
            var valid = 0
            var highDays = 0
            var lowDays = 0
            val weeks = listOf(Week(), Week())
            for (s in list) {
                if (s.start < from || s.end > now) continue
                val values = slice(sorted, s.start, s.end)
                if (values.size < Duration.between(s.start, s.end).seconds / 300.0 * MIN_COVERAGE) continue
                valid += 1
                if (values.count { it.mgdl > high } >= MIN_HIGH_READINGS) highDays += 1
                if (values.count { it.mgdl < low } >= MIN_LOW_READINGS) lowDays += 1
                weeks.getOrNull((Duration.between(s.end, now).seconds / (7 * 86400)).toInt())?.let { w ->
                    w.inRange += values.count { it.mgdl in low..high }
                    w.total += values.size
                    w.days += 1
                }
            }
            if (valid < MIN_VALID_DAYS) continue
            if (lowDays >= MIN_LOW_DAYS) candidates += PatternHint(PatternHint.Kind.LOW, window, lowDays, valid, low)
            if (highDays >= MIN_HIGH_DAYS && highDays.toDouble() / valid >= MIN_HIGH_SHARE) {
                candidates += PatternHint(PatternHint.Kind.HIGH, window, highDays, valid, high)
            }
            val (n, p) = weeks
            if (!window.isMeal && n.days >= 3 && p.days >= 3 && n.total > 0 && p.total > 0 && abs(n.percent - p.percent) >= RANGE_CHANGE_POINTS) {
                candidates += PatternHint(PatternHint.Kind.RANGE_CHANGE, window, n.days, n.days, 0, n.percent, p.percent)
            }
        }

        // Relevance: low before high before change; then by share of days and number of days.
        fun strength(h: PatternHint) =
            if (h.kind == PatternHint.Kind.RANGE_CHANGE) abs(h.rangeNow - h.rangeBefore) / 100.0 else h.days.toDouble() / maxOf(1, h.ofDays)
        val ordered = candidates.sortedWith(
            compareByDescending<PatternHint> { it.kind }.thenByDescending { strength(it) }.thenByDescending { it.days }
                .thenByDescending { it.window.isMeal }.thenBy { it.window },
        )
        // Windows of the same kind that overlap in time of day are one finding: keep the stronger one.
        val result = mutableListOf<PatternHint>()
        for (h in ordered) {
            if (result.any { it.kind == h.kind && it.window.overlaps(h.window) }) continue
            result += h
            if (result.size == MAX_HINTS) break
        }
        return result
    }

    private fun slice(sorted: List<GlucoseReading>, a: Instant, b: Instant): List<GlucoseReading> {
        fun index(t: Instant) = sorted.binarySearch { if (it.date < t) -1 else 1 }.let { -it - 1 }
        return sorted.subList(index(a), maxOf(index(a), index(b)))
    }

    /**
     * Meals from carbs entries; boluses without carbs nearby count as a meal, too.
     * Several entries within one hour are one meal.
     */
    private fun meals(treatments: List<Treatment>, from: Instant, now: Instant): List<Pair<Instant, PatternHint.Window>> {
        val relevant = treatments.filter { it.date in from..now && (it.value ?: 0.0) > 0 }
        val carbs = relevant.filter { it.kind == Treatment.Kind.CARBS }
        val boluses = relevant.filter { b ->
            b.kind == Treatment.Kind.BOLUS && carbs.none { abs(Duration.between(it.date, b.date).seconds) <= 600 }
        }
        val merged = mutableListOf<Instant>()
        for (d in (carbs + boluses).map { it.date }.sorted()) {
            if (merged.isEmpty() || Duration.between(merged.last(), d).seconds >= 3600) merged += d
        }
        return merged.mapNotNull { d ->
            val t = d.atZone(zone)
            when (t.hour * 60 + t.minute) {
                in 5 * 60 until 10 * 60 + 30 -> d to PatternHint.Window.AFTER_BREAKFAST
                in 11 * 60 until 15 * 60 -> d to PatternHint.Window.AFTER_LUNCH
                in 17 * 60 until 21 * 60 -> d to PatternHint.Window.AFTER_DINNER
                else -> null
            }
        }
    }

    private companion object {
        const val LOOKBACK_DAYS = 14

        /** Minimum share of expected 5-minute values in a window for the day to count. */
        const val MIN_COVERAGE = 0.7
        const val MIN_VALID_DAYS = 5
        const val MIN_HIGH_DAYS = 3
        const val MIN_HIGH_SHARE = 0.3
        const val MIN_LOW_DAYS = 2

        /** Number of values outside the limit that make a day "affected". */
        const val MIN_HIGH_READINGS = 3
        const val MIN_LOW_READINGS = 2

        /** Change of time in range (percentage points) between the weeks that is mentioned. */
        const val RANGE_CHANGE_POINTS = 10
        const val MAX_HINTS = 3
    }
}
