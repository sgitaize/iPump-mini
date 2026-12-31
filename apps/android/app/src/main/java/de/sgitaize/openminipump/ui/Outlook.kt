// SPDX-License-Identifier: GPL-3.0-or-later
// Second page of the main screen ("Ausblick"): supplies, statistics, patterns, pump messages.
package de.sgitaize.openminipump.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowCircleDown
import androidx.compose.material.icons.filled.ArrowCircleUp
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.Battery0Bar
import androidx.compose.material.icons.filled.Battery2Bar
import androidx.compose.material.icons.filled.Battery4Bar
import androidx.compose.material.icons.filled.Battery5Bar
import androidx.compose.material.icons.filled.BatteryFull
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.PauseCircle
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.Report
import androidx.compose.material.icons.filled.Sensors
import androidx.compose.material.icons.filled.Shield
import androidx.compose.material.icons.filled.WaterDrop
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import de.sgitaize.minimedkit.BatteryModel
import de.sgitaize.minimedkit.GlucoseForecast
import de.sgitaize.minimedkit.GlucoseStatistics
import de.sgitaize.minimedkit.PumpAlarmCategory
import de.sgitaize.minimedkit.PumpAlarms
import de.sgitaize.minimedkit.PumpBatteryLevel
import de.sgitaize.minimedkit.PumpMessage
import de.sgitaize.openminipump.AppModel
import de.sgitaize.openminipump.BatteryFormat
import de.sgitaize.openminipump.Feature
import de.sgitaize.openminipump.Formats
import de.sgitaize.openminipump.PatternFinder
import de.sgitaize.openminipump.PatternHint
import de.sgitaize.openminipump.PumpMessageLog
import de.sgitaize.openminipump.PumpMessageText
import de.sgitaize.openminipump.SupplyForecaster
import de.sgitaize.openminipump.SupplyFormat
import de.sgitaize.openminipump.SupplyOutcome
import de.sgitaize.openminipump.Units
import de.sgitaize.openminipump.isOn
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.ZoneId
import kotlin.math.roundToInt

/** Everything on the outlook page that needs calculating: once per new value, off the main thread. */
class Outlook(val hints: List<PatternHint>, val reservoir: SupplyOutcome, val statistics: GlucoseStatistics?)

@Composable
fun rememberOutlook(model: AppModel): Outlook? {
    val readings by model.store.readings.collectAsState()
    val treatments by model.store.treatments.collectAsState()
    val supplies by model.store.supplyHistory.collectAsState()
    val low = model.prefs.low
    val high = model.prefs.high
    val outlook by produceState<Outlook?>(null, readings, treatments, supplies, low, high) {
        value = withContext(Dispatchers.Default) {
            val now = Instant.now()
            Outlook(
                PatternFinder(low, high).hints(readings, treatments, now), SupplyForecaster().forecast(supplies, now),
                GlucoseStatistics.of(readings, treatments, 14, low, high, now),
            )
        }
    }
    return outlook
}

private fun batteryIcon(level: PumpBatteryLevel): ImageVector = when (level) {
    PumpBatteryLevel.FULL -> Icons.Filled.BatteryFull
    PumpBatteryLevel.HIGH -> Icons.Filled.Battery5Bar
    PumpBatteryLevel.MEDIUM -> Icons.Filled.Battery4Bar
    PumpBatteryLevel.LOW -> Icons.Filled.Battery2Bar
    PumpBatteryLevel.EMPTY -> Icons.Filled.Battery0Bar
}

private fun hintIcon(h: PatternHint) = when (h.kind) {
    PatternHint.Kind.LOW -> Icons.Filled.ArrowCircleDown
    PatternHint.Kind.HIGH -> Icons.Filled.ArrowCircleUp
    PatternHint.Kind.RANGE_CHANGE -> Icons.Filled.BarChart
}

@Composable
private fun hintColor(h: PatternHint) = when (h.kind) {
    PatternHint.Kind.LOW -> LocalDesign.current.low
    PatternHint.Kind.HIGH -> LocalDesign.current.high
    PatternHint.Kind.RANGE_CHANGE -> MaterialTheme.colorScheme.onSurfaceVariant
}

