// SPDX-License-Identifier: GPL-3.0-or-later
// Out-of-range display and alarm, meal hint, pump messages, reminders, patterns, supplies,
// archive, report and translations. The same cases as in the iOS app.
package de.sgitaize.openminipump

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import de.sgitaize.minimedkit.BatteryModel
import de.sgitaize.minimedkit.GlucoseReading
import de.sgitaize.minimedkit.PumpBatteryLevel
import de.sgitaize.minimedkit.PumpMessage
import de.sgitaize.minimedkit.PumpStatus
import de.sgitaize.minimedkit.Treatment
import de.sgitaize.minimedkit.WeekReview
import de.sgitaize.openminipump.alarms.AlarmEngine
import de.sgitaize.openminipump.alarms.GlucoseAlarmKind
import de.sgitaize.openminipump.alarms.ReminderKind
import de.sgitaize.openminipump.alarms.ReminderPlan
import de.sgitaize.openminipump.alarms.Reminders
import de.sgitaize.openminipump.alarms.WeekReminder
import de.sgitaize.openminipump.alarms.set
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File
import java.time.DayOfWeek
import java.time.Duration
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "de-rDE")
class FeatureTest {
    private val app = ApplicationProvider.getApplicationContext<OpenMinipumpApp>()
    private val prefs get() = Prefs(app)
    private val fired get() = app.getSharedPreferences("alarms", Context.MODE_PRIVATE)
    private val now: Instant = Instant.now()

