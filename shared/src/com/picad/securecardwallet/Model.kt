package com.picad.securecardwallet

import kotlinx.serialization.Serializable
import java.security.MessageDigest
import java.security.SecureRandom
import java.time.LocalDate
import java.util.UUID

enum class ItemKind(val title: String) { BANK_CARD("Bank Card"), DISCOUNT_CARD("Discount Card"), PASSWORD("Password"), NOTE("Secure Note") }

@Serializable
data class VaultItem(
    val id: String = UUID.randomUUID().toString(),
    val kind: ItemKind,
    val title: String = "",
    val number: String = "",
    val holder: String = "",
    val expiry: String = "",
    val cvv: String = "",
    val pin: String = "",
    val login: String = "",
    val secret: String = "",
    val website: String = "",
    val notes: String = "",
    val colorIndex: Int = 0,
    val favorite: Boolean = false,
    val updated: Long = System.currentTimeMillis(),
    /** Bank cards: the number of the account behind the card. */
    val account: String = "",
)

/** What the search looks at. Never a password, CVV or PIN: finding one that way would show it's there. */
fun VaultItem.matches(query: String): Boolean {
    val q = query.trim()
    if (listOf(title, holder, login, website, notes, number, account).any { it.contains(q, ignoreCase = true) }) return true
    val typed = q.filterNot { it == ' ' || it == '-' }
    return typed.isNotEmpty() && typed.all { it.isDigit() } && listOf(number, account).any { CardLogic.digits(it).contains(typed) }
}

enum class ExpiryStatus { VALID, SOON, EXPIRED, UNKNOWN }

/** The card list and the search show whole card numbers. False: only the last four digits. The page of a card always shows them. */
const val LISTS_SHOW_FULL_NUMBERS = true

object CardLogic {
    fun digits(s: String) = s.filter { it.isDigit() }

    fun luhnValid(s: String): Boolean {
        val d = digits(s)
        if (d.length !in 12..19) return false
        var sum = 0
        d.reversed().forEachIndexed { i, c ->
            var v = c - '0'
            if (i % 2 == 1) { v *= 2; if (v > 9) v -= 9 }
            sum += v
        }
        return sum % 10 == 0
    }

    fun brand(s: String): String {
        val d = digits(s)
        return when {
            d.startsWith("34") || d.startsWith("37") -> "AMEX"
            d.startsWith("4") -> "VISA"
            d.length >= 2 && d.take(2).toInt() in 51..55 -> "mastercard"
            d.length >= 4 && d.take(4).toInt() in 2221..2720 -> "mastercard"
            d.startsWith("6011") || d.startsWith("65") -> "DISCOVER"
            d.startsWith("62") -> "UnionPay"
            else -> "CARD"
        }
    }

    fun formatted(s: String) = digits(s).chunked(4).joinToString(" ")
    fun masked(s: String): String { val d = digits(s); return if (d.length < 4) d else "•••• •••• •••• " + d.takeLast(4) }
    /** For lists: short enough that large text doesn't cut off the last four digits, which tell cards apart. */
    fun ending(s: String): String { val d = digits(s); return if (d.length < 4) d else "•••• " + d.takeLast(4) }
    fun formatExpiry(v: String): String { val d = digits(v).take(4); return if (d.length > 2) d.take(2) + "/" + d.drop(2) else d }

    /** The first day of the last month the card is valid. */
    fun lastMonth(mmyy: String): LocalDate? {
        val p = mmyy.split("/")
        if (p.size != 2) return null
        val m = p[0].toIntOrNull() ?: return null
        val y = p[1].toIntOrNull() ?: return null
        return if (m in 1..12 && y in 0..9999) LocalDate.of(if (y < 100) 2000 + y else y, m, 1) else null
    }

    fun expiryStatus(mmyy: String, today: LocalDate = LocalDate.now()): ExpiryStatus {
        val end = (lastMonth(mmyy) ?: return ExpiryStatus.UNKNOWN).plusMonths(1)
        return when {
            !today.isBefore(end) -> ExpiryStatus.EXPIRED
            !today.plusDays(60).isBefore(end) -> ExpiryStatus.SOON
            else -> ExpiryStatus.VALID
        }
    }
}

object PasswordGenerator {
    const val SYMBOLS = "!@#\$%^&*-_=+?"
    private val rnd = SecureRandom()

    fun generate(length: Int = 16, upper: Boolean = true, digits: Boolean = true, symbols: Boolean = true): String {
        val pools = mutableListOf("abcdefghijkmnopqrstuvwxyz")
        if (upper) pools += "ABCDEFGHJKLMNPQRSTUVWXYZ"
        if (digits) pools += "23456789"
        if (symbols) pools += SYMBOLS
        val chars = pools.map { it[rnd.nextInt(it.length)] }.toMutableList()
        val all = pools.joinToString("")
        while (chars.size < maxOf(length, pools.size)) chars += all[rnd.nextInt(all.length)]
        chars.shuffle(rnd)
        return chars.joinToString("")
    }