/** Below the first page's chart: when supplies run out and the most important pattern, at a glance. */
@Composable
fun OutlookPreview(model: AppModel, outlook: Outlook?, now: Instant, open: () -> Unit) {
    val s by model.store.snapshot.collectAsState()
    val items = buildList {
        if (s.status?.reservoirAttached == true) when (val o = outlook?.reservoir) {
            is SupplyOutcome.Learning -> add(Icons.Filled.WaterDrop to tr("lernt"))
            is SupplyOutcome.Ready -> add(Icons.Filled.WaterDrop to (o.prediction.empty.let {
                if (it == null) tr("> 30 T") else if (o.prediction.current <= 0) tr("leer") else tr("bis %s", SupplyFormat.day(it.date))
            }))
            else -> {}
        }
        s.pumpBatteryPercent?.let(PumpBatteryLevel::of)?.let { add(batteryIcon(it) to tr(it.title)) }
        val end = s.sensorEnd
        if (size < 2 && end != null && end > now) add(Icons.Filled.Sensors to tr("bis %s", SupplyFormat.day(end)))
    }
    val hint = outlook?.hints?.firstOrNull()
    if (items.isEmpty() && hint == null) return
    CardBox(onClick = open) {
        Row(horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                for ((icon, text) in items) Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(icon, null, Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(text, Modifier.padding(start = 5.dp), style = MaterialTheme.typography.bodyMedium, maxLines = 1)
                }
            }
            Chevron()
        }
        hint?.let {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Icon(hintIcon(it), null, Modifier.size(18.dp), tint = hintColor(it))
                Text(it.message(model.prefs.unitMmol), Modifier.padding(start = 5.dp), style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

/** Estimated end of the reservoir, the battery step and the exact end of the sensor. */
@Composable
fun SupplyCard(model: AppModel, outlook: Outlook?, now: Instant) {
    val s by model.store.snapshot.collectAsState()
    val runs by model.store.batteryRuns.collectAsState()
    val hasReservoir = s.status?.reservoirAttached == true
    val percent = s.pumpBatteryPercent
    val end = s.sensorEnd
    if (!hasReservoir && percent == null && end == null) return
    CardBox {
        CardTitle(tr("Vorrat"), badge = tr("Beta"))
        if (hasReservoir) IconRow(Icons.Filled.WaterDrop) {
            Caption(tr("Reservoir"))
            outlook?.reservoir?.let {
                Medium(SupplyFormat.line(it))
                SupplyFormat.detail(it)?.let { d -> Caption(d) }
            }
        }
        if (percent != null) {
            val level = PumpBatteryLevel.of(percent)
            IconRow(batteryIcon(level)) {
                Caption(tr("Pumpenbatterie"))
                Medium(BatteryFormat.level(level, runs.lastOrNull()?.takeIf { it.level == level }?.first, now))
                BatteryBar(level)
                if (model.prefs.isOn(Feature.BATTERY_ESTIMATE)) remember(runs, now) { BatteryModel().outlook(runs, now) }?.let { o ->
                    Text(BatteryFormat.outlook(o, now), style = MaterialTheme.typography.bodyMedium)
                    BatteryFormat.basis(o)?.let { Caption(it) }
                }
            }
        }
        if (end != null) IconRow(Icons.Filled.Sensors) {
            Caption(tr("Sensor"))
            Medium(if (end > now) tr("bis %s", SupplyFormat.day(end, minutes = true)) else tr("abgelaufen"))
        }
        Caption(tr("Schätzung aus deinem bisherigen Verbrauch, keine Garantie. Die Pumpe zeigt den tatsächlichen Stand."))
    }
}

@Composable
internal fun Medium(text: String) = Text(text, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.Medium)

/** Five steps, as many as the pump knows. */
@Composable
private fun BatteryBar(level: PumpBatteryLevel) {
    Row(Modifier.width(140.dp), horizontalArrangement = Arrangement.spacedBy(3.dp)) {
        repeat(5) { i ->
            val color = if (i > level.percent / 25) MaterialTheme.colorScheme.onSurface.copy(alpha = 0.12f)
            else if (level <= PumpBatteryLevel.LOW) AppColors.warn else AppColors.ok
            Box(Modifier.weight(1f).height(6.dp).background(color, RoundedCornerShape(2.dp)))
        }
    }
}

@Composable
fun StatisticsCard(outlook: Outlook?, open: () -> Unit) {
    CardBox(onClick = open) {
        CardTitle(tr("Statistik"), opens = true)
        val s = outlook?.statistics
        if (s != null) {
            RangeBar(s)
            Text(tr("%d %% im Zielbereich in den letzten 14 Tagen", s.inRange), style = MaterialTheme.typography.bodyMedium)
        } else if (outlook != null) {
            Caption(tr("Noch keine Werte"))
        }
    }
}

/** Up to three neutral observations from the last 14 days. Hidden without findings. */
@Composable
fun PatternCard(outlook: Outlook?, mmol: Boolean) {
    val hints = outlook?.hints.orEmpty()
    if (hints.isEmpty()) return
    CardBox {
        CardTitle(tr("Muster"))
        for (h in hints) IconRow(hintIcon(h), hintColor(h)) { Text(h.message(mmol), style = MaterialTheme.typography.bodyMedium) }
        Caption(tr("Statistik der letzten 14 Tage, keine Therapieempfehlung."))
    }
}

/** Below the chart while the forecast is on: what it is, and how good it was for this user. */
@Composable
fun ForecastNote(model: AppModel, forecast: Int?) {
    val readings by model.store.readings.collectAsState()
    val mmol = model.prefs.unitMmol
    // Looks back over two weeks: once an hour is enough, and off the main thread.
    val result by produceState<Pair<Boolean, GlucoseForecast.Score?>>(false to null, readings.lastOrNull()?.date?.epochSecond?.div(3600)) {
        value = true to withContext(Dispatchers.Default) { GlucoseForecast.score(model.store.readings.value, model.store.treatments.value) }
    }
    CardBox {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Badge(tr("Vorschau"), if (LocalDesign.current.dark == true) Color(0xFFD7A6F0) else AppColors.autoCorrection)
            Medium(if (forecast != null) tr("In 30 min etwa %s %s", Units.format(forecast, mmol), Units.label(mmol))
                else tr("Gerade keine Prognose, es fehlen Sensorwerte"))
        }
        val (scored, score) = result
        if (score != null) {
            Caption(tr("Die Prognose lag zuletzt meist etwa %s daneben.", Units.format(score.error.roundToInt(), mmol) + " " + Units.label(mmol)))
            // Only worth a line when the forecast does not help this user.
            if (score.error >= score.unchangedError) Caption(tr("Damit hilft sie dir gerade nicht weiter."))
        } else if (scored) {
            Caption(tr("Nach etwa einem Tag siehst du hier, wie genau die Prognose ist."))
        }
        Caption(tr(FORECAST_NOTE), color = warningText())
    }
}

internal const val FORECAST_NOTE =
    "Die Prognose ist eine Schätzung und kann deutlich falsch sein. Entscheide damit nie über Insulin oder Essen. Kein Medizinprodukt."

// MARK: Messages of the pump

private fun icon(m: PumpMessage): ImageVector = when (m.source) {
    PumpMessage.Source.STOPPED -> Icons.Filled.PauseCircle
    PumpMessage.Source.RESTARTED -> Icons.Filled.PlayCircle
    PumpMessage.Source.SMART_GUARD -> Icons.Filled.Shield
    PumpMessage.Source.ALERT -> when (m.category) {
        PumpAlarmCategory.DELIVERY -> Icons.Filled.Report
        PumpAlarmCategory.SUPPLIES -> Icons.Filled.Battery2Bar
        PumpAlarmCategory.SENSOR -> Icons.Filled.Sensors
        PumpAlarmCategory.CALIBRATION -> Icons.Filled.WaterDrop
        PumpAlarmCategory.SMART_GUARD -> Icons.Filled.Shield
        PumpAlarmCategory.REMINDERS -> Icons.Filled.Notifications
        else -> Icons.Filled.Info
    }
}

@Composable
private fun tint(m: PumpMessage): Color = when {
    m.source == PumpMessage.Source.RESTARTED -> AppColors.ok
    m.source == PumpMessage.Source.ALERT && PumpAlarms.info(m.code).urgent -> LocalDesign.current.low
    m.source == PumpMessage.Source.SMART_GUARD && m.code == 0 -> AppColors.ok
    else -> LocalDesign.current.high
}

@Composable
private fun MessageRow(entry: PumpMessageLog.Entry, mmol: Boolean, compactAt: Instant? = null) {
    val m = entry.message
    IconRow(icon(m), tint(m), trailing = if (compactAt != null) Formats.relative(m.date, compactAt) else Formats.time(m.date)) {
        Medium(PumpMessageText.title(m))
        if (compactAt == null) {
            PumpMessageText.explanation(m, mmol)?.let {
                Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            val confirmed = entry.confirmedAt?.takeIf { m.source == PumpMessage.Source.ALERT }
            val status = listOfNotNull(
                PumpMessageText.code(m).takeIf { m.source == PumpMessage.Source.ALERT || m.isUnknown },
                confirmed?.let { if (it == m.date) tr("bestätigt") else tr("bestätigt um %s", Formats.time(it)) },
                if (m.silenced) tr("an der Pumpe stummgeschaltet") else null,
                if (m.isUnknown) tr("Bedeutung noch nicht bekannt") else null,
            )
            Caption(if (status.isEmpty()) stringResource(categoryTitle(m.category)) else status.joinToString(" · "))
        }
    }
}

/** Latest messages on the outlook page, opens the full log. */
@Composable
fun PumpMessagesCard(model: AppModel, now: Instant, open: () -> Unit) {
    val messages by model.store.pumpMessages.collectAsState()
    val latest = remember(messages) { PumpMessageLog.entries(messages).take(2) }
    CardBox(onClick = open) {
        CardTitle(tr("Meldungen der Pumpe"), opens = true)
        if (latest.isEmpty()) Caption(tr("Keine Meldungen in den letzten 30 Tagen"))
        for (e in latest) MessageRow(e, model.prefs.unitMmol, compactAt = now)
    }
}

@Composable
fun PumpMessagesScreen(model: AppModel, back: () -> Unit) {
    val version by model.prefs.version.collectAsState()
    val messages by model.store.pumpMessages.collectAsState()
    val alertsOnly = version.let { model.prefs.pumpMessagesAlertsOnly }
    val days = remember(messages, alertsOnly) {
        PumpMessageLog.entries(messages).filter { !alertsOnly || it.message.source == PumpMessage.Source.ALERT }
            .groupBy { it.message.date.atZone(ZoneId.systemDefault()).toLocalDate() }.toList()
    }
    ScreenScaffold(tr("Meldungen der Pumpe"), back) { modifier ->
        LazyColumn(modifier.fillMaxSize().padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            item {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Segments(listOf(false to tr("Alles"), true to tr("Nur Alarme")), alertsOnly) { model.prefs.pumpMessagesAlertsOnly = it }
                    Caption(tr("Hier siehst du die Meldungen der letzten 30 Tage. Bestätigen kannst du sie nur an der Pumpe."))
                    if (days.isEmpty()) Text(tr("Keine Meldungen"), Modifier.padding(top = 24.dp).align(Alignment.CenterHorizontally))
                }
            }
            items(days, key = { it.first.toEpochDay() }) { (day, entries) ->
                Column {
                    SectionHeader(Formats.date(day.atStartOfDay(ZoneId.systemDefault()), "EEEEdMMMM"))
                    CardBox { for (e in entries) MessageRow(e, model.prefs.unitMmol) }
                }
            }
            item { Box(Modifier.height(16.dp)) }
        }
    }
}