    @Before
    fun clean() {
        shadowOf(app).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)
        app.getSharedPreferences("openminipump", Context.MODE_PRIVATE).edit().clear().commit()
        fired.edit().clear().commit()
        app.filesDir.listFiles()?.forEach { it.deleteRecursively() }
    }

    private fun engine() = AlarmEngine(app, EventLog(app), prefs)
    private fun status(state: Int, connectivity: Int = 1) = PumpStatus(0x55, 0x96, 142.0, true, connectivity, state)
    private fun reading(v: Int, at: Instant) = GlucoseReading(at, v, null, null)
    private fun lastFired(key: String) = fired.getLong("fired.$key", 0)

    @Test
    fun defaults() {
        assertTrue(prefs.isOn(Feature.OUT_OF_RANGE))
        for (f in listOf(Feature.MEAL_HINT, Feature.FORECAST, Feature.WEEK_REVIEW)) assertFalse(prefs.isOn(f), "$f")
        assertEquals(0, Reminders.activeCount(prefs))
    }

    // MARK: Out of range

    @Test
    fun belowRangeReplacesTheLastValueButIsNeverStored() {
        val store = DataStore(app)
        store.add(reading(58, now.minusSeconds(300)))
        store.setStatus(status(0))
        assertEquals(58, store.displayed(true)?.mgdl)
        store.setStatus(status(0x09))
        assertEquals(OutOfRange.BELOW, store.displayed(true)?.mgdl)
        assertEquals(58, store.latest?.mgdl)
        assertEquals(58, store.displayed(false)?.mgdl)
        assertEquals("< 50", Units.format(OutOfRange.BELOW, false))
        assertEquals("< 2,8", Units.format(OutOfRange.BELOW, true))
        assertEquals("> 400", Units.format(OutOfRange.ABOVE, false))
        store.add(reading(OutOfRange.BELOW, now))
        store.merge(listOf(reading(OutOfRange.ABOVE, now)))
        assertEquals(listOf(58), store.readings.value.map { it.mgdl })
        store.setStatus(status(0x09, connectivity = 5))
        assertNull(store.outOfRange(true), "signal lost: nothing is known")
    }

    @Test
    fun belowRangeAlarmsUrgentlyAndRepeats() {
        val e = engine()
        e.muteAll(60)
        val urgent = GlucoseAlarmKind.URGENT_LOW.name
        e.outOfRange(reading(OutOfRange.BELOW, now), now)
        assertEquals(now.toEpochMilli(), lastFired(urgent), "not silenced by the global mute")
        val soon = now.plusSeconds(120)
        val later = now.plusSeconds(300)
        e.outOfRange(reading(OutOfRange.BELOW, soon), soon)
        assertEquals(now.toEpochMilli(), lastFired(urgent))
        e.outOfRange(reading(OutOfRange.BELOW, later), later)
        assertEquals(later.toEpochMilli(), lastFired(urgent))
        e.evaluate(reading(110, later), later)
        assertEquals(0, lastFired(urgent))
    }

    @Test
    fun outOfRangeFollowsTheAlarmSettings() {
        val e = engine()
        val c = e.config.value
        e.setConfig(c.copy(glucose = c.glucose + (GlucoseAlarmKind.URGENT_LOW to c.glucose.getValue(GlucoseAlarmKind.URGENT_LOW).copy(enabled = false)) +
            (GlucoseAlarmKind.HIGH to c.glucose.getValue(GlucoseAlarmKind.HIGH).copy(enabled = true))))
        e.outOfRange(reading(OutOfRange.BELOW, now), now)
        assertTrue(lastFired("LOW") > 0, "the plain low alarm steps in")
        e.outOfRange(reading(OutOfRange.ABOVE, now), now)
        assertTrue(lastFired("HIGH") > 0)
        assertEquals(0, lastFired("LOW"))
        e.sensorStatus(status(0x09), now)
        assertEquals(0, lastFired("sensor"), "no second alarm as a sensor problem")
        prefs.set(Feature.OUT_OF_RANGE, false)
        fired.edit().remove("sensorState").commit()
        val pump = de.sgitaize.minimedkit.PumpAlarmCategory.SENSOR
        e.setConfig(e.config.value.copy(pump = e.config.value.pump + (pump to true)))
        e.sensorStatus(status(0x09), now)
        assertTrue(lastFired("sensor") > 0)
    }

    // MARK: Meal

    @Test
    fun mealHintOnlyWhenSwitchedOn() {
        val noon = ZonedDateTime.now().withHour(12).withMinute(30).withSecond(0).withNano(0).toInstant() // the net knows the time of day
        val r = (List(40) { 110 } + listOf(114, 121, 131, 143, 157, 172, 187, 201)).mapIndexed { i, v -> reading(v, noon.plusSeconds((i - 47) * 300L)) }
        val t = (0L until 200).map { Treatment(it, noon.plusSeconds((it - 199) * 300), Treatment.Kind.AUTO_BASAL, 0.07) }
        val e = engine()
        e.checkMeal(r, t, noon)
        assertEquals(0, lastFired("meal"))
        prefs.set(Feature.MEAL_HINT, true)
        e.checkMeal(r, t, noon)
        assertEquals(noon.toEpochMilli(), lastFired("meal"))
        val text = shadowOf(app.getSystemService(android.app.NotificationManager::class.java)).allNotifications.last().extras.getCharSequence("android.text").toString()
        assertTrue("Gib deshalb kein Insulin ab" in text, text)
    }

    // MARK: Pump messages

    private fun alert(seq: Long, id: Int, code: Int, status: Int, hoursAgo: Double, aux: List<Int> = emptyList()) =
        PumpMessage(seq, now.minusSeconds((hoursAgo * 3600).toLong()), PumpMessage.Source.ALERT, code, id, status, aux = aux)

    @Test
    fun messageLogMergesAndGroups() {
        val first = PumpMessageLog.merge(listOf(alert(2, 7, 0x321, 0x55, 1.0), alert(1, 7, 0x321, 0x33, 2.0, listOf(6, 0))), emptyList(), now)!!
        val log = PumpMessageLog.merge(listOf(alert(2, 7, 0x321, 0x55, 1.0), alert(3, 8, 0x069, 0x33, 0.5), alert(4, 9, 0x069, 0x33, 31 * 24.0)), first, now)!!
        assertEquals(listOf(1L, 2L, 3L), log.map { it.id }, "no duplicates, nothing older than 30 days")
        assertNull(PumpMessageLog.merge(log, log, now))
        val e = PumpMessageLog.entries(log)
        assertEquals(listOf(3L, 1L), e.map { it.message.id })
        assertNotNull(e[1].confirmedAt)
        assertEquals("Dauert bis zu 2 h. Gerade kommen keine Sensorwerte. Warte, bis sich die Pumpe meldet.", PumpMessageText.explanation(e[1].message, false))
        assertEquals("Code 801", PumpMessageText.code(e[1].message))
        assertEquals(2L, PumpMessageLog.latestSensorAlert(log, now)?.id)
    }

    /** Without pump data the app must offer pairing instead of claiming to be paired. */
    @Test
    fun resettingTheHistoryIsNotNewData() {
        val store = DataStore(app)
        store.resetTreatments()
        store.resetBasalRates()
        assertNull(store.lastDataAt.value)
    }

    @Test
    fun storeSurvivesARestart() {
        val store = DataStore(app)
        store.add(reading(120, now.minusSeconds(60)))
        store.addMessages(listOf(alert(1, 7, 0x321, 0x33, 2.0, listOf(6, 0))))
        store.setStatus(status(0))
        store.setPumpBattery(75)
        val file = File(app.filesDir, "openminipump-store.json")
        for (i in 0..50) if (file.exists() && "batteryRuns\":[{" in file.readText()) break else Thread.sleep(50)
        val again = DataStore(app)
        assertEquals(store.pumpMessages.value.map { it.copy(date = Instant.EPOCH) }, again.pumpMessages.value.map { it.copy(date = Instant.EPOCH) })
        assertEquals(listOf(PumpBatteryLevel.HIGH), again.batteryRuns.value.map { it.level })
        assertEquals(142.0, again.supplyHistory.value.first().reservoir)
        assertEquals(120, again.latest?.mgdl)
    }

    @Test
    fun batteryTexts() {
        assertEquals("Hoch, seit gestern", BatteryFormat.level(PumpBatteryLevel.HIGH, now.minusSeconds(86400), now))
        val o = BatteryModel().outlook(DemoData.batteryRuns(now), now)!!
        assertEquals(2, o.batteries)
        assertTrue(BatteryFormat.outlook(o, now).startsWith("Wird etwa "))
        assertTrue(BatteryFormat.basis(o)!!.startsWith("Geschätzt aus deinen letzten 2 Batterien. Eingesetzt am "))
    }

    // MARK: Reminders

    private val berlin = ZoneId.of("Europe/Berlin")
    private fun at(day: Int, hour: Int, minute: Int = 0): Instant = ZonedDateTime.of(2026, 3, day, hour, minute, 0, 0, berlin).toInstant()
    private fun plan(now: Instant, kinds: Set<ReminderKind> = ReminderKind.entries.toSet()) = ReminderPlan(now, kinds, QuietHours(22, 7), zone = berlin)

    @Test
    fun sensorReminders() {
        assertEquals(listOf(at(4, 15), at(5, 12)), plan(at(2, 12)).sensor(at(5, 15)).map { it.date })
        // Ends at 06:00: 3 h before is at night, the morning is too late, so the evening before.
        assertEquals(listOf(at(4, 7), at(4, 21, 59)), plan(at(2, 12)).sensor(at(5, 6)).map { it.date })
        assertEquals(listOf(at(5, 12)), plan(at(5, 0)).sensor(at(5, 15)).map { it.date }, "nothing for the past")
        assertTrue(plan(at(2, 12), emptySet()).sensor(at(5, 15)).isEmpty())
    }

    @Test
    fun infusionSetReminder() {
        val h = listOf(at(1, 9) to 40.0, at(2, 10) to 12.0, at(2, 11) to 250.0, at(3, 9) to 210.0, at(3, 10) to 213.0).map { SupplySample(it.first, it.second, null) }
        val change = ReminderPlan.lastSetChange(h)
        assertEquals(at(2, 11), change, "a small rise is no change")
        assertEquals(listOf(at(4, 20)), plan(at(3, 12)).infusionSet(change).map { it.date })
        assertTrue(plan(at(4, 21)).infusionSet(change).isEmpty())
        assertNull(ReminderPlan.lastSetChange(emptyList()))
    }

    @Test
    fun reservoirReminder() {
        fun outcome(empty: Instant) = SupplyOutcome.Ready(SupplyPrediction(20.0, at(3, 12), SupplyEstimate(empty, empty.minusSeconds(3600), empty.plusSeconds(3600)), null, 1.0, 5.0))
        assertEquals(listOf(at(3, 20)), plan(at(3, 12)).reservoir(outcome(at(4, 3))).map { it.date })
        assertTrue(plan(at(3, 12)).reservoir(outcome(at(4, 15))).isEmpty(), "lasts the night")
        assertTrue(plan(at(3, 12)).reservoir(outcome(at(3, 16))).isEmpty(), "empty before the evening: the pump warns")
        assertTrue(plan(at(3, 12)).reservoir(SupplyOutcome.NoData).isEmpty())
    }

    @Test
    fun batteryReminderAndQuietHours() {
        assertEquals(at(4, 7), plan(at(3, 23)).battery(PumpBatteryLevel.LOW)?.date)
        assertNull(plan(at(3, 12)).battery(PumpBatteryLevel.MEDIUM))
        val q = QuietHours(22, 7)
        assertEquals(at(4, 7), q.after(at(3, 23), berlin))
        assertEquals(at(3, 7), q.after(at(3, 2), berlin))
        assertEquals(at(3, 12), q.after(at(3, 12), berlin))
        assertEquals(at(2, 21, 59), q.before(at(3, 2), berlin))
        assertEquals(at(3, 2), QuietHours(7, 7).after(at(3, 2), berlin))
    }

    @Test
    fun weekReminderComesOnTheChosenDay() {
        val monday = at(2, 12) // 2 March 2026
        assertEquals(at(8, 18), WeekReminder.next(DayOfWeek.SUNDAY, 18, monday, berlin))
        assertEquals(at(9, 12), WeekReminder.next(DayOfWeek.MONDAY, 12, monday, berlin), "never right now")
        assertEquals("Tippe hier, um deine Woche anzusehen.", WeekReminder.text(null))
        val text = WeekReminder.text(WeekReview.of(DemoData.readings(now), 70, 180, now))
        assertTrue(Regex("Du warst \\d+ % der Zeit im Zielbereich.*").matches(text), text)
    }

    /** From the setting to the notification, through the alarm manager and the receiver. */
    @Test
    fun reminderReachesTheUser() {
        val model = app.model
        val alarms = shadowOf(app.getSystemService(android.app.AlarmManager::class.java))
        model.store.setPumpBattery(25)
        model.planReminders()
        assertEquals(0, alarms.scheduledAlarms.size, "nothing without a switch")
        model.prefs.setInt(Reminders.QUIET_FROM, 0)
        model.prefs.setInt(Reminders.QUIET_TO, 0)
        model.prefs.set(ReminderKind.BATTERY, true)
        model.planReminders()
        model.planReminders()
        assertEquals(1, alarms.scheduledAlarms.size, "once per battery")
        val intent = shadowOf(alarms.scheduledAlarms[0].operation).savedIntent
        de.sgitaize.openminipump.alarms.ReminderReceiver().onReceive(app, intent)
        val titles = shadowOf(app.getSystemService(android.app.NotificationManager::class.java)).allNotifications.map { it.extras.getCharSequence("android.title").toString() }
        assertTrue("Pumpenbatterie schwach" in titles, "$titles")
        model.prefs.set(ReminderKind.BATTERY, false)
        model.planReminders()
        assertEquals(0, alarms.scheduledAlarms.size)
    }

    // MARK: Patterns and supplies

    private val utc = ZoneId.of("UTC")
    private val evening: Instant = Instant.parse("2025-10-20T23:30:00Z")

    private fun days(count: Int, value: (Int, Double) -> Int?): List<GlucoseReading> = (count - 1 downTo 0).flatMap { back ->
        val day = evening.atZone(utc).toLocalDate().minusDays(back.toLong()).atStartOfDay(utc).toInstant()
        (0 until 288).mapNotNull { i -> day.plusSeconds(i * 300L).takeIf { it <= evening }?.let { t -> value(back, i / 12.0)?.let { reading(it, t) } } }
    }

    private fun hints(r: List<GlucoseReading>, t: List<Treatment> = emptyList()) = PatternFinder(zone = utc).hints(r, t, evening)

    @Test
    fun patterns() {
        val breakfast = (0L until 7).map { Treatment(100 + it, evening.atZone(utc).toLocalDate().minusDays(it).atTime(7, 30).atZone(utc).toInstant(), Treatment.Kind.CARBS, 40.0) }
        val high = hints(days(7) { back, h -> if (back in setOf(0, 2, 3, 5) && h >= 8.5 && h < 10.5) 210 else 110 }, breakfast)
        assertEquals(listOf("Nach dem Frühstück an 4 von 7 Tagen über 180"), high.map { it.message(false) })
        val low = hints(days(7) { back, h -> if (back in setOf(1, 4, 6) && h >= 2 && h < 3.5) 58 else 110 })
        assertEquals(listOf("Nachts an 3 von 7 Tagen unter 70"), low.map { it.message(false) })
        assertTrue(low[0].message(true).endsWith("unter 3,9"))
        assertTrue(hints(days(7) { _, h -> if (h in 14.0..17.9) 180 else 110 }).isEmpty(), "exactly at the limit is not high")
        assertTrue(hints(days(4) { _, h -> if (h in 14.0..17.9) 250 else 110 }).isEmpty(), "too few days")
        assertTrue(hints(emptyList()).isEmpty())
    }

    @Test
    fun supplyForecastWithSteadyUse() {
        val n = 8 * 96
        val samples = (0..n).map { i -> SupplySample(evening.minusSeconds((n - i) * 900L), 60 + (n - i) * 0.25, null) } // 1 unit per hour
        val p = (SupplyForecaster(utc).forecast(samples, evening) as SupplyOutcome.Ready).prediction
        val error = Duration.between(evening.plusSeconds(60 * 3600), p.empty!!.date).toMinutes()
        assertTrue(error in -90..90, "off by $error min")
        assertTrue(p.empty.earliest <= p.empty.date && p.empty.date <= p.empty.latest)
        assertTrue(SupplyForecaster(utc).forecast(samples.takeLast(20), evening) is SupplyOutcome.Learning)
        assertTrue(SupplyForecaster(utc).forecast(emptyList(), evening) is SupplyOutcome.NoData)
    }

    // MARK: Archive and report

    @Test
    fun archiveKeepsOlderValuesAndNeverOverwritesABrokenFile() {
        val executor = Executors.newSingleThreadExecutor()
        val file = File(app.filesDir, "archive-test.json")
        fun values(from: Int, to: Int, v: Int) = (from downTo to).map { reading(v, now.minusSeconds(it * 86400L).minusMillis(now.toEpochMilli() % 1000)) }
        GlucoseArchive(file, executor).run { saveIfDue(values(100, 20, 100), emptyList(), now); load() }
        file.setLastModified(now.minusSeconds(86400).toEpochMilli())
        val a = GlucoseArchive(file, executor)
        a.saveIfDue(values(14, 0, 120), emptyList(), now)
        val r = a.load().readings
        assertEquals(15, r.count { it.mgdl == 120 })
        assertTrue(r.first().date >= now.minus(Duration.ofDays(92)) && r.any { it.mgdl == 100 })
        file.writeText("broken")
        file.setLastModified(now.minusSeconds(86400).toEpochMilli())
        GlucoseArchive(file, executor).saveIfDue(values(14, 0, 120), emptyList(), now)
        executor.shutdown()
        executor.awaitTermination(5, TimeUnit.SECONDS)
        assertEquals("broken", file.readText())
    }

    // MARK: Translations

    /** Every text in every language, formatted with real arguments: no crash, nothing left in German. */
    @Test
    fun everyLanguageIsComplete() {
        val german = "Dein Sensor läuft am %s ab."
        for (code in listOf("en", "ru", "es", "it", "nl")) {
            RuntimeEnvironment.setQualifiers(code)
            assertEquals(code, L10n.code)
            val table = org.json.JSONObject(app.assets.open("l10n/$code.json").bufferedReader().readText())
            for (key in table.keys()) {
                val args = Regex("%(?:(\\d+)\\$)?([sd])").findAll(key).map { if (it.groupValues[2] == "d") 5 else "x" }.toList().toTypedArray()
                assertFalse("%s" in L10n.tr(key, *args), "$code: $key")
            }
            assertFalse(L10n.tr(german, "x") == german.replace("%s", "x"), code)
            assertTrue(L10n.tr("Pumpenmeldung 0x0123").endsWith("0x0123"))
            assertFalse(L10n.tr("Pumpenmeldung 0x0123").startsWith("Pumpenmeldung"))
        }
        RuntimeEnvironment.setQualifiers("fr")
        assertEquals("de", L10n.code, "the default resources are German")
    }
}
