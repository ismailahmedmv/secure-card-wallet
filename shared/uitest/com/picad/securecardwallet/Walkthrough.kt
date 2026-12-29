@file:OptIn(ExperimentalTestApi::class)

package com.picad.securecardwallet

import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue

/** Settings kept in memory. */
class MemoryPrefs : Prefs {
    val values = java.util.concurrent.ConcurrentHashMap<String, Any>()
    override fun getString(key: String, default: String?) = values[key] as? String ?: default
    override fun getBoolean(key: String, default: Boolean) = values[key] as? Boolean ?: default
    override fun getLong(key: String, default: Long) = values[key] as? Long ?: default
    override fun edit() = object : Prefs.Editor {
        override fun putString(key: String, value: String?) = apply { if (value == null) values.remove(key) else values[key] = value }
        override fun putBoolean(key: String, value: Boolean) = apply { values[key] = value }
        override fun putLong(key: String, value: Long) = apply { values[key] = value }
        override fun remove(key: String) = apply { values.remove(key) }
        override fun apply() {}
        override fun commit() = true
    }
}

/** Another device with the app on it, without a screen. */
class OtherDevice {
    private val prefs = MemoryPrefs()
    val account = AccountStore(prefs, SecurePrefs(prefs, null)); val store = VaultStore(null, null, prefs = prefs)
    val sync = SyncManager(prefs); val shares = ShareCenter()
    fun signUp(email: String, password: String = PASSWORD) = runBlocking { account.saveSession(FirebaseAuthRest.signUp(email, password)) }
    fun signIn(email: String, password: String = PASSWORD) = runBlocking { account.saveSession(FirebaseAuthRest.signIn(email, password)) }
    fun newWallet(): String = RecoveryCode.generate().also { account.storeRecoveryCode(it, true) }
    /** Joins the synced wallet. Null when it worked. */
    fun join(code: String) = runBlocking { sync.useCode(code, store, account) }
    fun sync() = runBlocking { sync.syncNow(store, account) }
    fun add(kind: ItemKind, title: String, number: String = "", secret: String = "") = VaultItem(kind = kind, title = title, number = number, secret = secret).also(store::upsert)
    fun item(title: String) = store.items.firstOrNull { it.title == title }

    companion object { const val PASSWORD = "Made-up-pass1" }
}

/** Uses the app the way a person does: looks for words on the screen, taps and types. */
class Hands(val ui: ComposeUiTest, private val patience: Long = 15_000, private val onPhone: Boolean = false) {
    private var typed = false
    private fun exists(m: SemanticsMatcher) = ui.onAllNodes(m).fetchSemanticsNodes(atLeastOneRootRequired = false).isNotEmpty()
    private fun waitFor(m: SemanticsMatcher) = until("on screen: ${m.description}") { exists(m) }

    fun see(text: String, part: Boolean = false) = waitFor(hasText(text, substring = part))
    fun seeIcon(description: String) = waitFor(hasContentDescription(description))
    fun gone(text: String, part: Boolean = false) = until("gone: $text") { !exists(hasText(text, substring = part)) }
    fun sees(text: String, part: Boolean = false) = exists(hasText(text, substring = part))

