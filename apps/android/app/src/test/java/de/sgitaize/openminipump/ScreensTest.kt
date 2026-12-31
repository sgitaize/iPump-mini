// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.openminipump

import android.content.Context
import androidx.compose.ui.test.assertIsOff
import androidx.compose.ui.test.assertIsOn
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollTo
import androidx.test.core.app.ApplicationProvider
import com.github.takahirom.roborazzi.captureRoboImage
import de.sgitaize.openminipump.alarms.ReminderKind
import de.sgitaize.openminipump.alarms.set
import de.sgitaize.openminipump.ui.AlarmSettingsScreen
import de.sgitaize.openminipump.ui.ApiSettingsScreen
import de.sgitaize.openminipump.ui.AppearanceScreen
import de.sgitaize.openminipump.ui.FeaturesScreen
import de.sgitaize.openminipump.ui.InfoScreen
import de.sgitaize.openminipump.ui.NightscoutSettingsScreen
import de.sgitaize.openminipump.ui.PumpMessagesScreen
import de.sgitaize.openminipump.ui.PumpSettingsScreen
import de.sgitaize.openminipump.ui.RemindersScreen
import de.sgitaize.openminipump.ui.ReportScreen
import de.sgitaize.openminipump.ui.StatisticsScreen
import de.sgitaize.openminipump.ui.WeekScreen
import de.sgitaize.openminipump.ui.AppTheme
import de.sgitaize.openminipump.ui.GuideScreen
import de.sgitaize.openminipump.ui.MainScreen
import de.sgitaize.openminipump.ui.PairingScreen
import de.sgitaize.openminipump.ui.SettingsScreen
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.io.File
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/**
 * Renders the main screens with demo data on the JVM (no device needed). Fails if a screen
 * crashes while composing; with -Pscreenshots=<dir> the PNGs are written there.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [35], qualifiers = "de-rDE-w411dp-h891dp-xxhdpi")
class ScreensTest {
    @get:Rule val compose = createComposeRule()

    private val model: AppModel by lazy {
        val app = ApplicationProvider.getApplicationContext<OpenMinipumpApp>()
        app.getSharedPreferences("openminipump", Context.MODE_PRIVATE).edit()
            .putBoolean("demoMode", true).putInt("termsAcceptedVersion", Terms.VERSION).putString("sensorType", "simplera").commit()
        app.model.also { assertTrue(it.demo) }
    }

    private fun capture(name: String, dialog: Boolean = false) {
        val dir = System.getProperty("omp.screenshots") ?: return
        val node = if (dialog) compose.onNode(androidx.compose.ui.test.isDialog()) else compose.onRoot()
        node.captureRoboImage(File(dir, "$name.png").path)
    }

    @Test
    fun main() {
        compose.setContent { AppTheme("light") { MainScreen(model, 0, {}, {}) } }
        waitFor("bis")
        capture("android-main")
    }

    @Test
    fun mainDark() {
        compose.setContent { AppTheme("dark") { MainScreen(model, 0, {}, {}) } }
        waitFor("bis")
        capture("android-main-dark")
    }

    /** Results are calculated off the main thread. */
    private fun waitFor(text: String) = compose.waitUntil(20_000) { compose.onAllNodesWithText(text, substring = true).fetchSemanticsNodes().isNotEmpty() }

    private fun show(name: String, waitFor: String? = null, design: String = "standard", theme: String = "light", content: @androidx.compose.runtime.Composable () -> Unit) {
        compose.setContent { AppTheme(theme, design) { content() } }
        compose.waitForIdle()
        waitFor?.let(::waitFor)
        capture("android-$name")
    }

    private fun page(design: String, theme: String = "light") {
        show("outlook-$design-$theme", design = design, theme = theme) { MainScreen(model, 0, {}, {}) }
        compose.onNodeWithText("Ausblick").performClick()
        waitFor("im Zielbereich in den letzten")
        compose.waitForIdle()
        capture("android-outlook-$design-$theme")
    }

    @Test fun outlook() = page("standard")
    @Test fun outlookDark() = page("standard", "dark")
    @Test fun outlookNeon() = page("neon")
    @Test fun outlookRetro() = page("retro")

    @Test fun mainTerminal() = show("main-terminal", "bis", "terminal") { MainScreen(model, 0, {}, {}) }
    @Test fun mainRetro() = show("main-retro", "bis", "retro") { MainScreen(model, 0, {}, {}) }
    @Test fun mainNeon() = show("main-neon", "bis", "neon") { MainScreen(model, 0, {}, {}) }
    @Test fun mainPaper() = show("main-paper", "bis", "paper") { MainScreen(model, 0, {}, {}) }

    @Test
    fun mainForecast() {
        model.prefs.set(Feature.FORECAST, true)
        show("main-forecast", "In 30 min etwa") { MainScreen(model, 0, {}, {}) }
        model.prefs.set(Feature.FORECAST, false)
    }

    /** A switch has to move right away, not only after the page is opened again. */
    private fun toggles(label: String, onAtFirst: Boolean = false, content: @androidx.compose.runtime.Composable () -> Unit) {
        compose.setContent { AppTheme("light") { content() } }
        val row = compose.onNode(androidx.compose.ui.test.isToggleable() and androidx.compose.ui.test.hasText(label, substring = true))
        row.performScrollTo()
        for (on in listOf(onAtFirst, !onAtFirst, onAtFirst)) {
            if (on) row.assertIsOn() else row.assertIsOff()
            row.performClick()
            compose.waitForIdle()
        }
        row.performClick() // back to the default for the other tests
    }

    @Test fun reminderSwitch() = toggles("Sensor läuft ab") { RemindersScreen(model) {} }
    @Test fun weekSwitch() = toggles("Wochenrückblick") { FeaturesScreen(model) {} }
    @Test fun forecastSettingsStayOffWithoutConfirmation() {
        compose.setContent { AppTheme("light") { FeaturesScreen(model) {} } }
        val row = compose.onNode(androidx.compose.ui.test.isToggleable() and androidx.compose.ui.test.hasText("30-Minuten-Prognose", substring = true))
        row.performScrollTo().performClick()
        row.assertIsOff()
        compose.onNodeWithText("Verstanden, einschalten").performClick()
        compose.waitForIdle()
        row.assertIsOn()
        model.prefs.set(Feature.FORECAST, false)
    }
    @Test fun alarmSwitch() = toggles("Keine Daten", model.alarms.config.value.noDataEnabled) { AlarmSettingsScreen(model) {} }
    @Test fun nightscoutSwitch() = toggles("Zu Nightscout hochladen") { NightscoutSettingsScreen(model) {} }

    @Test fun settings() = show("settings") { SettingsScreen(model, {}, {}) }
    @Test fun settingsTerminal() = show("settings-terminal", design = "terminal") { SettingsScreen(model, {}, {}) }
    @Test fun pumpSettings() = show("pump") { PumpSettingsScreen(model, {}, {}) }
    @Test fun nightscout() = show("nightscout") { NightscoutSettingsScreen(model) {} }
    @Test fun api() = show("api") { ApiSettingsScreen(model) {} }
    @Test fun appearance() = show("appearance") { AppearanceScreen(model) {} }
    @Test fun info() = show("info") { InfoScreen(model, {}, {}) }
    @Test fun statistics() = show("statistics", "GMI") { StatisticsScreen(model, {}, {}) }
    @Test fun week() = show("week", "Tag für Tag") { WeekScreen(model, null) {} }
    @Test fun messages() = show("messages") { PumpMessagesScreen(model) {} }
    @Test fun report() = show("report", "Bericht teilen") { ReportScreen(model) {} }

    /** Long words, small phone, large font: nothing may crash or get lost. */
    @Test
    @Config(sdk = [35], qualifiers = "ru-rRU-w320dp-h640dp-xhdpi", fontScale = 1.3f)
    fun smallPhoneMain() = show("small-main", "до") { MainScreen(model, 0, {}, {}) }

    @Test
    @Config(sdk = [35], qualifiers = "es-rES-w320dp-h640dp-xhdpi", fontScale = 1.3f)
    fun smallPhoneFeatures() = show("small-features") { FeaturesScreen(model) {} }

    @Test
    @Config(sdk = [35], qualifiers = "nl-rNL-w320dp-h640dp-xhdpi", fontScale = 1.3f)
    fun smallPhoneStatistics() = show("small-statistics", "GMI") { StatisticsScreen(model, {}, {}) }

    @Test
    @Config(sdk = [35], qualifiers = "it-rIT-w320dp-h640dp-xhdpi", fontScale = 1.3f)
    fun smallPhoneSettings() = show("small-settings") { SettingsScreen(model, {}, {}) }

    @Test
    fun reminders() {
        ReminderKind.entries.forEach { model.prefs.set(it, true) }
        show("reminders") { RemindersScreen(model) {} }
        ReminderKind.entries.forEach { model.prefs.set(it, false) }
    }

    /** The estimates are only switched on after the warning was confirmed. */
    @Test
    fun featuresAskBeforeAnEstimate() {
        show("features") { FeaturesScreen(model) {} }
        for ((title, question, feature) in listOf(
            Triple("30-Minuten-Prognose", "Prognose einschalten?", Feature.FORECAST), Triple("Essen vergessen", "„Essen vergessen“ einschalten?", Feature.MEAL_HINT),
        )) {
            compose.onNodeWithText(title).performScrollTo().performClick()
            compose.onNodeWithText(question).assertExists()
            capture("android-warning-${feature.name}", dialog = true)
            compose.onNodeWithText("Abbrechen").performClick()
            assertFalse(model.prefs.isOn(feature))
            compose.onNodeWithText(title).performScrollTo().performClick()
            compose.onNodeWithText("Verstanden, einschalten").performClick()
            assertTrue(model.prefs.isOn(feature))
            compose.onNodeWithText(title).performScrollTo().performClick()
            assertFalse(model.prefs.isOn(feature), "off without a question")
        }
    }

    /** The same page as the PDF, in every language. */
    @Test
    fun reportPage() {
        val app = ApplicationProvider.getApplicationContext<OpenMinipumpApp>()
        val now = java.time.Instant.now()
        val history = kotlinx.coroutines.runBlocking { model.store.history() }
        for (code in listOf("de", "en", "ru", "es", "it", "nl")) {
            org.robolectric.RuntimeEnvironment.setQualifiers(code)
            for (days in listOf(14, 90)) {
                val report = de.sgitaize.minimedkit.GlucoseReport.of(history.readings, history.treatments, days, 70, 180, now)!!
                val page = ReportPage(report, history.readings.first().date, "Erika Mustermann", 70, 180, code == "nl", now)
                val b = android.graphics.Bitmap.createBitmap(ReportPage.WIDTH_PT * 2, ReportPage.HEIGHT_PT * 2, android.graphics.Bitmap.Config.ARGB_8888)
                page.draw(android.graphics.Canvas(b).apply { scale(2f, 2f) })
                System.getProperty("omp.screenshots")?.let { dir -> File(dir, "report-$code-$days.png").outputStream().use { b.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it) } }
            }
        }
        assertTrue(ReportFile.name(now).endsWith(".pdf"))
        ReportFile.clear(app)
    }

    @Test
    fun guide() {
        compose.setContent { AppTheme("light") { GuideScreen {} } }
        compose.waitForIdle()
        capture("android-guide")
    }

    @Test
    fun widget() {
        val app = ApplicationProvider.getApplicationContext<OpenMinipumpApp>()
        val latest = model.store.latest!!
        val view = GlucoseWidget.views(app).apply(app, android.widget.FrameLayout(app))
        val value = view.findViewById<android.widget.TextView>(R.id.widget_value).text.toString()
        val detail = view.findViewById<android.widget.TextView>(R.id.widget_detail).text.toString()
        kotlin.test.assertEquals(latest.mgdl.toString(), value)
        assertTrue(detail.startsWith("mg/dL"), detail)
    }

    @Test
    fun pairing() {
        compose.setContent { AppTheme("light") { PairingScreen(model) {} } }
        compose.waitForIdle()
        capture("android-pairing")
    }

    @Test
    fun alarms() {
        compose.setContent { AppTheme("light") { AlarmSettingsScreen(model) {} } }
        compose.waitForIdle()
        capture("android-alarms")
    }
}
