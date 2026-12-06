package com.picad.securecardwallet

import android.app.Activity
import android.content.Context
import android.net.Uri
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.IsoDep
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.codescanner.GmsBarcodeScanning
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withContext
import java.io.File
import java.security.SecureRandom
import java.time.LocalDate

data class CardScanResult(val number: String = "", val expiry: String = "", val holder: String = "", val label: String = "") {
    val isEmpty get() = number.isEmpty() && expiry.isEmpty() && holder.isEmpty()
}

/** Fills an item from a scan without overwriting a name the user already typed. */
fun VaultItem.applyScan(r: CardScanResult): VaultItem {
    var out = this
    if (r.number.isNotEmpty()) out = out.copy(number = if (kind == ItemKind.BANK_CARD) CardLogic.formatted(r.number) else r.number)
    if (r.expiry.isNotEmpty()) out = out.copy(expiry = r.expiry)
    if (r.holder.isNotEmpty() && holder.isBlank()) out = out.copy(holder = r.holder)
    if (title.isBlank()) {
        if (r.label.isNotEmpty()) out = out.copy(title = r.label.lowercase().split(" ").joinToString(" ") { w -> w.replaceFirstChar { it.uppercase() } })
        else if (kind == ItemKind.BANK_CARD && r.number.isNotEmpty()) out = out.copy(title = CardTextParser.brandName(r.number))
    }
    return out
}

// ---------------------------------------------------------------- OCR parsing (pure, unit-tested; mirrors iOS)

object CardTextParser {
    private val stop = setOf("VALID", "THRU", "FROM", "UNTIL", "GOOD", "EXPIRES", "EXP", "END", "MONTH", "YEAR", "BANK", "VISA", "DEBIT",
        "CREDIT", "MASTERCARD", "MAESTRO", "PLATINUM", "GOLD", "CLASSIC", "ELECTRON", "MEMBER", "SINCE", "CARD", "INTERNATIONAL", "WORLD",
        "BUSINESS", "SIGNATURE", "INFINITE", "PREPAID", "ELITE", "PREMIER", "REWARDS", "AMERICAN", "EXPRESS", "DISCOVER", "UNIONPAY", "JCB",
        "CONTACTLESS", "AUTHORIZED", "NOT", "TRANSFERABLE", "CUSTOMER", "SERVICE", "PLC", "LTD", "LIMITED", "CORPORATE", "COMMERCIAL",
        "TITANIUM", "SELECT", "STANDARD", "PAYPASS", "PAYWAVE", "MILES", "CASHBACK")
    private val numRe = Regex("(?:\\d[ \\-]?){12,19}")
    private val expRe = Regex("(?<!\\d)(0[1-9]|1[0-2])\\s?[/\\-]\\s?(20\\d{2}|\\d{2})(?!\\d)")

    private fun known(d: String): Boolean = d.startsWith("4") || d.startsWith("34") || d.startsWith("37") || d.startsWith("6011") ||
        d.startsWith("65") || d.startsWith("62") || (d.take(2).toIntOrNull() ?: 0) in 51..55 || (d.take(4).toIntOrNull() ?: 0) in 2221..2720

    fun brandName(n: String): String {
        val d = CardLogic.digits(n)
        return when {
            d.startsWith("34") || d.startsWith("37") -> "American Express"
            d.startsWith("4") -> "Visa"
            (d.take(2).toIntOrNull() ?: 0) in 51..55 || (d.take(4).toIntOrNull() ?: 0) in 2221..2720 -> "Mastercard"
            d.startsWith("6011") || d.startsWith("65") -> "Discover"
            d.startsWith("62") -> "UnionPay"
            else -> "Bank Card"
        }
    }

    fun digitize(s: String): String = s.map { when (it) { 'O', 'o', 'D', 'Q' -> '0'; 'I', 'l', '|' -> '1'; 'S' -> '5'; 'B' -> '8'; 'Z' -> '2'; else -> it } }.joinToString("")

