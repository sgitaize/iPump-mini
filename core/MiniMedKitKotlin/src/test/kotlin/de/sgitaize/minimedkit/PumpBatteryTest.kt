// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.minimedkit

import de.sgitaize.minimedkit.PumpBatteryLevel.FULL
import de.sgitaize.minimedkit.PumpBatteryLevel.HIGH
import de.sgitaize.minimedkit.PumpBatteryLevel.MEDIUM
import java.time.Instant
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Same cases as PumpBatteryTests.swift. */
class PumpBatteryTest {
    private val t0 = Instant.ofEpochSecond(1_760_000_000)
    private val model = BatteryModel()
    private fun day(d: Double) = t0.plusSec(d * 86400)

    /** Feeds (days, percent) phases as 15-minute readings; returns the log and its end. */
    private fun log(vararg phases: Pair<Double, Int?>): Pair<List<BatteryRun>, Instant> {
        var runs = emptyList<BatteryRun>()
        var t = t0
        for ((days, percent) in phases) {
            val end = t.plusSec(days * 86400)
            while (t < end) {
                if (percent != null) runs = BatteryLog.record(percent, t, runs)
                t = t.plusSeconds(900)
            }
        }
        return runs to t
    }

    private fun estimate(o: BatteryOutlook?) = o?.state as BatteryOutlook.State.LowAt
    private val one = arrayOf<Pair<Double, Int?>>(3.0 to 100, 4.0 to 75, 3.0 to 50, 1.0 to 25)

    @Test fun levels() = assertEquals(
        listOf(FULL, HIGH, PumpBatteryLevel.LOW, PumpBatteryLevel.EMPTY), listOf(100, 70, 25, 3).map { PumpBatteryLevel.of(it) },
    )

    @Test fun logStoresOneEntryPerStep() {
        val (runs, _) = log(3.0 to 100, 4.0 to 75, 2.0 to 50)
        assertEquals(listOf(FULL, HIGH, MEDIUM), runs.map { it.level })
        assertEquals(4.0 * 86400, runs[1].last.since(runs[1].first), 1000.0)
    }

    @Test fun firstBatteryOnlyLearns() {
        val (runs, now) = log(5.0 to 100)
        val o = model.outlook(runs, now)
        assertEquals(BatteryOutlook.State.Learning, o?.state)
        assertNull(o?.inserted)
    }

    @Test fun secondBatteryIsPredictedFromTheFirst() {
        val (runs, now) = log(1.0 to 25, *one, 2.0 to 100)
        val o = model.outlook(runs, now)!!
        assertEquals(FULL, o.level)
        assertEquals(1, o.batteries)
        assertEquals(0.0, o.inserted!!.since(day(12.0)), 1000.0)
        val e = estimate(o)
        // 10 days until "low", 2 of them are over.
        assertEquals(8.0, e.date.since(now) / 86400, 0.1)
        assertTrue(e.earliest < day(20.0) && e.latest > day(24.0))
    }

    @Test fun predictionInTheMiddleOfAStep() {
        val (runs, now) = log(1.0 to 0, *one, 3.0 to 100, 1.5 to 75)
        assertEquals(5.5, estimate(model.outlook(runs, now)).date.since(now) / 86400, 0.1)
    }

    @Test fun severalBatteriesNarrowTheRange() {
        val (runs1, end1) = log(1.0 to 25, *one, 1.0 to 100)
        val (runs3, end3) = log(1.0 to 25, *one, *one, *one, 1.0 to 100)
        val a = estimate(model.outlook(runs1, end1))
        val o = model.outlook(runs3, end3)
        val b = estimate(o)
        assertEquals(3, o?.batteries)
        assertTrue(b.latest.since(b.earliest) < a.latest.since(a.earliest))
    }

    @Test fun waveringIsNotANewBattery() {
        val c = model.cycles(log(1.0 to 25, 3.0 to 100, 0.2 to 75, 0.3 to 100, 4.0 to 75, 0.1 to 50, 0.4 to 75, 2.0 to 50).first)
        assertEquals(2, c.size)
        assertEquals(listOf(FULL, HIGH, MEDIUM), c[1].steps.map { it.level })
    }

    @Test fun shortGlitchIsNotANewBattery() =
        assertEquals(1, model.cycles(log(3.0 to 50, 0.04 to 100, 2.0 to 50, 1.0 to 25).first).size)

    @Test fun replacementIsSeenAtOnce() {
        val (runs, now) = log(3.0 to 50, 1.0 to 25, 0.02 to 100)
        val o = model.outlook(runs, now)
        assertEquals(FULL, o?.level)
        assertNotNull(o?.inserted)
    }

    @Test fun newBatteryClimbingAfterInsertIsOneBattery() {
        val c = model.cycles(log(1.0 to 25, 0.05 to 75, 3.0 to 100, 2.0 to 75).first)
        assertEquals(2, c.size)
        assertEquals(listOf(FULL, HIGH), c[1].steps.map { it.level })
    }

    @Test fun earlyReplacementAtMediumDoesNotTeachAShortStep() {
        val (runs, now) = log(1.0 to 25, 3.0 to 100, 4.0 to 75, 1.0 to 50, 1.0 to 100)
        assertNull(model.durations(model.cycles(runs))[MEDIUM])
        assertEquals(BatteryOutlook.State.Learning, model.outlook(runs, now)?.state)
    }

    @Test fun changeInsideALongGapIsNotLearned() =
        assertNull(model.durations(model.cycles(log(1.0 to 25, 2.0 to 100, 3.0 to null, 3.0 to 75, 2.0 to 50).first))[FULL])

    @Test fun lowMeansReplaceAndStaleMeansNothing() {
        val (runs, now) = log(3.0 to 50, 1.0 to 25)
        assertEquals(BatteryOutlook.State.Replace, model.outlook(runs, now)?.state)
        assertNull(model.outlook(runs, now.plusSeconds(2 * 86400)))
        assertNull(model.outlook(emptyList(), now))
    }

    @Test fun stepLastingLongerThanEverStaysInTheFuture() {
        val (runs, now) = log(1.0 to 25, *one, 6.0 to 100)
        val e = estimate(model.outlook(runs, now))
        assertTrue(e.earliest > now && e.earliest <= e.date && e.date <= e.latest)
    }
}
