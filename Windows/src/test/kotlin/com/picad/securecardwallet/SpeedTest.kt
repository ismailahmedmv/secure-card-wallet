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
        // Slow swipes from the top, so both wallets scroll past the same number of cards.
        fun swipes(): Long {
            val list = onAllNodes(hasScrollToNodeAction()).onFirst(); list.performScrollToIndex(0); waitForIdle()
            val start = System.nanoTime(); repeat(6) { list.performTouchInput { swipeUp(durationMillis = 1000) }; waitForIdle() }; return (System.nanoTime() - start) / 1_000_000
        }
        swipes(); val big = swipes()   // the first ones also start everything up
        fun search(): Long { val start = System.nanoTime(); for (q in listOf("Item 19", "Item 3")) { onNodeWithTag("searchField").performTextReplacement(q); waitForIdle() }; return (System.nanoTime() - start) / 1_000_000 }
        search(); val bigSearch = search()
        // This machine draws without a graphics chip, so the time itself says little. A big wallet mustn't scroll slower than a small one.
        app.vault.store.deleteAll(); app.vault.store.applySync(many.take(400), emptySet()); onNodeWithTag("searchField").performTextReplacement(""); waitForIdle()
        val small = swipes(); println("SPEED 6 swipes: $big ms with 2,000 items, $small ms with 400"); val smallSearch = search(); println("SPEED search: $bigSearch ms with 2,000 items, $smallSearch ms with 400")
        assertTrue("searching gets slower with more cards: $smallSearch ms, then $bigSearch ms", bigSearch < smallSearch * 2 + 1500); assertTrue("scrolling gets slower with more cards: $small ms, then $big ms", big < small * 2 + 1000)
    }
}