    fun cardNumber(lines: List<String>): String? {
        val cands = mutableListOf<String>()
        lines.forEachIndexed { i, line ->
            if (line.count { it.isDigit() } < 4) return@forEachIndexed
            val f = digitize(line)
            numRe.findAll(f).forEach { cands += it.value.filter(Char::isDigit) }
            if (i + 1 < lines.size) numRe.findAll(f + " " + digitize(lines[i + 1])).forEach { cands += it.value.filter(Char::isDigit) }
        }
        val valid = mutableListOf<String>()
        for (c in cands) {
            if (CardLogic.luhnValid(c)) { valid += c; continue }
            if (c.length > 16) for (len in minOf(19, c.length - 1) downTo 13) for (s in 0..(c.length - len)) {
                val sub = c.substring(s, s + len); if (CardLogic.luhnValid(sub) && known(sub)) valid += sub
            }
        }
        return valid.maxByOrNull { (if (known(it)) 100 else 0) + (if (it.length == 16) 10 else 0) + it.length }
    }

    fun expiry(lines: List<String>): String? {
        val found = lines.flatMap { l -> expRe.findAll(digitize(l)).map { m -> m.groupValues[1].toInt() to (m.groupValues[2].toInt().let { if (it > 2000) it - 2000 else it }) }.toList() }
        val best = found.maxByOrNull { it.second * 12 + it.first } ?: return null
        return "%02d/%02d".format(best.first, best.second)
    }

    fun holder(lines: List<String>): String? {
        for (l in lines) {
            val t = l.trim()
            if (t.length !in 5..28 || !t.all { it.isLetter() || it in " .-'" } || t != t.uppercase()) continue
            val words = t.split(" ").filter { it.isNotEmpty() }
            if (words.size in 2..4 && words.none { it.trim('.', '-', '\'') in stop }) return words.joinToString(" ")
        }
        return null
    }

    fun parse(lines: List<String>): CardScanResult {
        val all = lines.flatMap { it.lines() }.filter { it.isNotBlank() }
        return CardScanResult(cardNumber(all) ?: "", expiry(all) ?: "", holder(all) ?: "")
    }
}

// ---------------------------------------------------------------- EMV contactless (pure; transport injected)

class Tlv(val tag: Int, val value: ByteArray, val children: List<Tlv>) {
    companion object {
        fun parse(b: ByteArray): List<Tlv> {
            val out = mutableListOf<Tlv>(); var i = 0
            while (i < b.size) {
                val first = b[i].toInt() and 0xFF
                if (first == 0x00 || first == 0xFF) { i++; continue }
                var tag = first; i++
                if (first and 0x1F == 0x1F) while (i < b.size) { val x = b[i].toInt() and 0xFF; tag = (tag shl 8) or x; i++; if (x and 0x80 == 0) break }
                if (i >= b.size) break
                var len = b[i].toInt() and 0xFF; i++
                when {
                    len == 0x81 -> { if (i >= b.size) break; len = b[i].toInt() and 0xFF; i++ }
                    len == 0x82 -> { if (i + 1 >= b.size) break; len = ((b[i].toInt() and 0xFF) shl 8) or (b[i + 1].toInt() and 0xFF); i += 2 }
                    len > 0x82 -> break
                }
                if (i + len > b.size) break
                val v = b.copyOfRange(i, i + len); i += len
                out += Tlv(tag, v, if (first and 0x20 != 0) parse(v) else emptyList())
            }
            return out
        }
        fun findAll(tag: Int, nodes: List<Tlv>): List<ByteArray> = nodes.flatMap { (if (it.tag == tag) listOf(it.value) else emptyList()) + findAll(tag, it.children) }
        fun find(tag: Int, nodes: List<Tlv>): ByteArray? = findAll(tag, nodes).firstOrNull()
    }
}

