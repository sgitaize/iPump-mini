// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.openminipump

import org.json.JSONObject
import java.util.Locale

/**
 * Texts whose key is the German text, like in the iOS app: everything that comes from the protocol
 * library (sensor states, modes, pump alerts) and all screens that exist on both systems. The
 * translations in assets/l10n are generated from the iOS string catalog by
 * Scripts/android_l10n.py, so both apps say the same. Texts that only exist on Android are
 * string resources (values/ = German source).
 */
object L10n {
    /** The language the resources were resolved to; never one the app does not offer. */
    val code: String get() = OpenMinipumpApp.string(R.string.l10n_code)

    /** For numbers and dates: the language of the app, with the region of the phone if it fits. */
    val locale: Locale
        get() {
            val code = code
            val locales = OpenMinipumpApp.instance.resources.configuration.locales
            return (0 until locales.size()).map { locales[it] }.firstOrNull { it.language == code } ?: Locale.forLanguageTag(REGIONS[code] ?: code)
        }

    private val REGIONS = mapOf("de" to "de-DE", "en" to "en-US", "es" to "es-ES", "it" to "it-IT", "nl" to "nl-NL", "ru" to "ru-RU")

    private val cache = mutableMapOf<String, Map<String, String>>()

    private fun table(code: String): Map<String, String> = synchronized(cache) {
        cache.getOrPut(code) {
            if (code == "de") return@getOrPut emptyMap()
            val json = JSONObject(OpenMinipumpApp.instance.assets.open("l10n/$code.json").bufferedReader().use { it.readText() })
            json.keys().asSequence().associateWith { json.getString(it) }
        }
    }

    /** Translation of a German text; unknown texts stay as they are. [args] as in `String.format`. */
    fun tr(german: String, vararg args: Any): String {
        val table = table(code)
        val text = table[german] ?: unknown(german, table)
        return if (args.isEmpty()) text.replace("%%", "%") else String.format(locale, text, *args)
    }

    /** "Pumpenmeldung 0x0123" and "Unbekannt (0x12)" carry a number that is in no table. */
    private fun unknown(german: String, table: Map<String, String>): String {
        for ((prefix, key) in listOf("Pumpenmeldung " to "Pumpenmeldung %s", "Unbekannt " to "Unbekannt %s")) {
            if (german.startsWith(prefix)) table[key]?.let { return it.replace("%s", german.removePrefix(prefix)) }
        }
        return german
    }

    /** Number in the format of the language. */
    fun number(value: Double, digits: Int): String = String.format(locale, "%.${digits}f", value)
}
