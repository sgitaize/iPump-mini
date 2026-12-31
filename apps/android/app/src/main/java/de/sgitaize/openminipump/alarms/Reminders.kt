// SPDX-License-Identifier: GPL-3.0-or-later
// Quiet reminders before something runs out. They are planned with the alarm manager, so they
// also come if the app is not running; every pump update plans them again.
package de.sgitaize.openminipump.alarms

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import de.sgitaize.minimedkit.PumpBatteryLevel
import de.sgitaize.openminipump.AppModel
import de.sgitaize.openminipump.L10n
import de.sgitaize.openminipump.OpenMinipumpApp
import de.sgitaize.openminipump.Prefs
import de.sgitaize.openminipump.QuietHours
import de.sgitaize.openminipump.SupplyForecaster
import de.sgitaize.openminipump.SupplyFormat
import de.sgitaize.openminipump.SupplyOutcome
import de.sgitaize.openminipump.SupplySample
import java.time.Instant
import java.time.ZoneId

enum class ReminderKind(val key: String) {
    SENSOR("reminder.sensor"), INFUSION_SET("reminder.infusionSet"), RESERVOIR("reminder.reservoir"), BATTERY("reminder.battery");

    val title: String
        get() = when (this) {
            SENSOR -> L10n.tr("Sensor läuft ab")
            INFUSION_SET -> L10n.tr("Katheter wechseln")
            RESERVOIR -> L10n.tr("Reservoir reicht nicht")
            BATTERY -> L10n.tr("Batterie schwach")
        }
}

data class Reminder(val id: String, val date: Instant, val title: String, val body: String)

/** Decides what to remind of and when. Pure logic, no notifications. */
class ReminderPlan(
    private val now: Instant,
    private val enabled: Set<ReminderKind>,
    private val quiet: QuietHours,
    private val setDays: Int = 3,
    private val zone: ZoneId = ZoneId.systemDefault(),
) {
    /** 20:00 of the same day: reminders for the coming night and for the infusion set. */
    private fun evening(date: Instant) = date.atZone(zone).toLocalDate().atTime(EVENING_HOUR, 0).atZone(zone)

    fun sensor(end: Instant?): List<Reminder> {
        if (ReminderKind.SENSOR !in enabled || end == null) return emptyList()
        val body = L10n.tr("Dein Sensor läuft am %s ab.", SupplyFormat.day(end, minutes = true))
        return listOf(24, 3).mapNotNull { hours ->
            val wanted = end.minusSeconds(hours * 3600L)
            var date = quiet.after(wanted, zone)
            // Waiting until the morning would be too late: the evening before instead.
            if (date >= end.minusSeconds(3600)) date = quiet.before(wanted, zone)
            if (date > now) Reminder("reminder.sensor.$hours", date, L10n.tr("Sensor läuft bald ab"), body) else null
        }
    }

    fun infusionSet(lastChange: Instant?): List<Reminder> {
        if (ReminderKind.INFUSION_SET !in enabled || lastChange == null) return emptyList()
        val due = lastChange.plusSeconds(setDays * 86400L)
        val evening = evening(due)
        val date = quiet.after((if (evening.toInstant() > due) evening.minusDays(1) else evening).toInstant(), zone)
        if (date <= now) return emptyList()
        return listOf(Reminder("reminder.infusionSet", date, L10n.tr("Katheter wechseln"),
            L10n.tr("Letzter Wechsel am %s (am Reservoir erkannt).", SupplyFormat.day(lastChange))))
    }

    /** The reservoir will probably be empty before the next morning: say so in the evening. */
    fun reservoir(outcome: SupplyOutcome): List<Reminder> {
        val p = (outcome as? SupplyOutcome.Ready)?.prediction ?: return emptyList()
        val empty = p.empty ?: return emptyList()
        if (ReminderKind.RESERVOIR !in enabled || p.current <= 0) return emptyList()
        val today = evening(now)
        val evening = (if (today.toInstant() <= now) today.plusDays(1) else today).toInstant()
        val date = quiet.before(evening, zone)
        if (date <= now || empty.earliest >= evening.plusSeconds(12 * 3600) || empty.latest <= date) return emptyList()
        return listOf(Reminder("reminder.reservoir", date, L10n.tr("Reservoir reicht nicht bis morgen"),
            L10n.tr("Es ist voraussichtlich am %s leer.", SupplyFormat.day(empty.date))))
    }

    /** Once per battery, as soon as the pump reports "low". */
    fun battery(level: PumpBatteryLevel?): Reminder? {
        if (ReminderKind.BATTERY !in enabled || level == null || level > PumpBatteryLevel.LOW) return null
        return Reminder("reminder.battery", quiet.after(now.plusSeconds(5), zone), L10n.tr("Pumpenbatterie schwach"), L10n.tr("Bald eine neue Batterie einsetzen."))
    }

    companion object {
        private const val EVENING_HOUR = 20

        /** Last reservoir change: the level rose by more than 10 units. */
        fun lastSetChange(history: List<SupplySample>): Instant? =
            history.filter { it.reservoir != null }.zipWithNext().lastOrNull { (a, b) -> b.reservoir!! > a.reservoir!! + 10 }?.second?.date
    }
}

