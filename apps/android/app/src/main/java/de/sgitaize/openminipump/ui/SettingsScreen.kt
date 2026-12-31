// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.openminipump.ui

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.MenuBook
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Brush
import androidx.compose.material.icons.filled.CloudUpload
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.filled.Router
import androidx.compose.material.icons.filled.Schedule
import androidx.compose.material.icons.filled.Vaccines
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import de.sgitaize.openminipump.AppModel
import de.sgitaize.openminipump.R
import de.sgitaize.openminipump.Units
import de.sgitaize.openminipump.alarms.Reminders
import de.sgitaize.openminipump.api.LocalApiServer
import java.net.Inet4Address
import java.net.NetworkInterface
import java.time.Instant
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext


/** One short list, sorted by what the user wants to do; everything else is one tap away on its own page. */
@Composable
fun SettingsScreen(model: AppModel, open: (Screen) -> Unit, back: () -> Unit) {
    val phase by model.link.phase.collectAsState()
    val prefs = model.prefs
    SettingsPage(model, stringResource(R.string.settings), { model.restartApi(); back() }) {
        fun state(on: Boolean) = if (on) tr("an") else tr("aus")
        val reminders = Reminders.activeCount(prefs)
        Group {
            SettingsRow(tr("Pumpe & Sensor"), Icons.Filled.Vaccines, AppColors.bolus, if (model.demo) stringResource(R.string.demo_mode) else stringResource(phase.labelRes)) { open(Screen.PUMP) }
        }
        Group {
            SettingsRow(tr("Funktionen"), Icons.Filled.AutoAwesome, AppColors.autoCorrection) { open(Screen.FEATURES) }
            SettingsRow(tr("Alarme"), Icons.Filled.NotificationsActive, AppColors.low) { open(Screen.ALARMS) }
            SettingsRow(tr("Erinnerungen"), Icons.Filled.Schedule, AppColors.carbs, if (reminders == 0) tr("aus") else tr("%d an", reminders)) { open(Screen.REMINDERS) }
        }
        Group { SettingsRow(tr("Aussehen"), Icons.Filled.Brush, Color(0xFF5C5BD6)) { open(Screen.APPEARANCE) } }
        SectionHeader(tr("Daten weitergeben"))
        Group(top = 0) {
            SettingsRow("Nightscout", Icons.Filled.CloudUpload, Color(0xFF0F8FB3), state(prefs.nsEnabled)) { open(Screen.NIGHTSCOUT) }
            SettingsRow(tr("Lokale API & Pebble"), Icons.Filled.Router, Color(0xFF6B7280)) { open(Screen.API) }
        }
        Group {
            SettingsRow(tr("Anleitung"), Icons.AutoMirrored.Filled.MenuBook, AppColors.ok) { open(Screen.GUIDE) }
            SettingsRow(tr("Info"), Icons.Filled.Info, Color(0xFF6B7280)) { open(Screen.INFO) }
        }
    }
}

@Composable
private fun Group(top: Int = 14, content: @Composable ColumnScope.() -> Unit) = CardBox(Modifier.padding(top = top.dp), content = content)

@Composable
private fun SettingsRow(title: String, icon: ImageVector, color: Color, value: String? = null, onClick: () -> Unit) {
    val design = LocalDesign.current
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(32.dp).background(design.page ?: color, design.shape(8.dp)), contentAlignment = Alignment.Center) {
            Icon(icon, null, Modifier.size(19.dp), tint = design.accent ?: Color.White)
        }
        Column(Modifier.weight(1f).padding(horizontal = 12.dp)) {
            Text(title)
            value?.let { Caption(it) }
        }
        Chevron()
    }
}

@Composable
fun PumpSettingsScreen(model: AppModel, open: (Screen) -> Unit, back: () -> Unit) {
    val prefs = model.prefs
    val phase by model.link.phase.collectAsState()
    val serial by model.link.pumpSerial.collectAsState()
    val firmware by model.link.pumpFirmware.collectAsState()
    val context = LocalContext.current
    SettingsPage(model, tr("Pumpe & Sensor"), back) {
        SectionHeader(stringResource(R.string.section_pump))
        CardBox {
            LabeledRow(stringResource(R.string.name_in_pump), "Mobile ${model.link.advertisedName}")
            LabeledRow(stringResource(R.string.serial), serial ?: "–")
            LabeledRow(stringResource(R.string.firmware), firmware ?: "–")
            LabeledRow(stringResource(R.string.connection), if (model.demo) stringResource(R.string.demo_mode) else stringResource(phase.labelRes))
            if (model.config.devGuard.devMode) LabeledRow(stringResource(R.string.dev_mode), stringResource(R.string.dev_mode_on))
            LinkRow(stringResource(R.string.key_database)) { open(Screen.KEY_IMPORT) }
            LinkRow(stringResource(R.string.pair_pump)) { open(Screen.PAIRING) }
            LinkRow(stringResource(R.string.battery_optimization), stringResource(R.string.battery_optimization_detail)) {
                context.startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
            }
        }
        SectionHeader(stringResource(R.string.section_sensor))
        CardBox {
            for ((value, label) in listOf("" to R.string.sensor_unset, "simplera" to R.string.sensor_simplera, "guardian" to R.string.sensor_guardian)) {
                RadioRow(stringResource(label), prefs.sensorType == value) { prefs.sensorType = value }
            }
        }
    }
}

