// SPDX-License-Identifier: GPL-3.0-or-later
// Looks of the app ("Design" in Settings › Appearance), the same as on iOS. STANDARD is the plain
// Material look. The widget and the PDF report always use the standard look.
package de.sgitaize.openminipump.ui

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.sgitaize.openminipump.L10n

/** Texts shared with the iOS app; the key is the German text, see [L10n]. */
internal fun tr(german: String, vararg args: Any): String = L10n.tr(german, *args)

/** The colours are null where the standard look follows Material. */
enum class AppDesign(
    val key: String,
    /** The designs have one fixed appearance; only the standard look follows light and dark. */
    val dark: Boolean?,
    val font: FontFamily?,
    val numberWeight: FontWeight,
    val ink: Color?,
    val accent: Color?,
    val page: Color?,
    val card: Color?,
    val border: BorderStroke?,
    private val radius: Dp?,
    /** Glucose below / above the target range: enough contrast on [page], clearly apart from [accent]. */
    val low: Color,
    val high: Color,
) {
    STANDARD("standard", null, null, FontWeight.Bold, null, null, null, null, null, null, AppColors.low, AppColors.warn),
    TERMINAL("terminal", true, FontFamily.Monospace, FontWeight.Bold, Color(0xFFC4FFD0), Color(0xFF39E66B), Color(0xFF050B07), Color(0xFF0B1710),
        BorderStroke(1.dp, Color(0xFF39E66B).copy(alpha = 0.45f)), 2.dp, Color(0xFFFF5A5A), Color(0xFFFFC247)),
    RETRO("retro", false, null, FontWeight.Black, Color(0xFF4A2C1A), Color(0xFF1F7A74), Color(0xFFF6E7C8), Color(0xFFFFF8E7),
        BorderStroke(2.dp, Color(0xFF4A2C1A)), 16.dp, Color(0xFFB00020), Color(0xFFA85A00)),
    NEON("neon", true, null, FontWeight.Bold, Color(0xFFF4ECFF), Color(0xFF3CE6F5), Color(0xFF150A2E), Color(0xFF24124A),
        BorderStroke(1.dp, Brush.linearGradient(listOf(Color(0xFFFF4FD8), Color(0xFF3CE6F5)))), 18.dp, Color(0xFFFF5A5A), Color(0xFFFFC247)),
    PAPER("paper", false, FontFamily.Serif, FontWeight.Normal, Color(0xFF1C1B19), Color(0xFF34506B), Color(0xFFF5F2EA), Color(0xFFFCFAF5),
        BorderStroke(0.7.dp, Color(0xFF1C1B19).copy(alpha = 0.25f)), 2.dp, Color(0xFFB00020), Color(0xFFA85A00));

    val title: String
        get() = when (this) {
            STANDARD -> tr("Standard")
            TERMINAL -> tr("Terminal")
            RETRO -> tr("Retro")
            NEON -> tr("Neon")
            PAPER -> tr("Papier")
        }

    fun shape(standard: Dp) = RoundedCornerShape(radius ?: standard)

    /** Background of a page with the decoration of the design. */
    fun background(): Modifier = when (this) {
        STANDARD -> Modifier
        TERMINAL, PAPER -> Modifier.background(page!!)
        NEON -> Modifier.background(Brush.verticalGradient(listOf(page!!, Color(0xFF2B1055), Color(0xFF5A1A6B))))
        RETRO -> Modifier.background(page!!).drawBehind {
            val h = 6.dp.toPx() // at the very bottom, where no text stays
            RETRO_STRIPES.forEachIndexed { i, c ->
                drawRect(c.copy(alpha = 0.8f), Offset(0f, size.height - (3 - i) * h), Size(size.width, h))
            }
        }
    }

    companion object {
        fun of(key: String) = entries.firstOrNull { it.key == key } ?: STANDARD
    }
}

private val RETRO_STRIPES = listOf(Color(0xFFD9A441), Color(0xFFD9682B), Color(0xFF1F7A74))

val LocalDesign = staticCompositionLocalOf { AppDesign.STANDARD }