    fun strength(p: String): Int {
        val classes = listOf(p.any { it.isLowerCase() }, p.any { it.isUpperCase() }, p.any { it.isDigit() }, p.any { !it.isLetterOrDigit() }).count { it }
        var s = 0
        if (p.length >= 8) s++
        if (p.length >= 12) s++
        if (classes >= 3 && p.length >= 8) s++
        if (p.length >= 16 && classes == 4) s++
        return s
    }
}

object PinHasher {
    fun newSalt() = ByteArray(16).also { SecureRandom().nextBytes(it) }
    fun hash(pin: String, salt: ByteArray): ByteArray {
        var d = salt + pin.toByteArray()
        repeat(20_000) { d = MessageDigest.getInstance("SHA-256").digest(d + salt) }
        return d
    }
}

/** The address behind "Open website", or null when it isn't one. Only web pages: a shared password could carry any other kind of link. */
fun webAddress(website: String): String? {
    val s = website.trim()
    val uri = runCatching { java.net.URI(if ("://" in s) s else "https://$s") }.getOrNull() ?: return null
    val host = uri.host ?: return null
    return uri.toString().takeIf { uri.scheme.lowercase() in setOf("https", "http") && uri.userInfo == null && '.' in host.trim('.') }
}

data class Field(val label: String, val value: String, val secret: Boolean, val copy: Boolean = true)

fun fieldsOf(i: VaultItem): List<Field> = when (i.kind) {
    ItemKind.BANK_CARD -> listOf(Field("Card name", i.title, false, copy = false), Field("Card number", CardLogic.formatted(i.number), false),
        Field("Expiry date", i.expiry, false), Field("CVV/CVC", i.cvv, true), Field("Cardholder", i.holder, false), Field("Account number", i.account, false),
        Field("PIN", i.pin, true), Field("Notes", i.notes, false))
    ItemKind.DISCOUNT_CARD -> listOf(Field("Card number", i.number, false), Field("Member", i.holder, false), Field("Notes", i.notes, false))
    ItemKind.PASSWORD -> listOf(Field("Login", i.login, false), Field("Password", i.secret, true), Field("Website", i.website, false), Field("Notes", i.notes, false))
    ItemKind.NOTE -> listOf(Field("Note", i.notes, true))
}.filter { it.value.isNotEmpty() }

object DemoData {
    val items = listOf(
        VaultItem(kind = ItemKind.BANK_CARD, title = "Everyday Visa", number = "4111 1111 1111 1111", holder = "ALEX MORGAN", expiry = "09/29", cvv = "123", pin = "4821", account = "7730 0001 2345", colorIndex = 0, favorite = true),
        VaultItem(kind = ItemKind.BANK_CARD, title = "Travel Card", number = "5555 5555 5555 4444", holder = "ALEX MORGAN", expiry = "12/26", cvv = "456", colorIndex = 2),
        VaultItem(kind = ItemKind.BANK_CARD, title = "Gold Amex", number = "3782 822463 10005", holder = "ALEX MORGAN", expiry = "08/28", cvv = "7890", colorIndex = 3),
        VaultItem(kind = ItemKind.DISCOUNT_CARD, title = "Coffee Club", number = "2938471029", holder = "Alex", colorIndex = 5),
        VaultItem(kind = ItemKind.DISCOUNT_CARD, title = "City Gym", number = "GYM-004512", holder = "Alex Morgan", colorIndex = 4),
        VaultItem(kind = ItemKind.PASSWORD, title = "GitHub", login = "alex@example.com", secret = "t7#Vq9!mZp2&Lx4R", website = "github.com", colorIndex = 5),
        VaultItem(kind = ItemKind.PASSWORD, title = "Netflix", login = "alex@example.com", secret = "Popcorn-2026!", website = "netflix.com", colorIndex = 6),
        VaultItem(kind = ItemKind.PASSWORD, title = "Gmail", login = "alex.morgan@example.com", secret = "Kf8@wN3e\$Ty6", website = "mail.google.com", colorIndex = 1),
        VaultItem(kind = ItemKind.NOTE, title = "Home Wi-Fi", notes = "Network: Home-5G\nPassword: sunset-palm-42", colorIndex = 7),
        VaultItem(kind = ItemKind.NOTE, title = "Passport", notes = "No. A1234567 · Expires 2031-04-30", colorIndex = 0),
    )
}