class EmvException(msg: String) : Exception(msg)

object Emv {
    val PPSE = "2PAY.SYS.DDF01".toByteArray()
    val KNOWN_AIDS = listOf("A0000000031010", "A0000000032010", "A0000000041010", "A0000000043060", "A00000002501",
        "A0000001523010", "A0000000651010", "A000000333010101", "A000000333010102", "A0000000980840").map(::hex)

    fun hex(s: String): ByteArray = ByteArray(s.length / 2) { s.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
    fun hex(b: ByteArray): String = b.joinToString("") { "%02X".format(it.toInt() and 0xFF) }

    fun select(aid: ByteArray) = byteArrayOf(0x00, 0xA4.toByte(), 0x04, 0x00, aid.size.toByte()) + aid + byteArrayOf(0x00)
    fun readRecord(sfi: Int, rec: Int) = byteArrayOf(0x00, 0xB2.toByte(), rec.toByte(), ((sfi shl 3) or 0x04).toByte(), 0x00)

    fun pdolData(pdol: ByteArray, date: LocalDate = LocalDate.now()): ByteArray {
        val out = mutableListOf<Byte>(); var i = 0
        fun bcd(v: Int) = ((((v / 10) % 10) shl 4) or (v % 10)).toByte()
        val rnd = SecureRandom()
        while (i < pdol.size) {
            val first = pdol[i].toInt() and 0xFF; var tag = first; i++
            if (first and 0x1F == 0x1F) while (i < pdol.size) { val x = pdol[i].toInt() and 0xFF; tag = (tag shl 8) or x; i++; if (x and 0x80 == 0) break }
            if (i >= pdol.size) break
            val len = pdol[i].toInt() and 0xFF; i++
            val v: ByteArray = when (tag) {
                0x9F66 -> byteArrayOf(0x36, 0x20, 0x40, 0x00)
                0x9F1A, 0x5F2A -> byteArrayOf(0x08, 0x40)
                0x9A -> byteArrayOf(bcd(date.year), bcd(date.monthValue), bcd(date.dayOfMonth))
                0x9C -> byteArrayOf(0x00)
                0x9F37 -> ByteArray(4).also { rnd.nextBytes(it) }
                0x9F35 -> byteArrayOf(0x22)
                0x9F40 -> byteArrayOf(0x60, 0, 0, 0, 0)
                0x9F33 -> byteArrayOf(0xE0.toByte(), 0x08, 0x08)
                else -> ByteArray(0)
            }
            out += v.copyOf(len).toList()
        }
        return out.toByteArray()
    }

    fun gpo(pdol: ByteArray?): ByteArray {
        val data = pdol?.let { pdolData(it) } ?: ByteArray(0)
        val body = byteArrayOf(0x83.toByte(), data.size.toByte()) + data
        return byteArrayOf(0x80.toByte(), 0xA8.toByte(), 0x00, 0x00, body.size.toByte()) + body + byteArrayOf(0x00)
    }

    data class Afl(val sfi: Int, val first: Int, val last: Int)

    fun afl(gpo: ByteArray): List<Afl> {
        val nodes = Tlv.parse(gpo)
        val raw = Tlv.find(0x94, nodes) ?: Tlv.find(0x80, nodes)?.takeIf { it.size > 2 }?.copyOfRange(2, Tlv.find(0x80, nodes)!!.size) ?: return emptyList()
        val out = mutableListOf<Afl>(); var i = 0
        while (i + 3 < raw.size) {
            val sfi = (raw[i].toInt() and 0xFF) shr 3; val f = raw[i + 1].toInt() and 0xFF; val l = raw[i + 2].toInt() and 0xFF
            if (sfi > 0 && f > 0 && l >= f) out += Afl(sfi, f, l)
            i += 4
        }
        return out
    }

    fun extract(data: ByteArray, r0: CardScanResult): CardScanResult {
        var r = r0
        val nodes = Tlv.parse(data)
        if (r.number.isEmpty()) Tlv.find(0x5A, nodes)?.let { r = r.copy(number = hex(it).replace("F", "")) }
        if (r.expiry.isEmpty()) Tlv.find(0x5F24, nodes)?.takeIf { it.size >= 2 }?.let { val s = hex(it); r = r.copy(expiry = s.substring(2, 4) + "/" + s.substring(0, 2)) }
        for (tag in listOf(0x57, 0x9F6B)) {
            val s = Tlv.find(tag, nodes)?.let(::hex) ?: continue
            val d = s.indexOf('D'); if (d < 0) continue
            val pan = s.substring(0, d); val rest = s.substring(d + 1)
            if (r.number.isEmpty() && pan.length in 12..19) r = r.copy(number = pan)
            if (r.expiry.isEmpty() && rest.length >= 4) r = r.copy(expiry = rest.substring(2, 4) + "/" + rest.substring(0, 2))
        }
        if (r.holder.isEmpty()) Tlv.find(0x5F20, nodes)?.let { r = r.copy(holder = cleanName(it)) }
        return r
    }

    fun cleanName(b: ByteArray): String {
        val s = String(b, Charsets.UTF_8).trim { it.isWhitespace() || it.isISOControl() }
        val parts = s.split("/").map { it.trim() }.filter { it.isNotEmpty() }
        val up = (if (parts.size == 2) "${parts[1]} ${parts[0]}" else parts.joinToString(" ")).uppercase()
        return if (up.isEmpty() || "CARDHOLDER" in up || "CUSTOMER" in up || up == "VISA") "" else up
    }
}

/** transport returns response data + SW1 SW2. Blocking: call off the main thread. */
class EmvReader(private val transport: (ByteArray) -> ByteArray) {
    class Resp(val data: ByteArray, val sw1: Int, val sw2: Int) { val ok get() = sw1 == 0x90 && sw2 == 0 }