@Composable
fun AppTheme(theme: String, design: String = AppDesign.STANDARD.key, content: @Composable () -> Unit) {
    val d = AppDesign.of(design)
    val dark = d.dark ?: when (theme) {
        "light" -> false
        "dark" -> true
        else -> isSystemInDarkTheme()
    }
    val base = if (dark) darkColorScheme(primary = Color(0xFF7FB2FF)) else lightColorScheme(primary = Color(0xFF1E6FD9))
    val scheme = if (d == AppDesign.STANDARD) base else {
        val ink = d.ink!!
        val card = d.card!!
        val accent = d.accent!!
        base.copy(
            primary = accent, onPrimary = d.page!!, secondaryContainer = accent.copy(alpha = 0.25f), onSecondaryContainer = ink,
            background = d.page, onBackground = ink, surface = d.page, onSurface = ink,
            surfaceVariant = card, onSurfaceVariant = ink.copy(alpha = 0.72f), outline = ink.copy(alpha = 0.5f), outlineVariant = ink.copy(alpha = 0.2f),
            surfaceContainerLowest = card, surfaceContainerLow = card, surfaceContainer = card, surfaceContainerHigh = card, surfaceContainerHighest = card,
        )
    }
    CompositionLocalProvider(LocalDesign provides d) {
        MaterialTheme(colorScheme = scheme, typography = d.font?.let(::typography) ?: Typography(), content = content)
    }
}

private fun typography(font: FontFamily): Typography {
    fun TextStyle.f() = copy(fontFamily = font)
    return Typography().run {
        copy(
            displayLarge.f(), displayMedium.f(), displaySmall.f(), headlineLarge.f(), headlineMedium.f(), headlineSmall.f(),
            titleLarge.f(), titleMedium.f(), titleSmall.f(), bodyLarge.f(), bodyMedium.f(), bodySmall.f(), labelLarge.f(), labelMedium.f(), labelSmall.f(),
        )
    }
}

/** Range colour: low red, high orange, in range neutral. */
@Composable
fun rangeColor(mgdl: Int, low: Int, high: Int): Color = LocalDesign.current.let {
    if (mgdl < low) it.low else if (mgdl > high) it.high else MaterialTheme.colorScheme.onSurface
}

/** Orange for text: the bright one is hard to read on a light page. */
@Composable
fun warningText(): Color = LocalDesign.current.let {
    if (it == AppDesign.STANDARD && MaterialTheme.colorScheme.background.luminance() > 0.5f) Color(0xFFA85A00) else it.high
}

/** Small previews to choose the design from. */
@Composable
fun DesignPicker(selected: AppDesign, onSelect: (AppDesign) -> Unit) {
    Column(Modifier.padding(vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        for (row in AppDesign.entries.chunked(3)) {
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                for (d in row) {
                    Column(
                        Modifier.weight(1f).selectable(selected == d, role = Role.RadioButton) { onSelect(d) },
                        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Preview(d, selected == d)
                        Text(d.title, style = MaterialTheme.typography.bodySmall, fontWeight = if (selected == d) FontWeight.Bold else FontWeight.Normal)
                    }
                }
                repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

@Composable
private fun Preview(d: AppDesign, selected: Boolean) {
    val shape = RoundedCornerShape(12.dp)
    val card = d.shape(6.dp)
    Box(
        Modifier.fillMaxWidth().clip(shape).background(Color.White).then(d.background())
            .border(if (selected) 3.dp else 1.dp, if (selected) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.outline.copy(alpha = 0.4f), shape)
            .padding(10.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
            Text("124", fontSize = 26.sp, fontWeight = d.numberWeight, fontFamily = d.font ?: FontFamily.Default, color = d.ink ?: Color(0xFF1B1B1F))
            Row(
                Modifier.fillMaxWidth().clip(card).background(d.card ?: Color(0xFFECECF2))
                    .border(d.border ?: BorderStroke(0.dp, SolidColor(Color.Transparent)), card).padding(6.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                for (c in listOf(d.low, d.accent ?: AppColors.bolus, d.high)) Box(Modifier.weight(1f).height(7.dp).clip(RoundedCornerShape(2.dp)).background(c))
            }
        }
    }
}
