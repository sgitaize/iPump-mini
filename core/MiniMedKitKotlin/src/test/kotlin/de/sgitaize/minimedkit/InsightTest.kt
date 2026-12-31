// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.minimedkit

import de.sgitaize.minimedkit.Treatment.Kind
import java.time.Instant
import java.time.ZoneOffset
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Same cases as InsightTests.swift. */
class InsightTest {
    private val utc = ZoneOffset.UTC
    private val noon = Instant.ofEpochSecond(1_790_000_000L - 1_790_000_000L % 86400 + 12 * 3600)

    private fun readings(values: List<Int>, end: Instant = noon) =
        values.mapIndexed { i, v -> GlucoseReading(end.plusSeconds((i - values.size + 1) * 300L), v, null, null) }

    private fun t(id: Long, secondsAgo: Long, kind: Kind, value: Double?) = Treatment(id, noon.minusSeconds(secondsAgo), kind, value)

    /** Same synthetic windows through the original C code (OpenMinimed/PebbleOS): meal score and forecast. */
    @Test fun netsMatchTheOriginal() {
        val expected = listOf(
            -7.1552f to 97.082f, -4.5806f to 143.354f, -3.7833f to 159.177f, -1.5916f to 214.251f, -1.5947f to 242.249f,
            -1.8683f to 240.239f, -1.2903f to 289.747f, -1.2002f to 325.505f, -0.9004f to 347.946f, -1.5071f to 388.020f,
        )
        expected.forEachIndexed { s, want ->
            val bg = FloatArray(48) { k ->
                val rise = if (k > 40) (k - 40) * s else 0
                (100 + 5 * s + 3 * rise + (k * k * (s + 1) + 7 * k) % (9 + s)).toFloat()
            }
            val angle = 2 * PI * (s * 143) / 1440
            val f = s.toFloat()
            val w = InsightWindow(
                bg, FloatArray(48) { if ((7 * it + s) % 11 == 0) 1.5f else 0.05f }, FloatArray(48) { if (it == 10 + 3 * s) 30f else 0f },
                sin(angle).toFloat(), cos(angle).toFloat(), floatArrayOf(0.5f * f, f, 3 * f, 5 * f),
            )
            assertEquals(want.first, MealDetector.score(w), 0.01f)
            assertEquals(want.second, GlucoseForecast.predict(w), 0.05f)
        }
    }

    @Test fun windowPlacesValuesInCells() {
        val r = readings((0 until 48).map { 100 + it }).toMutableList()
        r.removeAt(20) // gap: previous value stays
        repeat(3) { r.removeAt(0) } // unknown start: first value
        val w = InsightWindow.latest(r, listOf(t(1, 600, Kind.CARBS, 20.0), t(2, 590, Kind.BOLUS, 2.0), t(3, 300, Kind.AUTO_BASAL, 0.1)), utc)!!
        assertEquals(listOf(103f, 119f, 147f), listOf(w.bg[0], w.bg[20], w.bg[47]))
        assertEquals(44, w.filled)
        assertEquals(12, w.filledLastHour)
        assertEquals(20f, w.carbs[45])
        assertEquals(2f, w.insulin[45])
        assertEquals(0.1f, w.insulin[46])
        assertEquals(listOf(0f, 0f, 0f, 0f), w.ema.toList())
        assertEquals(-1f, w.todCos, 0.001f)
    }

    @Test fun profileBasalOnlyWithoutSmartGuard() {
        val list = listOf(
            t(1, 4 * 3600, Kind.BASAL_CHANGE, 1.2), t(2, 3 * 3600, Kind.SUSPEND, null),
            t(3, 2 * 3600, Kind.RESUME, null), t(4, 3600, Kind.BASAL_CHANGE, 0.0),
        )
        assertEquals(2.4, BasalTimeline(list).units(noon.minusSeconds(5 * 3600), noon), 0.001)
        assertEquals(0.0, BasalTimeline(listOf(list[0], t(9, 600, Kind.AUTO_BASAL, 0.1))).rate(noon), 0.0)
    }

    /** Flat, then a steep rise that ends at `noon`. */
    private val meal = List(40) { 110 } + listOf(114, 121, 131, 143, 157, 172, 187, 201)
    private fun hint(values: List<Int>, treatments: List<Treatment> = emptyList(), last: Instant? = null, now: Instant = noon) =
        MealDetector.check(readings(values), treatments, MealSensitivity.VERY_HIGH, last, now, utc)

    @Test fun mealHint() {
        assertEquals(201, hint(meal)?.mgdl)
        assertEquals(80, hint(meal)?.rise)
        assertNull(hint(List(48) { 160 }))
        assertNull("a single jump", hint(List(47) { 110 } + 140))
    }

    @Test fun mealHintStaysQuiet() {
        assertNull("meal entered", hint(meal, listOf(t(1, 2400, Kind.CARBS, 40.0))))
        assertNull("snack just entered", hint(meal, listOf(t(1, 1200, Kind.CARBS, 8.0))))
        assertNull("manual bolus", hint(meal, listOf(t(1, 1800, Kind.BOLUS, 2.0))))
        assertNotNull("auto correction does not explain the rise", hint(meal, listOf(t(1, 600, Kind.AUTO_CORRECTION, 0.5))))
        assertNull("one hint in two hours", hint(meal, last = noon.minusSeconds(3600)))
        assertNull("old value", hint(meal, now = noon.plusSeconds(900)))
        assertNull("low treated", hint(meal.toMutableList().also { it[43] = 65 }))
        assertNull("too many gaps", hint(meal.takeLast(20)))
    }

