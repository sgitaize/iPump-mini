// SPDX-License-Identifier: GPL-3.0-or-later
// Statistics and the two pages behind them: weekly review and report.
package de.sgitaize.openminipump.ui

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.RectF
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Save
import androidx.compose.material.icons.filled.Share
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.drawIntoCanvas
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import androidx.core.graphics.createBitmap
import de.sgitaize.minimedkit.GlucoseReport
import de.sgitaize.minimedkit.GlucoseStatistics
import de.sgitaize.minimedkit.WeekReview
import de.sgitaize.openminipump.AppModel
import de.sgitaize.openminipump.Feature
import de.sgitaize.openminipump.Formats
import de.sgitaize.openminipump.L10n
import de.sgitaize.openminipump.ReportFile
import de.sgitaize.openminipump.ReportPage
import de.sgitaize.openminipump.TypicalDayChart
import de.sgitaize.openminipump.Units
import de.sgitaize.openminipump.isOn
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import kotlin.math.roundToInt

/** Bar with the shares below, in and above the target range. */
@Composable
fun RangeBar(s: GlucoseStatistics) {
    Row(Modifier.fillMaxWidth().height(12.dp).clip(CircleShape), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
        for ((percent, color) in listOf(s.below to AppColors.low, s.inRange to AppColors.ok, s.above to AppColors.warn)) {
            if (percent > 0) Box(Modifier.weight(percent.toFloat()).fillMaxHeight().background(color))
        }
    }
}

/** A result that may still be loading; [value] null: nothing to show. */
private class Loaded<T>(val value: T?)

@Composable
private fun <T> LoadedColumn(title: String, back: () -> Unit, header: @Composable ColumnScope.() -> Unit, result: Loaded<T>?, content: @Composable ColumnScope.(T) -> Unit) {
    ScreenScaffold(title, back) { modifier ->
        Column(
            modifier.fillMaxSize().imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            header()
            val v = result?.value
            if (result == null) CircularProgressIndicator(Modifier.padding(top = 60.dp))
            else if (v == null) Text(tr("Keine Werte in diesem Zeitraum"), Modifier.padding(top = 40.dp), color = MaterialTheme.colorScheme.onSurfaceVariant)
            else content(v)
        }
    }
}

@Composable
private fun RangeCard(s: GlucoseStatistics, low: Int, high: Int, mmol: Boolean, before: Int? = null) {
    val design = LocalDesign.current
    CardBox {
        CardTitle(tr("Zeit im Zielbereich"))
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("${s.inRange} %", fontSize = 40.sp, fontWeight = design.numberWeight)
            before?.let { Caption(tr("Woche davor: %d %%", it)) }
        }
        RangeBar(s)
        Row(horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
            Text(tr("%d %% unter %s", s.below, Units.format(low, mmol)), color = design.low, style = MaterialTheme.typography.bodyMedium)
            Text(tr("%d %% über %s", s.above, Units.format(high, mmol)), color = warningText(), style = MaterialTheme.typography.bodyMedium)
        }
    }
}

