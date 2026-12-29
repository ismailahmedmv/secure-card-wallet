@file:OptIn(ExperimentalTestApi::class)

package com.picad.securecardwallet

import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.toAwtImage
import androidx.compose.ui.test.*
import androidx.compose.ui.unit.Density
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertTrue
import org.junit.Test
import java.awt.Color
import java.awt.Font
import java.awt.Graphics2D
import java.awt.RenderingHints
import java.awt.image.BufferedImage
import java.io.File
import javax.imageio.IIOImage
import javax.imageio.ImageIO
import javax.imageio.ImageWriteParam

/**
 * Pictures of every screen in Glass Light and Glass Dark, with normal and with very large text, on a small phone.
 * It fails when words are cut off, broken, hidden or on top of each other, or when a button has no name for a screen
 * reader. The pictures are in build/pictures, for a person to look at.
 */
class PictureTest {
    private class Screen(val name: String, val app: TestApp.() -> Unit, val go: Hands.(TestApp) -> Unit)

    private val busy = DemoData.items + listOf(
        VaultItem(kind = ItemKind.BANK_CARD, title = "Family holiday savings platinum card", number = "6221260012345678909", holder = "Alexandra Montgomery-Fitzgerald", expiry = "01/20", cvv = "123"),
        VaultItem(kind = ItemKind.DISCOUNT_CARD, title = "The neighbourhood supermarket club", number = "9780201379624-0042-77", holder = "Alexandra Montgomery-Fitzgerald"),
        VaultItem(kind = ItemKind.PASSWORD, title = "The long name of a government service", login = "alexandra.montgomery-fitzgerald@example.com", secret = "a-made-up-and-rather-long-passphrase", website = "https://services.example.com/sign-in"),
        VaultItem(kind = ItemKind.NOTE, title = "What to tell the house sitter about the boiler", notes = "Turn the left valve first. ".repeat(12)))
    private fun wallet(items: List<VaultItem> = busy): TestApp.() -> Unit = { seeded(items = items) }
    private fun open(tab: String, item: String? = null): Hands.() -> Unit = { tap(tab); if (item != null) { typeTag("searchField", item); ui.onAllNodes(hasClickAction() and !hasSetTextAction() and hasText(item)).onFirst().performClick(); see("Information") } }
    private fun setting(row: String, then: String): Hands.(TestApp) -> Unit = { tap("Settings"); tap(row); see(then) }
    private fun friend(app: TestApp, send: OtherDevice.() -> Unit) {
        app.cloud.account("sam@example.com") ?: OtherDevice().run { signUp("sam@example.com"); newWallet(); app.cloud.account("sam@example.com")!!.confirmed = true
            runBlocking { app.vault.shares.refresh(app.vault.account); account.freshToken(renew = true); shares.refresh(account) }; send() }
        runBlocking { app.vault.shares.refresh(app.vault.account) }
    }
    private fun OtherDevice.give(item: VaultItem, once: Boolean) = runBlocking { assertTrue(shares.message, shares.send(item, "alex@example.com", once, account)) }