    private fun press(m: SemanticsMatcher) {
        waitFor(m)
        val node = ui.onAllNodes(m).onLast()   // a dialog comes after the screen behind it
        runCatching { node.performScrollTo() }
        if (onPhone) settle(node)
        node.performClick(); ui.waitForIdle()
    }
    /** After typing, the phone's keyboard slides in and moves the buttons. A person taps where the button has stopped. */
    private fun settle(node: SemanticsNodeInteraction) {
        if (typed) { Thread.sleep(800); typed = false }
        fun place() = runCatching { node.performScrollTo() }.let { ui.waitForIdle(); node.fetchSemanticsNode().boundsInWindow }
        var was = place(); repeat(20) { Thread.sleep(100); val now = place(); if (now == was) return; was = now }
    }
    fun tap(text: String) = press(hasText(text) and hasClickAction() and !hasSetTextAction())
    fun tapIcon(description: String) = press(hasContentDescription(description) and hasClickAction() or
        (hasClickAction() and hasAnyDescendant(hasContentDescription(description))))
    fun tapTag(tag: String) = press(hasTestTag(tag))
    /** The message about a copy covers the bottom of the screen. Scrolling past a button first keeps it out from under there. */
    fun scrollTo(text: String) { waitFor(hasText(text)); ui.onAllNodes(hasText(text)).onLast().performScrollTo() }
    fun flip(switch: String) = press(isToggleable() and hasContentDescription(switch))
    fun type(field: String, value: String) {
        val m = hasSetTextAction() and hasText(field); waitFor(m)
        val node = ui.onAllNodes(m).onLast(); runCatching { node.performScrollTo() }
        node.performTextReplacement(value); ui.waitForIdle(); typed = true
    }
    fun typeTag(tag: String, value: String) { waitFor(hasTestTag(tag)); ui.onNodeWithTag(tag).performTextReplacement(value); ui.waitForIdle(); typed = true }
    fun pin(digits: String) = digits.forEach { ui.onNodeWithTag("key.$it").performClick(); ui.waitForIdle() }
    /** Swipes the bank card sideways: most of the way, or too short to turn it over. */
    fun swipeCard(left: Boolean, far: Boolean = true) {
        ui.onNodeWithTag("card").performScrollTo().performTouchInput {
            val way = width * (if (far) 0.6f else 0.12f); val from = center.x + if (left) way / 2 else -way / 2
            swipe(androidx.compose.ui.geometry.Offset(from, centerY), androidx.compose.ui.geometry.Offset(from + if (left) -way else way, centerY), if (far) 200 else 1000)
        }
        ui.waitForIdle()
    }
    fun enabled(text: String) = ui.onAllNodes(hasText(text) and hasClickAction()).onLast().let { runCatching { it.assertIsEnabled() }.isSuccess }
    fun textOf(tag: String): String { waitFor(hasTestTag(tag)); return ui.onNodeWithTag(tag).fetchSemanticsNode().config
        .getOrNull(SemanticsProperties.Text)!!.joinToString("") { it.text } }
    fun until(what: String, condition: () -> Boolean) = try { ui.waitUntil(what, patience, condition) } catch (e: ComposeTimeoutException) {
        val seen = ui.onAllNodes(SemanticsMatcher("anything") { true }).fetchSemanticsNodes(atLeastOneRootRequired = false).mapNotNull { n ->
            (n.config.getOrNull(SemanticsProperties.EditableText)?.text ?: n.config.getOrNull(SemanticsProperties.Text)?.joinToString(" ") { it.text })?.let { if (SemanticsProperties.Disabled in n.config) "$it (off)" else it } }
        throw AssertionError("Waited in vain for $what. The screen says: $seen. Last requests: ${TestCloud.recent.toList()}", e)
    }
}

/** Every screen, button and setting, in the order a new person meets them. Runs in the Windows window and in the Android app. */
class Walkthrough(private val h: Hands, private val cloud: FakeFirebase, private val hasBiometrics: Boolean, private val reminders: Boolean, private val back: () -> Unit) {
    val me = "alex@example.com"
    private lateinit var code: String

    fun signUp() = with(h) {
        see("Secure Card Wallet"); tap("Continue with Email")
        tapLast("Create account"); see("Enter a valid email address.")
        typeTag("field.email", me); typeTag("field.password", "short")
        tapLast("Create account"); see("Password needs 8+ characters with letters and numbers.")
        typeTag("field.password", OtherDevice.PASSWORD); type("Confirm password", "different1")
        tapLast("Create account"); see("Passwords don't match.")
        type("Confirm password", OtherDevice.PASSWORD); tapLast("Create account")

        see("Save your recovery code"); code = textOf("recoveryCode"); assertEquals(29, code.length)
        tap("Copy")
        assertFalse("Continue must wait for the check", enabled("Continue"))
        tap("I saved my recovery code somewhere safe"); type("Type the last 4 characters", "0000".takeIf { it != code.takeLast(4) } ?: "1111")
        assertFalse("wrong characters", enabled("Continue"))
        type("Type the last 4 characters", code.takeLast(4).lowercase()); tap("Continue")

        see("Create a PIN"); pin("1234"); see("Confirm PIN"); pin("4321"); see("PINs didn't match. Try again.")
        tap("Use 6 digits instead"); pin("258025"); see("Confirm PIN"); pin("258026"); see("PINs didn't match. Try again."); tap("Use 4 digits instead")
        pin("2580"); pin("2580"); see("My Cards"); see("No cards yet")
    }
    private fun tapLast(text: String) = h.tap(text)