    @Test fun forecastScore() {
        val r = readings((0 until 600).map { (150 + 50 * sin(it / 9.0)).toInt() })
        val s = GlucoseForecast.score(r, emptyList(), zone = utc)!!
        assertTrue(s.error < s.unchangedError)
        assertNull(GlucoseForecast.score(r.takeLast(60), emptyList(), zone = utc))
        assertNull(GlucoseForecast.latest(r, emptyList(), noon.plusSeconds(1200), utc))
        assertEquals(noon.plusSeconds(1800), GlucoseForecast.latest(r, emptyList(), noon, utc)?.date)
    }

    @Test fun statistics() {
        val r = readings((0 until 3 * 288).map { if (it % 10 == 0) 60 else if (it % 10 == 1) 200 else 125 })
        val list = listOf(t(1, 2 * 86400, Kind.BOLUS, 10.0), t(2, 86400, Kind.AUTO_BASAL, 6.0), t(3, 3600, Kind.CARBS, 100.0))
        val s = GlucoseStatistics.of(r, list, 3, 70, 180, noon, utc)!!
        assertEquals(listOf(10, 80, 10), listOf(s.below, s.inRange, s.above))
        assertEquals(100, s.coverage)
        assertEquals(126.0, s.mean, 0.2)
        assertEquals(6.32, s.gmi, 0.01)
        assertEquals(8.0, s.insulin!!.total, 0.001) // two days of history
        assertEquals(50.0, s.carbs!!, 0.001)
        assertEquals(48, s.typicalDay.size)
        assertEquals(125.0, s.typicalDay[0].median, 0.0)
        assertNull(GlucoseStatistics.of(emptyList(), list, 3, 70, 180, noon))
        val week = GlucoseStatistics.of(r, emptyList(), 7, 70, 180, noon, utc)!!
        assertEquals(43, week.coverage)
        assertNull(week.insulin)
    }

    @Test fun alarmDetails() {
        assertEquals(PumpAlarmDetail.Wait(120, true), PumpAlarmDetail.of(0x321, listOf(6, 0)))
        assertNull(PumpAlarmDetail.of(0x321, listOf(9, 0)))
        assertNull(PumpAlarmDetail.of(0x321, emptyList()))
        assertEquals(PumpAlarmDetail.At(200), PumpAlarmDetail.of(0x312, listOf(20, 3)))
        assertNull(PumpAlarmDetail.of(0x312, listOf(70, 3)))
        assertEquals(PumpAlarmDetail.ReservoirLasts(330), PumpAlarmDetail.of(0x06A, listOf(5, 30)))
        assertEquals(PumpAlarmDetail.GlucoseSuspended(64, 125), PumpAlarmDetail.of(0x323, listOf(64, 0, 5, 2)))
        assertEquals(PumpAlarmDetail.UnitsLeft(20.0), PumpAlarmDetail.of(0x069, listOf(0xC8, 0, 0, 0xFF)))
        assertEquals(PumpAlarmDetail.ValuesUntil(365), PumpAlarmDetail.of(0x34B, listOf(1, 2, 3, 4, 5, 6)))
        assertEquals(PumpAlarmDetail.DeliverySuspended, PumpAlarmDetail.of(0x335, listOf(1, 0)))
        assertNull(PumpAlarmDetail.of(0x335, listOf(0, 0)))
    }

    @Test fun annunciationWithDetails() {
        // flags: AuxInfo 1–3 present, silenced. Sensor updating, up to 2 h.
        val raw = bytesOf(0x10, 0xF0, 5, 0, 0, 0, 10, 0, 0x47, 7, 0, 0x21, 0xF3, 0x33, 1, 2, 3, 4, 6, 0)
        val r = HistoryRecord.parse(raw)
        assertEquals(HistoryEvent.Annunciation(7, 0x321, 0x33, true, listOf(6, 0)), r.event)
        val m = PumpMessage.of(TimedHistoryEvent(5, noon, r.event))!!
        assertEquals("Sensor wird aktualisiert", m.title)
        assertEquals(PumpAlarmDetail.Wait(120, true), m.detail)
        assertTrue(m.silenced)
        assertFalse(m.isConfirmed)
    }

    @Test fun messageSources() {
        fun message(e: HistoryEvent) = PumpMessage.of(TimedHistoryEvent(1, noon, e))
        assertEquals("Abgabe gestoppt: vor einem Tief", message(HistoryEvent.DeliveryStopped(0x0A))?.title)
        assertEquals(true, message(HistoryEvent.DeliveryStopped(8))?.isUnknown)
        assertEquals(PumpAlarmCategory.SMART_GUARD, message(HistoryEvent.SmartGuardTransition(3))?.category)
        assertEquals(true, message(HistoryEvent.Annunciation(1, 0x999, 0x33))?.isUnknown)
        assertNull(message(HistoryEvent.Meal(20.0)))
    }

    @Test fun smartGuardBasalIsNotAProfileRate() {
        // Rate changed 1.0 -> 0.5 U/h, context 0x55: SmartGuard took over.
        val raw = bytesOf(0x99, 0, 5, 0, 0, 0, 10, 0, 0x01, 10, 0, 0, 0xFF, 5, 0, 0, 0xFF, 0x55)
        val e = HistoryRecord.parse(raw).event
        assertEquals(HistoryEvent.BasalRateChanged(1.0, 0.5, true), e)
        assertEquals(0.0, Treatment.of(TimedHistoryEvent(5, noon, e))!!.value!!, 0.0)
    }
}