    private fun split(raw: ByteArray): Resp {
        if (raw.size < 2) throw EmvException("The card was moved too soon. Hold it still and try again.")
        return Resp(raw.copyOf(raw.size - 2), raw[raw.size - 2].toInt() and 0xFF, raw[raw.size - 1].toInt() and 0xFF)
    }

    fun send(apdu: ByteArray): Resp {
        var r = split(transport(apdu))
        if (r.sw1 == 0x6C) { val fixed = apdu.copyOf(); fixed[fixed.size - 1] = r.sw2.toByte(); r = split(transport(fixed)) }
        var data = r.data
        while (r.sw1 == 0x61) { r = split(transport(byteArrayOf(0x00, 0xC0.toByte(), 0x00, 0x00, r.sw2.toByte()))); data += r.data }
        return Resp(data, r.sw1, r.sw2)
    }

    fun read(): CardScanResult {
        var aids = runCatching { send(Emv.select(Emv.PPSE)) }.getOrNull()?.takeIf { it.ok }?.let { Tlv.findAll(0x4F, Tlv.parse(it.data)) } ?: emptyList()
        if (aids.isEmpty()) aids = Emv.KNOWN_AIDS
        for (aid in aids) {
            val sel = runCatching { send(Emv.select(aid)) }.getOrNull()?.takeIf { it.ok } ?: continue
            val fci = Tlv.parse(sel.data)
            var r = CardScanResult(label = Tlv.find(0x50, fci)?.let { String(it, Charsets.UTF_8).trim() } ?: "")
            val gpo = send(Emv.gpo(Tlv.find(0x9F38, fci)))
            if (gpo.ok) {
                r = Emv.extract(gpo.data, r)
                for (e in Emv.afl(gpo.data)) {
                    if (r.number.isNotEmpty() && r.expiry.isNotEmpty() && r.holder.isNotEmpty()) break
                    for (rec in e.first..e.last) { val x = send(Emv.readRecord(e.sfi, rec)); if (x.ok) r = Emv.extract(x.data, r) }
                }
            }
            if (r.number.isEmpty()) run outer@{
                for (sfi in 1..4) for (rec in 1..4) {
                    val x = send(Emv.readRecord(sfi, rec)); if (x.ok) r = Emv.extract(x.data, r)
                    if (r.number.isNotEmpty() && r.expiry.isNotEmpty()) return@outer
                }
            }
            if (r.number.isNotEmpty()) return r
        }
        throw EmvException("Couldn't read a card number from this card. Try the camera instead.")
    }
}

// ---------------------------------------------------------------- platform readers

object NfcCardReader {
    fun available(ctx: Context) = NfcAdapter.getDefaultAdapter(ctx) != null
    fun enabled(ctx: Context) = NfcAdapter.getDefaultAdapter(ctx)?.isEnabled == true

