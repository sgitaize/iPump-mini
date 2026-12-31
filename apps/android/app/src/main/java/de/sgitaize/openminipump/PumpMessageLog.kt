// SPDX-License-Identifier: GPL-3.0-or-later
// Log of the pump's own messages and the texts for their details.
package de.sgitaize.openminipump

import de.sgitaize.minimedkit.PumpAlarmCategory
import de.sgitaize.minimedkit.PumpAlarmDetail
import de.sgitaize.minimedkit.PumpMessage
import java.time.Duration
import java.time.Instant
import java.time.LocalTime

object PumpMessageLog {
    private val RETENTION: Duration = Duration.ofDays(30)
    private const val MAX_MESSAGES = 500

    /** The log with messages from a history read added (deduplicated by sequence number); null if nothing is new. */
    fun merge(incoming: List<PumpMessage>, log: List<PumpMessage>, now: Instant): List<PumpMessage>? {
        val known = log.map { it.id }.toSet()
        val oldest = now.minus(RETENTION)
        val new = incoming.filter { it.id !in known && it.date >= oldest }
        if (new.isEmpty()) return null
        return (log + new).filter { it.date >= oldest }.sortedWith(compareBy({ it.date }, { it.id })).takeLast(MAX_MESSAGES)
    }

    /** One alert as the user sees it: the pump writes it again when its state changes. */
    data class Entry(val message: PumpMessage, val confirmedAt: Instant?)

    /** Newest first. */
    fun entries(log: List<PumpMessage>): List<Entry> {
        val out = mutableListOf<Entry>()
        val open = mutableMapOf<Int, Int>()
        for (m in log) {
            val alert = m.alertId
            val i = alert?.let { open[it] }
            if (i != null && out[i].message.code == m.code && Duration.between(out[i].message.date, m.date).seconds < 86400) {
                if (m.isConfirmed && out[i].confirmedAt == null) out[i] = out[i].copy(confirmedAt = m.date)
                continue
            }
            out += Entry(m, if (m.isConfirmed) m.date else null)
            if (alert != null) open[alert] = out.size - 1
        }
        return out.reversed()
    }

    /** Latest sensor alert of the last hours, for more than "sensor problem". */
    fun latestSensorAlert(log: List<PumpMessage>, now: Instant): PumpMessage? = log.lastOrNull {
        it.source == PumpMessage.Source.ALERT && it.category == PumpAlarmCategory.SENSOR && Duration.between(it.date, now).seconds < 3 * 3600
    }
}

object PumpMessageText {
    private fun tr(german: String, vararg args: Any) = L10n.tr(german, *args)

    fun title(m: PumpMessage): String = L10n.tr(m.title)

    /** Decimal, as the pump and its manual write it. */
    fun code(m: PumpMessage): String = tr("Code %d", m.code)

    fun duration(minutes: Int): String = when {
        minutes < 60 -> tr("%d min", minutes)
        minutes % 60 == 0 -> tr("%d h", minutes / 60)
        else -> tr("%d h %d min", minutes / 60, minutes % 60)
    }

    private fun time(minuteOfDay: Int): String = Formats.time(LocalTime.of(minuteOfDay / 60, minuteOfDay % 60))

    fun detail(d: PumpAlarmDetail, mmol: Boolean): String {
        fun glucose(v: Int) = Units.format(v, mmol) + " " + Units.label(mmol)
        return when (d) {
            is PumpAlarmDetail.At -> tr("Zeitpunkt: %s", time(d.minuteOfDay))
            is PumpAlarmDetail.Glucose -> tr("Sensorwert %s", glucose(d.mgdl))
            is PumpAlarmDetail.GlucoseSuspended -> tr("Sensorwert %s, Zeitpunkt %s", glucose(d.mgdl), time(d.minuteOfDay))
            is PumpAlarmDetail.UnitsLeft -> tr("Noch %s im Reservoir", Units.insulin(d.units, 0))
            is PumpAlarmDetail.UnitsDelivered -> tr("%s abgegeben", Units.insulin(d.units, 2))
            is PumpAlarmDetail.BolusStopped -> tr("%s von %s abgegeben", Units.insulin(d.delivered, 2), Units.insulin(d.programmed, 2))
            is PumpAlarmDetail.ReservoirLasts -> tr("Reservoir reicht noch %s", duration(d.minutes))
            is PumpAlarmDetail.SetAge -> tr("Letzter Katheterwechsel vor %d Tagen", d.days)
            is PumpAlarmDetail.Wait -> if (d.atMost) tr("Dauert bis zu %s", duration(d.minutes)) else tr("Dauert etwa %s", duration(d.minutes))
            is PumpAlarmDetail.ValuesUntil -> tr("Sensorwerte nur noch bis %s", time(d.minuteOfDay))
            PumpAlarmDetail.DeliverySuspended -> tr("Die Insulinabgabe ist gestoppt")
            is PumpAlarmDetail.Subtype -> tr("Unterart %d (Bedeutung noch nicht bekannt)", d.number)
        }
    }

    /** What the pump's documentation says about the alert, if it helps. */
    private fun advice(m: PumpMessage): String? = if (m.source != PumpMessage.Source.ALERT) null else when (m.code) {
        0x321 -> tr("Gerade kommen keine Sensorwerte. Warte, bis sich die Pumpe meldet.")
        0x346 -> tr("Sensorwerte können bis zu 2 Stunden fehlen.")
        0x31B -> tr("Verbindung zwischen Transmitter und Sensor prüfen.")
        0x30D -> tr("Abstand zu anderen elektronischen Geräten halten. Die Signalsuche dauert bis zu 15 Minuten.")
        0x335, 0x336 -> tr("Zeitgrenze der automatischen Abgabe erreicht. Blutzucker messen und in die Pumpe eingeben.")
        else -> null
    }

    /** Detail and advice in one line, null if the title already says everything. */
    fun explanation(m: PumpMessage, mmol: Boolean): String? =
        listOfNotNull(m.detail?.let { detail(it, mmol) + "." }, advice(m)).joinToString(" ").ifEmpty { null }
}
