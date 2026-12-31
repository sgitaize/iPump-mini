// SPDX-License-Identifier: GPL-3.0-or-later
package de.sgitaize.openminipump.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material.icons.outlined.Circle
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SegmentedButton
import androidx.compose.material3.SegmentedButtonDefaults
import androidx.compose.material3.SingleChoiceSegmentedButtonRow
import androidx.compose.material3.Surface
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import de.sgitaize.openminipump.Formats
import de.sgitaize.openminipump.R


object AppColors {
    val ok = Color(0xFF2E9E4F)
    val warn = Color(0xFFE08A00)
    val low = Color(0xFFD32F2F)
    val bolus = Color(0xFF1E6FD9)
    val carbs = Color(0xFFF08C00)
    val autoCorrection = Color(0xFF8E44AD)
    val autoBasal = Color(0xFF169C9C)
    val bg = Color(0xFFD32F2F)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ScreenScaffold(
    title: String,
    onBack: (() -> Unit)?,
    actions: @Composable () -> Unit = {},
    titleContent: @Composable () -> Unit = { Text(title) },
    content: @Composable (Modifier) -> Unit,
) {
    val design = LocalDesign.current
    val container = if (design == AppDesign.STANDARD) MaterialTheme.colorScheme.background else Color.Transparent
    Scaffold(modifier = design.background(), containerColor = container, contentColor = MaterialTheme.colorScheme.onBackground, topBar = {
        TopAppBar(
            title = titleContent,
            colors = if (design == AppDesign.STANDARD) TopAppBarDefaults.topAppBarColors()
            else TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent),
            navigationIcon = {
                if (onBack != null) IconButton(onClick = onBack) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
                }
            },
            actions = { actions() },
        )
    }) { padding -> content(Modifier.padding(padding)) }
}

/** Card in the look of the design; [onClick] makes the whole card a button. */
@Composable
fun CardBox(modifier: Modifier = Modifier, tint: Color? = null, onClick: (() -> Unit)? = null, content: @Composable ColumnScope.() -> Unit) {
    val design = LocalDesign.current
    val shape = design.shape(14.dp)
    val color = tint ?: design.card ?: MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.6f)
    val body: @Composable () -> Unit = { Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp), content = content) }
    if (onClick == null) Surface(modifier.fillMaxWidth(), shape, color, MaterialTheme.colorScheme.onSurface, border = design.border, content = body)
    else Surface(onClick, modifier.fillMaxWidth(), shape = shape, color = color, contentColor = MaterialTheme.colorScheme.onSurface, border = design.border, content = body)
}

/** Title of a card that opens a page. */
@Composable
fun CardTitle(text: String, opens: Boolean = false, badge: String? = null) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(text, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
        badge?.let { Badge(it, warningText()) }
        Spacer(Modifier.weight(1f))
        if (opens) Chevron()
    }
}

@Composable
fun Chevron() = Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
fun Badge(text: String, color: Color) {
    Text(text, style = MaterialTheme.typography.labelSmall, fontWeight = FontWeight.SemiBold, color = color,
        modifier = Modifier.background(color.copy(alpha = 0.18f), CircleShape).padding(horizontal = 7.dp, vertical = 2.dp))
}

/** Icon, small title and content next to each other. */
@Composable
fun IconRow(icon: ImageVector, tint: Color = MaterialTheme.colorScheme.onSurfaceVariant, trailing: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(22.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp), content = content)
        trailing?.let { Caption(it) }
    }
}

@Composable
fun Tile(title: String, value: String?, detail: String? = null, ok: Boolean? = null, modifier: Modifier = Modifier) {
    CardBox(modifier) {
        Caption(title)
        Row(verticalAlignment = Alignment.CenterVertically) {
            if (ok != null) {
                Icon(if (ok) Icons.Filled.CheckCircle else Icons.Filled.Warning, null,
                    tint = if (ok) AppColors.ok else AppColors.warn, modifier = Modifier.padding(end = 6.dp))
            }
            Text(value ?: "–", style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold, maxLines = 2)
        }
        if (detail != null) Caption(detail)
    }
}

/** Tiles in two columns, both of a row equally high. */
@Composable
fun TileGrid(tiles: List<@Composable (Modifier) -> Unit>) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        for (row in tiles.chunked(2)) {
            Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                for (t in row) t(Modifier.weight(1f).fillMaxHeight())
                if (row.size == 1) Spacer(Modifier.weight(1f))
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun <T> Segments(options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit) {
    SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        options.forEachIndexed { i, (value, label) ->
            SegmentedButton(value == selected, { onSelect(value) }, SegmentedButtonDefaults.itemShape(i, options.size), icon = {}, contentPadding = PaddingValues(horizontal = 4.dp)) {
                Text(label, maxLines = 1, softWrap = false, autoSize = TextAutoSize.StepBased(8.sp, 14.sp))
            }
        }
    }
}

/** Setting with a menu of choices. */
@Composable
fun <T> ChoiceRow(label: String, options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().clickable { open = true }.padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Box {
            Text(options.firstOrNull { it.first == selected }?.second ?: "–", color = MaterialTheme.colorScheme.primary)
            DropdownMenu(open, { open = false }) {
                for ((value, text) in options) DropdownMenuItem({ Text(text) }, { open = false; onSelect(value) })
            }
        }
    }
}

@Composable
fun HourRow(label: String, hour: Int, onSelect: (Int) -> Unit) =
    ChoiceRow(label, (0..23).map { it to Formats.time(java.time.LocalTime.of(it, 0)) }, hour, onSelect)

@Composable
fun SectionHeader(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.titleSmall,
        color = MaterialTheme.colorScheme.primary,
        modifier = Modifier.padding(top = 18.dp, bottom = 4.dp),
    )
}

@Composable
fun Caption(text: String, color: Color = MaterialTheme.colorScheme.onSurfaceVariant) {
    Text(text, style = MaterialTheme.typography.bodySmall, color = color)
}

@Composable
fun LabeledRow(label: String, value: String) {
    Row(Modifier.fillMaxWidth().padding(vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f))
        Text(value, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

@Composable
fun SwitchRow(label: String, checked: Boolean, detail: String? = null, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().toggleable(checked, role = Role.Switch, onValueChange = onChange).padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Column(Modifier.weight(1f).padding(end = 12.dp)) {
            Text(label)
            if (detail != null) Caption(detail)
        }
        Switch(checked = checked, onCheckedChange = null)
    }
}

@Composable
fun LinkRow(label: String, detail: String? = null, onClick: () -> Unit) {
    Column(Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = 10.dp)) {
        Text(label, color = MaterialTheme.colorScheme.primary)
        if (detail != null) Caption(detail)
    }
}

@Composable
fun SetupRow(done: Boolean, title: String, detail: String?, enabled: Boolean = true, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(enabled = enabled, onClick = onClick).padding(vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Icon(
            if (done) Icons.Filled.CheckCircle else Icons.Outlined.Circle, null,
            tint = if (done) AppColors.ok else MaterialTheme.colorScheme.onSurfaceVariant,
        )
        Spacer(Modifier.width(12.dp))
        Column {
            Text(title)
            if (detail != null) Caption(detail)
        }
    }
}

@Composable
fun GuideItem(icon: ImageVector, title: String, text: String, tint: Color = MaterialTheme.colorScheme.primary) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(22.dp))
        Spacer(Modifier.width(12.dp))
        Column {
            Text(title, style = MaterialTheme.typography.bodyMedium, fontWeight = FontWeight.SemiBold)
            Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
fun Dot(color: Color, size: Int = 10) {
    Box(Modifier.size(size.dp).clip(CircleShape).background(color))
}
