// SPDX-License-Identifier: GPL-3.0-or-later
// Invented values for demo mode (trying the app, screenshots), the same as on iOS.
package de.sgitaize.openminipump

import de.sgitaize.minimedkit.BatteryRun
import de.sgitaize.minimedkit.GlucoseReading
import de.sgitaize.minimedkit.PumpBatteryLevel
import de.sgitaize.minimedkit.PumpMessage
import de.sgitaize.minimedkit.Treatment
import java.time.DayOfWeek
import java.time.Instant
import java.time.ZoneId
import kotlin.math.PI
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

object DemoData {
    private val zone: ZoneId get() = ZoneId.systemDefault()

    /**
     * Value [t] steps of 5 minutes before [now]: the last 6 hours are the plain wave, older ones
     * add a breakfast peak on most days and a few night lows on top of it.
     */
    private fun value(t: Double, now: Instant): Double {
        val base = 130 + 50 * sin(t / 9)
        if (t < 72) return base
        val local = now.minusSeconds((t * 300).toLong()).atZone(zone)
        val hour = local.hour + local.minute / 60.0
        val day = local.toLocalDate().toEpochDay()
        fun bump(from: Double, to: Double) = if (hour > from && hour < to) sin((hour - from) / (to - from) * PI).pow(2) else 0.0
        var v = base
        if (day % 7 < 4) v += 95 * bump(8.2, 11.2) // after breakfast on 4 of 7 days
        if (day % 5 == 0L) v -= bump(1.5, 4.5) * (base - 58) // night low on some days
        return v
    }

    /** 14 days, because patterns need them. */
    fun readings(now: Instant): List<GlucoseReading> = (14 * 288 - 1 downTo 0).map { i ->
        val t = i.toDouble()
        GlucoseReading(now.minusSeconds(i * 300L), value(t, now).toInt(), (value(t - 1, now) - value(t, now)) / 5, 60000 - i * 5)
    }

    fun treatments(now: Instant): List<Treatment> {
        fun at(minutes: Long) = now.minusSeconds(minutes * 60)
        val recent = listOf(
            Treatment(1, at(150), Treatment.Kind.CARBS, 45.0),
            Treatment(2, at(148), Treatment.Kind.BOLUS, 3.5),
            Treatment(3, at(60), Treatment.Kind.CALIBRATION, 152.0),
            Treatment(4, at(40), Treatment.Kind.AUTO_CORRECTION, 0.45),
            Treatment(5, at(25), Treatment.Kind.AUTO_CORRECTION, 0.6),
        ) + (0 until 36).map { i -> Treatment(10L + i, at(i * 5L), Treatment.Kind.AUTO_BASAL, listOf(0.05, 0.1, 0.0, 0.15, 0.05)[i % 5]) }
            .filter { it.value!! > 0 }
        // Breakfast on the last 14 days, for the pattern card.
        val today = now.atZone(zone).toLocalDate()
        val breakfast = (1L..14L).flatMap { d ->
            val t = today.minusDays(d).atTime(7, 30).atZone(zone).toInstant()
            listOf(Treatment(1000 + d * 2, t, Treatment.Kind.CARBS, 40.0), Treatment(1001 + d * 2, t.plusSeconds(120), Treatment.Kind.BOLUS, 3.5))
        }
        return (recent + breakfast + smartGuard(4 until 14 * 24, now, 2000)).sortedBy { it.date }
    }

    /** SmartGuard insulin, [hours] before [now], for the statistics. */
    private fun smartGuard(hours: IntRange, now: Instant, firstId: Long): List<Treatment> = hours.flatMap { h ->
        val t = now.minusSeconds(h * 3600L)
        listOfNotNull(
            Treatment(firstId + h * 2, t, Treatment.Kind.AUTO_BASAL, 0.85),
            if (h % 4 == 0) Treatment(firstId + h * 2 + 1, t.plusSeconds(60), Treatment.Kind.AUTO_CORRECTION, 0.9) else null,
        )
    }