    /** Starts reader mode; [onResult] is called on a background thread exactly once. */
    fun start(activity: Activity, onResult: (Result<CardScanResult>) -> Unit) {
        val adapter = NfcAdapter.getDefaultAdapter(activity) ?: return onResult(Result.failure(EmvException("This device has no NFC.")))
        val flags = NfcAdapter.FLAG_READER_NFC_A or NfcAdapter.FLAG_READER_NFC_B or NfcAdapter.FLAG_READER_SKIP_NDEF_CHECK or NfcAdapter.FLAG_READER_NO_PLATFORM_SOUNDS
        adapter.enableReaderMode(activity, { tag: Tag ->
            val iso = IsoDep.get(tag)
            val res = if (iso == null) Result.failure(EmvException("This card isn't supported. Try the camera instead."))
            else runCatching {
                iso.use { it.connect(); it.timeout = 5000; EmvReader { apdu -> it.transceive(apdu) }.read() }
            }.recoverCatching { e -> throw if (e is EmvException) e else EmvException("The card was moved too soon. Hold it still and try again.") }
            stop(activity)
            onResult(res)
        }, flags, null)
    }

    fun stop(activity: Activity) { runCatching { NfcAdapter.getDefaultAdapter(activity)?.disableReaderMode(activity) } }
}

object PhotoCardReader {
    suspend fun read(ctx: Context, uri: Uri, barcode: Boolean): CardScanResult = withContext(Dispatchers.Default) {
        val img = InputImage.fromFilePath(ctx, uri)
        if (barcode) {
            val codes = runCatching { BarcodeScanning.getClient().process(img).await() }.getOrNull().orEmpty()
            codes.firstNotNullOfOrNull { it.rawValue?.takeIf(String::isNotBlank) }?.let { return@withContext CardScanResult(number = it) }
        }
        val text = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS).process(img).await()
        val lines = text.textBlocks.flatMap { b -> b.lines.map { it.text } }
        var r = CardTextParser.parse(lines)
        if (barcode && r.number.isEmpty()) r = r.copy(number = lines.map { l -> l.filter { it.isLetterOrDigit() } }.filter { l -> l.count { it.isDigit() } >= 6 }.maxByOrNull { it.length } ?: "")
        r
    }
}

// ---------------------------------------------------------------- editor UI

