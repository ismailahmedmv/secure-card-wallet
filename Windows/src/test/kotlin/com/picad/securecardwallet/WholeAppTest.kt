@file:OptIn(ExperimentalTestApi::class)

package com.picad.securecardwallet

import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.test.*
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files
import kotlin.random.Random

/** The whole app with its real files in a temporary folder and [cloud] instead of the internet. */
class TestApp(val cloud: FakeFirebase = FakeFirebase().use(), val phone: Boolean = false) {
    private val dir: File = Files.createTempDirectory("scw").toFile()
    private object Plain : KeyProtector { override fun protect(data: ByteArray) = data; override fun unprotect(data: ByteArray) = data }
    @Volatile var reminded: List<java.time.LocalDate>? = null
    @Volatile var clock = 1_000_000L
    var vault = open(); private set
    private fun open() = Vault(dir, Plain, java.util.Properties(), { clock }) {}.also { RemoteSwitches.init(it.prefs) }
    /** Closes the app and opens it again. */
    fun restart() { vault = open() }

    val windows = WindowsPlatform("test") { {} }
    val platform: Platform = if (!phone) windows else object : Platform by windows {
        // The phone's sizes and extra settings, so the pictures also stand for Android.
        override val hasBiometrics = true
        override val biometricsReady = true
        override val canShareText = true
        override val sideMenu = false
        override val canKeepBright = true
        override val canRemind = true
        override fun remindOn(days: List<java.time.LocalDate>) { reminded = days }
        @Composable override fun reminderPermission(onAnswer: (Boolean) -> Unit) = { onAnswer(true) }
        override val canReportCrashes = true
        override val maxContentWidth = androidx.compose.ui.unit.Dp.Unspecified
        override val pinKeySize = 76.dp
        override val cardShadow = 16.dp
        override val keyStorage = "held in the Android Keystore"
        override val icons = listOf("Midnight", "Ocean", "Emerald", "Sunset", "Rose", "Graphite", "Aurora", "Gold").map { IconChoice(it, it) { windows.icon } }
    }
    private val phoneGoogle = object : GoogleAuthorizer { override suspend fun accessToken(interactive: Boolean): String? = null; override fun signOut() {} }

    @Composable fun Content() = CompositionLocalProvider(LocalPlatform provides platform) {
        with(vault) { VaultApp(store, lock, account, backup, if (phone) phoneGoogle else google, sync, shares, theme, onBiometric = {}) }
    }
    fun back() { windows.goBack() }

    /** Signed in as [email], with a wallet full of made-up items, unlocked unless [locked]. */
    fun seeded(email: String = "alex@example.com", items: List<VaultItem> = DemoData.items, locked: Boolean = false): TestApp = apply {
        val a = FakeFirebase.Account("uid-alex", email, OtherDevice.PASSWORD, confirmed = true).also { cloud.accounts += it }
        kotlinx.coroutines.runBlocking { vault.account.saveSession(FirebaseAuthRest.signIn(a.email, a.password)) }
        vault.account.storeRecoveryCode("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE", true)
        vault.store.applySync(items, emptySet()); vault.lock.setPin("2580"); vault.lock.unlocked = !locked
    }
}

fun phoneTest(size: Size = Size(780f, 1688f), density: Density = Density(2f), test: SkikoComposeUiTest.() -> Unit) = runSkikoComposeUiTest(size, density, block = test)

class WholeAppTest {
    @After fun tearDown() = RemoteSwitches.init(MemoryPrefs())

    private fun walk(phone: Boolean, steps: Walkthrough.(TestApp) -> Unit) = phoneTest {
        val app = TestApp(phone = phone); setContent { app.Content() }
        Walkthrough(Hands(this), app.cloud, hasBiometrics = phone, reminders = phone, back = { runOnUiThread { app.back() }; waitForIdle() }).steps(app)
    }

