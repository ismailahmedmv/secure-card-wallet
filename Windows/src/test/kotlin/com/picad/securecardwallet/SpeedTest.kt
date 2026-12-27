@file:OptIn(ExperimentalTestApi::class)

package com.picad.securecardwallet

import androidx.compose.ui.test.*
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Test

/** A wallet far bigger than anyone's. The limits are loose, because test machines are slow: they catch something that got many times slower. */
class SpeedTest {
    @After fun tearDown() = RemoteSwitches.init(MemoryPrefs())
    private val many = (1..2000).map { VaultItem(kind = ItemKind.entries[it % 4], title = "Item $it", number = "4111 1111 1111 1111", notes = "Made up ".repeat(20), colorIndex = it) }
    private fun time(what: String, limitMs: Long, work: () -> Unit) {
        val start = System.nanoTime(); work(); val ms = (System.nanoTime() - start) / 1_000_000
        println("SPEED $what: $ms ms"); assertTrue("$what took $ms ms (limit $limitMs)", ms < limitMs)
    }

    @Test fun twoThousandItems() = phoneTest {
        val app = TestApp().seeded(items = many)
        time("open a wallet of 2,000 items", 3000) { app.restart() }
        assertTrue(app.vault.store.items.size == 2000); app.vault.lock.unlocked = true
        time("save one change", 1500) { app.vault.store.upsert(many[0].copy(title = "Changed")) }
        time("check a PIN", 1500) { app.vault.lock.verify("2580") }
        time("show the first screen", 8000) { setContent { app.Content() } }
        val list = onAllNodes(hasScrollToNodeAction()).onFirst()
        time("40 swipes through the cards", 20000) { repeat(40) { list.performTouchInput { swipeUp(durationMillis = 100) } } }
        time("search", 5000) { onNode(hasSetTextAction() and hasText("Search")).performTextReplacement("Item 1999"); waitForIdle() }
    }
}
