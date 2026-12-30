package com.picad.securecardwallet

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsNode
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.style.TextOverflow

/** Looks for what a person would call "cut off" or "crowded", and for buttons a screen reader can't name. */
object LayoutCheck {
    private fun SemanticsNode.words() = config.getOrNull(SemanticsProperties.EditableText)?.text ?: config.getOrNull(SemanticsProperties.Text)?.joinToString(" ") { it.text } ?: ""
    private fun SemanticsNode.up() = generateSequence(parent) { it.parent }
    private fun SemanticsNode.scrolls() = config.getOrNull(SemanticsActions.ScrollBy) != null
    private fun SemanticsNode.all(): List<SemanticsNode> = listOf(this) + children.flatMap { it.all() }

    /** [parts]: the root of the unmerged tree. [whole]: the root of the merged tree, as a screen reader sees it. */
    fun problems(parts: SemanticsNode, whole: SemanticsNode): List<String> {
        val found = mutableListOf<String>(); val seen = mutableListOf<Pair<SemanticsNode, Rect>>()
        parts.all().forEach { n ->
            val layout = mutableListOf<TextLayoutResult>()
            n.config.getOrNull(SemanticsActions.GetTextLayoutResult)?.action?.invoke(layout)
            val text = layout.firstOrNull() ?: return@forEach
            val words = n.words(); if (words.isBlank()) return@forEach
            val field = n.config.getOrNull(SemanticsActions.SetText) != null || n.up().any { it.config.getOrNull(SemanticsActions.SetText) != null }
            val shortened = text.layoutInput.overflow == TextOverflow.Ellipsis   // "Long na…" says that there is more
            val tall = text.multiParagraph.height - text.size.height > text.size.height * 0.12f / text.lineCount   // rounding makes nearly every text a little too tall
            val wide = (0 until text.lineCount).any { text.getLineRight(it) - text.getLineLeft(it) - text.size.width > 3f }
            if ((tall || wide || text.multiParagraph.didExceedMaxLines) && !shortened && !field) found += "cut off: \"$words\""
            if (!field && '@' !in words && "//" !in words) for (line in 0 until text.lineCount - 1) {
                val end = text.getLineEnd(line); val t = text.layoutInput.text.text
                val word = t.take(end).takeLastWhile { !it.isWhitespace() } + t.drop(end).takeWhile { !it.isWhitespace() }   // one with a digit is a password or a code, which may break anywhere
                if (end in 1 until t.length && t[end - 1].isLetter() && t[end].isLetter() && t.length < 60 && word.none { it.isDigit() } || end in 1 until t.length && t.length < 9 && t.none { it.isWhitespace() }) { found += "broken in the middle of a word: \"$words\""; break }
            }
            val shown = n.boundsInRoot
            if (shown.isEmpty || n.up().any { it.scrolls() }) { if (!shown.isEmpty) seen += n to shown; return@forEach }
            if (!field && (n.size.width - shown.width > 2 || n.size.height - shown.height > 2)) found += "partly hidden: \"$words\""
            seen += n to shown
        }
        for (i in seen.indices) for (j in i + 1 until seen.size) {
            val (a, ra) = seen[i]; val (b, rb) = seen[j]
            if (a.up().any { it.id == b.id } || b.up().any { it.id == a.id }) continue
            val both = ra.intersect(rb); if (both.width <= 2 || both.height <= 2) continue
            if (both.width * both.height > 0.15f * minOf(ra.width * ra.height, rb.width * rb.height)) found += "on top of each other: \"${a.words()}\" and \"${b.words()}\""
        }
        whole.all().forEach { n ->
            val c = n.config
            if (c.getOrNull(SemanticsActions.OnClick) == null || n.boundsInRoot.isEmpty || c.getOrNull(SemanticsProperties.HideFromAccessibility) != null) return@forEach
            if (n.words().isBlank() && c.getOrNull(SemanticsProperties.ContentDescription).isNullOrEmpty() && c.getOrNull(SemanticsActions.SetText) == null)
                found += "a button without a name for a screen reader (${c.getOrNull(SemanticsProperties.Role) ?: "no role"}, near ${nearest(n, seen)})"
        }
        return found.distinct()
    }
    private fun nearest(n: SemanticsNode, texts: List<Pair<SemanticsNode, Rect>>) =
        texts.minByOrNull { (_, r) -> (r.center - n.boundsInRoot.center).getDistance() }?.let { "\"${it.first.words()}\"" } ?: "nothing"
}
