@file:OptIn(ExperimentalTestApi::class)

package com.picad.securecardwallet

import android.app.Activity
import android.app.Instrumentation
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.graphics.Bitmap
import android.view.WindowManager
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.SemanticsActions
import androidx.compose.ui.semantics.SemanticsProperties
import androidx.compose.ui.semantics.getOrNull
import androidx.compose.ui.test.*
import androidx.lifecycle.Lifecycle
import androidx.test.espresso.intent.Intents
import androidx.test.espresso.intent.matcher.IntentMatchers.isInternal
import androidx.test.platform.app.InstrumentationRegistry
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResult.AccessibilityCheckResultType
import com.google.android.apps.common.testing.accessibility.framework.AccessibilityCheckResultUtils
import com.google.android.apps.common.testing.accessibility.framework.integrations.espresso.AccessibilityValidator
import kotlinx.coroutines.runBlocking
import org.hamcrest.Matchers.not
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import kotlin.random.Random

private val ctx: Context get() = InstrumentationRegistry.getInstrumentation().targetContext

/** The real app on an emulator, with its real files and key, and a stand-in for the internet. */
class AppTest {
    private val cloud = FakeFirebase()

    @Before fun freshInstall() {
        cloud.use(); File(ctx.filesDir, "vault.sealed").delete()
        ctx.getSharedPreferences("scw", Context.MODE_PRIVATE).edit().clear().putBoolean("bio", false).commit()
    }
    /** A signed-in wallet with made-up items, saved the way the app saves it. PIN 2580. */
    private fun seed() {
        cloud.accounts += FakeFirebase.Account("uid-alex", "alex@example.com", OtherDevice.PASSWORD, confirmed = true)
        val prefs = AndroidPrefs(ctx.getSharedPreferences("scw", Context.MODE_PRIVATE)); val sealer = AesGcm(KeystoreKey.getOrCreate())
        val account = AccountStore(prefs, SecurePrefs(prefs, sealer)); runBlocking { account.saveSession(FirebaseAuthRest.signIn("alex@example.com", OtherDevice.PASSWORD)) }
        account.storeRecoveryCode("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE", true)
        VaultStore(File(ctx.filesDir, "vault.sealed"), sealer, prefs = prefs).applySync(DemoData.items, emptySet()); LockManager(prefs) { 0 }.setPin("2580")
    }
    private fun app(test: AndroidComposeUiTest<MainActivity>.() -> Unit) = runAndroidComposeUiTest(MainActivity::class.java) {
        runOnUiThread { activity!!.window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE) }   // only here, for the pictures
        test()
    }
    private fun AndroidComposeUiTest<MainActivity>.hands() = Hands(this, 30_000, onPhone = true)
    private fun AndroidComposeUiTest<MainActivity>.back() { runOnUiThread { activity!!.onBackPressedDispatcher.onBackPressed() }; waitForIdle() }
    private fun walk(steps: Walkthrough.() -> Unit) = app { Walkthrough(hands(), cloud, hasBiometrics = true, reminders = true, back = { back() }).steps() }

    @Test fun everyScreenButtonAndSetting() = walk { signUp(); addEditDelete(); everySetting(); syncBetweenTwoDevices(); noNetwork(); sharing(); signOutAndBackIn(); forgotPin(); eraseAndDeleteAccount() }
    @Test fun wrongPinsHaveToWait() = walk { signUp(); wrongPins() }

    /** Turning the phone must not lock the app or lose what was typed. */
    @Test fun turningThePhoneKeepsYourWork() { seed(); app { hands().run {
        pin("2580"); tapTag("addButton"); type("Card name", "Half typed")
        for (way in listOf(ActivityInfo.SCREEN_ORIENTATION_LANDSCAPE, ActivityInfo.SCREEN_ORIENTATION_PORTRAIT)) {
            runOnUiThread { activity!!.requestedOrientation = way }; Thread.sleep(2500); waitForIdle(); see("Half typed"); see("New Bank Card")
        }
    } } }

    /** Someone who comes back soon goes on where they were, without the PIN. Only what was revealed is hidden again. */
    @Test fun aQuickReturnNeedsNoPin() { seed(); app { hands().run {
        fun leaveAndComeBack() {
            InstrumentationRegistry.getInstrumentation().uiAutomation.performGlobalAction(android.accessibilityservice.AccessibilityService.GLOBAL_ACTION_HOME)
            repeat(30) { if (activity!!.lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED)) Thread.sleep(500) }
            assertFalse("the app left the screen", activity!!.lifecycle.currentState.isAtLeast(androidx.lifecycle.Lifecycle.State.STARTED))
            ctx.startActivity(android.content.Intent(ctx, MainActivity::class.java).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK or android.content.Intent.FLAG_ACTIVITY_SINGLE_TOP))
            repeat(60) { if (activity?.lifecycle?.currentState != androidx.lifecycle.Lifecycle.State.RESUMED) Thread.sleep(500) }; waitForIdle()
        }
        pin("2580"); tap("Everyday Visa"); tapIcon("Show CVV/CVC"); tapIcon("Show PIN"); see("4821"); leaveAndComeBack(); seeIcon("Show PIN"); seeIcon("Show CVV/CVC"); assertFalse(sees("4821")); assertFalse(sees("Enter PIN")); back()
        tapTag("addButton"); type("Card name", "Half typed"); leaveAndComeBack(); see("Half typed"); assertFalse(sees("Enter PIN"))
    } } }

    /** Which part of the screen a result is about. The library keeps it one or two steps away, under names that differ between versions. */
    private fun where(result: Any): String {
        fun step(from: Any, type: String) = from.javaClass.methods.firstOrNull { it.parameterCount == 0 && it.returnType.simpleName == type }?.let { runCatching { it.invoke(from) }.getOrNull() }
        val part = step(result, "ViewHierarchyElement") ?: step(result, "AccessibilityHierarchyCheckResult")?.let { step(it, "ViewHierarchyElement") } ?: return " ($result)"
        fun of(name: String) = part.javaClass.methods.firstOrNull { it.name == name && it.parameterCount == 0 }?.let { runCatching { it.invoke(part) }.getOrNull() }
        return " (${of("getClassName")} ${of("getBoundsInScreen")} ${of("getText")} ${of("getResourceName")})"
    }

    /** Google's accessibility checks (the same as the Accessibility Scanner app), and a picture of each screen. */
    @Test fun screensPassTheAccessibilityChecks() { seed(); app { hands().run {
        val found = sortedSetOf<String>(); val out = File(ctx.getExternalFilesDir(null), "pictures").apply { deleteRecursively(); mkdirs() }; var n = 0
        /** Rows that are nearly scrolled away have a sliver left, too thin to hold their label. */
        fun sliver(line: String) = Regex("Rect\\((-?\\d+), (-?\\d+) - (-?\\d+), (-?\\d+)\\)").find(line)?.destructured?.let { (_, top, _, bottom) -> bottom.toInt() - top.toInt() < 12 } ?: false
        /** A row half under the tab bar, with its label in the hidden half. The same row is checked in full further down the screen. */
        fun underTheTabs(line: String) = "SpeakableTextPresentCheck" in line && ui.onAllNodes(SemanticsMatcher.expectValue(SemanticsProperties.Role, Role.Tab)).fetchSemanticsNodes().any { line.contains(", ${it.boundsInWindow.top.toInt()}) ") }
        val validator = AccessibilityValidator().setRunChecksFromRootView(true).setThrowExceptionFor(null)
        fun check(name: String) {
            waitForIdle(); Thread.sleep(400)
            val view = activity!!.window.decorView
            var results = emptyList<com.google.android.apps.common.testing.accessibility.framework.AccessibilityViewCheckResult>()
            runOnUiThread { results = validator.checkAndReturnResults(view) }
            for (type in listOf(AccessibilityCheckResultType.ERROR, AccessibilityCheckResultType.WARNING))
                AccessibilityCheckResultUtils.getResultsForType(results, type).map { r -> "$type $name: ${r.sourceCheckClass.simpleName}: ${r.getMessage(java.util.Locale.ENGLISH)}${where(r)}" }.filterNot { underTheTabs(it) }.forEach { found += it }
            InstrumentationRegistry.getInstrumentation().uiAutomation.takeScreenshot()?.let { b ->
                File(out, "%02d-$name.png".format(++n)).outputStream().use { b.compress(Bitmap.CompressFormat.PNG, 100, it) } }
        }
        check("PIN"); pin("2580"); check("Cards"); tap("Discount cards"); check("Discount cards"); tap("Bank cards"); tap("Everyday Visa"); check("Card")
        tapIcon("Show CVV/CVC"); check("Card shown"); tap("Show back"); check("Card back"); tapTag("shareButton"); check("Share"); tap("Cancel"); tapIcon("Edit"); check("Edit card"); tap("Cancel"); back()
        tap("Passwords"); check("Passwords"); tap("GitHub"); check("Password"); tapIcon("Edit"); check("Edit password"); tapIcon("Generate password"); check("Generator"); tap("Cancel"); tap("Cancel"); back()
        tap("Notes"); check("Notes"); tap("Passport"); check("Note"); back()
        tap("Settings"); check("Settings"); ui.onNodeWithText("Sync across devices").performScrollTo(); check("Settings middle"); ui.onNodeWithText("Erase all data").performScrollTo(); check("Settings end")
        tap("Theme"); check("Theme"); tap("Done")
        File(out, "accessibility.txt").writeText(found.joinToString("\n")); found.forEach { println("A11Y $it"); android.util.Log.i("A11Y", it) }
        val errors = found.filter { it.startsWith("ERROR") && !sliver(it) }; assertTrue("Accessibility errors:\n" + errors.joinToString("\n"), errors.isEmpty())
    } } }

    /** Random taps in the real app. Screens of other apps (camera, photos, share) are closed at once. */
    @Test fun randomTaps() { seed(); app {
        /** Opened again from the home screen, which closes what was in front. Going back instead can arrive when the app is already back, and closes it. */
        fun reopen(after: String, cause: Throwable?) {
            repeat(4) { if (activity?.lifecycle?.currentState != Lifecycle.State.RESUMED) {
                ctx.startActivity(Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)); Thread.sleep(3000) } }
            if (activity?.lifecycle?.currentState != Lifecycle.State.RESUMED) throw AssertionError("The app didn't come back after $after: ${activity?.lifecycle?.currentState}", cause)
        }
        val last = mutableListOf<String>(); val random = Random(20261227); Intents.init(); Intents.intending(not(isInternal())).respondWith(Instrumentation.ActivityResult(Activity.RESULT_CANCELED, null))
        try { repeat(1200) { step ->
            try {
                val roots = onAllNodes(isRoot()).fetchSemanticsNodes().size; val root = onAllNodes(isRoot())[random.nextInt(roots)]; val size = root.fetchSemanticsNode().size
                last.add("$step"); if (last.size > 12) last.removeAt(0)
                val spot = Offset(random.nextInt(size.width.coerceAtLeast(1)).toFloat(), random.nextInt(size.height.coerceAtLeast(1)).toFloat())
                when (random.nextInt(10)) {
                    0 -> root.performTouchInput { swipe(spot, Offset(spot.x, random.nextInt(size.height).toFloat()), 120) }
                    1 -> onAllNodes(hasSetTextAction()).let { f -> val n = f.fetchSemanticsNodes().size; if (n > 0) f[random.nextInt(n)].performTextInput("Made up 1234") }
                    2 -> if (activity!!.onBackPressedDispatcher.hasEnabledCallbacks()) back()   // without one, going back closes the app
                    3, 4, 5 -> onAllNodes(hasClickAction()).let { b -> val n = b.fetchSemanticsNodes().size
                        if (n > 0) b[random.nextInt(n)].fetchSemanticsNode().let { node -> last[last.lastIndex] = "$step:" + (node.config.getOrNull(SemanticsProperties.Text) ?: node.config.getOrNull(SemanticsProperties.ContentDescription)); node.config[SemanticsActions.OnClick].action?.let { runOnUiThread { it() } } } }
                    else -> root.performTouchInput { click(spot) }
                }
                waitForIdle()
                if (step % 15 == 0 && onAllNodesWithText("Enter PIN").fetchSemanticsNodes().isNotEmpty()) Hands(this).pin("2580")
            } catch (e: NullPointerException) { throw AssertionError("The app closed itself at step $step, last taps: $last", e)
            } catch (e: AssertionError) { /* the spot or button was gone already */ }
            catch (e: IllegalStateException) {   // nothing of the app is on screen: Google's sign-in is in front of it, for example
                reopen("step $step, last taps: $last", e)
            }
        } } catch (e: Throwable) { android.util.Log.e("RandomTaps", "after $last", e); throw e   // closing the app can fail too, and would hide this
        } finally { Intents.release() }
        reopen("the last tap: $last", null); waitForIdle()   // the last tap can open Google's sign-in too
        assertTrue("something is on screen", onAllNodes(hasClickAction()).fetchSemanticsNodes().isNotEmpty())
    } }
}

