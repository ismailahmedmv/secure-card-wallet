package com.picad.securecardwallet

import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

enum class ThemeStyle(val title: String, val sub: String) { REFINED27("Refined Glass", "Tinted, high-contrast glass"), GLASS26("Clear Glass", "Clear glass over colour") }
enum class ThemeMode(val title: String) { SYSTEM("Automatic"), LIGHT("Light"), DARK("Dark") }

class ThemeSettings(private val prefs: Prefs?) {
    var style by mutableStateOf(prefs?.getString("theme.style", null)?.let { runCatching { ThemeStyle.valueOf(it) }.getOrNull() } ?: ThemeStyle.REFINED27); private set
    var mode by mutableStateOf(prefs?.getString("theme.mode", null)?.let { runCatching { ThemeMode.valueOf(it) }.getOrNull() } ?: ThemeMode.SYSTEM); private set
    fun set(style: ThemeStyle = this.style, mode: ThemeMode = this.mode) {
        this.style = style; this.mode = mode; prefs?.edit()?.putString("theme.style", style.name)?.putString("theme.mode", mode.name)?.apply()
    }
}

data class Palette(val style: ThemeStyle, val dark: Boolean) {
    private val g = style == ThemeStyle.GLASS26
    val accent = Color(if (g) (if (dark) 0xFFA78BFF else 0xFF6D4DFF) else (if (dark) 0xFF5B9CFF else 0xFF0A64FF))
    val ink = if (dark) Color.White else if (g) Color(0xFF1B1640) else Color(0xFF111318)
    val base: List<Color> = if (g) listOf(Color(if (dark) 0xFF100E24 else 0xFFD9D0FF), Color(if (dark) 0xFF100E24 else 0xFFD9D0FF))
        else if (dark) listOf(Color(0xFF0D0F14), Color(0xFF05060A)) else listOf(Color(0xFFF4F6FB), Color(0xFFE8ECF5))
    val blobs: List<Color> = if (!g) emptyList() else if (dark) listOf(Color(0xFF5E1F80), Color(0xFF1B3F86), Color(0xFF0C5A4D)) else listOf(Color(0xFFFFC2EE), Color(0xFFB3D4FF), Color(0xFFB4F5E2))
    val glassFill: Brush = if (g) Brush.linearGradient(if (dark) listOf(Color.White.copy(0.14f), Color.White.copy(0.05f)) else listOf(Color.White.copy(0.55f), Color.White.copy(0.30f)))
        else Brush.linearGradient(listOf(if (dark) Color(0xFF2C2E36).copy(0.72f) else Color.White.copy(0.82f), if (dark) Color(0xFF2C2E36).copy(0.6f) else Color.White.copy(0.7f)))
    val glassEdge: Brush = Brush.linearGradient(if (dark) listOf(Color.White.copy(0.45f), Color.White.copy(0.04f), Color.White.copy(0.22f))
        else listOf(Color.White.copy(0.95f), Color.White.copy(0.3f), Color.White.copy(0.7f)))
    val bar = if (dark) (if (g) Color(0xE6151230) else Color(0xF0121318)) else (if (g) Color(0xE6EDE7FF) else Color(0xF2FFFFFF))
    val surface = if (dark) (if (g) Color(0xFF1C1838) else Color(0xFF1C1D22)) else (if (g) Color(0xFFF1EDFF) else Color.White)
    val scheme get() = if (dark) darkColorScheme(primary = accent, background = base[0], surface = surface, surfaceContainerHigh = surface, onSurface = ink, onBackground = ink, secondaryContainer = accent.copy(0.25f))
        else lightColorScheme(primary = accent, background = base[0], surface = surface, surfaceContainerHigh = surface, onSurface = ink, onBackground = ink, secondaryContainer = accent.copy(0.18f))
}

val LocalPalette = staticCompositionLocalOf { Palette(ThemeStyle.REFINED27, true) }
val LocalThemeSettings = staticCompositionLocalOf { ThemeSettings(null) }

@Composable fun rememberPalette(t: ThemeSettings): Palette {
    val sys = isSystemInDarkTheme()
    val dark = when (t.mode) { ThemeMode.SYSTEM -> sys; ThemeMode.DARK -> true; ThemeMode.LIGHT -> false }
    return remember(t.style, dark) { Palette(t.style, dark) }
}

fun Modifier.glass(shape: Shape = RoundedCornerShape(22.dp)) = composed {
    val p = LocalPalette.current
    this.clip(shape).background(p.glassFill).border(1.dp, p.glassEdge, shape)
}