@Composable
fun ScanControls(item: VaultItem, onChange: (VaultItem) -> Unit) {
    val ctx = LocalContext.current
    val activity = ctx as? Activity
    val scope = rememberCoroutineScope()
    val bank = item.kind == ItemKind.BANK_CARD
    var busy by remember { mutableStateOf(false) }
    var message by remember { mutableStateOf<String?>(null) }
    var nfcWaiting by remember { mutableStateOf(false) }
    var photoUri by remember { mutableStateOf<Uri?>(null) }
    val latest by rememberUpdatedState(item)

    fun apply(r: CardScanResult) {
        if (r.isEmpty) { message = "Nothing readable found. Try better light or another angle."; return }
        onChange(latest.applyScan(r))
        val got = listOfNotNull(if (r.number.isNotEmpty()) (if (bank) "number" else "code") else null,
            if (r.expiry.isNotEmpty()) "expiry" else null, if (r.holder.isNotEmpty()) "name" else null)
        message = "Filled in ${got.joinToString(", ")}. Please check before saving."
    }
    fun readUri(uri: Uri) {
        busy = true; message = null
        scope.launch {
            runCatching { PhotoCardReader.read(ctx, uri, barcode = !bank) }.onSuccess(::apply).onFailure { message = "Couldn't read that image." }
            busy = false
        }
    }

    val takePicture = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { ok -> if (ok) photoUri?.let(::readUri) }
    val pickPhoto = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> uri?.let(::readUri) }

    DisposableEffect(Unit) { onDispose { activity?.let(NfcCardReader::stop) } }

    Text(if (bank) "ADD FASTER" else "SCAN", color = Color.White.copy(alpha = 0.6f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (bank) ScanTile("Camera", Icons.Rounded.PhotoCamera, Modifier.weight(1f).testTag("scan.camera")) {
            val f = File(ctx.cacheDir, "scan").apply { mkdirs() }.let { File(it, "card.jpg") }
            val uri = FileProvider.getUriForFile(ctx, ctx.packageName + ".scan", f)
            photoUri = uri; message = null
            runCatching { takePicture.launch(uri) }.onFailure { message = "No camera app available." }
        } else ScanTile("Barcode", Icons.Rounded.QrCodeScanner, Modifier.weight(1f).testTag("scan.camera")) {
            message = null
            scope.launch {
                runCatching { GmsBarcodeScanning.getClient(ctx).startScan().await() }
                    .onSuccess { b -> b.rawValue?.takeIf(String::isNotBlank)?.let { apply(CardScanResult(number = it)) } }
                    .onFailure { e -> if (e.message?.contains("cancel", true) != true) message = "Barcode scanner unavailable. Try Photo instead." }
            }
        }
        ScanTile("Photo", Icons.Rounded.PhotoLibrary, Modifier.weight(1f).testTag("scan.photo")) {
            pickPhoto.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
        }
        if (bank && NfcCardReader.available(ctx)) ScanTile(if (nfcWaiting) "Cancel" else "Tap card", Icons.Rounded.Contactless, Modifier.weight(1f).testTag("scan.nfc")) {
            val a = activity ?: return@ScanTile
            if (nfcWaiting) { NfcCardReader.stop(a); nfcWaiting = false; return@ScanTile }
            if (!NfcCardReader.enabled(ctx)) { message = "Turn on NFC in Settings, then try again."; return@ScanTile }
            nfcWaiting = true; message = "Hold your card against the back of your phone…"
            NfcCardReader.start(a) { res -> a.runOnUiThread {
                nfcWaiting = false
                res.onSuccess(::apply).onFailure { message = it.message }
            } }
        }
    }
    if (busy) Row(verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp); Spacer(Modifier.width(8.dp)); Text("Reading…", color = Color.White.copy(alpha = 0.7f)) }
    message?.let { Text(it, color = Color.White.copy(alpha = 0.75f), fontSize = 13.sp) }
    Text(if (bank) "Scanning happens on this device. CVV and PIN are never read — add them yourself if you want them stored."
         else "Scan the barcode or pick a photo of the card.", color = Color.White.copy(alpha = 0.5f), fontSize = 12.sp)
}

@Composable
private fun ScanTile(title: String, icon: ImageVector, modifier: Modifier, onClick: () -> Unit) {
    Surface(onClick = onClick, modifier = modifier.heightIn(min = 72.dp), shape = RoundedCornerShape(18.dp),
        color = Color.White.copy(alpha = 0.10f), contentColor = Color.White) {
        Column(Modifier.padding(10.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(icon, null); Spacer(Modifier.height(6.dp)); Text(title, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}
