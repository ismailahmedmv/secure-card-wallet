package com.picad.securecardwallet

import android.app.Activity
import android.content.Context
import android.net.Uri
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.IsoDep
import android.os.SystemClock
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

/**
 * Set while the camera, photo picker or barcode scanner is open for us. Those are other apps' screens, so Android stops
 * ours; locking then would throw the scan away. After two minutes the app locks as usual.
 */
object ScanVisit {
    private var since: Long? = null
    fun begin() { since = SystemClock.elapsedRealtime() }
    fun end() { since = null }
    val open get() = since != null
    val expired get() = since?.let { SystemClock.elapsedRealtime() - it > 2 * 60_000 } ?: false
}

private fun scanFolder(ctx: Context) = File(ctx.cacheDir, "scan")
/** The camera's picture shows a real card, so it never stays on the device longer than needed. */
fun deleteScanPhoto(ctx: Context) { scanFolder(ctx).deleteRecursively() }

// ---------------------------------------------------------------- editor UI

@Composable
fun CameraAndNfcControls(item: VaultItem, onChange: (VaultItem) -> Unit) {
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
            deleteScanPhoto(ctx)
            busy = false
        }
    }

    val takePicture = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { ok ->
        ScanVisit.end(); val uri = photoUri
        if (ok && uri != null) readUri(uri) else deleteScanPhoto(ctx)
    }
    val pickPhoto = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri -> ScanVisit.end(); uri?.let(::readUri) }

    DisposableEffect(Unit) { onDispose { activity?.let(NfcCardReader::stop) } }

    Text(if (bank) "ADD FASTER" else "SCAN", color = LocalContentColor.current.copy(alpha = 0.6f), fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        if (bank) ScanTile("Camera", Icons.Rounded.PhotoCamera, Modifier.weight(1f).testTag("scan.camera")) {
            val f = scanFolder(ctx).apply { mkdirs() }.let { File(it, "card.jpg") }
            val uri = FileProvider.getUriForFile(ctx, ctx.packageName + ".scan", f)
            photoUri = uri; message = null
            ScanVisit.begin()
            runCatching { takePicture.launch(uri) }.onFailure { ScanVisit.end(); message = "No camera app available." }
        } else ScanTile("Barcode", Icons.Rounded.QrCodeScanner, Modifier.weight(1f).testTag("scan.camera")) {
            message = null
            scope.launch {
                ScanVisit.begin()
                try { runCatching { GmsBarcodeScanning.getClient(ctx).startScan().await() }
                    .onSuccess { b -> b.rawValue?.takeIf(String::isNotBlank)?.let { apply(CardScanResult(number = it)) } }
                    .onFailure { e -> if (e.message?.contains("cancel", true) != true) message = "Barcode scanner unavailable. Try Photo instead." }
                } finally { ScanVisit.end() }
            }
        }
        ScanTile("Photo", Icons.Rounded.PhotoLibrary, Modifier.weight(1f).testTag("scan.photo")) {
            ScanVisit.begin()
            runCatching { pickPhoto.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }.onFailure { ScanVisit.end(); message = "No photo app available." }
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
    if (busy) Row(verticalAlignment = Alignment.CenterVertically) { CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp); Spacer(Modifier.width(8.dp)); Text("Reading…", color = LocalContentColor.current.copy(alpha = 0.7f)) }
    message?.let { Text(it, color = LocalContentColor.current.copy(alpha = 0.75f), fontSize = 13.sp) }
    Text(if (bank) "Scanning happens on this device. CVV and PIN are never read — add them yourself if you want them stored."
         else "Scan the barcode or pick a photo of the card.", color = LocalContentColor.current.copy(alpha = 0.5f), fontSize = 12.sp)
}

@Composable
private fun ScanTile(title: String, icon: ImageVector, modifier: Modifier, onClick: () -> Unit) {
    Surface(onClick = onClick, modifier = modifier.heightIn(min = 72.dp), shape = RoundedCornerShape(18.dp),
        color = LocalContentColor.current.copy(alpha = 0.10f), contentColor = LocalContentColor.current) {
        Column(Modifier.padding(10.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
            Icon(icon, null); Spacer(Modifier.height(6.dp)); Text(title, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}