    fun addEditDelete() = with(h) {
        // a bank card
        tap("Add your first card"); see("New Bank Card"); tapTag("saveButton"); see("Fill this in to save, for example \"Everyday Visa\""); see("New Bank Card")
        type("Card name", "Test Visa"); type("Card number", "4111111111111112"); see("Card number looks invalid (checksum failed)", part = true)
        type("Card number", "4111111111111111"); gone("Card number looks invalid (checksum failed)", part = true)
        type("Cardholder", "Alex Morgan"); type("Expiry (MM/YY)", "0120"); see("This card has already expired", part = true)
        type("Expiry (MM/YY)", "1239"); type("CVV/CVC", "123"); type("Account number", "7730 0001 2345"); type("PIN", "4821"); type("Notes", "Made up for a test")
        tapTag("saveButton"); if (reminders) { see("Remind you before a card expires?"); tap("No thanks") }; see("Test Visa"); see("VISA"); see("4111 1111 1111 1111"); see("12/39")
        // look at it
        tap("Test Visa"); see("Information"); see("4111 1111 1111 1111"); see("7730 0001 2345"); assertFalse(sees("123")); assertFalse(sees("4821"))
        tap("Show back"); see("SECURITY CODE"); assertFalse(sees("123")); tapIcon("Show CVV/CVC"); assertEquals("on the card and below it", 2, ui.onAllNodesWithText("123").fetchSemanticsNodes().size); assertFalse("the PIN has its own eye", sees("4821"))
        tapIcon("Show PIN"); see("4821"); tapIcon("Hide PIN"); gone("4821"); tapIcon("Hide CVV/CVC"); gone("123")
        tap("Show front"); gone("SECURITY CODE"); listOf(false, true, false).forEach { swipeCard(left = it); see("SECURITY CODE"); see("Show front"); swipeCard(left = it); gone("SECURITY CODE"); see("Show back") }
        swipeCard(left = true, far = false); see("Show back"); gone("SECURITY CODE")
        listOf("Card number", "Expiry date", "CVV/CVC", "Cardholder", "Account number", "PIN", "Notes").forEach { scrollTo("Delete"); tapIcon("Copy $it"); see("$it copied", part = true) }
        // change it
        tapIcon("Edit"); see("Edit Bank Card"); type("Card name", "Not kept"); tap("Cancel"); see("Test Visa")
        tapIcon("Edit"); type("Card name", "Main Visa"); flip("Favorite"); tapTag("saveButton"); see("Main Visa"); tapIcon("Back")
        see("My Cards"); see("Main Visa")

        // a discount card
        tap("Discount cards"); see("No cards yet"); tapTag("addButton"); see("New Discount Card")
        type("Card name", "Coffee Club"); type("Card / barcode number", "GYM-004512"); type("Member name", "Alex"); tapTag("saveButton")
        tap("Coffee Club"); see("GYM-004512"); seeIcon("Barcode"); back(); see("My Cards")

        // a password
        tap("Passwords"); see("No passwords"); tapTag("addButton"); see("New Password")
        type("Service name", "Example Shop"); type("Login / email", me); tapIcon("Generate password"); see("Password Generator"); see("Length 16")
        listOf("Uppercase (A-Z)", "Digits (0-9)", "Symbols (!@#)").forEach { flip(it) }
        see("Length 16"); tapIcon("Regenerate"); tap("Use"); see("Fair"); tapIcon("Show password"); tapIcon("Hide password"); type("Website", "shop.example.com"); tapTag("saveButton")
        tap("Example Shop"); see(me); see("Open website"); tap("Reveal"); tap("Hide"); tapIcon("Copy Password"); see("Password copied", part = true); back()

        // a note
        tap("Notes"); see("No notes"); tapTag("addButton"); see("New Secure Note"); type("Title", "Wi-Fi"); type("Note", "Network: Home"); tapTag("saveButton")
        tap("Wi-Fi"); tap("Reveal"); see("Network: Home"); tap("Delete"); see("Delete \"Wi-Fi\"?"); tap("Cancel"); see("Network: Home")
        tapLast("Delete"); see("Delete \"Wi-Fi\"?"); tapLast("Delete"); see("No notes")

        // search
        tap("Cards"); tap("Bank cards"); typeTag("searchField", "main"); see("Main Visa"); typeTag("searchField", "zzz"); see("Nothing found"); gone("Main Visa"); typeTag("searchField", ""); see("Main Visa")
    }

