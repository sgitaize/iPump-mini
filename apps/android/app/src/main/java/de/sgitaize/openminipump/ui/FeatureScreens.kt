// SPDX-License-Identifier: GPL-3.0-or-later
// Settings › Functions and Settings › Reminders.
package de.sgitaize.openminipump.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import de.sgitaize.minimedkit.MealSensitivity
import de.sgitaize.openminipump.AppModel
import de.sgitaize.openminipump.Feature
import de.sgitaize.openminipump.L10n
import de.sgitaize.openminipump.alarms.ReminderKind
import de.sgitaize.openminipump.alarms.Reminders
import de.sgitaize.openminipump.alarms.WeekReminder
import de.sgitaize.openminipump.alarms.isOn
import de.sgitaize.openminipump.alarms.set
import de.sgitaize.openminipump.isOn
import de.sgitaize.openminipump.mealSensitivity
import de.sgitaize.openminipump.set
import java.time.DayOfWeek
import java.time.format.TextStyle
import java.time.temporal.WeekFields

/** Page of settings: scrolling column that follows every change of a setting. */
@Composable
fun SettingsPage(model: AppModel, title: String, back: () -> Unit, content: @Composable ColumnScope.() -> Unit) {
    val version by model.prefs.version.collectAsState()
    ScreenScaffold(title, back) { modifier ->
        @Suppress("UNUSED_VARIABLE") val v = version // re-read prefs on change
        Column(modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, bottom = 24.dp), content = content)
    }
}

/** Switch of one function. [warning]: estimates can mislead, so switching them on needs an explicit confirmation. */
@Composable
private fun FeatureRow(model: AppModel, feature: Feature, title: String, text: String, warning: Pair<String, String>? = null) {
    var asks by remember { mutableStateOf(false) }
    SwitchRow(title, model.prefs.isOn(feature), text) { on -> if (on && warning != null) asks = true else model.prefs.set(feature, on) }
    if (asks && warning != null) AlertDialog(
        onDismissRequest = { asks = false },
        title = { Text(warning.first) },
        text = { Text(warning.second, Modifier.verticalScroll(rememberScrollState())) },
        confirmButton = { TextButton({ asks = false; model.prefs.set(feature, true) }) { Text(tr("Verstanden, einschalten")) } },
        dismissButton = { TextButton({ asks = false }) { Text(tr("Abbrechen")) } },
    )
}

@Composable
private fun NotificationsOff(model: AppModel) {
    if (!model.alarms.notificationsAllowed) Caption(tr("Mitteilungen sind in den Einstellungen deines Handys ausgeschaltet."), warningText())
}