    @Test fun everyScreenButtonAndSetting() = walk(phone = false) { signUp(); addEditDelete(); everySetting(); syncBetweenTwoDevices(); noNetwork(); sharing(); signOutAndBackIn(); forgotPin(); eraseAndDeleteAccount() }
    @Test fun everyScreenButtonAndSettingWithThePhonesOptions() = walk(phone = true) { signUp(); addEditDelete(); everySetting() }
    @Test fun wrongPinsHaveToWait() = phoneTest {
        val app = TestApp().seeded(); setContent { app.Content() }; val h = Hands(this)
        Walkthrough(h, app.cloud, hasBiometrics = false, reminders = false, back = {}).wrongPins()
        app.clock += 10_000; mainClock.advanceTimeBy(2000); h.see("Too many attempts. Try again in 20 s.")
        app.clock += 21_000; mainClock.advanceTimeBy(2000); h.gone("Too many attempts", part = true); h.pin("2580"); h.see("My Cards")
    }

    @Test fun digitsLandWhereTheyAreTyped() = phoneTest {
        val app = TestApp().seeded(); setContent { app.Content() }; val h = Hands(this); h.tapTag("addButton")
        fun field(label: String) = onNode(hasSetTextAction() and hasText(label))
        fun typed(label: String) = field(label).fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.EditableText].text
        "5123456789012346".forEach { field("Card number").performTextInput("$it"); waitForIdle() }; org.junit.Assert.assertEquals("5123 4567 8901 2346", typed("Card number"))
        "1234".forEach { field("Expiry (MM/YY)").performTextInput("$it"); waitForIdle() }; org.junit.Assert.assertEquals("12/34", typed("Expiry (MM/YY)"))
        field("Card number").performTextInputSelection(androidx.compose.ui.text.TextRange(2)); field("Card number").performTextInput("9"); waitForIdle()
        org.junit.Assert.assertEquals("a digit in the middle", "5192 3456 7890 1234 6", typed("Card number"))
        field("Card number").performTextInput("8"); waitForIdle(); org.junit.Assert.assertEquals("5198 2345 6789 0123 46", typed("Card number"))
    }
    /** Leaving the app doesn't give a second look. */
    @Test fun aOneTimeShareOpensOnce() = phoneTest {
        val app = TestApp().seeded(); setContent { app.Content() }; val h = Hands(this); app.cloud.account("alex@example.com")!!.confirmed = true
        val friend = OtherDevice().apply { signUp("sam@example.com"); newWallet(); app.cloud.account("sam@example.com")!!.confirmed = true }
        kotlinx.coroutines.runBlocking { app.vault.account.freshToken(renew = true); app.vault.shares.refresh(app.vault.account); friend.account.freshToken(renew = true)
            assertTrue(friend.shares.message, friend.shares.send(friend.add(ItemKind.NOTE, "Look once"), "alex@example.com", true, friend.account)); app.vault.shares.refresh(app.vault.account) }
        h.tap("Settings"); h.tap("Shared with me"); h.tap("Secure Note from sam@example.com"); h.see("Look once")
        runOnUiThread { app.vault.lock.lock() }; h.see("Enter PIN"); h.pin("2580"); h.tap("Cards"); h.see("My Cards")
        h.until("the share is gone") { app.cloud.docs.keys.none { it.startsWith("shares/") } }
        kotlinx.coroutines.runBlocking { app.vault.shares.refresh(app.vault.account) }; assertTrue(app.vault.shares.inbox.isEmpty())
    }
    /** The rules on the server refuse very long items. That mustn't stop the others. */
    @Test fun aVeryLongNoteDoesNotStopSync() = phoneTest {
        val app = TestApp().seeded(items = emptyList()); setContent { app.Content() }; val h = Hands(this)
        app.vault.store.upsert(VaultItem(kind = ItemKind.NOTE, title = "Whole book", notes = "word ".repeat(12_000))); app.vault.store.upsert(VaultItem(kind = ItemKind.NOTE, title = "Short"))
        h.tap("Settings"); h.tap("Sync now"); h.see("\"Whole book\" is too long to sync", part = true)
        org.junit.Assert.assertEquals(1, app.cloud.docs.keys.count { "/items/" in it })
    }

    @Test fun forgotPinWipesOnlyAfterAskingAndNeverUnlocks() = phoneTest {
        val app = TestApp().seeded(locked = true); setContent { app.Content() }; val h = Hands(this); val v = app.vault; val all = v.store.items.size
        app.cloud.offline = true
        h.tap("Forgot PIN?"); h.tap("Sign out"); h.see("Your items aren't backed up"); assertTrue(v.store.items.size == all && v.lock.hasPin && v.account.signedIn && !v.lock.unlocked)
        h.tap("Sign out anyway"); h.see("Continue with Email")
        assertTrue("nothing is left here", v.store.items.isEmpty() && !v.lock.hasPin && v.account.recoveryCode == null && !v.account.signedIn && !v.lock.unlocked)
        assertTrue("signing out isn't deleting", v.store.tombstones.isEmpty() && app.cloud.account("alex@example.com") != null)
    }
    /** The person remembers the PIN, or uses a finger, while the app is still saving. */
    @Test fun unlockingStopsForgotPin() = phoneTest {
        val app = TestApp().seeded(locked = true); setContent { app.Content() }; val h = Hands(this); val v = app.vault
        runBlocking { v.sync.paused { h.tap("Forgot PIN?"); h.tap("Sign out"); h.see("Backing up…"); h.pin("2580"); h.see("My Cards") } }
        mainClock.advanceTimeBy(5000); waitForIdle(); Thread.sleep(500); waitForIdle()
        h.see("My Cards"); assertTrue(v.store.items.isNotEmpty() && v.lock.hasPin && v.account.signedIn)
    }
    @Test fun lockingStopsAPinChange() = phoneTest {
        val app = TestApp().seeded(); setContent { app.Content() }; val h = Hands(this)
        h.tap("Settings"); h.tap("Change PIN"); h.pin("2580"); h.see("Choose a new PIN"); runOnUiThread { app.vault.lock.lock() }; waitForIdle()
        h.see("Enter PIN"); h.pin("1111"); h.see("Incorrect PIN"); assertTrue(!app.vault.lock.unlocked)
    }

    /** On a phone, the app is still open for someone who comes back soon. Only what was revealed is hidden again. */
    @Test fun leavingHidesWhatWasRevealed() = phoneTest {
        val app = TestApp(phone = true).seeded(); setContent { app.Content() }; val h = Hands(this)
        fun leaveAndComeBack() { runOnUiThread { app.vault.lock.leave(); app.vault.lock.comeBack() }; waitForIdle() }
        h.tap("Everyday Visa"); h.tapIcon("Show CVV/CVC"); h.tapIcon("Show PIN"); h.see("4821"); leaveAndComeBack(); h.seeIcon("Show PIN"); h.seeIcon("Show CVV/CVC"); h.gone("4821"); h.gone("Enter PIN")
        runOnUiThread { app.back() }; h.tap("Settings"); h.tap("View recovery code"); h.see("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE"); leaveAndComeBack(); h.gone("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE")
    }

    @Test fun aListIsWhereYouLeftIt() = phoneTest {
        val app = TestApp().seeded(items = (10..60).map { VaultItem(kind = ItemKind.BANK_CARD, title = "Card $it", number = "4111 1111 1111 1111") }); setContent { app.Content() }
        val h = Hands(this); val list = { onAllNodes(hasScrollToNodeAction()).onFirst() }
        list().performScrollToNode(hasText("Card 45")); h.tap("Card 45"); h.see("Card number"); h.tapIcon("Back")
        onNodeWithText("Card 45").assertIsDisplayed()
        h.typeTag("searchField", "Card 2"); list().performScrollToNode(hasText("Card 25")); h.tap("Card 25"); h.see("Card number"); h.tapIcon("Back")
        onNodeWithText("Card 25").assertExists(); assertTrue("still searching", onAllNodesWithText("Card 45").fetchSemanticsNodes().isEmpty())
    }
    @Test fun oneSearchFindsEverything() = phoneTest {
        val app = TestApp().seeded(items = DemoData.items + VaultItem(kind = ItemKind.PASSWORD, title = "Bank site", secret = "hidden-4821", website = "visa.example.com")); setContent { app.Content() }
        val h = Hands(this)
        h.tap("Notes"); h.typeTag("searchField", "visa"); h.see("Everyday Visa"); h.see("Bank site"); h.see("Bank Cards"); h.see("Passwords"); assertTrue(!h.sees("Passport"))
        h.tap("Everyday Visa"); h.see("Card number"); h.tapIcon("Back"); h.see("Bank site")
        h.typeTag("searchField", "11111111"); h.see("Everyday Visa"); h.typeTag("searchField", "GYM"); h.see("City Gym")
        h.typeTag("searchField", "4821"); h.see("Nothing found"); h.typeTag("searchField", "hidden"); h.see("Nothing found")   // PINs and passwords aren't searched
        h.tapIcon("Clear search"); h.see("Passport"); h.typeTag("searchField", "visa"); h.tap("Cards"); h.gone("Bank site"); h.see("Gold Amex")
    }
    /** A laptop screen: the menu at the side, and several cards at once. */
    @Test fun aWideWindow() = phoneTest(Size(1366f, 768f), Density(1f)) {
        val app = TestApp().seeded(); setContent { app.Content() }; val h = Hands(this)
        h.see("Add card"); val rows = listOf("Everyday Visa", "Gold Amex", "Travel Card").map { onNodeWithText(it).fetchSemanticsNode().boundsInRoot }
        assertTrue("side by side: $rows", rows.map { it.top }.distinct().size == 1 && rows.map { it.left }.distinct().size == 3)
        h.tap("Passwords"); h.see("Add password"); h.tap("GitHub"); h.see("Login"); h.tap("Notes"); h.see("Passport"); h.tap("Settings"); h.see("Change PIN")
        h.tap("Cards"); h.tapTag("addButton"); h.see("New Bank Card"); h.gone("Lock now"); h.tap("Cancel"); h.tap("Lock now"); h.see("Enter PIN")
    }
    @Test fun remindsBeforeACardExpires() = phoneTest {
        val app = TestApp(phone = true).seeded(items = emptyList()); setContent { app.Content() }; val h = Hands(this)
        h.tap("Add your first card"); h.type("Card name", "Visa"); h.type("Expiry (MM/YY)", "1239"); h.tapTag("saveButton"); h.see("Remind you before a card expires?")
        org.junit.Assert.assertEquals("nothing before a yes", emptyList<Any>(), app.reminded); h.tap("Remind me"); h.until("a reminder") { app.reminded == listOf(java.time.LocalDate.of(2039, 12, 1)) }
        h.tapTag("addButton"); h.type("Card name", "Other"); h.type("Expiry (MM/YY)", "0638"); h.tapTag("saveButton"); h.see("Other"); assertTrue("asked once", !h.sees("Remind me"))
        h.until("both") { app.reminded!!.map { it.year } == listOf(2038, 2039) }
        h.tap("Settings"); h.tap("Back up & sign out"); h.tap("Sign out"); h.see("Continue with Email"); h.until("none after signing out") { app.reminded!!.isEmpty() }
    }
    /** Windows can't remind anyone while the app is closed, so it says it when the app opens. */
    @Test fun aNoteAboutCardsInTheirLastMonth() = phoneTest {
        val now = java.time.LocalDate.now(); val expiry = "%02d/%02d".format(now.monthValue, now.year % 100)
        val app = TestApp().seeded(items = listOf(VaultItem(kind = ItemKind.BANK_CARD, title = "Ends now", expiry = expiry), VaultItem(kind = ItemKind.BANK_CARD, title = "Ends later", expiry = "12/39"))); setContent { app.Content() }; val h = Hands(this)
        h.tap("A card expires at the end of this month"); h.see("Expiring cards"); h.see("Ends now"); assertTrue(!h.sees("Ends later")); h.tap("Ends now"); h.see("This card expires soon"); h.tapIcon("Back"); h.see("Expiring cards"); h.tapIcon("Back")
        h.tapIcon("Close"); h.gone("A card expires at the end of this month"); app.restart(); org.junit.Assert.assertNotNull(app.vault.store.reminders.closed)
    }
    @Test fun aPasswordIsHiddenWhileEditing() = phoneTest {
        val app = TestApp().seeded(); setContent { app.Content() }; val h = Hands(this)
        h.tap("Passwords"); h.tap("Netflix"); h.tapIcon("Edit"); h.see("Edit Password")
        fun shown() = onNode(hasSetTextAction() and hasText("Password")).fetchSemanticsNode().config[androidx.compose.ui.semantics.SemanticsProperties.EditableText].text
        org.junit.Assert.assertEquals("•".repeat(13), shown()); h.tapIcon("Show password"); org.junit.Assert.assertEquals("Popcorn-2026!", shown()); h.tapIcon("Hide password"); org.junit.Assert.assertEquals("•".repeat(13), shown())
    }
    @Test fun whatSyncBringsIsNotSentAgain() = phoneTest {
        val app = TestApp().seeded(); setContent { app.Content() }; val h = Hands(this)
        fun reads() = synchronized(app.cloud) { app.cloud.requests.count { it.method == "GET" && "/items" in it.url } }
        waitUntil("the first sync", 20_000) { !app.vault.sync.busy && app.vault.sync.lastSync > 0 }; mainClock.advanceTimeBy(5000); waitForIdle()
        OtherDevice().apply { signIn("alex@example.com"); assertTrue(join("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE") == null); add(ItemKind.BANK_CARD, "From the other phone"); assertTrue(sync()) }
        val before = reads(); app.vault.lock.unlocked = true
        runOnIdle { kotlinx.coroutines.runBlocking { app.vault.sync.syncNow(app.vault.store, app.vault.account) } }
        h.see("From the other phone"); mainClock.advanceTimeBy(10_000); waitForIdle(); Thread.sleep(500); waitForIdle()
        org.junit.Assert.assertEquals("one sync reads the items once", before + 1, reads())
        app.vault.store.upsert(app.vault.store.items.first().copy(title = "Changed here")); mainClock.advanceTimeBy(5000)
        waitUntil("a change here still syncs", 10_000) { reads() == before + 2 }
    }

    /** Thousands of taps, swipes, typing and Esc in random places. Nothing may crash, and the app must still work afterwards. */
    @Test fun randomTaps() = repeat(4) { round ->
        val seed = 20261227 + round; val random = Random(seed)
        phoneTest {
            val app = TestApp(phone = round % 2 == 0).seeded(); setContent { app.Content() }
            repeat(700) { step ->
                val roots = onAllNodes(isRoot()).fetchSemanticsNodes().size
                try {
                    val root = onAllNodes(isRoot())[random.nextInt(roots)]
                    val spot = Offset(random.nextInt(780).toFloat(), random.nextInt(1688).toFloat())
                    when (random.nextInt(12)) {
                        0 -> root.performTouchInput { swipe(spot, Offset(spot.x, random.nextInt(1688).toFloat()), 120) }
                        1 -> onAllNodes(hasSetTextAction()).let { f -> val n = f.fetchSemanticsNodes().size; if (n > 0) f[random.nextInt(n)].performTextInput(ODD_TEXTS.random(random)) }
                        2 -> runOnUiThread { app.back() }
                        3, 4, 5, 6 -> onAllNodes(hasClickAction()).let { b -> val n = b.fetchSemanticsNodes().size
                            if (n > 0) b[random.nextInt(n)].fetchSemanticsNode().config[SemanticsActions.OnClick].action?.let { runOnUiThread { it() } } }
                        else -> root.performTouchInput { click(spot) }
                    }
                    waitForIdle()
                    if (!app.vault.lock.unlocked && app.vault.lock.hasPin && step % 10 == 0) runOnUiThread { app.vault.lock.unlockedByBiometrics() }
                } catch (e: AssertionError) { if (e.message.orEmpty().let { "could not find" !in it && "Failed to" !in it }) throw AssertionError("seed $seed, step $step", e) }
                catch (e: Throwable) { throw AssertionError("seed $seed, step $step: $e", e) }
            }
            assertTrue("something is on screen", onAllNodes(hasClickAction()).fetchSemanticsNodes().isNotEmpty())
        }
    }

    private companion object { val ODD_TEXTS = listOf("Card", "0000", "🏝️ ރާއްޖެ", "a".repeat(300), "\n\n", "%s \\ \" ' <b>", "٤١١١", " ") }
}