    fun everySetting() = with(h) {
        tap("Settings"); see("3 items · encrypted on this device"); see(me)
        tap("Theme"); ThemeMode.entries.forEach { tap(it.title) }
        tap("Glass Dark"); tap("Done"); see("Glass Dark")
        tap("Theme"); tap("Automatic"); tap("Done"); see("Automatic")
        tap("View recovery code"); see(code); tap("Close"); tap("View recovery code"); tap("Copy"); gone(code)
        tap("Sync now"); see("Sync across devices")
        tap("Shared with me"); see("Nothing shared with you yet."); tap("Close"); tap("Sent"); see("No pending shares."); tap("Close")
        if (hasBiometrics) { flip("Sign in with fingerprint / face"); flip("Sign in with fingerprint / face") }

        // the PIN
        tap("Change PIN"); see("Enter your current PIN"); tap("Cancel"); see("Change PIN")
        tap("Change PIN"); pin("0000"); see("Incorrect PIN"); pin("2580"); see("Choose a new PIN"); tap("Use 6 digits instead"); pin("135791"); see("Confirm PIN"); pin("135791")
        see("Change PIN"); tap("Lock now"); see("Enter PIN"); pin("2580"); assertFalse("waits for six digits", sees("Incorrect PIN")); pin("25"); see("Incorrect PIN"); pin("135791"); see("My Cards")
        tap("Settings"); tap("Change PIN"); pin("135791"); tap("Use 4 digits instead"); pin("1357"); pin("1357"); see("Change PIN")
        if (reminders) { flip("Remind me before a card expires"); flip("Remind me before a card expires") }
        tap("Cards"); see("My Cards")
    }

    fun syncBetweenTwoDevices() = with(h) {
        val laptop = OtherDevice(); laptop.signIn(me)
        assertEquals("That code doesn't match your account.", laptop.join(RecoveryCode.generate())); assertTrue(laptop.store.items.isEmpty())
        tap("Settings"); tap("Sync now"); until("the card is on the server") { cloud.docs.keys.count { it.contains("/items/") } >= 3 }
        assertNull(laptop.join(code)); assertEquals("4111 1111 1111 1111", laptop.item("Main Visa")!!.number)
        assertFalse("nothing readable on the server", cloud.docs.values.any { "Main Visa" in it.toString() || "4111" in it.toString() })
        // there and back
        laptop.add(ItemKind.NOTE, "From the laptop"); laptop.store.upsert(laptop.item("Main Visa")!!.copy(title = "Renamed Visa"))
        laptop.store.delete(laptop.item("Coffee Club")!!); assertTrue(laptop.sync())
        tap("Sync now"); tap("Cards"); see("Renamed Visa"); tap("Discount cards"); see("No cards yet"); tap("Notes"); see("From the laptop")
    }

