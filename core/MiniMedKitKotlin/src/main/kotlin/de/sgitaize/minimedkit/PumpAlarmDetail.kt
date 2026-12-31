// SPDX-License-Identifier: GPL-3.0-or-later
// Details the pump attaches to its alerts (AuxInfo 3–6), by type: OpenMinimed idd-service.md and
// PythonPumpConnector history/data.py; wait times of "sensor updating" from OpenMinimed/PebbleOS.
// Same code as the Swift package (PumpAlarmDetail.swift).
package de.sgitaize.minimedkit

import java.time.Instant

/**
 * The part of an alert that says more than its title. Values that are not documented yet
 * (occlusion type, calibration type, reminder name) stay raw numbers.
 */
sealed class PumpAlarmDetail {
    /** Time of day on the pump, minutes since midnight (e.g. "delivery resumed at 03:20"). */
    data class At(val minuteOfDay: Int) : PumpAlarmDetail()
    data class Glucose(val mgdl: Int) : PumpAlarmDetail()
    data class GlucoseSuspended(val mgdl: Int, val minuteOfDay: Int) : PumpAlarmDetail()
    data class UnitsLeft(val units: Double) : PumpAlarmDetail()
    data class UnitsDelivered(val units: Double) : PumpAlarmDetail()
    data class BolusStopped(val programmed: Double, val delivered: Double) : PumpAlarmDetail()
    data class ReservoirLasts(val minutes: Int) : PumpAlarmDetail()
    data class SetAge(val days: Int) : PumpAlarmDetail()

    /** Sensor updating: how long it will take, at most or about. */
    data class Wait(val minutes: Int, val atMost: Boolean) : PumpAlarmDetail()

    /** Sensor values stop at this time of day unless calibrated. */
    data class ValuesUntil(val minuteOfDay: Int) : PumpAlarmDetail()
    object DeliverySuspended : PumpAlarmDetail()

    /** Number with a meaning that is not documented yet. */
    data class Subtype(val number: Int) : PumpAlarmDetail()

    companion object {
        fun of(type: Int, aux: List<Int>): PumpAlarmDetail? {
            fun byte(i: Int): Int? = aux.getOrNull(i)
            fun u16(i: Int): Int? = if (i + 1 < aux.size) aux[i] or (aux[i + 1] shl 8) else null
            fun clock(i: Int): Int? { // minutes first, then hours
                val m = byte(i) ?: return null
                val h = byte(i + 1) ?: return null
                return if (m < 60 && h < 24) h * 60 + m else null
            }
            fun mgdl(i: Int): Int? = u16(i)?.let { MedFloat.decode16(it) }?.takeIf { it in 20.0..600.0 }?.let { rounded(it) }
            fun units(i: Int): Double? {
                val lo = u16(i) ?: return null
                val hi = u16(i + 2) ?: return null
                return MedFloat.decode32(lo.toLong() or (hi.toLong() shl 16)).takeIf { it in 0.0..1000.0 }
            }
            return when (type) {
                0x312, 0x327, 0x32F, 0x365 -> clock(0)?.let { At(it) }
                0x322, 0x329, 0x330, 0x33B -> mgdl(0)?.let { Glucose(it) }
                0x323 -> mgdl(0)?.let { g -> clock(2)?.let { GlucoseSuspended(g, it) } ?: Glucose(g) }
                0x069 -> units(0)?.let { UnitsLeft(it) }
                0x047, 0x048 -> units(0)?.let { UnitsDelivered(it) }
                0x033 -> units(0)?.let { p -> units(4)?.let { BolusStopped(p, it) } }
                0x06A -> byte(0)?.let { h -> byte(1)?.takeIf { it < 60 }?.let { ReservoirLasts(h * 60 + it) } } // hours first here
                0x06D -> byte(0)?.let { SetAge(it) }
                0x321 -> when (byte(0)) {
                    0, 4 -> Wait(180, true)
                    1 -> Wait(30, true)
                    2 -> Wait(90, true)
                    3 -> Wait(90, false)
                    5 -> Wait(60, true)
                    6 -> Wait(120, true)
                    7 -> Wait(120, false)
                    else -> null
                }
                0x345, 0x34C -> clock(0)?.let { ValuesUntil(it) }
                0x34B -> clock(4)?.let { ValuesUntil(it) }
                0x334 -> if (byte(2) == 1) DeliverySuspended else null
                0x335, 0x336 -> if (byte(0) == 1) DeliverySuspended else null
                0x007, 0x06C, 0x307 -> byte(0)?.let { Subtype(it) }
                else -> null
            }
        }
    }
}

