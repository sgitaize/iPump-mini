// SPDX-License-Identifier: GPL-3.0-or-later
// Optional functions of the app, each with its own switch (Settings › Functions).
package de.sgitaize.openminipump

import de.sgitaize.minimedkit.MealSensitivity
import java.time.Instant
import java.time.ZoneId

/** Notifications and research are off until the user turns them on. */
enum class Feature(val key: String, val onByDefault: Boolean) {
    /** "< 50" / "> 400" instead of the last value, plus the low alarm for it. */
    OUT_OF_RANGE("feature.outOfRange", true),
    BATTERY_ESTIMATE("feature.batteryEstimate", true),
    STATISTICS("feature.statistics", true),
    REPORT("feature.report", true),

    /** Notification once a week, see `WeekReminder`. */
    WEEK_REVIEW("feature.weekReview", false),
    PUMP_MESSAGES("feature.pumpMessages", true),
    MEAL_HINT("feature.mealHint", false),

    /** Research, see `GlucoseForecast`: never feeds an alarm. */
    FORECAST("feature.forecast", false),
}

fun Prefs.isOn(f: Feature): Boolean = sp.getBoolean(f.key, f.onByDefault)

fun Prefs.set(f: Feature, on: Boolean) {
    sp.edit().putBoolean(f.key, on).apply()
    changed()
}

var Prefs.mealSensitivity: MealSensitivity
    get() = sp.getInt("mealSensitivity", 0).let { v -> MealSensitivity.entries.firstOrNull { it.percent == v } } ?: MealSensitivity.MEDIUM
    set(v) {
        sp.edit().putInt("mealSensitivity", v.percent).apply()
        changed()
    }

/** Hours of the day (0–23) without notifications; equal values mean none. */
data class QuietHours(val from: Int, val to: Int) {
    fun contains(date: Instant, zone: ZoneId = ZoneId.systemDefault()): Boolean {
        if (from == to) return false
        val hour = date.atZone(zone).hour
        return if (from < to) hour in from until to else hour >= from || hour < to
    }

    /** Moves [date] to the end of the quiet hours, if it falls into them. */
    fun after(date: Instant, zone: ZoneId = ZoneId.systemDefault()): Instant {
        if (!contains(date, zone)) return date
        val end = date.atZone(zone).toLocalDate().atTime(to, 0).atZone(zone)
        return (if (end.toInstant() <= date) end.plusDays(1) else end).toInstant()
    }

    /** Moves [date] to just before the quiet hours, if it falls into them. */
    fun before(date: Instant, zone: ZoneId = ZoneId.systemDefault()): Instant {
        if (!contains(date, zone)) return date
        val start = date.atZone(zone).toLocalDate().atTime(from, 0).atZone(zone)
        return (if (start.toInstant() > date) start.minusDays(1) else start).toInstant().minusSeconds(60)
    }
}

/**
 * Marker values for "below 50" and "above 400", where the pump sends no number. Real values are
 * 40–400 (`DataStore.PLAUSIBLE_RANGE`), so they cannot be confused. Display only: never stored,
 * uploaded or evaluated as a glucose value.
 */
object OutOfRange {
    const val BELOW = 39
    const val ABOVE = 401

    fun marker(sensorMessageState: Int): Int? = when (sensorMessageState) {
        0x09 -> BELOW
        0x0A -> ABOVE
        else -> null
    }

    fun isMarker(mgdl: Int): Boolean = mgdl == BELOW || mgdl == ABOVE
}
