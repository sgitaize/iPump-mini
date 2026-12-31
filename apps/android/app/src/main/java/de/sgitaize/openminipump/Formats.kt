// SPDX-License-Identifier: GPL-3.0-or-later
// Dates in the language of the app and the texts of the supply card (separate from the view so
// they can be tested).
package de.sgitaize.openminipump

import android.text.format.DateFormat
import de.sgitaize.minimedkit.BatteryOutlook
import de.sgitaize.minimedkit.PumpBatteryLevel
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.time.temporal.ChronoUnit
import java.time.temporal.TemporalAccessor
import kotlin.math.roundToInt

object Formats {
    /** Date in the order the language uses; [skeleton] as in ICU ("EEEdMMM"). */
    fun date(t: TemporalAccessor, skeleton: String): String {
        val locale = L10n.locale
        // "B" (day period in words) is unknown to java.time.
        val pattern = DateFormat.getBestDateTimePattern(locale, skeleton).replace('B', 'a').replace('b', 'a')
            // Always "Di.", not "Di" in some patterns and "Di." in others.
            .let { if (it.all { c -> c == 'c' }) it else it.replace('c', 'E') }
        return DateTimeFormatter.ofPattern(pattern, locale).format(t)
    }

    fun date(t: Instant, skeleton: String): String = date(t.atZone(ZoneId.systemDefault()), skeleton)
    fun time(t: LocalTime): String = DateTimeFormatter.ofLocalizedTime(FormatStyle.SHORT).withLocale(L10n.locale).format(t)
    fun time(t: Instant): String = time(t.atZone(ZoneId.systemDefault()).toLocalTime())

    /** "31. Dezember 2026" */
    fun longDay(t: Instant): String =
        DateTimeFormatter.ofLocalizedDate(FormatStyle.LONG).withLocale(L10n.locale).format(t.atZone(ZoneId.systemDefault()))

    /** "gestern", "vor 3 Stunden"; never in the future. */
    fun relative(t: Instant, now: Instant): String = android.text.format.DateUtils.getRelativeTimeSpanString(
        minOf(t, now).toEpochMilli(), now.toEpochMilli(), android.text.format.DateUtils.MINUTE_IN_MILLIS,
    ).toString()
}

object SupplyFormat {
    /** "So. 14 Uhr" (hours) or with minutes ("Mi. 10:34") for exact times. */
    fun day(date: Instant, minutes: Boolean = false): String {
        // German ("Do., 06 Uhr") and English ("Thu, 6 AM") mark a bare hour as a time. In the other
        // languages it would read like a day of the month ("jue, 6"), so they get "6:00".
        val bareHour = !minutes && (L10n.code == "de" || L10n.code == "en")
        val t = date.atZone(ZoneId.systemDefault())
        return Formats.date(if (minutes) t else t.truncatedTo(ChronoUnit.HOURS), if (bareHour) "EEEj" else "EEEjmm")
    }

    /** "± 3 h" style half width of the range. */
    fun margin(seconds: Double): String {
        val minutes = (seconds / 60).roundToInt()
        return when {
            minutes < 90 -> L10n.tr("%d min", maxOf(5, (minutes + 2) / 5 * 5))
            minutes < 48 * 60 -> L10n.tr("%d h", (minutes / 60.0).roundToInt())
            else -> L10n.tr("%d T", (minutes / 1440.0).roundToInt())
        }
    }

    private fun confidence(c: Double): String =
        if (c >= 0.7) L10n.tr("ziemlich sicher") else if (c >= 0.4) L10n.tr("ungefähr") else L10n.tr("noch unsicher")

    /** Main line of a row, e.g. "reicht bis ca. So. 14 Uhr (± 3 h)". */
    fun line(outcome: SupplyOutcome): String = when (outcome) {
        SupplyOutcome.NoData -> L10n.tr("Noch keine Werte")
        is SupplyOutcome.Learning -> L10n.tr("lernt noch (%s von %d Tagen)", L10n.number(outcome.days, 1), outcome.needed.toInt())
        is SupplyOutcome.Ready -> {
            val e = outcome.prediction.empty
            when {
                e == null -> L10n.tr("reicht mehr als 30 Tage")
                outcome.prediction.current <= 0 -> L10n.tr("Reservoir ist leer")
                else -> L10n.tr("reicht bis ca. %s (± %s)", day(e.date), margin(e.margin))
            }
        }
    }

    /** Second line: alarm threshold and confidence. */
    fun detail(outcome: SupplyOutcome): String? {
        val p = (outcome as? SupplyOutcome.Ready)?.prediction ?: return null
        val limit = Units.insulin(SupplyForecaster.ALARM_THRESHOLD, 0)
        val alarm = p.alarm?.let {
            if (it.date <= p.basis) L10n.tr("Unter %s erreicht", limit) else L10n.tr("Unter %s ca. %s", limit, day(it.date))
        }
        return listOfNotNull(alarm, confidence(p.confidence)).joinToString(" · ")
    }
}

/** Texts of the battery row. */
object BatteryFormat {
    private fun localDay(t: Instant): LocalDate = t.atZone(ZoneId.systemDefault()).toLocalDate()

    /** "Hoch, seit gestern" */
    fun level(level: PumpBatteryLevel, since: Instant?, now: Instant): String {
        val name = L10n.tr(level.title)
        if (since == null) return name
        val days = ChronoUnit.DAYS.between(localDay(since), localDay(now)).toInt()
        return when {
            days <= 0 -> L10n.tr("%s, seit heute", name)
            days == 1 -> L10n.tr("%s, seit gestern", name)
            else -> L10n.tr("%s, seit %d Tagen", name, days)
        }
    }

    /** "Wird etwa zwischen Di. und Fr. schwach"; weeks ahead with dates, weekdays would be ambiguous. */
    fun outlook(o: BatteryOutlook, now: Instant): String = when (val s = o.state) {
        BatteryOutlook.State.Replace -> L10n.tr("Bald wechseln")
        BatteryOutlook.State.Learning -> L10n.tr("Eine Schätzung gibt es ab der nächsten Batterie")
        is BatteryOutlook.State.LowAt -> {
            val far = Duration.between(now, s.latest).seconds > 6 * 86400
            fun text(d: Instant) = Formats.date(d, if (far) "dMMMM" else "EEE")
            if (localDay(s.earliest) == localDay(s.latest)) L10n.tr("Wird etwa ab %s schwach", text(s.date))
            else L10n.tr("Wird etwa zwischen %s und %s schwach", text(s.earliest), text(s.latest))
        }
    }

    fun basis(o: BatteryOutlook): String? = listOfNotNull(
        if (o.state is BatteryOutlook.State.LowAt) {
            if (o.batteries == 1) L10n.tr("Geschätzt aus deiner letzten Batterie.")
            else L10n.tr("Geschätzt aus deinen letzten %d Batterien.", o.batteries)
        } else null,
        o.inserted?.let { L10n.tr("Eingesetzt am %s", Formats.date(it, "EEEdM")) },
    ).joinToString(" ").ifEmpty { null }
}