/** One entry of the pump's message log: alert, stop or restart of the delivery, SmartGuard change. */
data class PumpMessage(
    /** Pump history sequence number. */
    val id: Long,
    val date: Instant,
    val source: Source,
    /** Alert type, or the reason / state for the other sources. */
    val code: Int,
    /** Alerts: number of this alert on the pump; the same alert is written again when it is confirmed. */
    val alertId: Int? = null,
    val status: Int? = null,
    val silenced: Boolean = false,
    val aux: List<Int> = emptyList(),
) {
    enum class Source { ALERT, STOPPED, RESTARTED, SMART_GUARD }

    val detail: PumpAlarmDetail? get() = if (source == Source.ALERT) PumpAlarmDetail.of(code, aux) else null
    val isConfirmed: Boolean get() = status == 0x55

    /** True if the title is only a number because nobody documented this one yet. */
    val isUnknown: Boolean
        get() = if (source == Source.ALERT) !PumpAlarms.isKnown(code) else reasons[source]?.get(code) == null

    /** German source text, localised by the app. */
    val title: String
        get() = when (source) {
            Source.ALERT -> PumpAlarms.info(code).title
            Source.STOPPED -> reasons[source]?.get(code) ?: "Abgabe gestoppt"
            Source.RESTARTED -> reasons[source]?.get(code) ?: "Abgabe fortgesetzt"
            Source.SMART_GUARD -> reasons[source]?.get(code) ?: "SmartGuard geändert"
        }

    val category: PumpAlarmCategory
        get() = when (source) {
            Source.ALERT -> PumpAlarms.info(code).category
            Source.STOPPED, Source.RESTARTED -> PumpAlarmCategory.DELIVERY
            Source.SMART_GUARD -> PumpAlarmCategory.SMART_GUARD
        }

    companion object {
        fun of(e: TimedHistoryEvent): PumpMessage? = when (val ev = e.event) {
            is HistoryEvent.Annunciation ->
                if (ev.type == 0) null // no alert, only a placeholder
                else PumpMessage(e.sequence, e.date, Source.ALERT, ev.type, ev.id, ev.status, ev.silenced, ev.aux)
            is HistoryEvent.DeliveryStopped -> PumpMessage(e.sequence, e.date, Source.STOPPED, ev.reason)
            is HistoryEvent.DeliveryRestarted -> PumpMessage(e.sequence, e.date, Source.RESTARTED, ev.reason)
            is HistoryEvent.SmartGuardTransition -> PumpMessage(e.sequence, e.date, Source.SMART_GUARD, ev.state)
            else -> null
        }

        private val reasons: Map<Source, Map<Int, String>> = mapOf(
            Source.STOPPED to mapOf(
                0x01 to "Abgabe gestoppt: Alarm",
                0x02 to "Du hast die Abgabe gestoppt",
                0x03 to "Abgabe gestoppt: automatische Abschaltung",
                0x04 to "Abgabe gestoppt: niedriger SG-Wert",
                0x05 to "Abgabe gestoppt: Reservoir sitzt nicht richtig",
                0x0A to "Abgabe gestoppt: vor einem Tief",
            ),
            Source.RESTARTED to mapOf(
                0x01 to "Du hast die Abgabe fortgesetzt",
                0x02 to "Abgabe fortgesetzt: Alarm bestätigt",
                0x03 to "Du hast die Abgabe nach einer Tief-Abschaltung fortgesetzt",
                0x04 to "Abgabe fortgesetzt: maximale Pause erreicht",
                0x05 to "Abgabe fortgesetzt: Wert erholt sich",
                0x06 to "Abgabe fortgesetzt: Tief-Abschaltung ausgeschaltet",
            ),
            Source.SMART_GUARD to mapOf(
                0x00 to "SmartGuard gestartet",
                0x01 to "Du hast SmartGuard beendet",
                0x02 to "SmartGuard beendet: Alarm",
                0x03 to "SmartGuard beendet: zu lange in Sicherheitsbasal",
                0x04 to "SmartGuard beendet: hoher SG",
            ),
        )
    }
}
