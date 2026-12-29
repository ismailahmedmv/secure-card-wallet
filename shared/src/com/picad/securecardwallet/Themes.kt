package com.picad.securecardwallet

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.VerifiedUser
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Canvas
import androidx.compose.ui.graphics.ClipOp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.FilterQuality
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.drawscope.CanvasDrawScope
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.clipPath
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.ceil

/** The look is the one NETFONE has: Glass Light and Glass Dark. */
enum class ThemeMode(val title: String, val sub: String) {
    SYSTEM("Automatic", "Follows this device"), LIGHT("Glass Light", "Bright glass over soft colour"), DARK("Glass Dark", "Midnight blue")
}

class ThemeSettings(private val prefs: Prefs?) {
    var mode by mutableStateOf(prefs?.getString("theme.mode", null)?.let { runCatching { ThemeMode.valueOf(it) }.getOrNull() } ?: ThemeMode.SYSTEM); private set
    fun set(mode: ThemeMode) { this.mode = mode; prefs?.edit()?.putString("theme.mode", mode.name)?.apply() }
}

/** A soft patch of colour behind the glass. [x] and [y] are parts of the screen, the radii are for a phone 390 points wide. */
class Wash(val color: Color, val x: Float, val y: Float, val rx: Dp, val ry: Dp)

data class Palette(val dark: Boolean) {
    private fun pick(light: Long, dark: Long) = Color(if (this.dark) dark else light)
    val ink = pick(0xFF141821, 0xFFEEF2FF)
    val secondary = pick(0xFF565C6A, 0xFF93A0C4)
    /** Filled buttons and switches. */
    val accent = pick(0xFF3E63DD, 0xFF2F7CF6)
    /** Words and icons that can be tapped. */
    val link = pick(0xFF3358D4, 0xFF8FB4FF)
    val danger = pick(0xFFCE2C31, 0xFFFF8A8D)
    val warning = pick(0xFF9A5B00, 0xFFFFC768)
    val good = pick(0xFF1A7F45, 0xFF7EE2A8)
    val hairline = pick(0x14141821, 0x1AA0B9FF)
    val switchOff = pick(0xFFD3D6DE, 0xFF2A3557)
    /** Behind small buttons and headings. */
    val soft = pick(0x1A3E63DD, 0x29A0B9FF)
    /** Behind the chosen one of a few options. */
    val chosen = if (dark) Color(0x612F7CF6) else Color.White
    val background = pick(0xFFF4F6FB, 0xFF0A0F22)
    val base = if (dark) listOf(Color(0xFF0B1430), Color(0xFF0A0F22), Color(0xFF070A17)) else listOf(background, background, background)
    val washes = if (dark) listOf(Wash(Color(0x592F5BFF), 1f, 0f, 260.dp, 260.dp), Wash(Color(0x2B7B3CFF), 0f, 1f, 220.dp, 220.dp))
        else listOf(Wash(Color(0x613E63DD), 0f, 0f, 420.dp, 340.dp), Wash(Color(0x470EA5E9), 1f, 0.35f, 370.dp, 340.dp), Wash(Color(0x388B5CF6), 0f, 1f, 420.dp, 390.dp))
    val panel: Brush = Brush.verticalGradient(if (dark) listOf(Color(0xFF161D38), Color(0xFF161D38)) else listOf(Color.White.copy(0.78f), Color.White.copy(0.60f)))
    val panelEdge: Brush = Brush.verticalGradient(if (dark) listOf(Color(0xFF2A3354), Color(0xFF2A3354)) else listOf(Color.White, Color.White.copy(0.55f)))
    val shadow = if (dark) Color.Transparent else Color(0xFF1E285A)
    /** The tab bar, which lists scroll towards. */
    val bar = pick(0xE6FFFFFF, 0xF2151C3C)
    val tab = if (dark) Color.White.copy(0.12f) else Color(0x26787880)
    /** Dialogs. */
    val sheet = pick(0xFFFBFCFF, 0xFF1A2246)
    val outline = pick(0x4D141821, 0x59A0B9FF)
    val scheme = (if (dark) darkColorScheme() else lightColorScheme()).copy(primary = link, onPrimary = if (dark) Color(0xFF0B1430) else Color.White, background = background, onBackground = ink,
        surface = sheet, onSurface = ink, onSurfaceVariant = secondary, surfaceContainerHigh = sheet, surfaceContainerHighest = switchOff, outline = outline, outlineVariant = hairline,
        secondaryContainer = if (dark) Color(0x612F7CF6) else Color(0x243E63DD), onSecondaryContainer = link, error = danger)
}

val LocalPalette = staticCompositionLocalOf { Palette(true) }
val LocalThemeSettings = staticCompositionLocalOf { ThemeSettings(null) }
/** Cards and panels 18, big buttons 14, fields 12, small buttons 10. */
val ThemeShapes = Shapes(extraSmall = RoundedCornerShape(12.dp), small = RoundedCornerShape(10.dp), medium = RoundedCornerShape(14.dp), large = RoundedCornerShape(18.dp), extraLarge = RoundedCornerShape(18.dp))

