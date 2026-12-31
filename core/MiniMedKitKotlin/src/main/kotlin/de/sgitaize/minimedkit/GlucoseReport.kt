// SPDX-License-Identifier: GPL-3.0-or-later
// Figures for the report for the doctor and for the weekly review. Describes what was, never
// suggests what to do. Same code as the Swift package.
package de.sgitaize.minimedkit

import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId

data class GlucoseReport(
    val from: Instant,
    val to: Instant,
    val days: Int,
    val statistics: GlucoseStatistics,
    val lows: List<LowEpisode>,
    /** Lows that started between midnight and 6 o'clock. */
    val nightLows: Int,
    /** 90 days: three parts of 30 days; 28 days or more: weeks; otherwise empty. Oldest first. */
    val parts: List<Part>,
) {
    /** Part of the period, for the comparison over time; no statistics without values in it. */
    data class Part(val from: Instant, val to: Instant, val statistics: GlucoseStatistics?)

    val dayLows: Int get() = lows.size - nightLows
    val longestLow: LowEpisode? get() = lows.maxByOrNull { it.minutes }

    companion object {
        const val NIGHT_END = 6

        fun of(
            readings: List<GlucoseReading>, treatments: List<Treatment>, days: Int, low: Int, high: Int,
            now: Instant, zone: ZoneId = ZoneId.systemDefault(),
        ): GlucoseReport? {
            val s = GlucoseStatistics.of(readings, treatments, days, low, high, now, zone) ?: return null
            val from = now.minusSeconds(days * 86400L)
            val lows = LowEpisode.find(readings.filter { it.date in from..now }, low)
            val length = if (days >= 90) 30 else if (days >= 28) 7 else 0
            val parts = if (length == 0) emptyList() else (0 until days / length).reversed().map { i ->
                val end = now.minusSeconds(i * length * 86400L)
                Part(end.minusSeconds(length * 86400L), end, GlucoseStatistics.of(readings, treatments, length, low, high, end, zone))
            }
            return GlucoseReport(from, now, days, s, lows, lows.count { it.start.atZone(zone).hour < NIGHT_END }, parts)
        }
    }
}

/** The last seven days next to the seven days before. */
data class WeekReview(
    val from: LocalDate,
    val to: LocalDate,
    val statistics: GlucoseStatistics,
    /** Null if less than half of that week was recorded: no fair comparison. */
    val previous: GlucoseStatistics?,
    val lows: Int,
    val previousLows: Int?,
    val days: List<Day>,
) {
    /** Percent in range; null if less than half of the day was recorded. */
    data class Day(val date: LocalDate, val inRange: Int?)

    val bestDay: Day?
        get() = days.filter { it.inRange != null }.takeIf { it.size >= 2 }?.maxByOrNull { it.inRange!! }

    companion object {
        /** The seven calendar days up to and including the day of [now]. */
        fun of(readings: List<GlucoseReading>, low: Int, high: Int, now: Instant, zone: ZoneId = ZoneId.systemDefault()): WeekReview? {
            val today = now.atZone(zone).toLocalDate()
            val first = today.minusDays(6)
            fun midnight(d: LocalDate) = d.atStartOfDay(zone).toInstant()
            val start = midnight(first)
            val week = readings.filter { it.date in start..now }
            // Same point in time one week earlier, so that a Sunday evening is compared with one.
            val beforeEnd = now.atZone(zone).minusDays(7).toInstant()
            val old = readings.filter { it.date in midnight(first.minusDays(7))..beforeEnd }
            fun statistics(r: List<GlucoseReading>, until: Instant) = GlucoseStatistics.of(r, emptyList(), 7, low, high, until, zone)
            val s = statistics(week, now) ?: return null
            val comparable = old.size >= now.since(start) / 300 / 2
            val days = (0L until 7).map { i ->
                val day = first.plusDays(i)
                val begin = midnight(day)
                val next = midnight(day.plusDays(1))
                val values = week.filter { it.date >= begin && it.date < next }
                val slots = minOf(next, now).since(begin) / 300
                if (values.isEmpty() || values.size < slots / 2) return@map Day(day, null)
                Day(day, rounded(values.count { it.mgdl in low..high }.toDouble() / values.size * 100))
            }
            return WeekReview(
                first, today, s, if (comparable) statistics(old, beforeEnd) else null, LowEpisode.find(week, low).size,
                if (comparable) LowEpisode.find(old, low).size else null, days,
            )
        }
    }
}