@Composable
fun StatisticsScreen(model: AppModel, open: (Screen) -> Unit, back: () -> Unit) {
    val prefs = model.prefs
    val version by prefs.version.collectAsState()
    val days = version.let { prefs.statisticsDays }
    val readings by model.store.readings.collectAsState()
    val treatments by model.store.treatments.collectAsState()
    val (low, high, mmol) = Triple(prefs.low, prefs.high, prefs.unitMmol)
    val result by produceState<Loaded<GlucoseStatistics>?>(null, readings, treatments, days, low, high) {
        value = withContext(Dispatchers.Default) { Loaded(GlucoseStatistics.of(readings, treatments, days, low, high, Instant.now())) }
    }
    LoadedColumn(tr("Statistik"), back, {
        Segments(listOf(1 to tr("1 Tag"), 3 to tr("%d Tage", 3), 7 to tr("%d Tage", 7), 14 to tr("%d Tage", 14)), days) { prefs.statisticsDays = it }
    }, result) { s ->
        RangeCard(s, low, high, mmol)
        TileGrid(listOf(
            { m -> Tile(tr("Mittelwert"), Units.format(s.mean.roundToInt(), mmol) + " " + Units.label(mmol), modifier = m) },
            { m -> Tile(tr("GMI (geschätzter HbA1c)"), L10n.number(s.gmi, 1) + " %", modifier = m) },
            { m -> Tile(tr("Insulin pro Tag"), s.insulin?.let { Units.insulin(it.total, 1) }, modifier = m) },
            { m -> Tile(tr("Kohlenhydrate pro Tag"), s.carbs?.let { "${it.roundToInt()} g" }, modifier = m) },
        ))
        s.insulin?.let { InsulinCard(it) }
        if (s.typicalDay.size > 3 && days > 1) CardBox {
            CardTitle(tr("Typischer Tag"))
            val label = MaterialTheme.colorScheme.onSurfaceVariant.toArgb()
            val grid = MaterialTheme.colorScheme.outlineVariant.toArgb()
            val description = tr("Typischer Tag")
            Canvas(Modifier.fillMaxWidth().height(190.dp).semantics { contentDescription = description }) {
                drawIntoCanvas { TypicalDayChart(s.typicalDay, low, high, mmol).draw(it.nativeCanvas, RectF(0f, 0f, size.width, size.height), density, label, grid) }
            }
            Caption(tr("Die Linie zeigt deinen mittleren Verlauf. In der Fläche liegt die Hälfte deiner Werte zu dieser Uhrzeit."))
        }
        LinkCard(Icons.Filled.CalendarMonth, tr("Deine Woche"), tr("Die letzten 7 Tage im Vergleich zur Woche davor")) { open(Screen.WEEK) }
        if (prefs.isOn(Feature.REPORT)) LinkCard(Icons.Filled.Description, tr("Bericht erstellen"), tr("Als PDF für deinen Arzttermin")) { open(Screen.REPORT) }
        Notes {
            if (s.coverage < 90) Caption(tr("Für diesen Zeitraum liegen %d %% der Sensorwerte vor.", s.coverage),
                if (s.coverage < 70) warningText() else MaterialTheme.colorScheme.onSurfaceVariant)
            if (s.insulin == null) Caption(tr("Insulin und Kohlenhydrate siehst du hier nach dem ersten vollen Tag."))
            else if (s.treatmentDays < days - 0.5) Caption(tr("Insulin und Kohlenhydrate sind der Durchschnitt aus %s Tagen.", L10n.number(s.treatmentDays, 1)))
            Caption(tr("Der GMI wird aus deinem Mittelwert geschätzt und ersetzt keinen Laborwert. Er ist keine Therapieempfehlung."))
        }
    }
}

@Composable
private fun Notes(content: @Composable ColumnScope.() -> Unit) =
    Column(Modifier.fillMaxWidth().padding(bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(6.dp), content = content)

@Composable
private fun LinkCard(icon: androidx.compose.ui.graphics.vector.ImageVector, title: String, text: String, onClick: () -> Unit) {
    CardBox(onClick = onClick) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(icon, null, tint = MaterialTheme.colorScheme.primary)
            Column(Modifier.weight(1f)) {
                Text(title, fontWeight = FontWeight.SemiBold)
                Caption(text)
            }
            Chevron()
        }
    }
}