    private val screens = listOf(
        Screen("Welcome", {}) { see("Continue with Email") },
        Screen("Create account", {}) { tap("Continue with Email"); tap("Create account"); see("Enter a valid email address.") },
        Screen("Sign in", {}) { tap("Continue with Email"); tap("Already have an account? Sign in"); see("Forgot password?") },
        Screen("Can't check the account", { cloud.accounts += FakeFirebase.Account("u", "a@example.com", OtherDevice.PASSWORD); runBlocking { vault.account.saveSession(FirebaseAuthRest.signIn("a@example.com", OtherDevice.PASSWORD)) }; cloud.offline = true }) { see("Can't check your account") },
        Screen("Recovery code", { cloud.accounts += FakeFirebase.Account("u", "a@example.com", OtherDevice.PASSWORD); runBlocking { vault.account.saveSession(FirebaseAuthRest.signIn("a@example.com", OtherDevice.PASSWORD)) } }) { see("Save your recovery code") },
        Screen("Welcome back", { OtherDevice().run { signUp("a@example.com"); newWallet(); add(ItemKind.NOTE, "x"); sync() }; runBlocking { vault.account.saveSession(FirebaseAuthRest.signIn("a@example.com", OtherDevice.PASSWORD)) } }) { see("Welcome back"); typeTag("restoreCodeField", RecoveryCode.generate()); tap("Unlock"); see("That code doesn't match your account.") },
        Screen("Start fresh?", { OtherDevice().run { signUp("a@example.com"); newWallet(); add(ItemKind.NOTE, "x"); sync() }; runBlocking { vault.account.saveSession(FirebaseAuthRest.signIn("a@example.com", OtherDevice.PASSWORD)) } }) { tap("I lost my code — start fresh"); see("Start with an empty wallet?") },
        Screen("Create a PIN", { seeded(); vault.lock.resetPin(); vault.lock.unlocked = false }) { see("Create a PIN") },
        Screen("Enter PIN", { seeded(locked = true) }) { see("Enter PIN"); pin("25") },
        Screen("Too many PINs", { seeded(locked = true) }) { repeat(5) { pin("0000") }; see("Too many attempts", part = true) },
        Screen("Forgot PIN?", { seeded(locked = true) }) { tap("Forgot PIN?"); see("Forgot your PIN?") },
        Screen("Forgot PIN, items not backed up", { seeded(locked = true) }) { app -> app.cloud.offline = true; tap("Forgot PIN?"); tap("Sign out"); see("Your items aren't backed up") },
        Screen("Cards", wallet()) { see("My Cards") },
        Screen("Cards, end of the list", wallet()) { tap("Cards"); ui.onAllNodes(hasScrollToNodeAction()).onFirst().performScrollToIndex(3) },
        Screen("Discount cards", wallet()) { tap("Discount cards"); see("Coffee Club") },
        Screen("No cards", wallet(emptyList())) { see("No cards yet") },
        Screen("Nothing found", wallet()) { typeTag("searchField", "zzz"); see("Nothing found"); gone("Everyday Visa") },
        Screen("Sync is paused", { cloud.switches = """{"sync": false, "sharing": true}"""; seeded(items = emptyList()); vault.sync.join("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE", vault.account); RemoteSwitches.refresh() }) { see("Sync is paused", part = true) },
        Screen("Passwords", wallet()) { tap("Passwords"); see("GitHub") },
        Screen("Notes", wallet()) { tap("Notes"); see("Passport") },
        Screen("Bank card", wallet()) { open("Cards", "Everyday Visa")() },
        Screen("Bank card, shown", wallet()) { open("Cards", "Everyday Visa")(); tapIcon("Show CVV/CVC"); tapIcon("Show PIN"); see("4821") },
        Screen("Bank card, back", wallet()) { open("Cards", "Everyday Visa")(); tapIcon("Show CVV/CVC"); tap("Show back"); see("SECURITY CODE") },
        Screen("Expired card, long names", wallet()) { open("Cards", "Family holiday savings platinum card")(); see("This card has expired"); tapIcon("Show CVV/CVC") },
        Screen("Discount card", wallet()) { tap("Discount cards"); ui.onAllNodes(hasScrollToNodeAction()).onFirst().performScrollToNode(hasText("The neighbourhood supermarket club")); tap("The neighbourhood supermarket club"); see("Information") },
        Screen("Password", wallet()) { open("Passwords", "The long name of a government service")(); tap("Reveal") },
        Screen("Note", wallet()) { open("Notes", "Passport")(); tap("Reveal") },
        Screen("Delete?", wallet()) { open("Cards", "Everyday Visa")(); tap("Delete"); see("Delete \"Everyday Visa\"?") },
        Screen("Share", wallet()) { open("Cards", "Everyday Visa")(); tapTag("shareButton"); typeTag("shareEmail", "nobody@example.com"); tap("Send"); see("No Secure Card Wallet user", part = true) },
        Screen("Share, email not confirmed", { seeded(); cloud.account("alex@example.com")!!.confirmed = false; runBlocking { vault.account.freshToken(renew = true) } }) { open("Cards", "Everyday Visa")(); tapTag("shareButton"); see("I've confirmed") },
        Screen("New bank card", wallet()) { tapTag("addButton"); type("Card name", "Everyday Visa"); type("Card number", "4111111111111112") },
        Screen("New bank card without a name", wallet()) { tapTag("addButton"); tapTag("saveButton"); see("Fill this in to save", part = true) },
        Screen("Search", wallet()) { typeTag("searchField", "e"); see("Bank Cards") },
        Screen("Expiring cards", wallet()) { tap("Settings"); tap("Expiring / expired cards"); see("Expiring cards") },
        Screen("Offer a reminder", wallet(emptyList())) { tap("Add your first card"); type("Card name", "Visa"); type("Expiry (MM/YY)", "1239"); tapTag("saveButton"); see("Remind me") },
        Screen("Six digits", { seeded(locked = true); vault.lock.setPin("258025") }) { pin("2580"); see("Enter PIN") },
        Screen("Password, website", wallet()) { open("Passwords", "GitHub")(); see("Open website") },
        Screen("New bank card, end", wallet()) { tapTag("addButton"); type("Card number", "4111111111111112"); ui.onNodeWithText("checksum failed", substring = true).performScrollTo() },
        Screen("New discount card", wallet()) { tap("Discount cards"); tapTag("addButton"); see("New Discount Card") },
        Screen("Edit password", wallet()) { open("Passwords", "GitHub")(); tapIcon("Edit"); see("Very strong") },
        Screen("New note", wallet()) { tap("Notes"); tapTag("addButton"); see("New Secure Note") },
        Screen("Password generator", wallet()) { tap("Passwords"); tapTag("addButton"); tapIcon("Generate password"); see("Password Generator") },
        Screen("Settings", wallet()) { tap("Settings") },
        Screen("Settings: backup", wallet()) { tap("Settings"); ui.onNodeWithText("App icon").performScrollTo() },
        Screen("Settings: vault", wallet()) { tap("Settings"); ui.onNodeWithText("Remind me before a card expires").performScrollTo() },
        Screen("Settings: sign-in and sharing", wallet()) { tap("Settings"); ui.onNodeWithText("Sync across devices").performScrollTo() },
        Screen("Settings: end", wallet()) { tap("Settings"); ui.onNodeWithText("Version test").performScrollTo() },
        Screen("Recovery code in Settings", wallet(), setting("View recovery code", "Close")),
        Screen("Theme", wallet(), setting("Theme", "Midnight blue")),
        Screen("App icon", wallet(), setting("App icon", "Graphite")),
        Screen("Delete account?", wallet(), setting("Delete account", "Delete your account?")),
        Screen("Erase all data?", wallet(), setting("Erase all data", "Erase every card, password and note?")),
        Screen("Confirm it's you", { seeded(); cloud.account("alex@example.com")!!.signedInAt -= 600 }) { tap("Settings"); tap("Delete account"); tap("Delete"); see("Confirm it's you") },
        Screen("Items not backed up", { seeded() }) { app -> app.cloud.offline = true; tap("Settings"); tap("Back up & sign out"); tap("Sign out"); see("Your items aren't backed up") },
        Screen("Sign out?", wallet(), setting("Back up & sign out", "Sign out?")),
        Screen("Change PIN", wallet(), setting("Change PIN", "Enter your current PIN")),
        Screen("Shared with me", { seeded(); friend(this) { give(busy[0], true); give(busy.last(), false) } }) { tap("Settings"); tap("Shared with me"); see("Bank Card from sam@example.com") },
        Screen("One-time view", { seeded(); friend(this) { give(busy[0], true) } }) { tap("Settings"); tap("Shared with me"); tap("Bank Card from sam@example.com"); tap("Reveal"); see("4821") },
        Screen("Sent", { seeded(); friend(this) {}; runBlocking { vault.shares.send(busy[0], "sam@example.com", false, vault.account) } }) { tap("Settings"); tap("Sent"); see("Revoke") },
        Screen("Different recovery code", { seeded(); OtherDevice().run { signIn("alex@example.com"); newWallet(); sync() } }) { tap("Settings"); tap("Sync now"); tap("Enter recovery code"); see("Unlock") },
    )

