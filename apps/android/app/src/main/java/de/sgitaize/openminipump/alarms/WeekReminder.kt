// SPDX-License-Identifier: GPL-3.0-or-later
// The weekly review as a notification, with the figures of the moment it comes.
package de.sgitaize.openminipump.alarms

import android.content.Context
import de.sgitaize.minimedkit.WeekReview
import de.sgitaize.openminipump.AppModel
import de.sgitaize.openminipump.Feature
import de.sgitaize.openminipump.L10n
import de.sgitaize.openminipump.Prefs
import de.sgitaize.openminipump.isOn
import java.time.DayOfWeek
import java.time.Instant
import java.time.ZoneId
import java.time.temporal.TemporalAdjusters

object WeekReminder {
    const val ID = "weekReview"
    const val WEEKDAY = "weekReview.weekday"
    const val HOUR = "weekReview.hour"

    fun weekday(prefs: Prefs): DayOfWeek = DayOfWeek.of(prefs.sp.getInt(WEEKDAY, DayOfWeek.SUNDAY.value))
    fun hour(prefs: Prefs): Int = prefs.sp.getInt(HOUR, 18)

    /** The next review after [now]. */
    fun next(weekday: DayOfWeek, hour: Int, now: Instant, zone: ZoneId = ZoneId.systemDefault()): Instant {
        val at = now.atZone(zone).toLocalDate().with(TemporalAdjusters.nextOrSame(weekday)).atTime(hour, 0).atZone(zone)
        return (if (at.toInstant() > now) at else at.plusWeeks(1)).toInstant()
    }

    fun text(review: WeekReview?): String {
        if (review == null || review.statistics.coverage < 50) return L10n.tr("Tippe hier, um deine Woche anzusehen.")
        val p = review.previous ?: return L10n.tr("Du warst %d %% der Zeit im Zielbereich.", review.statistics.inRange)
        return L10n.tr("Du warst %d %% der Zeit im Zielbereich, letzte Woche waren es %d %%.", review.statistics.inRange, p.inRange)
    }

    /** Called after every pump update, at the start and when the settings change. */
    fun update(context: Context, model: AppModel, now: Instant = Instant.now()) {
        if (model.demo) return
        if (model.prefs.isOn(Feature.WEEK_REVIEW)) Scheduler.schedule(context, ID, next(weekday(model.prefs), hour(model.prefs), now))
        else Scheduler.cancel(context, ID)
    }

    fun fire(context: Context, model: AppModel, now: Instant = Instant.now()) {
        if (!model.prefs.isOn(Feature.WEEK_REVIEW)) return
        // The store keeps 14 days, the comparison needs up to 13.
        val review = WeekReview.of(model.store.readings.value, model.prefs.low, model.prefs.high, now)
        model.alarms.remind(ID, L10n.tr("Deine Woche"), text(review), AlarmEngine.openApp(context, week = now))
        update(context, model, now)
    }
}