@Composable
fun NightscoutSettingsScreen(model: AppModel, back: () -> Unit) {
    val prefs = model.prefs
    val nsOk by model.uploader.lastSuccess.collectAsState()
    val nsError by model.uploader.lastError.collectAsState()
    val scope = rememberCoroutineScope()
    var testResult by remember { mutableStateOf<String?>(null) }
    var testing by remember { mutableStateOf(false) }
    SettingsPage(model, "Nightscout", back) {
        CardBox {
            SwitchRow(stringResource(R.string.ns_upload), prefs.nsEnabled) { prefs.nsEnabled = it }
            if (prefs.nsEnabled) {
                TextSetting(prefs.nsUrl, "https://dein-nightscout.example", KeyboardType.Uri) { prefs.nsUrl = it }
                TextSetting(prefs.nsSecret, stringResource(R.string.ns_secret_hint), KeyboardType.Password, secret = true) { prefs.nsSecret = it }
                SwitchRow(stringResource(R.string.ns_devicestatus), prefs.nsDeviceStatus) { prefs.nsDeviceStatus = it }
                SwitchRow(stringResource(R.string.ns_treatments), prefs.nsTreatments) { prefs.nsTreatments = it }
                if (prefs.nsTreatments) SwitchRow(stringResource(R.string.ns_auto_basal), prefs.nsAutoBasal) { prefs.nsAutoBasal = it }
                TextButton(enabled = !testing && prefs.nsUrl.isNotEmpty(), onClick = {
                    testing = true
                    scope.launch {
                        testResult = withContext(Dispatchers.IO) { model.uploader.test() }
                        testing = false
                    }
                }) { Text(stringResource(if (testing) R.string.testing else R.string.test_connection)) }
                testResult?.let { Caption(it) }
                LabeledRow(stringResource(R.string.last_upload), nsOk?.let(::fmtTime) ?: "–")
                nsError?.let { Caption(it, color = AppColors.low) }
                TextButton(onClick = { model.uploader.syncAsync() }) { Text(stringResource(R.string.upload_now)) }
                TextButton(onClick = { model.uploader.resetUploadMarker(); model.uploader.syncAsync() }) { Text(stringResource(R.string.reupload_24h)) }
            }
            Caption(stringResource(R.string.ns_footer))
        }
    }
}

@Composable
fun ApiSettingsScreen(model: AppModel, back: () -> Unit) {
    val prefs = model.prefs
    val apiState by model.apiState.collectAsState()
    SettingsPage(model, tr("Lokale API & Pebble"), back) {
        CardBox {
            LabeledRow(stringResource(R.string.status), when (apiState) {
                "lan" -> stringResource(R.string.api_running_lan, LocalApiServer.PORT)
                "local" -> stringResource(R.string.api_running_local, LocalApiServer.PORT)
                "error" -> stringResource(R.string.api_error)
                else -> stringResource(R.string.api_stopped)
            })
            UrlRow(stringResource(R.string.api_on_this_phone), "http://127.0.0.1:${LocalApiServer.PORT}/status.html")
            SwitchRow(stringResource(R.string.api_allow_lan), prefs.apiAllowLan) { prefs.apiAllowLan = it; model.restartApi() }
            if (prefs.apiAllowLan) {
                TextSetting(prefs.apiSecret, stringResource(R.string.api_secret_hint), KeyboardType.Password, secret = true) {
                    prefs.apiSecret = it
                    model.restartApi()
                }
                if (prefs.apiSecret.isEmpty()) {
                    Caption(stringResource(R.string.api_no_secret), color = warningText())
                } else {
                    val ip = remember(apiState) { wifiIPv4() }
                    if (ip != null) {
                        UrlRow(stringResource(R.string.api_in_lan), "http://$ip:${LocalApiServer.PORT}/status.html")
                        UrlRow(stringResource(R.string.api_clients), "http://$ip:${LocalApiServer.PORT}")
                    } else {
                        Caption(stringResource(R.string.api_no_wifi), color = warningText())
                    }
                    Caption(stringResource(R.string.api_basic_auth))
                }
            }
            SwitchRow(stringResource(R.string.pebble_monitor), prefs.pebbleMonitor) { model.setPebbleMonitor(it) }
            if (prefs.pebbleMonitor) {
                Stepper(stringResource(R.string.pebble_after, prefs.pebbleMinutes), prefs.pebbleMinutes, 10, 60, 5) { prefs.pebbleMinutes = it }
                Caption(stringResource(R.string.pebble_footer))
                LabeledRow(stringResource(R.string.pebble_last), model.pebbleLastRequest.takeIf { it > 0 }?.let { fmtTime(Instant.ofEpochMilli(it)) } ?: "–")
            }
            Caption(stringResource(R.string.api_footer))
        }
    }
}