    @After fun tearDown() = RemoteSwitches.init(MemoryPrefs())

    @Test fun normalText() = check("normal", 1f)
    @Test fun veryLargeText() = check("large", 2f)

    private fun check(size: String, fontScale: Float) {
        val out = File(System.getProperty("scw.pictures")).apply { mkdirs() }; val problems = mutableListOf<String>()
        screens.chunked(6).forEachIndexed { sheet, group ->
            val rows = group.map { s -> try { s to shots(s, fontScale, problems) } catch (e: Throwable) { problems += "${s.name}: ${e.toString().lines().first()}"; s to emptyList() } }
            saveSheet(File(out, "$size-${'a' + sheet}.jpg"), rows.map { (s, p) -> s.name to p })
        }
        File(out, "$size-problems.txt").writeText(problems.joinToString("\n"))
        assertTrue("${problems.size} problems with $size text:\n" + problems.joinToString("\n"), problems.isEmpty())
    }

    /** Windows on a laptop: both looks, and every place the side menu leads to. */
    @Test fun wideWindow() {
        val out = File(System.getProperty("scw.pictures")).apply { mkdirs() }; val problems = mutableListOf<String>()
        phoneTest(Size(1366f, 768f), Density(1f)) {
            val app = TestApp().seeded(items = busy); setContent { app.Content() }; val h = Hands(this)
            fun check(name: String) {
                waitForIdle(); mainClock.advanceTimeBy(1000)
                ImageIO.write(captureToImage().toAwtImage(), "png", File(out, "wide-$name.png"))
                LayoutCheck.problems(onAllNodes(isRoot(), useUnmergedTree = true).fetchSemanticsNodes().last(), onAllNodes(isRoot()).fetchSemanticsNodes().last()).forEach { problems += "$name: $it" }
            }
            for (mode in listOf(ThemeMode.LIGHT, ThemeMode.DARK)) { runOnUiThread { app.vault.theme.set(mode) }; check("cards-$mode") }
            h.tap("Everyday Visa"); h.see("Information"); check("card"); h.tapIcon("Back")
            h.typeTag("searchField", "e"); check("search"); h.tapIcon("Clear search")
            h.tap("Passwords"); check("passwords"); h.tap("GitHub"); h.see("Information"); check("password"); h.tap("Settings"); check("settings")
        }
        assertTrue("${problems.size} problems in a wide window:\n" + problems.joinToString("\n"), problems.isEmpty())
    }