    /** The days before the 14 in the store, a little higher than today; for the report. */
    fun older(now: Instant): GlucoseArchive.Content {
        val readings = (90 * 288 - 1 downTo 14 * 288).map { i ->
            GlucoseReading(now.minusSeconds(i * 300L), (value(i.toDouble(), now) + i / 288.0 * 0.3).toInt(), null, null)
        }
        val meals = (14L until 90L).flatMap { d ->
            val t = now.minusSeconds(d * 86400 - 120)
            listOf(Treatment(20_000 + d * 2, t, Treatment.Kind.CARBS, 40.0), Treatment(20_001 + d * 2, t.plusSeconds(60), Treatment.Kind.BOLUS, 3.5))
        }
        return GlucoseArchive.Content(readings, (smartGuard(14 * 24 until 90 * 24, now, 10_000) + meals).sortedBy { it.date })
    }

    /** Two earlier batteries and the current one, "high" since yesterday. */
    fun batteryRuns(now: Instant): List<BatteryRun> {
        fun at(days: Double) = now.minusSeconds((days * 86400).toLong())
        val full = PumpBatteryLevel.FULL
        val high = PumpBatteryLevel.HIGH
        val medium = PumpBatteryLevel.MEDIUM
        val low = PumpBatteryLevel.LOW
        return listOf(
            Triple(full, 24.0, 20.0), Triple(high, 20.0, 17.0), Triple(medium, 17.0, 14.5), Triple(low, 14.5, 13.5),
            Triple(full, 13.5, 9.8), Triple(high, 9.8, 6.6), Triple(medium, 6.6, 4.2), Triple(low, 4.2, 3.6),
            Triple(full, 3.6, 1.0), Triple(high, 1.0, 0.0),
        ).map { (level, from, to) -> BatteryRun(level, at(from), at(to).minusSeconds(if (to > 0) 300 else 0)) }
    }

    fun messages(now: Instant): List<PumpMessage> {
        fun at(hours: Double) = now.minusSeconds((hours * 3600).toLong())
        fun alert(id: Long, hours: Double, code: Int, status: Int, silenced: Boolean, vararg aux: Int) =
            PumpMessage(id, at(hours), PumpMessage.Source.ALERT, code, (id / 10).toInt(), status, silenced, aux.toList())
        return listOf(
            PumpMessage(10, at(75.0), PumpMessage.Source.SMART_GUARD, 2),
            PumpMessage(15, at(74.0), PumpMessage.Source.SMART_GUARD, 0),
            alert(20, 52.0, 0x069, 0x33, false, 0xC8, 0, 0, 0xFF), alert(21, 51.8, 0x069, 0x55, false, 0xC8, 0, 0, 0xFF),
            PumpMessage(30, at(50.0), PumpMessage.Source.STOPPED, 5),
            PumpMessage(35, at(49.9), PumpMessage.Source.RESTARTED, 1),
            alert(40, 27.0, 0x321, 0x33, true, 6, 0), alert(41, 26.8, 0x321, 0x55, true, 6, 0),
            PumpMessage(50, at(9.0), PumpMessage.Source.STOPPED, 0x0A),
            PumpMessage(55, at(8.4), PumpMessage.Source.RESTARTED, 5),
        )
    }

    /**
     * Ten days of supply samples that end at the demo status (142 U, 75 %): reservoir changed
     * about 4 days ago, consumption with meal peaks.
     */
    fun supplies(now: Instant): List<SupplySample> {
        var reservoir = 142.0
        return (0 until 10 * 96).map { i ->
            val date = now.minusSeconds(i * 900L)
            val sample = SupplySample(date, reservoir.roundToInt().toDouble(), 75.0)
            val local = date.atZone(zone)
            var rate = 0.9 + if (local.hour in listOf(7, 12, 18)) 3.2 else 0.0 // U per hour
            if (local.dayOfWeek == DayOfWeek.SATURDAY || local.dayOfWeek == DayOfWeek.SUNDAY) rate *= 0.85
            rate *= 1 + 0.08 * sin(local.toLocalDate().toEpochDay() * 1.7)
            reservoir += rate / 4
            if (reservoir > 300) reservoir = 12.0 // earlier reservoir
            sample
        }.reversed()
    }
}