@Composable fun rememberPalette(t: ThemeSettings): Palette {
    val sys = isSystemInDarkTheme()
    val dark = when (t.mode) { ThemeMode.SYSTEM -> sys; ThemeMode.DARK -> true; ThemeMode.LIGHT -> false }
    return remember(dark) { Palette(dark) }
}

/** A glass panel. Its soft shadow is drawn only around it, because it would show through the glass. */
fun Modifier.glass(radius: Dp = 18.dp) = composed {
    val p = LocalPalette.current; val shape = RoundedCornerShape(radius)
    drawWithCache {
        val r = minOf(radius.toPx(), size.minDimension / 2); val inside = Path().apply { addRoundRect(RoundRect(0f, 0f, size.width, size.height, CornerRadius(r))) }
        onDrawBehind {
            if (!p.dark) clipPath(inside, ClipOp.Difference) {
                for (i in 1..5) { val g = (i * 2).dp.toPx(); drawRoundRect(p.shadow.copy(alpha = 0.014f), Offset(-g, 3.dp.toPx() - g), Size(size.width + 2 * g, size.height + 2 * g), CornerRadius(r + g)) }
            }
        }
    }.clip(shape).background(p.panel).border(1.dp, p.panelEdge, shape)
}

/** The colours of the screen, without anything on it. Painted once, small, and then only shown: painting them again for every frame made scrolling a third slower. */
private fun Modifier.backdrop(p: Palette) = drawWithCache {
    val small = Size(ceil(size.width / 4).coerceAtLeast(1f), ceil(size.height / 4).coerceAtLeast(1f)); val picture = ImageBitmap(small.width.toInt(), small.height.toInt())
    CanvasDrawScope().draw(Density(density / 4), layoutDirection, Canvas(picture), small) { paintBackdrop(p) }
    val whole = IntSize(ceil(size.width).toInt(), ceil(size.height).toInt())
    onDrawBehind { drawImage(picture, dstSize = whole, filterQuality = FilterQuality.Low) }
}
private fun DrawScope.paintBackdrop(p: Palette) {
    // Wider windows get larger patches, up to a point.
    val s = (size.width / 390.dp.toPx()).coerceAtMost(1.8f)
    // From the top left to the bottom right, 15 degrees off straight down.
    val lean = size.height * 0.13f
    drawRect(Brush.linearGradient(0f to p.base[0], 0.55f to p.base[1], 1f to p.base[2], start = Offset(size.width / 2 - lean, 0f), end = Offset(size.width / 2 + lean, size.height)))
    p.washes.forEach { w -> val r = w.rx.toPx() * s; val at = Offset(w.x * size.width, w.y * size.height)
        withTransform({ scale(1f, w.ry / w.rx, at) }) { drawCircle(Brush.radialGradient(listOf(w.color, w.color.copy(alpha = 0f)), at, r), r, at) } }
}

@Composable
fun AppBackground(wide: Boolean = false, content: @Composable BoxScope.() -> Unit) {
    Box(Modifier.fillMaxSize().clip(RoundedCornerShape(0.dp)).backdrop(LocalPalette.current)) {
        // Android fills the window; on a wide desktop window the content stays readable in the middle.
        Box(Modifier.align(Alignment.TopCenter).widthIn(max = if (wide) Dp.Unspecified else LocalPlatform.current.maxContentWidth).fillMaxSize(), content = content)
    }
}

/** The app's own blue, behind a white shield. */
val LogoBlue = Brush.verticalGradient(listOf(Color(0xFF2E7DF5), Color(0xFF0848C2)))

/** Material Symbols Rounded icon on a coloured rounded tile (Settings rows). */
private val tileColors = mapOf(
    "Fingerprint" to 0xFF34C759, "Pin" to 0xFF8E8E93, "Lock" to 0xFF007AFF, "Folder" to 0xFF007AFF, "EventBusy" to 0xFFFF9500, "DeleteForever" to 0xFFFF3B30,
    "Person" to 0xFF8E8E93, "Logout" to 0xFF5856D6, "PersonRemove" to 0xFFFF3B30, "Cloud" to 0xFF34C759, "CloudUpload" to 0xFF00C7BE, "CloudDownload" to 0xFF30B0C7,
    "Key" to 0xFFFF9500, "Palette" to 0xFFFF3B30, "Contrast" to 0xFFAF52DE, "CloudSync" to 0xFF32ADE6, "Sync" to 0xFF34C759, "AccountCircle" to 0xFF4285F4,
    "Mail" to 0xFF007AFF, "PhoneIphone" to 0xFF1C1C1E, "Notifications" to 0xFFFF9500,
)
@Composable fun IconTile(icon: ImageVector, color: Color? = null, size: Int = 30) {
    val c = color ?: Color(tileColors[icon.name.substringAfterLast('.')] ?: 0xFF007AFF)
    Box(Modifier.size(size.dp).clip(RoundedCornerShape((size * 0.27f).dp)).background(c), contentAlignment = Alignment.Center) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size((size * 0.6f).dp))
    }
}
/** The shield, as on the lock screen and at the top of Settings. */
@Composable fun ShieldTile(size: Dp) {
    Box(Modifier.size(size).clip(RoundedCornerShape(size * 0.27f)).background(LogoBlue), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.VerifiedUser, null, Modifier.size(size * 0.5f), Color.White) }
}

