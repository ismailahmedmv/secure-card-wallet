package com.picad.securecardwallet

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp

/** Code 128, the kind of barcode the iPhone app draws too. Shop scanners read it for both digits and letters. */
object Code128 {
    /** The widths of the bars and gaps of each symbol, starting with a bar. 103 to 105 start a code; the last one ends it. */
    private val SYMBOLS = ("212222 222122 222221 121223 121322 131222 122213 122312 132212 221213 221312 231212 112232 122132 122231 113222 123122 123221 " +
        "223211 221132 221231 213212 223112 312131 311222 321122 321221 312212 322112 322211 212123 212321 232121 111323 131123 131321 112313 132113 132311 " +
        "211313 231113 231311 112133 112331 132131 113123 113321 133121 313121 211331 231131 213113 213311 213131 311123 311321 331121 312113 312311 332111 " +
        "314111 221411 431111 111224 111422 121124 121421 141122 141221 112214 112412 122114 122411 142112 142211 241211 221114 413111 241112 134111 111242 " +
        "121142 121241 114212 124112 124211 411212 421112 421211 212141 214121 412121 111143 111341 131141 114113 114311 411113 411311 113141 114131 311141 " +
        "411131 211412 211214 211232 2331112").split(" ")
    private const val TO_C = 99; private const val TO_B = 100; private const val START_B = 104; private const val START_C = 105; private const val STOP = 106

    /** Card numbers are often typed in groups, but the barcode on the card has no spaces. */
    fun clean(text: String) = text.trim().let { t -> if (t.all { it in '0'..'9' || it == ' ' }) t.replace(" ", "") else t }

    /** The symbols for [text], or null when Code 128 can't hold it. */
    fun values(text: String): List<Int>? {
        if (text.isEmpty() || text.any { it !in ' '..'~' }) return null
        fun digitsFrom(i: Int): Int { var n = i; while (n < text.length && text[n] in '0'..'9') n++; return n - i }
        val out = mutableListOf<Int>(); var i = 0; var pairs = false
        while (i < text.length) {
            val digits = digitsFrom(i)
            // Two digits fit in one symbol. Changing over costs one, so it is only worth it for a longer run.
            if (!pairs && (digits >= 6 || digits >= 4 && (i == 0 || i + digits == text.length) || digits == text.length && digits == 2) && digits % 2 == 0) { out += if (i == 0) START_C else TO_C; pairs = true }
            else if (pairs && digits < 2) { out += TO_B; pairs = false }
            else if (i == 0 && out.isEmpty()) out += START_B
            if (pairs) { out += text.substring(i, i + 2).toInt(); i += 2 } else { out += text[i] - ' '; i++ }
        }
        out += (out[0] + out.drop(1).withIndex().sumOf { (n, v) -> (n + 1) * v }) % 103
        return out + STOP
    }

    /** Widths of bars and gaps in turn, starting with a bar. */
    fun widths(text: String): List<Int>? = values(text)?.flatMap { v -> SYMBOLS[v].map { it - '0' } }
}

/** The empty edge a scanner needs on both sides, in bar widths. */
private const val QUIET = 10

/** A discount card's number as a barcode for the till, with the number below it. Only the number when it can't be a barcode that scans. */
@Composable
fun BarcodePanel(number: String) {
    val platform = LocalPlatform.current
    val code = remember(number) { Code128.clean(number) }; val widths = remember(code) { Code128.widths(code) }
    BoxWithConstraints(Modifier.fillMaxWidth()) {
        // Whole pixels, so every bar has exactly the right width. Bars thinner than about a tenth of a millimetre don't scan.
        val total = widths?.let { it.sum() + 2 * QUIET } ?: 0; val density = LocalDensity.current
        val bar = if (total == 0) 0 else with(density) { minOf((constraints.maxWidth - 12.dp.roundToPx()) / total, 3.dp.roundToPx()) }
        val drawn = widths != null && with(density) { bar.toDp() } >= 0.7.dp
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color.White).padding(horizontal = 6.dp, vertical = 18.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (drawn) {
                    platform.KeepBright()
                    Canvas(Modifier.width(with(density) { (bar * total).toDp() }).height(96.dp).semantics { contentDescription = "Barcode" }) {
                        var x = QUIET * bar
                        widths!!.forEachIndexed { i, w -> if (i % 2 == 0) drawRect(Color.Black, Offset(x.toFloat(), 0f), Size((w * bar).toFloat(), size.height)); x += w * bar }
                    }
                }
                BasicText(number, Modifier.padding(horizontal = 12.dp), maxLines = 1, softWrap = false, style = TextStyle(Color.Black, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold, letterSpacing = 0.1.em),
                    autoSize = TextAutoSize.StepBased(minFontSize = 9.sp, maxFontSize = if (drawn) 20.sp else 26.sp))   // on one line, for the person at the till
            }
            if (drawn && platform.canKeepBright) Text("The screen is brighter while the barcode shows.", fontSize = 12.sp, lineHeight = 1.4.em, textAlign = TextAlign.Center, color = LocalPalette.current.ink.copy(alpha = 0.6f))
        }
    }
}