@Composable
fun FeaturesScreen(model: AppModel, back: () -> Unit) = SettingsPage(model, tr("Funktionen"), back) {
    val prefs = model.prefs
    SectionHeader(tr("Sicherheit"))
    CardBox {
        FeatureRow(model, Feature.OUT_OF_RANGE, tr("Unter 50 und über 400"),
            tr("Zeigt „< 50“ oder „> 400“, wenn die Pumpe keinen genauen Wert mehr anzeigt. Dann kommt auch der Alarm „Dringend niedrig“ oder „Hoch“."))
        if (!prefs.isOn(Feature.OUT_OF_RANGE)) {
            Caption(tr("Wenn du das ausschaltest, bleibt unter 50 der letzte Wert stehen und der Alarm „Dringend niedrig“ kommt nicht."), warningText())
        }
    }
    SectionHeader(tr("Auf der Seite Ausblick"))
    CardBox {
        FeatureRow(model, Feature.BATTERY_ESTIMATE, tr("Batterie-Schätzung"), tr("Zeigt, wann die Batterie der Pumpe etwa schwach wird."))
        FeatureRow(model, Feature.STATISTICS, tr("Statistik"), tr("Zeit im Zielbereich, Mittelwert, Insulin und dein typischer Tag."))
        FeatureRow(model, Feature.PUMP_MESSAGES, tr("Meldungen der Pumpe"), tr("Alle Alarme und Hinweise der Pumpe zum Nachlesen."))
    }
    SectionHeader(tr("Hinweise"))
    CardBox {
        FeatureRow(model, Feature.MEAL_HINT, tr("Essen vergessen"), tr("Meldet sich, wenn dein Wert wie nach dem Essen steigt, aber keine Kohlenhydrate eingegeben sind."),
            tr("„Essen vergessen“ einschalten?") to tr("Der Hinweis ist eine Schätzung. Er kann falsch sein oder ganz ausbleiben. Gib nie Insulin ab, nur weil er kommt. Sieh immer erst auf deiner Pumpe nach, was wirklich eingegeben ist, und miss im Zweifel deinen Blutzucker. Die App ist kein Medizinprodukt."))
        if (prefs.isOn(Feature.MEAL_HINT)) {
            ChoiceRow(tr("Empfindlichkeit"), listOf(MealSensitivity.LOW to tr("Niedrig"), MealSensitivity.MEDIUM to tr("Mittel"), MealSensitivity.HIGH to tr("Hoch"),
                MealSensitivity.VERY_HIGH to tr("Sehr hoch")), prefs.mealSensitivity) { prefs.mealSensitivity = it }
            NotificationsOff(model)
            Caption(tr("Du bekommst höchstens alle 2 Stunden einen Hinweis, nie einen Vorschlag für eine Dosis. Die App kann sich irren, zum Beispiel bei Stress oder fettem Essen. Je höher die Empfindlichkeit, desto früher kommt der Hinweis, aber desto öfter ist er falsch."))
        }
    }
    CardBox(Modifier.padding(top = 12.dp)) {
        FeatureRow(model, Feature.WEEK_REVIEW, tr("Wochenrückblick"), tr("Einmal pro Woche eine Mitteilung: wie lange du im Zielbereich warst und wie es in der Woche davor war."))
        if (prefs.isOn(Feature.WEEK_REVIEW)) {
            val locale = L10n.locale
            // In the order of the language: Monday first in German, Sunday first in English.
            val first = WeekFields.of(locale).firstDayOfWeek
            ChoiceRow(tr("Tag"), (0L..6L).map { first.plus(it) }.map { it to it.getDisplayName(TextStyle.FULL_STANDALONE, locale) }, WeekReminder.weekday(prefs)) { d: DayOfWeek ->
                prefs.setInt(WeekReminder.WEEKDAY, d.value)
                model.planReminders()
            }
            HourRow(tr("Uhrzeit"), WeekReminder.hour(prefs)) { prefs.setInt(WeekReminder.HOUR, it); model.planReminders() }
            NotificationsOff(model)
        }
    }
    val week = prefs.isOn(Feature.WEEK_REVIEW)
    androidx.compose.runtime.LaunchedEffect(week) { model.planReminders() }
    SectionHeader(tr("Bericht"))
    CardBox {
        FeatureRow(model, Feature.REPORT, tr("Bericht für den Arzttermin"), tr("Erstellt aus deinen Werten eine Seite als PDF. Du findest ihn in der Statistik."))
    }
    SectionHeader(tr("Vorschau"))
    CardBox {
        FeatureRow(model, Feature.FORECAST, tr("30-Minuten-Prognose"), tr("Zeigt im Verlauf gestrichelt, wo dein Wert in 30 Minuten etwa sein wird. Löst keine Alarme aus."),
            tr("Prognose einschalten?") to tr("Die Prognose ist eine Schätzung und kann deutlich falsch sein. Sie weiß zum Beispiel nichts von Sport oder von Essen, das du nicht eingegeben hast. Entscheide damit nie über Insulin, Essen oder die Behandlung einer Unterzuckerung. Maßgeblich ist immer deine Pumpe, im Zweifel miss deinen Blutzucker. Die App ist kein Medizinprodukt."))
        Caption(tr(FORECAST_NOTE))
    }
}

@Composable
fun RemindersScreen(model: AppModel, back: () -> Unit) = SettingsPage(model, tr("Erinnerungen"), back) {
    val prefs = model.prefs
    val setDays = Reminders.setDays(prefs)
    @Composable
    fun row(kind: ReminderKind, detail: String) = SwitchRow(kind.title, prefs.isOn(kind), detail) { prefs.set(kind, it); model.planReminders() }
    fun set(key: String, value: Int) { prefs.setInt(key, value); model.planReminders() }
    CardBox {
        row(ReminderKind.SENSOR, tr("24 und 3 Stunden vorher"))
        row(ReminderKind.INFUSION_SET, tr("Am %d. Tag um 20 Uhr", setDays))
        if (prefs.isOn(ReminderKind.INFUSION_SET)) Stepper(tr("Wechsel alle %d Tage", setDays), setDays, 2, 7, 1) { set(Reminders.SET_DAYS, it) }
        row(ReminderKind.RESERVOIR, tr("Abends, wenn es über Nacht leer wird"))
        row(ReminderKind.BATTERY, tr("Sobald die Batterie der Pumpe schwach ist"))
        if (Reminders.activeCount(prefs) > 0) NotificationsOff(model)
        Caption(tr("Die App erkennt den Katheterwechsel daran, dass das Reservoir wieder voller ist. Wechselst du nur den Katheter, merkt sie das nicht. Achte weiter auf die Alarme der Pumpe."))
    }
    SectionHeader(tr("Ruhezeit"))
    CardBox {
        val quiet = Reminders.quiet(prefs)
        HourRow(tr("Ruhezeit ab"), quiet.from) { set(Reminders.QUIET_FROM, it) }
        HourRow(tr("Ruhezeit bis"), quiet.to) { set(Reminders.QUIET_TO, it) }
        Caption(tr("In der Ruhezeit kommen keine Erinnerungen. Du bekommst sie danach, oder schon vorher, wenn es danach zu spät wäre. Wenn du keine Ruhezeit willst, stell beide Uhrzeiten gleich ein."))
    }
}