/** A square button with only an icon, in a title bar. */
@Composable fun SquareButton(icon: ImageVector, name: String, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Box(modifier.size(44.dp).glass(12.dp).clickable(role = Role.Button, onClick = onClick), contentAlignment = Alignment.Center) { Icon(icon, name, Modifier.size(20.dp), LocalPalette.current.ink) }
}

/** 36 high, but it takes taps on 48. */
@Composable fun SmallButton(text: String, modifier: Modifier = Modifier, icon: ImageVector? = null, filled: Boolean = false, onClick: () -> Unit) {
    val p = LocalPalette.current; val color = if (filled) Color.White else p.link
    Box(modifier.clip(RoundedCornerShape(10.dp)).clickable(role = Role.Button, onClick = onClick).heightIn(min = 48.dp), contentAlignment = Alignment.Center) {
        Row(Modifier.heightIn(min = 36.dp).clip(RoundedCornerShape(10.dp)).background(if (filled) p.accent else p.soft).padding(horizontal = 14.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
            if (icon != null) { Icon(icon, null, Modifier.size(18.dp), color); Spacer(Modifier.width(8.dp)) }
            Text(text, color = color, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        }
    }
}

/** An icon above a word, for a few choices side by side. */
@Composable fun ActionTile(title: String, icon: ImageVector, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val link = LocalPalette.current.link
    Column(modifier.heightIn(min = 64.dp).glass(14.dp).clickable(role = Role.Button, onClick = onClick).padding(10.dp), Arrangement.Center, Alignment.CenterHorizontally) {
        Icon(icon, null, Modifier.size(22.dp), link); Spacer(Modifier.height(6.dp)); Text(title, color = link, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    }
}

/** The one switch of the app, with a name for a screen reader. */
@Composable
fun NamedSwitch(name: String, on: Boolean, modifier: Modifier = Modifier, onChange: (Boolean) -> Unit) {
    val p = LocalPalette.current
    val track by animateColorAsState(if (on) p.accent else p.switchOff); val at by animateDpAsState(if (on) 23.dp else 3.dp)
    Box(modifier.toggleable(on, role = Role.Switch, onValueChange = onChange).semantics { contentDescription = name }.size(54.dp, 48.dp), contentAlignment = Alignment.Center) {
        Box(Modifier.size(50.dp, 30.dp).clip(RoundedCornerShape(9.dp)).background(track)) { Box(Modifier.offset { androidx.compose.ui.unit.IntOffset(at.roundToPx(), 3.dp.roundToPx()) }.size(24.dp).clip(RoundedCornerShape(7.dp)).background(Color.White)) }
    }
}

@Composable
fun ThemePickerDialog(t: ThemeSettings, onDone: () -> Unit) {
    val p = LocalPalette.current
    AlertDialog(onDismissRequest = onDone, title = { Text("Theme") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            ThemeMode.entries.forEach { m ->
                val on = t.mode == m
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).clickable(role = Role.RadioButton) { t.set(m) }.semantics { selected = on }
                    .border(if (on) 2.dp else 1.dp, if (on) p.link else p.outline, RoundedCornerShape(14.dp)).padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
                    when (m) {
                        ThemeMode.SYSTEM -> Row { ThemePreview(Palette(false), 20.dp); ThemePreview(Palette(true), 20.dp) }
                        else -> ThemePreview(Palette(m == ThemeMode.DARK), 40.dp)
                    }
                    Spacer(Modifier.width(12.dp))
                    Column(Modifier.weight(1f)) { Text(m.title, color = p.ink, fontWeight = FontWeight.SemiBold); Text(m.sub, fontSize = 12.sp, color = p.secondary) }
                    if (on) Icon(Icons.Rounded.CheckCircle, null, tint = p.link)
                }
            }
        }
    }, confirmButton = { TextButton(onClick = onDone) { Text("Done") } })
}

@Composable private fun ThemePreview(p: Palette, width: Dp) = CompositionLocalProvider(LocalPalette provides p) {
    Column(Modifier.size(width, 60.dp).clip(RoundedCornerShape(8.dp)).backdrop(p).border(1.dp, p.outline, RoundedCornerShape(8.dp)).padding(4.dp), Arrangement.spacedBy(4.dp)) {
        Box(Modifier.fillMaxWidth().height(18.dp).clip(RoundedCornerShape(4.dp)).background(cardBrush(0)))
        repeat(2) { Box(Modifier.fillMaxWidth().height(10.dp).clip(RoundedCornerShape(3.dp)).background(p.panel).border(0.5.dp, p.panelEdge, RoundedCornerShape(3.dp))) }
    }
}