    fun noNetwork() = with(h) {
        cloud.offline = true
        tap("Notes"); tapTag("addButton"); type("Title", "Written offline"); tapTag("saveButton"); see("Written offline")
        tap("Settings"); tap("Sync now")
        // A press does nothing while the sync before it is still running, so press again, like a person would.
        repeat(5) { if (!sees("Sync will retry", part = true)) { Thread.sleep(2000); ui.waitForIdle(); if (!sees("Sync will retry", part = true)) tap("Sync now") } }
        see("Sync will retry", part = true)
        tap("Back up & sign out"); see("Sign out?"); tap("Cancel"); see("Back up & sign out"); tap("Back up & sign out"); tap("Sign out"); see("Your items aren't backed up"); tap("Stay signed in")
        cloud.offline = false
        tap("Sync now"); gone("Sync will retry", part = true)
        val laptop = OtherDevice(); laptop.signIn(me); assertNull(laptop.join(code)); assertNotNullItem(laptop, "Written offline")
    }
    private fun assertNotNullItem(d: OtherDevice, title: String) = assertTrue("$title is missing", d.item(title) != null)

    fun sharing() = with(h) {
        val friend = OtherDevice(); friend.signUp("sam@example.com"); friend.newWallet()
        tap("Cards"); tap("Bank cards"); tap("Renamed Visa"); tapTag("shareButton"); see("Share Bank Card"); see("Confirm that $me is yours", part = true)
        assertFalse("sending waits for a confirmed email", enabled("Send"))
        tapTag("sendConfirmation"); see("Link sent to $me", part = true)
        tapTag("recheckConfirmation"); see("Not confirmed yet", part = true)
        cloud.account(me)!!.confirmed = true; tapTag("recheckConfirmation"); see("Email confirmed. You can share now.")
        typeTag("shareEmail", "nobody@example.com"); tap("Send"); see("No Secure Card Wallet user with that email", part = true)
        // one-time
        cloud.account("sam@example.com")!!.confirmed = true
        runBlocking { friend.account.freshToken(renew = true); friend.shares.refresh(friend.account) }
        typeTag("shareEmail", "sam@example.com"); tap("Send"); gone("Share Bank Card")
        runBlocking { friend.shares.refresh(friend.account) }
        val got = friend.shares.inbox.single(); assertTrue(got.once)
        assertEquals("4111 1111 1111 1111", runBlocking { friend.shares.open(got, friend.account) }.number)
        // a copy to keep, then taken back
        tapTag("shareButton"); tap("Permanent copy"); typeTag("shareEmail", "sam@example.com"); tap("Send"); gone("Share Bank Card"); back()
        tap("Settings"); tap("Sent"); see("Bank Card to sam@example.com"); ui.onAllNodesWithText("Revoke").onFirst().performClick(); tap("Revoke"); see("No pending shares."); tap("Close")
        runBlocking { friend.shares.refresh(friend.account) }; assertTrue(friend.shares.inbox.isEmpty())

        // received
        val gift = friend.add(ItemKind.PASSWORD, "Shared login", secret = "made-up-secret"); val peek = friend.add(ItemKind.NOTE, "Look once")
        runBlocking { assertTrue(friend.shares.message, friend.shares.send(gift, me, false, friend.account)); assertTrue(friend.shares.send(peek, me, true, friend.account)) }
        tap("Cards"); tap("Settings"); tap("Shared with me"); tap("Secure Note from sam@example.com"); see("Look once"); see("One-time view — this disappears when you close it.")
        tap("Close"); until("the one-time share is gone") { cloud.docs.keys.count { it.startsWith("shares/") } == 1 }
        tap("Shared with me"); assertFalse(sees("Secure Note from sam@example.com")); tap("Password from sam@example.com"); see("Shared login"); tap("Reveal"); see("made-up-secret")
        tap("Save to my wallet"); tap("Passwords"); see("Shared login")
        until("the share is gone") { cloud.docs.keys.none { it.startsWith("shares/") } }
    }

