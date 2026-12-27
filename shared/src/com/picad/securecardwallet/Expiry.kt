package com.picad.securecardwallet

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.time.LocalDate

/** Reminding someone, on their device only, that a bank card is about to expire. */
class ExpiryReminders(private val prefs: Prefs?) {
    var on by mutableStateOf(prefs?.getBoolean("expiry.remind", false) ?: false); private set
    fun turn(on: Boolean) { this.on = on; prefs?.edit()?.putBoolean("expiry.remind", on)?.apply(); offered() }

    /** The app offers it once, when the first card with a date is saved. After that it's a setting. */
    val mayOffer get() = !on && prefs?.getBoolean("expiry.offered", false) == false
    fun offered() { prefs?.edit()?.putBoolean("expiry.offered", true)?.apply() }

    /** The note above the cards that was closed. It comes back when it's about other cards. */
    var closed by mutableStateOf(prefs?.getString("expiry.closed", null)); private set
    fun close(note: String) { closed = note; prefs?.edit()?.putString("expiry.closed", note)?.apply() }

    companion object {
        /** The first day of the last month each card is valid, so about a month before it stops working. Today or later. */
        fun dates(items: List<VaultItem>, today: LocalDate = LocalDate.now()): List<LocalDate> =
            items.filter { it.kind == ItemKind.BANK_CARD }.mapNotNull { CardLogic.lastMonth(it.expiry) }.filter { it >= today }.distinct().sorted()

        /** Cards in their last month. */
        fun lastMonth(items: List<VaultItem>, today: LocalDate = LocalDate.now()) =
            items.filter { it.kind == ItemKind.BANK_CARD && CardLogic.lastMonth(it.expiry)?.isEqual(today.withDayOfMonth(1)) == true }

        const val TITLE = "A card expires soon"
        /** On the lock screen for anyone to see, so it doesn't name the card. */
        const val TEXT = "A card in your wallet expires at the end of this month. Open the app to see which one."
    }
}