@Composable
fun AppBackground(wide: Boolean = false, content: @Composable BoxScope.() -> Unit) {
    val p = LocalPalette.current
    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(p.base))) {
        if (p.blobs.isNotEmpty()) {
            Box(Modifier.size(380.dp).offset((-120).dp, (-40).dp).background(Brush.radialGradient(listOf(p.blobs[0].copy(0.9f), Color.Transparent))))
            Box(Modifier.size(380.dp).align(Alignment.CenterEnd).offset(150.dp, 0.dp).background(Brush.radialGradient(listOf(p.blobs[1].copy(0.9f), Color.Transparent))))
            Box(Modifier.size(380.dp).align(Alignment.BottomStart).offset((-60).dp, 120.dp).background(Brush.radialGradient(listOf(p.blobs[2].copy(0.9f), Color.Transparent))))
        } else if (!p.dark) {
            Box(Modifier.size(420.dp).offset((-160).dp, (-120).dp).background(Brush.radialGradient(listOf(p.accent.copy(0.10f), Color.Transparent))))
        } else Box(Modifier.size(420.dp).offset((-160).dp, (-120).dp).background(Brush.radialGradient(listOf(p.accent.copy(0.16f), Color.Transparent))))
        // Android fills the window; on a wide desktop window the content stays readable in the middle.
        Box(Modifier.align(Alignment.TopCenter).widthIn(max = if (wide) Dp.Unspecified else LocalPlatform.current.maxContentWidth).fillMaxSize(), content = content)
    }
}

/** Material Symbols Rounded icon on a coloured rounded tile (Settings rows). */
private val tileColors = mapOf(
    "Fingerprint" to 0xFF34C759, "Pin" to 0xFF5856D6, "Lock" to 0xFF8E8E93, "Folder" to 0xFF0A84FF, "EventBusy" to 0xFFFF9500, "DeleteForever" to 0xFFFF3B30,
    "Person" to 0xFF8E8E93, "Logout" to 0xFF5856D6, "PersonRemove" to 0xFFFF3B30, "Cloud" to 0xFF0A84FF, "CloudUpload" to 0xFF32ADE6, "CloudDownload" to 0xFF30B0C7,
    "Key" to 0xFFFF9F0A, "Palette" to 0xFFAF52DE, "Contrast" to 0xFFFF2D55, "CloudSync" to 0xFF32ADE6, "Sync" to 0xFF34C759, "AccountCircle" to 0xFF4285F4,
    "Mail" to 0xFF0A84FF, "PhoneIphone" to 0xFF1C1C1E,
)
@Composable fun IconTile(icon: ImageVector, color: Color? = null, size: Int = 30) {
    val c = color ?: Color(tileColors[icon.name.substringAfterLast('.')] ?: 0xFF0A84FF)
    Box(Modifier.size(size.dp).clip(RoundedCornerShape((size * 0.26f).dp)).background(Brush.verticalGradient(listOf(c.copy(alpha = 0.85f), c))), contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size((size * 0.6f).dp))
    }
}

@Composable
fun ThemePickerDialog(t: ThemeSettings, onDone: () -> Unit) {
    AlertDialog(onDismissRequest = onDone, title = { Text("Theme") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            ThemeStyle.entries.forEach { s ->
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).clickable { t.set(style = s) }
                    .border(if (t.style == s) 2.dp else 1.dp, if (t.style == s) LocalPalette.current.accent else Color.Gray.copy(0.3f), RoundedCornerShape(16.dp)).padding(10.dp),
                    verticalAlignment = Alignment.CenterVertically) {
                    Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) { ThemePreview(Palette(s, false)); ThemePreview(Palette(s, true)) }
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) { Text(s.title, fontWeight = FontWeight.SemiBold); Text(s.sub, fontSize = 12.sp, color = LocalContentColor.current.copy(0.6f)) }
                    if (t.style == s) Icon(Icons.Rounded.CheckCircle, null, tint = LocalPalette.current.accent)
                }
            }
            Choice(ThemeMode.entries.map { it.title }, ThemeMode.entries.indexOf(t.mode)) { t.set(mode = ThemeMode.entries[it]) }
        }
    }, confirmButton = { TextButton(onClick = onDone) { Text("Done") } })
}

@Composable private fun ThemePreview(p: Palette) {
    Box(Modifier.size(40.dp, 70.dp).clip(RoundedCornerShape(9.dp)).background(Brush.verticalGradient(p.base))) {
        if (p.blobs.isNotEmpty()) { Box(Modifier.size(30.dp).offset((-6).dp, 4.dp).background(Brush.radialGradient(listOf(p.blobs[0], Color.Transparent)))); Box(Modifier.size(30.dp).offset(16.dp, 36.dp).background(Brush.radialGradient(listOf(p.blobs[1], Color.Transparent)))) }
        Column(Modifier.padding(5.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Box(Modifier.fillMaxWidth().height(18.dp).clip(RoundedCornerShape(4.dp)).background(Brush.linearGradient(listOf(p.accent, p.accent.copy(0.6f)))))
            repeat(2) { Box(Modifier.fillMaxWidth().height(10.dp).clip(RoundedCornerShape(3.dp)).background(p.glassFill)) }
        }
    }
}
