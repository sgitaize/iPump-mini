// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.minimedkit

import java.time.Instant
import java.time.ZoneOffset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Same cases as GlucoseReportTests.swift. */
class GlucoseReportTest {
    private val utc = ZoneOffset.UTC

    /** A Sunday, 18:00 UTC. */
    private val sunday = Instant.ofEpochSecond(1_760_292_000)

    private fun series(vararg values: Int, from: Instant = Instant.ofEpochSecond(1_760_000_000)) =
        values.mapIndexed { i, v -> GlucoseReading(from.plusSeconds(i * 300L), v, null, null) }

    /** One value every 5 minutes for [days] until [sunday]. */
    private fun history(days: Int, value: (Instant) -> Int) = (days * 288 - 1 downTo 0).map {
        val d = sunday.minusSeconds(it * 300L)
        GlucoseReading(d, value(d), null, null)
    }

    @Test fun runOfLowValuesIsOneLow() {
        val e = LowEpisode.find(series(100, 65, 60, 58, 66, 80, 90, 95, 100, 110), 70).single()
        assertEquals(20, e.minutes)
        assertEquals(58, e.lowest)
    }

    @Test fun shortDipDoesNotCount() = assertTrue(LowEpisode.find(series(100, 65, 66, 80, 90, 95, 100), 70).isEmpty())

    @Test fun briefRecoveryDoesNotSplitALow() =
        assertEquals(35, LowEpisode.find(series(100, 65, 60, 62, 72, 66, 60, 64, 90, 95, 100, 105), 70).single().minutes)

    @Test fun twoLows() =
        assertEquals(2, LowEpisode.find(series(65, 60, 62, 65, 90, 95, 100, 105, 65, 60, 62, 65, 90, 95, 100, 110), 70).size)

    @Test fun lowDoesNotSpanAGap() {
        val a = series(65, 60, 62, 65)
        val b = series(60, 62, 65, 64, from = a.last().date.plusSeconds(3 * 3600))
        assertEquals(listOf(15, 15), LowEpisode.find(a + b, 70).map { it.minutes })
    }

    @Test fun openLowAtTheEndCounts() {
        assertEquals(1, LowEpisode.find(series(100, 65, 60, 62, 61), 70).size)
        assertTrue(LowEpisode.find(emptyList(), 70).isEmpty())
    }

    @Test fun reportOfNinetyDays() {
        // Older than 30 days: 200, afterwards 120; a night low (2:00–2:30) every day.
        val r = history(90) { d ->
            val c = d.atZone(utc)
            if (c.hour == 2 && c.minute < 30) 60 else if (d < sunday.minusSeconds(30 * 86400)) 200 else 120
        }
        val report = GlucoseReport.of(r, emptyList(), 90, 70, 180, sunday, utc)!!
        assertEquals(listOf(0, 0, 98), report.parts.map { it.statistics!!.inRange })
        assertEquals(sunday, report.parts.last().to)
        assertEquals(90, report.lows.size)
        assertEquals(90, report.nightLows)
        assertEquals(0, report.dayLows)
        assertEquals(30, report.longestLow?.minutes)
    }

    @Test fun partsDependOnThePeriod() {
        val r = history(20) { 120 }
        fun parts(days: Int) = GlucoseReport.of(r, emptyList(), days, 70, 180, sunday, utc)!!.parts.map { it.statistics != null }
        assertTrue(parts(14).isEmpty())
        assertEquals(listOf(false, true, true, true), parts(30))
        assertEquals(listOf(false, false, true), parts(90))
        assertNull(GlucoseReport.of(emptyList(), emptyList(), 14, 70, 180, sunday))
    }

    @Test fun weekReview() {
        val first = sunday.atZone(utc).toLocalDate().minusDays(6)
        val r = history(20) { d ->
            val day = d.atZone(utc).toLocalDate()
            if (day < first) (if (d.atZone(utc).hour < 12) 120 else 220) // half in range
            else if (day == first) 220 else 120 // Monday out, rest in
        }
        val w = WeekReview.of(r, 70, 180, sunday, utc)!!
        assertEquals(first, w.from)
        assertEquals(7, w.days.size)
        assertEquals(0, w.days.first().inRange)
        assertEquals(100, w.days.last().inRange)
        assertEquals(85, w.statistics.inRange)
        assertEquals(52, w.previous?.inRange)
        assertEquals(0, w.lows)
        assertEquals(0, w.previousLows)
        assertNotEquals(first, w.bestDay?.date)
    }

    @Test fun weekWithoutHistoryHasNoComparison() {
        val w = WeekReview.of(history(1) { 120 }, 70, 180, sunday, utc)!!
        assertNull(w.previous)
        assertNull(w.previousLows)
        assertNull(w.days.first().inRange)
        assertNull(WeekReview.of(emptyList(), 70, 180, sunday, utc))
    }
}