@Composable
private fun InsulinCard(i: GlucoseStatistics.Insulin) {
    val rows = listOfNotNull(
        Triple(tr("Bolus"), i.bolus, AppColors.bolus), Triple(tr("Autokorrektur"), i.autoCorrection, AppColors.autoCorrection),
        Triple(tr("Auto-Basal"), i.autoBasal, AppColors.autoBasal),
        Triple(tr("Basalrate ohne SmartGuard"), i.basal, Color.Gray).takeIf { i.basal >= 0.05 },
    )
    CardBox {
        CardTitle(tr("Insulin pro Tag"))
        for ((title, units, color) in rows) Row(verticalAlignment = Alignment.CenterVertically) {
            Dot(color, 8)
            Text(title, Modifier.weight(1f).padding(start = 8.dp), style = MaterialTheme.typography.bodyMedium)
            Text(Units.insulin(units, 1), style = MaterialTheme.typography.bodyMedium)
            Text("${(units / maxOf(i.total, 0.001) * 100).roundToInt()} %", Modifier.width(52.dp), textAlign = TextAlign.End,
                style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

/** The last seven days next to the seven before. Only figures: no praise, no advice. */
@Composable
fun WeekScreen(model: AppModel, end: Instant?, back: () -> Unit) {
    val prefs = model.prefs
    val readings by model.store.readings.collectAsState()
    val (low, high, mmol) = Triple(prefs.low, prefs.high, prefs.unitMmol)
    val result by produceState<Loaded<WeekReview>?>(null, readings, low, high) {
        val history = model.store.history()
        value = withContext(Dispatchers.Default) { Loaded(WeekReview.of(history.readings, low, high, end ?: Instant.now())) }
    }
    fun day(d: LocalDate, skeleton: String) = Formats.date(d.atStartOfDay(ZoneId.systemDefault()), skeleton)
    LoadedColumn(tr("Deine Woche"), back, {}, result) { r ->
        Caption(tr("%s bis %s", day(r.from, "EEEdMMM"), day(r.to, "EEEdMMM")))
        RangeCard(r.statistics, low, high, mmol, before = r.previous?.inRange)
        CardBox {
            CardTitle(tr("Tag für Tag"))
            Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                for (d in r.days) Column(
                    Modifier.weight(1f).fillMaxHeight().semantics(mergeDescendants = true) { contentDescription = "${day(d.date, "EEEdMMM")}: ${d.inRange?.let { "$it %" } ?: "–"}" },
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Bottom,
                ) {
                    Text(d.inRange?.toString() ?: "–", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold)
                    d.inRange?.let {
                        Box(Modifier.padding(top = 3.dp).fillMaxWidth().height((it * 1.15f).dp)
                            .background(AppColors.ok.copy(alpha = if (d == r.bestDay) 1f else 0.55f), RoundedCornerShape(topStart = 4.dp, topEnd = 4.dp)))
                    }
                    Text(day(d.date, "EEE"), Modifier.padding(top = 4.dp), style = MaterialTheme.typography.labelSmall, maxLines = 1)
                }
            }
            Caption(tr("Prozent der Zeit im Zielbereich") + (r.bestDay?.let { ". " + tr("Bester Tag: %s mit %d %%", day(it.date, "EEEE"), it.inRange ?: 0) } ?: "") + ".")
        }
        TileGrid(listOf(
            { m -> Tile(tr("Tiefs unter %s", Units.format(low, mmol)), "${r.lows}", r.previousLows?.let { tr("Woche davor: %d", it) }, modifier = m) },
            { m -> Tile(tr("Mittelwert"), Units.format(r.statistics.mean.roundToInt(), mmol) + " " + Units.label(mmol),
                r.previous?.let { tr("Woche davor: %s", Units.format(it.mean.roundToInt(), mmol)) }, modifier = m) },
        ))
        Notes {
            if (r.previous == null) Caption(tr("Für die Woche davor sind zu wenige Werte da. Den Vergleich siehst du ab nächster Woche."))
            Caption(tr("Ein Tief zählt, wenn der Wert mindestens 15 Minuten unter der Grenze liegt. An Tagen mit einem Strich fehlen zu viele Werte."))
        }
    }
}

private class Report(val page: ReportPage, val preview: Bitmap, val created: Instant)

@Composable
fun ReportScreen(model: AppModel, back: () -> Unit) {
    val prefs = model.prefs
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val version by prefs.version.collectAsState()
    val days = version.let { prefs.reportDays }
    var name by remember { mutableStateOf(prefs.reportName) }
    var firstValue by remember { mutableStateOf<Instant?>(null) }
    var failed by remember { mutableStateOf(false) }
    val result by produceState<Loaded<Report>?>(null, days, name, prefs.unitMmol, prefs.low, prefs.high) {
        // Typing a name: only build the page once the user pauses.
        if (value != null) delay(400)
        val history = model.store.history()
        firstValue = history.readings.firstOrNull()?.date
        value = withContext(Dispatchers.Default) {
            val now = Instant.now()
            Loaded(GlucoseReport.of(history.readings, history.treatments, days, prefs.low, prefs.high, now)?.let {
                val page = ReportPage(it, history.readings.firstOrNull()?.date, name.trim(), prefs.low, prefs.high, prefs.unitMmol, now)
                val preview = createBitmap(ReportPage.WIDTH_PT * 2, ReportPage.HEIGHT_PT * 2)
                page.draw(android.graphics.Canvas(preview).apply { scale(2f, 2f) })
                Report(page, preview, now)
            })
        }
    }
    val save = rememberLauncherForActivityResult(ActivityResultContracts.CreateDocument("application/pdf")) { uri ->
        val page = result?.value?.page
        if (uri != null && page != null) scope.launch {
            failed = withContext(Dispatchers.IO) { runCatching { context.contentResolver.openOutputStream(uri)!!.use(page::writePdf) }.isFailure }
        }
    }
    LoadedColumn(tr("Bericht"), back, {
        Segments(listOf(14, 30, 90).map { it to tr("%d Tage", it) }, days) { prefs.reportDays = it }
        OutlinedTextField(name, { name = it; prefs.reportName = it }, Modifier.fillMaxWidth(), label = { Text(tr("Name (freiwillig)")) }, singleLine = true)
    }, result) { r ->
        Image(r.preview.asImageBitmap(), tr("Vorschau des Berichts"), Modifier.fillMaxWidth().border(1.dp, MaterialTheme.colorScheme.outlineVariant), contentScale = ContentScale.FillWidth)
        Button({
            scope.launch {
                val file = withContext(Dispatchers.IO) { runCatching { ReportFile.write(context, r.page, r.created) }.getOrNull() }
                failed = file == null
                if (file == null) return@launch
                val uri = FileProvider.getUriForFile(context, "${context.packageName}.files", file)
                val send = Intent(Intent.ACTION_SEND).setType("application/pdf").putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                send.clipData = android.content.ClipData.newRawUri(null, uri)
                context.startActivity(Intent.createChooser(send, null))
            }
        }, Modifier.fillMaxWidth()) {
            Icon(Icons.Filled.Share, null)
            Text(tr("Bericht teilen"), Modifier.padding(start = 8.dp))
        }
        OutlinedButton({ save.launch(ReportFile.name(r.created)) }, Modifier.fillMaxWidth()) {
            Icon(Icons.Filled.Save, null)
            Text(tr("Als Datei speichern"), Modifier.padding(start = 8.dp))
        }
        if (failed) Caption(tr("Der Bericht konnte nicht gespeichert werden."), AppColors.low)
        Notes {
            firstValue?.takeIf { it > Instant.now().minusSeconds((days - 1) * 86400L) }?.let {
                Caption(tr("Die App hat erst Werte seit dem %s. Sie speichert sie jetzt 90 Tage lang, der Bericht wird also mit der Zeit vollständiger.", Formats.longDay(it)))
            }
            Caption(tr("Der Bericht entsteht auf deinem Handy. Er wird nirgends hochgeladen, du entscheidest, wem du ihn gibst."))
        }
    }
}