fun Prefs.isOn(kind: ReminderKind): Boolean = sp.getBoolean(kind.key, false)

fun Prefs.set(kind: ReminderKind, on: Boolean) {
    sp.edit().putBoolean(kind.key, on).apply()
    changed()
}

object Reminders {
    const val SET_DAYS = "reminder.setDays"
    const val QUIET_FROM = "reminder.quietFrom"
    const val QUIET_TO = "reminder.quietTo"
    private const val PLANNED = "reminder.planned"
    private const val BATTERY_DONE = "reminder.battery.done"
    private val ids = listOf("reminder.sensor.24", "reminder.sensor.3", "reminder.infusionSet", "reminder.reservoir")

    fun quiet(prefs: Prefs) = QuietHours(prefs.sp.getInt(QUIET_FROM, 22), prefs.sp.getInt(QUIET_TO, 7))
    fun setDays(prefs: Prefs) = prefs.sp.getInt(SET_DAYS, 3)
    fun activeCount(prefs: Prefs) = ReminderKind.entries.count { prefs.isOn(it) }

    /** Called after every pump update, at the start and when the settings change. */
    fun update(context: Context, model: AppModel, now: Instant = Instant.now()) {
        if (model.demo) return
        val prefs = model.prefs
        val store = model.store
        val enabled = ReminderKind.entries.filter { prefs.isOn(it) }.toSet()
        if (enabled.isEmpty() && !prefs.sp.getBoolean(PLANNED, false)) return
        prefs.sp.edit().putBoolean(PLANNED, enabled.isNotEmpty()).apply()
        val plan = ReminderPlan(now, enabled, quiet(prefs), setDays(prefs))

        val due = plan.sensor(store.snapshot.value.sensorEnd) +
            plan.infusionSet(ReminderPlan.lastSetChange(store.supplyHistory.value)) +
            if (ReminderKind.RESERVOIR in enabled) plan.reservoir(SupplyForecaster().forecast(store.supplyHistory.value, now)) else emptyList()
        for (id in ids) {
            val reminder = due.firstOrNull { it.id == id }
            if (reminder == null) Scheduler.cancel(context, id) else schedule(context, reminder)
        }

        // The battery reminder has no date of its own: remember that it was given.
        val percent = store.snapshot.value.pumpBatteryPercent
        val battery = plan.battery(percent?.let { PumpBatteryLevel.of(it) })
        if (battery != null) {
            if (!prefs.sp.getBoolean(BATTERY_DONE, false)) {
                schedule(context, battery)
                prefs.sp.edit().putBoolean(BATTERY_DONE, true).apply()
            }
        } else if (ReminderKind.BATTERY !in enabled || (percent ?: 0) > PumpBatteryLevel.MEDIUM.percent) {
            // Re-arm with a fresh battery only; the step wavers between "medium" and "low".
            Scheduler.cancel(context, "reminder.battery")
            prefs.sp.edit().putBoolean(BATTERY_DONE, false).apply()
        }
    }

    private fun schedule(context: Context, r: Reminder) = Scheduler.schedule(context, r.id, r.date) { putExtra("title", r.title).putExtra("body", r.body) }
}

/** Notifications at a set time. The system may delay them by some minutes to save battery. */
object Scheduler {
    private fun intent(context: Context, id: String) =
        Intent(context, ReminderReceiver::class.java).setData(Uri.fromParts("reminder", id, null))

    fun schedule(context: Context, id: String, at: Instant, extras: Intent.() -> Intent = { this }) {
        val pending = PendingIntent.getBroadcast(context, 0, intent(context, id).extras(), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        context.getSystemService(AlarmManager::class.java).setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at.toEpochMilli(), pending)
    }

    fun cancel(context: Context, id: String) {
        val pending = PendingIntent.getBroadcast(context, 0, intent(context, id), PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE) ?: return
        context.getSystemService(AlarmManager::class.java).cancel(pending)
        pending.cancel()
    }
}

class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val id = intent.data?.schemeSpecificPart ?: return
        val model = OpenMinipumpApp.model(context)
        if (model.demo) return
        if (id == WeekReminder.ID) return WeekReminder.fire(context, model)
        model.alarms.remind(id, intent.getStringExtra("title") ?: return, intent.getStringExtra("body") ?: "")
    }
}