@Composable
fun AppearanceScreen(model: AppModel, back: () -> Unit) {
    val prefs = model.prefs
    val context = LocalContext.current
    SettingsPage(model, tr("Aussehen"), back) {
        SectionHeader(tr("Design"))
        CardBox {
            DesignPicker(LocalDesign.current) { prefs.design = it.key }
            if (LocalDesign.current != AppDesign.STANDARD) {
                Caption(tr("Hell oder Dunkel kannst du nur beim Design Standard wählen. Das Widget ändert sich durch das Design nicht."))
            }
        }
        SectionHeader(tr("Anzeige"))
        CardBox {
            if (LocalDesign.current == AppDesign.STANDARD) for ((value, label) in listOf("system" to R.string.like_system, "light" to R.string.light, "dark" to R.string.dark)) {
                RadioRow(stringResource(label), prefs.theme == value) { prefs.theme = value }
            }
            if (Build.VERSION.SDK_INT >= 33) {
                LinkRow(stringResource(R.string.language), stringResource(R.string.language_detail)) {
                    context.startActivity(Intent(Settings.ACTION_APP_LOCALE_SETTINGS, Uri.parse("package:${context.packageName}")))
                }
            }
            Caption(stringResource(R.string.unit))
            RadioRow("mg/dL", !prefs.unitMmol) { prefs.unitMmol = false }
            RadioRow("mmol/L", prefs.unitMmol) { prefs.unitMmol = true }
            Stepper(stringResource(R.string.range_low, Units.format(prefs.low, prefs.unitMmol)), prefs.low, 60, 100, 5) { prefs.low = it }
            Stepper(stringResource(R.string.range_high, Units.format(prefs.high, prefs.unitMmol)), prefs.high, 120, 250, 10) { prefs.high = it }
            Caption(stringResource(R.string.appearance_footer))
        }
    }
}

@Composable
fun InfoScreen(model: AppModel, open: (Screen) -> Unit, back: () -> Unit) {
    val prefs = model.prefs
    SettingsPage(model, tr("Info"), back) {
        CardBox {
            SwitchRow(stringResource(R.string.demo_mode), prefs.demoMode) { on -> if (on) model.enterDemo() else prefs.demoMode = false }
            if (prefs.demoMode || model.demo) Caption(stringResource(R.string.demo_footer))
            LinkRow(stringResource(R.string.terms)) { open(Screen.TERMS) }
            LinkRow(stringResource(R.string.log)) { open(Screen.LOG) }
            LinkRow(stringResource(R.string.about_title)) { open(Screen.ABOUT) }
        }
    }
}

@Composable
fun RadioRow(label: String, selected: Boolean, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick), verticalAlignment = Alignment.CenterVertically) {
        RadioButton(selected = selected, onClick = onClick)
        Text(label)
    }
}

@Composable
fun Stepper(label: String, value: Int, min: Int, max: Int, step: Int, onChange: (Int) -> Unit) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        TextButton(enabled = value - step >= min, onClick = { onChange(value - step) }) { Text("−") }
        TextButton(enabled = value + step <= max, onClick = { onChange(value + step) }) { Text("+") }
    }
}

@Composable
private fun TextSetting(value: String, hint: String, type: KeyboardType, secret: Boolean = false, onCommit: (String) -> Unit) {
    var text by remember { mutableStateOf(value) }
    OutlinedTextField(
        value = text,
        onValueChange = { text = it; onCommit(it.trim()) },
        placeholder = { Text(hint) },
        singleLine = true,
        visualTransformation = if (secret) PasswordVisualTransformation() else androidx.compose.ui.text.input.VisualTransformation.None,
        keyboardOptions = KeyboardOptions(keyboardType = type),
        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
    )
}

@Composable
private fun UrlRow(title: String, url: String) {
    val context = LocalContext.current
    Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Caption(title)
            Text(url, fontFamily = FontFamily.Monospace, style = MaterialTheme.typography.bodySmall)
        }
        IconButton(onClick = {
            (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("URL", url))
        }) { Icon(Icons.Filled.ContentCopy, stringResource(R.string.copy_url)) }
    }
}

private fun wifiIPv4(): String? = try {
    NetworkInterface.getNetworkInterfaces().toList()
        .filter { it.isUp && !it.isLoopback && (it.name.startsWith("wlan") || it.name.startsWith("eth")) }
        .flatMap { it.inetAddresses.toList() }
        .firstOrNull { it is Inet4Address }?.hostAddress
} catch (_: Exception) {
    null
}