/** After an update from the previous version (see scripts/full-test.sh android-update): nothing may be lost. */
class AfterUpdateTest {
    @Test fun everythingIsStillThere() {
        FakeFirebase().use().offline = true
        runAndroidComposeUiTest(MainActivity::class.java) { Hands(this, 30_000, onPhone = true).run {
            see("Enter PIN"); pin("1111"); see("Incorrect PIN"); pin("2580"); see("My Cards"); see("Old Visa"); tap("Old Visa"); see("4111 1111 1111 1111"); tapIcon("Show PIN"); see("4821"); see("Kept across updates")
            runOnUiThread { activity!!.onBackPressedDispatcher.onBackPressed() }; waitForIdle()
            tap("Discount cards"); see("Old club"); tap("Passwords"); see("Old shop"); tap("Notes"); see("Old note"); tap("Settings"); see("old.user@example.com"); see("Glass Dark")
            tap("View recovery code"); see("7K2M-9QXR-4TBD-P3WH-6NVC-8JZE"); tap("Close")
        } }
        val prefs = AndroidPrefs(ctx.getSharedPreferences("scw", Context.MODE_PRIVATE))
        assertEquals("an unsent deletion is kept", setOf("gone-item"), VaultStore(null, null, prefs = prefs).tombstones.keys)
        assertEquals(false, LockManager(prefs) { 0 }.biometricEnabled); assertTrue(BackupManager(prefs, DriveBackupProvider(object : GoogleAuthorizer { override suspend fun accessToken(interactive: Boolean): String? = null; override fun signOut() {} })).driveOn)
    }
}