    /** One small phone, 360 x 720 points. */
    private fun shots(s: Screen, fontScale: Float, problems: MutableList<String>): List<BufferedImage> {
        val pictures = mutableListOf<BufferedImage>()
        phoneTest(Size(540f, 1080f), Density(1.5f, fontScale)) {
            val app = TestApp(phone = true).apply(s.app); setContent { app.Content() }
            Hands(this).run { s.go(this, app) }; waitForIdle()
            for (mode in listOf(ThemeMode.LIGHT, ThemeMode.DARK)) {
                runOnUiThread { app.vault.theme.set(mode) }; waitForIdle(); mainClock.advanceTimeBy(1000)
                pictures += captureToImage().toAwtImage()
            }
            val whole = onAllNodes(isRoot()).fetchSemanticsNodes(); val parts = onAllNodes(isRoot(), useUnmergedTree = true).fetchSemanticsNodes()
            // Only what is in front: a dialog covers the screen behind it.
            LayoutCheck.problems(parts.last(), whole.last()).forEach { problems += "${s.name}: $it" }
        }
        return pictures
    }

    private fun saveSheet(file: File, rows: List<Pair<String, List<BufferedImage>>>) {
        val w = 270; val h = 540; val sheet = BufferedImage(w * 2 + 30, (h + 34) * rows.size, BufferedImage.TYPE_INT_RGB); val g: Graphics2D = sheet.createGraphics()
        g.setRenderingHint(RenderingHints.KEY_INTERPOLATION, RenderingHints.VALUE_INTERPOLATION_BICUBIC); g.color = Color(0x808080); g.fillRect(0, 0, sheet.width, sheet.height)
        g.color = Color.WHITE; g.font = Font(Font.SANS_SERIF, Font.BOLD, 18)
        rows.forEachIndexed { r, (name, pictures) ->
            g.drawString(name, 10, r * (h + 34) + 22)
            pictures.forEachIndexed { c, p -> g.drawImage(p, 10 + c * (w + 10), r * (h + 34) + 30, w, h, null) }
        }
        g.dispose()
        val writer = ImageIO.getImageWritersByFormatName("jpg").next()
        ImageIO.createImageOutputStream(file.apply { delete() }).use { o -> writer.output = o
            writer.write(null, IIOImage(sheet, null, null), writer.defaultWriteParam.apply { compressionMode = ImageWriteParam.MODE_EXPLICIT; compressionQuality = 0.6f }) }
    }
}