    fun signOutAndBackIn() = with(h) {
        tap("Settings"); tap("Back up & sign out"); tap("Sign out"); see("Continue with Email"); tap("Continue with Email")
        tap("Already have an account? Sign in"); tap("Forgot password?"); see("Enter your email first."); typeTag("field.email", me)
        tap("Forgot password?"); see("Password reset email sent."); typeTag("field.password", "wrong-pass1"); tapLast("Sign in"); see("Email or password is incorrect.")
        cloud.offline = true; typeTag("field.password", OtherDevice.PASSWORD); tapLast("Sign in"); see("No connection. Check your internet and try again.")
        cloud.offline = false; tapLast("Sign in")
        see("Welcome back"); assertFalse(enabled("Unlock")); typeTag("restoreCodeField", RecoveryCode.generate()); tap("Unlock"); see("That code doesn't match your account.")
        tap("I lost my code — start fresh"); see("Start with an empty wallet?"); tap("Cancel")
        typeTag("restoreCodeField", code.lowercase()); tap("Unlock"); see("Create a PIN"); pin("2580"); pin("2580"); see("Renamed Visa")
    }

    /** Signed in and unlocked with the PIN 2580. It ends the same way. */
    fun forgotPin() = with(h) {
        cloud.offline = true
        tap("Notes"); tapTag("addButton"); type("Title", "Not synced yet"); tapTag("saveButton"); see("Not synced yet")
        tap("Settings"); tap("Lock now"); repeat(5) { see("Enter PIN"); pin("0000") }; see("Too many attempts", part = true)
        tap("Forgot PIN?"); see("You need your recovery code to get back in.", part = true); see("Anything that hasn't synced or been backed up is lost.", part = true); tap("Cancel"); see("Enter PIN")
        tap("Forgot PIN?"); tap("Sign out"); see("Your items aren't backed up"); tap("Stay signed in"); see("Enter PIN"); assertFalse(sees("Not synced yet"))
        cloud.offline = false; tap("Forgot PIN?"); tap("Sign out"); see("Continue with Email")
        // Signing in isn't enough: nothing shows before the recovery code is right, and only then a new PIN can be chosen.
        tap("Continue with Email"); tap("Already have an account? Sign in"); typeTag("field.email", me); typeTag("field.password", OtherDevice.PASSWORD); tap("Sign in")
        see("Welcome back"); typeTag("restoreCodeField", RecoveryCode.generate()); tap("Unlock"); see("That code doesn't match your account."); assertFalse(sees("Create a PIN"))
        typeTag("restoreCodeField", code); tap("Unlock"); see("Create a PIN"); assertFalse(sees("Forgot PIN?")); pin("2580"); pin("2580")
        tap("Notes"); see("Not synced yet")
    }

    fun wrongPins() = with(h) {
        tap("Settings"); tap("Lock now"); repeat(5) { see("Enter PIN"); pin("0000") }; see("Too many attempts", part = true)
        pin("2"); see("Too many attempts", part = true)
    }

    fun eraseAndDeleteAccount() = with(h) {
        tap("Settings"); tap("Erase all data"); see("Erase every card, password and note?"); tap("Cancel"); tap("Erase all data"); tap("Erase everything")
        see("0 items · encrypted on this device"); tap("Sync now"); tap("Cards"); see("No cards yet")
        val laptop = OtherDevice(); laptop.signIn(me); assertNull(laptop.join(code)); assertTrue("the erase reaches other devices", laptop.store.items.isEmpty())
        tap("Settings"); tap("Delete account"); see("Delete your account?"); tap("Cancel")
        cloud.account(me)!!.signedInAt -= 600   // signed in ten minutes ago
        tap("Delete account"); tapLast("Delete"); see("Confirm it's you"); assertNotEquals("nothing deleted yet", null, cloud.account(me))
        typeTag("reauthPassword", "wrong-pass1"); tap("Confirm and delete"); see("Email or password is incorrect.")
        typeTag("reauthPassword", OtherDevice.PASSWORD); tap("Confirm and delete"); see("Continue with Email")
        assertNull(cloud.account(me)); assertTrue("left on the server: ${cloud.docs.keys}", cloud.docs.keys.none { "sam" !in it && it.startsWith("vaults/") || it.startsWith("shares/") })
    }
}
