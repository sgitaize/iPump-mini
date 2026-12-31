// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.openminipump.ui

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.graphics.luminance
import androidx.core.view.WindowCompat
import de.sgitaize.openminipump.AppModel
import de.sgitaize.openminipump.OpenMinipumpApp
import de.sgitaize.openminipump.PumpService
import java.time.Instant


enum class Screen {
    MAIN, SETTINGS, PAIRING, KEY_IMPORT, ALARMS, LOG, ABOUT, TERMS, GUIDE,
    PUMP, FEATURES, REMINDERS, APPEARANCE, NIGHTSCOUT, API, INFO,
    STATISTICS, WEEK, REPORT, MESSAGES,
}

class MainActivity : ComponentActivity() {
    companion object {
        /** End of the week to show, in epoch milliseconds: the user tapped the weekly notification. */
        const val EXTRA_WEEK = "week"
    }

    private val model: AppModel by lazy { OpenMinipumpApp.model(this) }

    /** Bumped after the permission dialog, so Compose re-checks the permission state. */
    private var permissionTick by mutableStateOf(0)

    private val permissionLauncher = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        permissionTick++
        startServiceIfReady()
    }

    fun requestPermissions() = permissionLauncher.launch(AppModel.requiredPermissions())

    fun startServiceIfReady() {
        if (model.termsAccepted && AppModel.hasBluetoothPermissions(this)) PumpService.start(this)
    }

    private val stack = mutableStateListOf(Screen.MAIN)

    /** The weekly review ends here if a notification opened it: when it came, not when it was tapped. */
    private var weekEnd: Instant? = null

    /** A tapped weekly notification opens the review on top of the main screen. */
    private fun openWeek(intent: Intent) {
        val end = intent.getLongExtra(EXTRA_WEEK, 0).takeIf { it > 0 } ?: return
        weekEnd = Instant.ofEpochMilli(end)
        stack.clear()
        stack.addAll(listOf(Screen.MAIN, Screen.WEEK))
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openWeek(intent)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putStringArrayList("stack", ArrayList(stack.map { it.name }))
        weekEnd?.let { outState.putLong(EXTRA_WEEK, it.toEpochMilli()) }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        OpenMinipumpApp.instance.followLanguage()
        if (savedInstanceState == null) openWeek(intent) else {
            savedInstanceState.getStringArrayList("stack")?.map(Screen::valueOf)?.let { stack.clear(); stack.addAll(it) }
            weekEnd = savedInstanceState.getLong(EXTRA_WEEK, 0).takeIf { it > 0 }?.let(Instant::ofEpochMilli)
        }
        enableEdgeToEdge()
        startServiceIfReady()
        setContent {
            val version by model.prefs.version.collectAsState()
            AppTheme(theme = version.let { model.prefs.theme }, design = model.prefs.design) {
                SystemBars()
                var onboarding by remember { mutableStateOf(!model.termsAccepted) }
                val pages = rememberSaveableStateHolder()
                fun push(s: Screen) {
                    if (s == Screen.WEEK) weekEnd = null
                    stack.add(s)
                }
                fun pop() { if (stack.size > 1) pages.removeState(stack.removeAt(stack.lastIndex)) }
                /** Keeps page and scroll position of the screens below. */
                @Composable
                fun Top() = stack.last().let { s -> pages.SaveableStateProvider(s) { ScreenHost(s, ::push, ::pop) } }
                BackHandler(enabled = stack.size > 1) { pop() }

                if (onboarding) {
                    OnboardingScreen(model, permissionTick, ::requestPermissions, onOpen = ::push) {
                        onboarding = false
                        startServiceIfReady()
                    }
                    // Screens opened from the onboarding (key import, pairing, guide) overlay it.
                    if (stack.size > 1) Top()
                } else {
                    Top()
                }
            }
        }
    }

    /** Status and navigation bar symbols follow the theme of the app, not that of the phone. */
    @Composable
    private fun SystemBars() {
        val light = MaterialTheme.colorScheme.background.luminance() > 0.5f
        SideEffect {
            WindowCompat.getInsetsController(window, window.decorView).run {
                isAppearanceLightStatusBars = light
                isAppearanceLightNavigationBars = light
            }
        }
    }

    @Composable
    private fun ScreenHost(screen: Screen, push: (Screen) -> Unit, pop: () -> Unit) {
        when (screen) {
            Screen.MAIN -> MainScreen(model, permissionTick, ::requestPermissions, push)
            Screen.SETTINGS -> SettingsScreen(model, push, pop)
            Screen.PAIRING -> PairingScreen(model, pop)
            Screen.KEY_IMPORT -> KeyImportScreen(model, pop)
            Screen.ALARMS -> AlarmSettingsScreen(model, pop)
            Screen.LOG -> LogScreen(model, pop)
            Screen.ABOUT -> AboutScreen(model, pop)
            Screen.TERMS -> TermsScreen(model, pop)
            Screen.GUIDE -> GuideScreen(pop)
            Screen.PUMP -> PumpSettingsScreen(model, push, pop)
            Screen.FEATURES -> FeaturesScreen(model, pop)
            Screen.REMINDERS -> RemindersScreen(model, pop)
            Screen.APPEARANCE -> AppearanceScreen(model, pop)
            Screen.NIGHTSCOUT -> NightscoutSettingsScreen(model, pop)
            Screen.API -> ApiSettingsScreen(model, pop)
            Screen.INFO -> InfoScreen(model, push, pop)
            Screen.STATISTICS -> StatisticsScreen(model, push, pop)
            Screen.WEEK -> WeekScreen(model, weekEnd, pop)
            Screen.REPORT -> ReportScreen(model, pop)
            Screen.MESSAGES -> PumpMessagesScreen(model, pop)
        }
    }

    override fun onResume() {
        super.onResume()
        permissionTick++
        startServiceIfReady()
    }
}
