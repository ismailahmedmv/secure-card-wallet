@file:OptIn(ExperimentalMaterial3Api::class)

package com.picad.securecardwallet

import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalUriHandler
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.grid.*
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.material.icons.automirrored.rounded.Backspace
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.rounded.Notes
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.animation.core.Animatable
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlin.random.Random

/** Words and icons that can be tapped. */
val Accent: Color @Composable @ReadOnlyComposable get() = LocalPalette.current.link
private val White: Color @Composable @ReadOnlyComposable get() = LocalContentColor.current
/** Smaller, less important words. */
val Dim: Color @Composable @ReadOnlyComposable get() = LocalPalette.current.secondary
val CardGradients = listOf(
    0xFF2B5CFF to 0xFF0B1A5E, 0xFF0F2027 to 0xFF2C5364, 0xFF8E2DE2 to 0xFF4A00E0, 0xFFF7971E to 0xFFD9475B,
    0xFF11998E to 0xFF1F7A4D, 0xFF3A3D44 to 0xFF15161A, 0xFFDA4453 to 0xFF89216B, 0xFF00B4DB to 0xFF005C97,
).map { (a, b) -> listOf(Color(a), Color(b)) }
/** What a screen reader calls each of [CardGradients]. */
val CardColorNames = listOf("Blue", "Dark teal", "Purple", "Orange", "Green", "Graphite", "Red", "Light blue")
fun cardBrush(i: Int) = Brush.linearGradient(CardGradients[Math.floorMod(i, CardGradients.size)])

@Composable
fun VaultApp(store: VaultStore, lock: LockManager, account: AccountStore, backup: BackupManager, google: GoogleAuthorizer, sync: SyncManager, shares: ShareCenter, theme: ThemeSettings, onBiometric: () -> Unit) {
    val palette = rememberPalette(theme)
    LocalPlatform.current.WindowChrome(palette)
    CompositionLocalProvider(LocalPalette provides palette, LocalThemeSettings provides theme, LocalTimesLeft provides lock.timesLeft) {
    MaterialTheme(colorScheme = palette.scheme, shapes = ThemeShapes) {
        CompositionLocalProvider(LocalContentColor provides palette.ink) {
            val platform = LocalPlatform.current
            LaunchedEffect(store.items, store.reminders.on) { if (platform.canRemind) platform.remindOn(if (store.reminders.on) ExpiryReminders.dates(store.items) else emptyList()) }
            // Used in two places below, and each starts over: when the app locks, an open "Change PIN" can't be finished without the PIN.
            @Composable fun Locked() {
                val leave = rememberSignOut(store, lock, account, backup, google, sync)
                LockScreen(lock, onBiometric, changing = lock.unlocked, forgot = leave)
                SignOutDialogs(leave, "Forgot your PIN?", "To choose a new PIN, sign out and sign in again. You need your recovery code to get back in. Without it, your items can't be recovered.\n\n" +
                    "Signing out removes everything from this device. We try to back it up first and ask again if that doesn't work. Anything that hasn't synced or been backed up is lost.")
            }
            when {
                !account.signedIn -> WelcomeScreen(account, google, backup)
                !account.recoveryReady -> RecoveryFlowScreen(account, backup, store, sync, shares)
                !lock.unlocked -> Locked()
                else -> {
                    val place = rememberSaveableStateHolder()   // back to Settings after the PIN, not to the cards
                    if (lock.changingPin) Locked()
                    else place.SaveableStateProvider("main") { MainScreen(store, lock, account, backup, google, sync, shares) }
                    var notice by remember { mutableStateOf(store.unreadable) }
                    if (notice) AlertDialog(onDismissRequest = { notice = false }, title = { Text("Saved items couldn't be opened") },
                        text = { DialogText("The app couldn't read the items saved on this device, so it's getting them back from sync. Changes that hadn't synced may be missing. The old file is kept until you sign out or erase your data.") },
                        confirmButton = { TextButton(onClick = { notice = false }) { Text("OK") } })
                    LaunchedEffect(store.items, sync.awaitsFirstSync(account)) { if (backup.driveOn) { kotlinx.coroutines.delay(4000); backup.autoBackup(store, account, sync) } }
                    var opened by remember { mutableStateOf(false) }
                    LaunchedEffect(store.items, "sync") {
                        kotlinx.coroutines.delay(1500)
                        if (!opened || store.items !== sync.settled) { opened = true; sync.syncNow(store, account) }   // not again for what sync itself brought
                    }
                    // Every check reads the whole vault, and Firestore's free plan allows 50,000 reads a day for all users together.
                    // Opening the app, any change here and "Sync now" also sync at once.
                    LaunchedEffect(account.session?.uid, account.recoveryCode) { while (true) { shares.refresh(account); kotlinx.coroutines.delay(5 * 60_000); sync.syncNow(store, account) } } }
            }
        }
    }
    }
}

@Composable
fun LockScreen(lock: LockManager, onBiometric: () -> Unit, changing: Boolean, forgot: SignOut) {
    var entry by remember { mutableStateOf("") }
    var first by remember { mutableStateOf<String?>(null) }
    var msg by remember { mutableStateOf("") }
    var setup by remember { mutableStateOf(!lock.hasPin) }   // choosing a new PIN, not entering the current one
    var chosen by remember { mutableIntStateOf(lock.pinLength) }
    val length = if (setup) chosen else lock.pinLength
    val title = when {
        !setup -> if (changing) "Enter your current PIN" else "Enter PIN"
        first == null -> if (changing) "Choose a new PIN" else "Create a PIN"
        else -> "Confirm PIN"
    }
    val hint = when {
        setup -> "Your PIN protects your encrypted vault"
        else -> " "
    }

    fun submit() {
        if (setup) {
            val f = first
            if (f == null) { first = entry; msg = "Enter the same PIN again" }
            else if (f == entry) { lock.setPin(entry); lock.unlocked = true; lock.changingPin = false }
            else { msg = "PINs didn't match. Try again."; first = null }
        } else if (lock.verify(entry)) { if (changing) { setup = true; msg = "" } else lock.unlocked = true }
        else msg = if (lock.secondsLeft() > 0) PinLimiter.message(lock.secondsLeft()) else if (lock.failed >= 3) "Incorrect PIN (${lock.failed} attempts)" else "Incorrect PIN"
        entry = ""
    }
    fun tap(d: String) {
        if (!setup && lock.secondsLeft() > 0) { msg = PinLimiter.message(lock.secondsLeft()); entry = ""; return }
        if (entry.length < length) { entry += d; if (entry.length == length) submit() }
    }

    val platform = LocalPlatform.current; val fingerprint = remember { platform.biometricsReady }
    LaunchedEffect(lock.failed, setup) {   // counts the wait down, also when the app was closed meanwhile
        if (setup || lock.secondsLeft() == 0) return@LaunchedEffect
        while (lock.secondsLeft() > 0) { msg = PinLimiter.message(lock.secondsLeft()); kotlinx.coroutines.delay(1000) }
        msg = ""
    }

    if (changing) LocalPlatform.current.BackHandler { lock.changingPin = false }
    LocalPlatform.current.PinKeys(onDigit = { tap(it.toString()) }, onDelete = { entry = entry.dropLast(1) })
    AppBackground {
        TextThatFits(1.4f) { FillOrScroll(Modifier.systemBarsPadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            if (changing) TextButton(onClick = { lock.changingPin = false }, modifier = Modifier.align(Alignment.Start).testTag("cancelPinChange")) { Text("Cancel") }
            Spacer(Modifier.weight(1f))
            if (!largeText) {   // the keys matter more
                ShieldTile(88.dp)
                Spacer(Modifier.height(24.dp))
            }
            Text(title, fontSize = 24.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Spacer(Modifier.height(8.dp))
            Text(msg.ifEmpty { hint }, if (msg.isEmpty() && hint.isBlank()) Modifier.clearAndSetSemantics { } else Modifier, color = Dim, fontSize = 13.sp, lineHeight = 1.4.em, textAlign = TextAlign.Center)
            Spacer(Modifier.height(20.dp))
            Row(Modifier.semantics { contentDescription = "${entry.length} of $length digits entered" }, horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                repeat(length) { i -> Box(Modifier.size(14.dp).clip(CircleShape).background(if (i < entry.length) Accent else Color.Transparent).border(1.5.dp, if (i < entry.length) Accent else Dim, CircleShape)) }
            }
            if (!setup) TextButton(onClick = forgot::ask, enabled = !forgot.busy, modifier = Modifier.padding(top = 12.dp).testTag("forgotPin")) { Text(if (forgot.busy) "Backing up…" else "Forgot PIN?") }
            if (setup && first == null) TextButton(onClick = { chosen = if (chosen == 4) 6 else 4; entry = "" }, modifier = Modifier.padding(top = 12.dp).testTag("pinLength")) { Text(if (chosen == 4) "Use 6 digits instead" else "Use 4 digits instead") }
            Spacer(Modifier.weight(1f))
            listOf("123", "456", "789").forEach { row ->
                Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) { row.forEach { c -> Key(c.toString()) { tap(c.toString()) } } }
                Spacer(Modifier.height(18.dp))
            }
            Row(horizontalArrangement = Arrangement.spacedBy(24.dp)) {
                if (!setup && !changing && lock.biometricEnabled && fingerprint) KeyIcon(Icons.Rounded.Fingerprint, "Biometric unlock", onBiometric) else Spacer(Modifier.size(LocalPlatform.current.pinKeySize))
                Key("0") { tap("0") }
                KeyIcon(Icons.AutoMirrored.Rounded.Backspace, "Delete") { entry = entry.dropLast(1) }
            }
            Spacer(Modifier.height(32.dp))
        } }
    }
}

@Composable
private fun Key(label: String, onClick: () -> Unit) {
    Box(Modifier.size(LocalPlatform.current.pinKeySize).glass(50.dp).clickable(onClick = onClick).testTag("key.$label"), contentAlignment = Alignment.Center) {
        Text(label, fontSize = 30.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
private fun KeyIcon(icon: ImageVector, desc: String, onClick: () -> Unit) {
    Box(Modifier.size(LocalPlatform.current.pinKeySize).clip(CircleShape).clickable(onClick = onClick), contentAlignment = Alignment.Center) { Icon(icon, desc, Modifier.size(28.dp)) }
}

@Composable
fun MainScreen(store: VaultStore, lock: LockManager, account: AccountStore, backup: BackupManager, google: GoogleAuthorizer, sync: SyncManager, shares: ShareCenter) {
    var sharing by remember { mutableStateOf<VaultItem?>(null) }
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var detailId by remember { mutableStateOf<String?>(null) }
    var editing by remember { mutableStateOf<VaultItem?>(null) }
    val detail = detailId?.let { id -> store.items.find { it.id == id } }
    val e = editing
    val note = if (store.saveFailed) "Your latest changes aren't saved yet. Free up some space on this device and keep the app open." else sync.pausedNote(account)
    LaunchedEffect(store.saveFailed) { while (store.saveFailed) { kotlinx.coroutines.delay(5000); store.retrySave() } }
    val kept = rememberSaveableStateHolder()   // where each list was while a card is open
    var query by rememberSaveable { mutableStateOf("") }   // one search for every tab
    val newItem: (ItemKind) -> Unit = { editing = VaultItem(kind = it, colorIndex = Random.nextInt(CardGradients.size)) }
    var expiring by remember { mutableStateOf(false) }   // the cards behind the count in Settings
    var offer by remember { mutableStateOf(false) }; val platform = LocalPlatform.current
    val go: (Int) -> Unit = { tab = it; query = ""; detailId = null; expiring = false }
    val save: (VaultItem) -> Unit = { store.upsert(it); editing = null; offer = platform.canRemind && store.reminders.mayOffer && ExpiryReminders.dates(listOf(it)).isNotEmpty() }

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val wide = LocalPlatform.current.sideMenu && maxWidth >= 900.dp
        Row(Modifier.fillMaxSize()) {
            if (wide && e == null) SideMenu(tab, go, onLock = lock::lock)   // not beside a form, where a stray click would lose what was typed
            Box(Modifier.weight(1f)) {
                if (e != null) {
                    LocalPlatform.current.BackHandler { editing = null }
                    EditorScreen(e, isNew = store.items.none { it.id == e.id }, onCancel = { editing = null }, onSave = save)
                } else if (detail != null) {
                    LocalPlatform.current.BackHandler { detailId = null }
                    sharing?.let { ShareItemDialog(it, shares, account) { sharing = null } }
                    DetailScreen(detail, onShare = { sharing = detail }, onBack = { detailId = null }, onEdit = { editing = detail }, onDelete = { store.delete(detail); detailId = null })
                } else if (expiring) {
                    LocalPlatform.current.BackHandler { expiring = false }
                    ExpiringScreen(store, wide, onBack = { expiring = false }, onOpen = { detailId = it.id })
                } else AppBackground(wide) {
                    Scaffold(containerColor = Color.Transparent, bottomBar = { if (!wide) BottomBar(tab, go) }) { pad ->
                        Box(Modifier.padding(pad).fillMaxSize().fadeAtBottom(!wide)) { kept.SaveableStateProvider(tab) {
                            val search = Search(query, { query = it }, wide)
                            when (tab) {
                                0 -> CardsScreen(store, note, search, onOpen = { detailId = it.id }, onAdd = newItem, onExpiring = { expiring = true })
                                1 -> ListScreen(store, ItemKind.PASSWORD, note, search, onOpen = { detailId = it.id }, onAdd = { newItem(ItemKind.PASSWORD) })
                                2 -> ListScreen(store, ItemKind.NOTE, note, search, onOpen = { detailId = it.id }, onAdd = { newItem(ItemKind.NOTE) })
                                else -> Box(Modifier.align(Alignment.TopCenter).widthIn(max = LocalPlatform.current.maxContentWidth)) { SettingsScreen(store, lock, account, backup, google, sync, shares, onExpiring = { expiring = true }) }
                            }
                        } }
                    }
                }
            }
        }
    }
    if (offer) OfferReminder(store.reminders) { offer = false }
}

/** Offered once, right after a card with a date is saved. */
@Composable
private fun OfferReminder(reminders: ExpiryReminders, onDone: () -> Unit) {
    val ask = LocalPlatform.current.reminderPermission { allowed -> if (allowed) reminders.turn(true); onDone() }
    LaunchedEffect(Unit) { reminders.offered() }
    AlertDialog(onDismissRequest = onDone, title = { Text("Remind you before a card expires?") },
        text = { DialogText("You get a notification at the start of a card's last month. It doesn't show the card's name or number. You can change this in Settings.") },
        confirmButton = { TextButton(onClick = ask) { Text("Remind me") } }, dismissButton = { TextButton(onClick = onDone) { Text("No thanks") } })
}

@Composable
private fun ExpiringScreen(store: VaultStore, wide: Boolean, onBack: () -> Unit, onOpen: (VaultItem) -> Unit) = AppBackground(wide) {
    val cards = store.expiring
    Scaffold(containerColor = Color.Transparent, topBar = { TextThatFits(1.3f) {
        TopAppBar(title = { Text("Expiring cards", maxLines = 1, overflow = TextOverflow.Ellipsis) },
            navigationIcon = { SquareButton(Icons.AutoMirrored.Rounded.ArrowBack, "Back", Modifier.padding(start = 12.dp, end = 4.dp), onBack) },
            colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent, titleContentColor = White, navigationIconContentColor = White))
    } }) { pad -> Box(Modifier.padding(pad)) {
        CardGrid(cards, wide, onOpen, rememberLazyGridState(), hasTop = cards.isEmpty()) { Empty("Nothing expires soon", "Cards show up here two months before they expire.") }
    } }
}

private val Tabs = listOf("Cards" to Icons.Rounded.CreditCard, "Passwords" to Icons.Rounded.Key, "Notes" to Icons.AutoMirrored.Rounded.Notes, "Settings" to Icons.Rounded.Settings)

/** A glass capsule that floats above the background. */
@Composable
private fun BottomBar(tab: Int, onSelect: (Int) -> Unit) {
    val p = LocalPalette.current; val shape = RoundedCornerShape(32.dp)
    Row(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 12.dp).height(64.dp).clip(shape).background(p.bar).border(1.dp, p.panelEdge, shape).padding(5.dp)) {
        Tabs.forEachIndexed { i, (label, icon) ->
            val on = tab == i; val color = if (on) p.link else p.ink
            Column(Modifier.weight(1f).fillMaxHeight().clip(RoundedCornerShape(27.dp)).background(if (on) p.tab else Color.Transparent)
                .clickable(role = Role.Tab) { onSelect(i) }.semantics { selected = on }, Arrangement.Center, Alignment.CenterHorizontally) {
                Icon(icon, null, Modifier.size(24.dp), color)
                TextThatFits(1.15f) { Box(Modifier.padding(horizontal = 7.dp)) { FittingText(label, 11, LocalTextStyle.current.merge(TextStyle(color, lineHeight = 1.3.em, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center))) } }
            }
        }
    }
}

/** What scrolls fades out before the tab bar. */
private fun Modifier.fadeAtBottom(on: Boolean) = if (!on) this else graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }.drawWithContent {
    drawContent(); val h = 16.dp.toPx()
    drawRect(Brush.verticalGradient(listOf(Color.Black, Color.Transparent), size.height - h, size.height), Offset(0f, size.height - h), Size(size.width, h), blendMode = BlendMode.DstIn)
}

/** The tabs of a wide window. */
@Composable
private fun SideMenu(tab: Int, onSelect: (Int) -> Unit, onLock: () -> Unit) {
    val p = LocalPalette.current
    @Composable fun Entry(label: String, icon: ImageVector, on: Boolean, role: Role, onClick: () -> Unit) {
        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(if (on) p.tab else Color.Transparent)
            .clickable(role = role, onClick = onClick).semantics { if (role == Role.Tab) selected = on }.padding(horizontal = 14.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, tint = if (on) p.link else p.secondary); Spacer(Modifier.width(14.dp)); Text(label, color = if (on) p.link else p.ink)
        }
    }
    Column(Modifier.width(210.dp).fillMaxHeight().background(p.background).background(p.panel).padding(14.dp)) {
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text("Secure Card Wallet", Modifier.padding(horizontal = 8.dp, vertical = 12.dp), p.ink, fontWeight = FontWeight.Bold)
            Tabs.forEachIndexed { i, (label, icon) -> Entry(label, icon, tab == i, Role.Tab) { onSelect(i) } }
        }
        Entry("Lock now", Icons.Rounded.Lock, false, Role.Button, onLock)
    }
}

@Composable
private fun Header(title: String, action: @Composable () -> Unit = {}) {
    Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 16.dp, top = 12.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) { TextThatFits(1.25f) { Text(title, fontSize = 34.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold) } }
        action()
    }
}

/** The one search box: what is typed in it, and whether the window is wide. */
class Search(val query: String, val onChange: (String) -> Unit, val wide: Boolean) { val on get() = query.isNotBlank() }

/** Title, search box and add button: in one row in a wide window, otherwise the search box goes below. */
@Composable
private fun ListHeader(title: String, search: Search, add: String, onAdd: () -> Unit) {
    if (search.wide) Row(Modifier.fillMaxWidth().padding(start = 24.dp, end = 24.dp, top = 16.dp, bottom = 8.dp), Arrangement.spacedBy(20.dp), Alignment.CenterVertically) {
        Text(title, fontSize = 34.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold)
        SearchField(search, "Search cards, passwords and notes", Modifier.weight(1f))
        Button(onAdd, Modifier.height(48.dp).testTag("addButton"), shape = RoundedCornerShape(14.dp), colors = ButtonDefaults.buttonColors(containerColor = LocalPalette.current.accent, contentColor = Color.White)) {
            Icon(Icons.Rounded.Add, null); Spacer(Modifier.width(6.dp)); Text(add, fontWeight = FontWeight.SemiBold)
        }
    } else {
        Header(title) { SquareButton(Icons.Rounded.Add, add, Modifier.testTag("addButton"), onAdd) }
        SearchField(search, "Search everything", Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp))
    }
}

@Composable
private fun SearchField(search: Search, hint: String, modifier: Modifier) {
    OutlinedTextField(search.query, search.onChange, modifier.testTag("searchField").glass(12.dp), placeholder = { TextThatFits(1.3f) { Text(hint, maxLines = 1, overflow = TextOverflow.Ellipsis) } },
        leadingIcon = { Icon(Icons.Rounded.Search, null) }, singleLine = true, shape = RoundedCornerShape(12.dp),
        colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = Color.Transparent, focusedBorderColor = Accent),
        trailingIcon = if (search.query.isEmpty()) null else ({ IconButton(onClick = { search.onChange("") }) { Icon(Icons.Rounded.Close, "Clear search") } }))
}

/** Everything that matches, whichever tab it lives in. */
@Composable
private fun SearchResults(store: VaultStore, search: Search, note: String?, onOpen: (VaultItem) -> Unit) {
    val query = search.query.trim()
    val found = remember(store.items, query) { ItemKind.entries.map { k -> k to store.itemsOf(k).filter { it.matches(query) } }.filter { it.second.isNotEmpty() } }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(if (search.wide) 24.dp else 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        if (note != null) item { SyncNote(note) }
        else if (found.isEmpty()) item { Empty("Nothing found", "No card, password or note matches \"$query\".") }
        found.forEach { (kind, list) ->
            item(kind.name) { Text(kind.title + "s", Modifier.padding(start = 4.dp, top = 6.dp).semantics { heading() }, Dim, fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
            items(list, key = { it.id }) { ItemRow(it) { onOpen(it) } }
        }
    }
}

@Composable
private fun ItemRow(item: VaultItem, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().glass().clickable(onClick = onClick).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(42.dp).clip(RoundedCornerShape(10.dp)).background(cardBrush(item.colorIndex)), contentAlignment = Alignment.Center) {
            TextThatFits(1.3f) { Text(item.title.take(1).uppercase(), color = Color.White, fontWeight = FontWeight.Bold) }
        }
        Spacer(Modifier.width(14.dp))
        Column {
            Text(item.title, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (item.kind == ItemKind.BANK_CARD && LISTS_SHOW_FULL_NUMBERS) FittingText(CardLogic.formatted(item.number), 16, TextStyle(Dim))
            else Text(when (item.kind) {
                ItemKind.BANK_CARD -> CardLogic.ending(item.number)
                ItemKind.DISCOUNT_CARD -> item.number
                ItemKind.PASSWORD -> item.login.ifEmpty { item.website }
                ItemKind.NOTE -> item.notes.lineSequence().firstOrNull().orEmpty()
            }, color = Dim, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** Explains why a wallet that was just joined is still missing its items. */
@Composable
private fun SyncNote(text: String) {
    Row(Modifier.fillMaxWidth().glass().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.CloudOff, null, tint = LocalPalette.current.warning); Spacer(Modifier.width(12.dp))
        Text(text, modifier = Modifier.testTag("syncNote"))
    }
}

@Composable
private fun Empty(title: String, sub: String, add: String? = null, onAdd: () -> Unit = {}) {
    Column(Modifier.fillMaxWidth().padding(top = 60.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(title, fontSize = 20.sp, lineHeight = 1.2.em, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center); Text(sub, color = Dim, textAlign = TextAlign.Center)
        if (add != null) PrimaryButton(add, Modifier.padding(top = 24.dp).widthIn(max = 360.dp).testTag("addFirst"), light = true, icon = Icons.Rounded.Add, onClick = onAdd)
    }
}

@Composable
fun CardsScreen(store: VaultStore, note: String?, search: Search, onOpen: (VaultItem) -> Unit, onAdd: (ItemKind) -> Unit, onExpiring: () -> Unit) {
    var kind by rememberSaveable { mutableStateOf(ItemKind.BANK_CARD) }
    // Where the device can't remind anyone while the app is closed, the app says it when it's open.
    val last = if (LocalPlatform.current.canRemind || kind != ItemKind.BANK_CARD) emptyList() else ExpiryReminders.lastMonth(store.items)
    val dueKey = last.map { it.id + it.expiry }.sorted().joinToString(); val due = last.size.takeIf { it > 0 && dueKey != store.reminders.closed }
    val list = store.itemsOf(kind); val place = rememberLazyGridState(); val edge = if (search.wide) 24.dp else 16.dp
    Column(Modifier.fillMaxSize()) {
        ListHeader("My Cards", search, "Add card") { onAdd(kind) }
        if (search.on) { SearchResults(store, search, note, onOpen); return@Column }
        val kinds = listOf(ItemKind.BANK_CARD to "Bank cards", ItemKind.DISCOUNT_CARD to "Discount cards")
        Box(Modifier.padding(horizontal = edge).padding(top = 4.dp).widthIn(max = 420.dp)) { Choice(kinds.map { it.second }, kinds.indexOfFirst { it.first == kind }) { kind = kinds[it].first } }
        CardGrid(list, search.wide, onOpen, place, hasTop = note != null || list.isEmpty() || due != null) {
            if (note != null) SyncNote(note) else if (due != null) ExpiryNote(due, onExpiring) { store.reminders.close(dueKey) }
            else Empty("No cards yet", "Everything you add is encrypted on this device.", "Add your first card") { onAdd(kind) }
        }
    }
}

@Composable
private fun ExpiryNote(count: Int, onOpen: () -> Unit, onClose: () -> Unit) {
    Row(Modifier.fillMaxWidth().glass().clickable(onClick = onOpen).padding(start = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.EventBusy, null, tint = LocalPalette.current.warning); Spacer(Modifier.width(12.dp))
        Text(if (count == 1) "A card expires at the end of this month" else "$count cards expire at the end of this month", Modifier.weight(1f).padding(vertical = 14.dp))
        IconButton(onClick = onClose) { Icon(Icons.Rounded.Close, "Close") }
    }
}

/** One card below the other, or in rows in a wide window. [top] goes above them. */
@Composable
private fun CardGrid(cards: List<VaultItem>, wide: Boolean, onOpen: (VaultItem) -> Unit, place: LazyGridState, hasTop: Boolean, top: @Composable () -> Unit) {
    LazyVerticalGrid(if (wide) GridCells.Adaptive(300.dp) else GridCells.Fixed(1), Modifier.fillMaxSize(), state = place, contentPadding = PaddingValues(if (wide) 24.dp else 16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        if (hasTop) item(span = { GridItemSpan(maxLineSpan) }) { top() }
        items(cards, key = { it.id }) { CardFace(it, Modifier.clickable { onOpen(it) }, inList = true) }
    }
}

/** Text this large needs a different layout, not only more room. */
val largeText @Composable @ReadOnlyComposable get() = LocalDensity.current.fontScale > 1.3f

/** Fills the screen, and scrolls when large text needs more than that. */
@Composable
fun FillOrScroll(modifier: Modifier = Modifier, verticalArrangement: Arrangement.Vertical = Arrangement.Top, horizontalAlignment: Alignment.Horizontal = Alignment.Start, content: @Composable ColumnScope.() -> Unit) {
    BoxWithConstraints(modifier.fillMaxSize()) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).heightIn(min = maxHeight).padding(24.dp), verticalArrangement, horizontalAlignment, content)
    }
}

/** The words in a dialog. They scroll when large text doesn't fit. */
@Composable
fun DialogText(text: String) = Text(text, Modifier.verticalScroll(rememberScrollState()))

/** Two or three choices in one row, or one below the other when large text doesn't fit in a row. */
@Composable
fun Choice(options: List<String>, selected: Int, onSelect: (Int) -> Unit) {
    val p = LocalPalette.current
    @Composable fun Option(i: Int, modifier: Modifier) {
        val on = i == selected
        Box(modifier.heightIn(min = 40.dp).clip(RoundedCornerShape(9.dp)).background(if (on) p.chosen else Color.Transparent).clickable(role = Role.RadioButton) { onSelect(i) }
            .semantics { this.selected = on }.padding(horizontal = 6.dp, vertical = 8.dp), contentAlignment = Alignment.Center) {
            Text(options[i], color = if (on && !p.dark) p.link else p.ink, fontSize = 14.sp, lineHeight = 1.3.em, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
        }
    }
    val box = Modifier.fillMaxWidth().glass(12.dp).padding(4.dp)
    if (LocalDensity.current.fontScale > 1.1f) Column(box) { options.indices.forEach { Option(it, Modifier.fillMaxWidth()) } }
    else Row(box.height(IntrinsicSize.Min)) { options.indices.forEach { Option(it, Modifier.weight(1f).fillMaxHeight()) } }
}

/** For places with a fixed size, such as the picture of a card and the tabs: text grows with the phone's setting, but only as far as it fits. */
@Composable
fun TextThatFits(most: Float, content: @Composable () -> Unit) {
    val d = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(d.density, minOf(d.fontScale, most)), content = content)
}

/** One line of digits that gets smaller instead of losing its end: the last digits matter most. */
@Composable
private fun FittingText(text: String, size: Int, style: TextStyle) =
    BasicText(text, maxLines = 1, softWrap = false, style = style, autoSize = TextAutoSize.StepBased(minFontSize = 7.sp, maxFontSize = size.sp))

/** The picture of a card. In a list its name is on it; elsewhere the name stands above it. [preview] shows what is still missing. */
@Composable
fun CardFace(item: VaultItem, modifier: Modifier = Modifier, inList: Boolean = false, preview: Boolean = false, back: Boolean = false, showCode: Boolean = false) {
    val shape = RoundedCornerShape(18.dp); val bank = item.kind == ItemKind.BANK_CARD
    Box(modifier.fillMaxWidth().aspectRatio(1.586f).shadow(LocalPlatform.current.cardShadow, shape).clip(shape).background(cardBrush(item.colorIndex))
        .drawBehind { drawCircle(Color.White.copy(alpha = 0.09f), size.width * 0.42f, Offset(size.width * 0.94f, size.height * 0.12f)) }
        .border(1.dp, Color.White.copy(alpha = 0.22f), shape)
    ) { TextThatFits(1.15f) { CompositionLocalProvider(LocalContentColor provides Color.White) {
        if (back) CardBack(item, showCode) else if (bank) BankFront(item, inList, preview) else MemberFront(item)
    } } }
}

@Composable
private fun BankFront(item: VaultItem, inList: Boolean, preview: Boolean) = Column(Modifier.fillMaxSize().padding(horizontal = 20.dp, vertical = 16.dp)) {
    if (inList) Row(verticalAlignment = Alignment.CenterVertically) {
        Text(item.title, Modifier.weight(1f).padding(end = 8.dp), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        val status = CardLogic.expiryStatus(item.expiry)
        if (status == ExpiryStatus.SOON || status == ExpiryStatus.EXPIRED) Text(if (status == ExpiryStatus.EXPIRED) "EXPIRED" else "EXPIRES SOON", color = Color(0xFF2B1D00), fontSize = 10.sp, lineHeight = 1.4.em,
            fontWeight = FontWeight.Bold, softWrap = false, modifier = Modifier.clip(RoundedCornerShape(6.dp)).background(Color(0xFFFFC768)).padding(horizontal = 8.dp, vertical = 3.dp))
    }
    if (inList) Spacer(Modifier.weight(1f))
    Chip()
    Spacer(Modifier.weight(1f))
    val number = if (inList && !LISTS_SHOW_FULL_NUMBERS) CardLogic.masked(item.number) else CardLogic.formatted(item.number)
    FittingText(number.ifEmpty { if (preview) "•••• •••• •••• ••••" else "" }, 21, TextStyle(Color.White, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold,
        shadow = Shadow(Color.Black.copy(alpha = 0.45f), Offset(0f, 2f), 3f)))   // raised, like on a real card
    Spacer(Modifier.weight(1f))
    Row(verticalAlignment = Alignment.Bottom) {
        Column(Modifier.weight(1f).padding(end = 8.dp)) {
            if (item.expiry.isNotEmpty() || preview) Row(Modifier.padding(bottom = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text("VALID THRU", color = Color.White.copy(alpha = 0.8f), fontSize = 9.sp, lineHeight = 1.3.em, modifier = Modifier.weight(1f, fill = false)); Spacer(Modifier.width(8.dp))
                Text(item.expiry.ifEmpty { "MM/YY" }, softWrap = false, fontSize = 14.sp, lineHeight = 1.3.em, fontWeight = FontWeight.SemiBold)
            }
            if (item.holder.isNotEmpty() || preview) Text(item.holder.ifEmpty { "Cardholder" }.uppercase(), fontSize = 13.sp, lineHeight = 1.35.em, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (!inList && (item.account.isNotEmpty() || preview)) FittingText(item.account.ifEmpty { "Account number" }, 13, TextStyle(Color.White, fontWeight = FontWeight.Medium))
        }
        Brand(item.number)
    }
}

@Composable
private fun Brand(number: String) = Text(CardLogic.brand(number), fontSize = 20.sp, lineHeight = 1.1.em, fontWeight = FontWeight.ExtraBold, fontStyle = FontStyle.Italic, softWrap = false)

@Composable
private fun Chip() = Box(Modifier.size(42.dp, 31.dp).clip(RoundedCornerShape(6.dp)).background(Brush.linearGradient(listOf(Color(0xFFF1CF73), Color(0xFFC99A35)))).drawBehind {
    val line = Color(0x73553A00); val w = 1.dp.toPx()
    listOf(0.35f, 0.65f).forEach { drawLine(line, Offset(size.width * it, 0f), Offset(size.width * it, size.height), w) }
    listOf(0.33f, 0.67f).forEach { drawLine(line, Offset(0f, size.height * it), Offset(size.width * 0.35f, size.height * it), w); drawLine(line, Offset(size.width * 0.65f, size.height * it), Offset(size.width, size.height * it), w) }
})

@Composable
private fun MemberFront(item: VaultItem) = Column(Modifier.fillMaxSize().padding(20.dp)) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(item.title.ifEmpty { "New card" }, Modifier.weight(1f).padding(end = 8.dp), fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text("MEMBER", fontWeight = FontWeight.ExtraBold, fontStyle = FontStyle.Italic)
    }
    Spacer(Modifier.weight(1f)); Icon(Icons.Rounded.QrCode2, null, Modifier.size(34.dp)); Spacer(Modifier.weight(1f))
    FittingText(item.number, 19, TextStyle(Color.White, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold))
    if (item.holder.isNotEmpty()) Text(item.holder.uppercase(), Modifier.padding(top = 10.dp), fontSize = 13.sp, lineHeight = 1.3.em, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
}

@Composable
private fun CardBack(item: VaultItem, showCode: Boolean) = Column(Modifier.fillMaxSize().padding(vertical = 20.dp)) {
    Box(Modifier.fillMaxWidth().height(42.dp).background(Color(0xFF0B0C0F)))
    Spacer(Modifier.weight(1f))
    Row(Modifier.padding(horizontal = 20.dp), Arrangement.spacedBy(8.dp)) {
        @Composable fun Panel(label: String, modifier: Modifier, content: @Composable BoxScope.() -> Unit) = Column(modifier) {
            FittingText(label, 9, TextStyle(Color.White.copy(alpha = 0.85f), lineHeight = 1.4.em)); Spacer(Modifier.height(3.dp))
            Box(Modifier.fillMaxWidth().height(36.dp).clip(RoundedCornerShape(6.dp)).background(Color.White), Alignment.Center, content = content)
        }
        Panel("SIGNATURE", Modifier.weight(1f)) {
            Box(Modifier.fillMaxSize().drawBehind {
                val gap = 10.dp.toPx(); var x = -size.height
                while (x < size.width) { drawLine(Color(0xFFE3E8F4), Offset(x, size.height), Offset(x + size.height * 0.6f, 0f), 4.dp.toPx()); x += gap }
            }.padding(horizontal = 10.dp), Alignment.CenterStart) {
                Text(item.holder, color = Color(0xFF20283C), fontFamily = FontFamily.Serif, fontStyle = FontStyle.Italic, fontSize = 16.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
        Panel("SECURITY CODE", Modifier.width(88.dp)) {
            Text(if (item.cvv.isEmpty()) "—" else if (showCode) item.cvv else hidden(item.cvv), color = Color(0xFF141821), fontFamily = FontFamily.Monospace, fontWeight = FontWeight.Bold)
        }
    }
    Spacer(Modifier.weight(1f))
    Row(Modifier.padding(horizontal = 20.dp), verticalAlignment = Alignment.Bottom) {
        Text(item.title, Modifier.weight(1f).padding(end = 8.dp), fontSize = 13.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis); Brand(item.number)
    }
}

/** As many dots as there are letters, but not so many that it tells how long a password is. */
private fun hidden(s: String) = "•".repeat(s.length.coerceIn(3, 16))

/** How far the card is turned, in degrees. It can go round and round: every half turn shows the other side. */
private class CardTurn(private val scope: kotlinx.coroutines.CoroutineScope) {
    private val angle = Animatable(0f); private var rest by mutableFloatStateOf(0f)
    val degrees get() = angle.value
    /** The side that is showing now, also halfway through a turn. */
    val back by derivedStateOf { kotlin.math.cos(Math.toRadians(angle.value.toDouble())) < 0 }
    /** The side it is on, or on its way to. */
    val turned get() = Math.floorMod((rest / 180).toInt(), 2) == 1
    fun drag(by: Float) { scope.launch { angle.snapTo((angle.value + by).coerceIn(rest - 180, rest + 180)) } }
    /** Turns over after a good part of the way or a quick flick, and otherwise falls back. */
    fun release(speed: Float) {
        val way = angle.value - rest
        if (kotlin.math.abs(way) > 35 || kotlin.math.abs(speed) > 250 && speed * way > 0) flip(if (way > 0) 1 else -1) else settle()
    }
    fun flip(direction: Int = 1) { rest += 180 * direction; settle() }
    private fun settle() { scope.launch { angle.animateTo(rest, tween(380)) } }   // no animation when the device's animations are off
}

/** A bank card that turns over when it is swiped left or right, or tapped. */
@Composable
private fun TurningCard(item: VaultItem, turn: CardTurn, showCode: Boolean, modifier: Modifier) {
    var width by remember { mutableIntStateOf(1) }
    CardFace(item, modifier.onSizeChanged { width = it.width }
        .draggable(rememberDraggableState { turn.drag(it * 180 / width) }, Orientation.Horizontal, onDragStopped = { turn.release(it * 180 / width) })
        .graphicsLayer { rotationY = turn.degrees + if (turn.back) 180 else 0; cameraDistance = 12 * density }   // the back is drawn the right way round
        .clickable(null, null, onClickLabel = if (turn.turned) "Show front" else "Show back") { turn.flip() }   // no highlight: it would have square corners
        .testTag("card"), back = turn.back, showCode = showCode)
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun DetailScreen(item: VaultItem, onShare: () -> Unit = {}, onBack: () -> Unit, onEdit: () -> Unit, onDelete: () -> Unit) {
    var reveal by remember(LocalTimesLeft.current) { mutableStateOf(false) }   // a password or a note
    var shown by remember(LocalTimesLeft.current) { mutableStateOf(emptySet<String>()) }   // the CVV and the PIN of a card, each on its own
    var confirm by remember { mutableStateOf(false) }
    val platform = LocalPlatform.current; val p = LocalPalette.current
    val snack = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val turn = remember { CardTurn(scope) }
    val bank = item.kind == ItemKind.BANK_CARD
    AppBackground {
        Scaffold(containerColor = Color.Transparent, snackbarHost = { SnackbarHost(snack) }, topBar = { TextThatFits(1.3f) {
            CenterAlignedTopAppBar(title = { Text("View", fontSize = 17.sp, fontWeight = FontWeight.SemiBold) },
                navigationIcon = { SquareButton(Icons.AutoMirrored.Rounded.ArrowBack, "Back", Modifier.padding(start = 12.dp), onBack) },
                actions = {
                    SquareButton(Icons.Rounded.IosShare, "Share", Modifier.testTag("shareButton"), onShare); Spacer(Modifier.width(8.dp))
                    SquareButton(Icons.Rounded.Edit, "Edit", Modifier.testTag("editButton"), onEdit); Spacer(Modifier.width(12.dp))
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent, titleContentColor = White))
        } }) { pad ->
            Column(Modifier.padding(pad).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                TextThatFits(1.3f) { Text(item.title, Modifier.semantics { heading() }, fontSize = 24.sp, lineHeight = 1.25.em, fontWeight = FontWeight.Bold) }   // already large, and long words have to fit
                val size = Modifier.align(Alignment.CenterHorizontally).widthIn(max = 420.dp)   // on a wide window its text would be lost on it
                when (item.kind) {
                    ItemKind.BANK_CARD -> {
                        TurningCard(item, turn, "CVV/CVC" in shown, size)
                        SmallButton(if (turn.turned) "Show front" else "Show back", Modifier.align(Alignment.CenterHorizontally), Icons.Rounded.SwapHoriz) { turn.flip() }
                    }
                    ItemKind.DISCOUNT_CARD -> { CardFace(item, size); if (item.number.isNotBlank()) BarcodePanel(item.number) }
                    else -> {
                        val page = if (item.kind == ItemKind.PASSWORD) webAddress(item.website) else null; val browser = LocalUriHandler.current
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                            SmallButton(if (reveal) "Hide" else "Reveal", icon = if (reveal) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility) { reveal = !reveal }
                            if (page != null) SmallButton("Open website", icon = Icons.Rounded.OpenInBrowser) {
                                runCatching { browser.openUri(page) }.onFailure { scope.launch { snack.showSnackbar("No browser could open this website") } }
                            }
                        }
                    }
                }
                val st = CardLogic.expiryStatus(item.expiry)
                if (bank && (st == ExpiryStatus.SOON || st == ExpiryStatus.EXPIRED)) {
                    Row(Modifier.fillMaxWidth().glass().padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Warning, null, tint = p.warning); Spacer(Modifier.width(10.dp))
                        Text(if (st == ExpiryStatus.EXPIRED) "This card has expired" else "This card expires soon", color = p.warning)
                    }
                }
                Column(Modifier.fillMaxWidth().glass()) {
                    Text("Information", Modifier.fillMaxWidth().background(p.soft).padding(horizontal = 16.dp, vertical = 10.dp).semantics { heading() }, p.link, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                    fieldsOf(item).forEachIndexed { i, f ->
                        if (i > 0) HorizontalDivider(color = p.hairline)
                        val open = if (bank) f.label in shown else reveal
                        Row(Modifier.fillMaxWidth().heightIn(min = 60.dp).padding(start = 16.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f).padding(vertical = 8.dp)) {
                                Text(f.label, fontSize = 12.sp, lineHeight = 1.4.em, color = Dim)
                                Text(if (f.secret && !open) hidden(f.value) else f.value, fontSize = 16.sp, lineHeight = 1.4.em, fontWeight = FontWeight.Medium,
                                    fontFamily = if (item.kind == ItemKind.PASSWORD && f.secret) FontFamily.Monospace else null)
                            }
                            if (f.secret && bank) IconButton(onClick = { shown = if (open) shown - f.label else shown + f.label }) {
                                Icon(if (open) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility, (if (open) "Hide " else "Show ") + f.label, Modifier.size(22.dp), p.link)
                            }
                            if (f.copy) IconButton(onClick = { platform.copySecret(f.label, f.value, 60_000); scope.launch { snack.currentSnackbarData?.dismiss(); snack.showSnackbar("${f.label} copied · clears in 60s") } }) {
                                Icon(Icons.Rounded.ContentCopy, "Copy ${f.label}", Modifier.size(20.dp), p.link)
                            }
                        }
                    }
                }
                Row(Modifier.fillMaxWidth().heightIn(min = 50.dp).glass(14.dp).clickable(role = Role.Button) { confirm = true }.padding(12.dp), Arrangement.Center, Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Delete, null, Modifier.size(20.dp), p.danger); Spacer(Modifier.width(8.dp)); Text("Delete", color = p.danger, fontWeight = FontWeight.SemiBold)
                }
            }
        }
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text("Delete \"${item.title}\"?") },
        confirmButton = { TextButton(onClick = { confirm = false; onDelete() }) { Text("Delete", color = p.danger) } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("Cancel") } })
}

/** The label at the left and what is typed beside it, or below it with large text. */
@Composable
private fun FormRow(label: String, hint: String?, empty: Boolean, focused: Boolean, tall: Boolean = false, field: @Composable () -> Unit) {
    val name = @Composable { m: Modifier -> Text(label, m, if (focused) Accent else Dim, fontSize = 14.sp, lineHeight = 1.3.em) }
    val input = @Composable { m: Modifier -> Box(m) { if (empty && hint != null) Text(hint, color = Dim, fontSize = 16.sp, lineHeight = 1.4.em); field() } }
    Row(Modifier.fillMaxWidth().heightIn(min = 52.dp).padding(horizontal = 16.dp), verticalAlignment = if (tall) Alignment.Top else Alignment.CenterVertically) {
        if (largeText) Column(Modifier.weight(1f).padding(vertical = 8.dp)) { name(Modifier); input(Modifier.fillMaxWidth()) }
        else { name(Modifier.width(122.dp).padding(end = 6.dp).padding(vertical = if (tall) 16.dp else 0.dp)); input(Modifier.weight(1f).padding(vertical = 14.dp)) }
    }
}
private val fieldStyle @Composable get() = TextStyle(LocalPalette.current.ink, fontSize = 16.sp, lineHeight = 1.4.em, fontWeight = FontWeight.Medium)

@Composable
private fun F(label: String, value: String, keyboard: KeyboardType = KeyboardType.Text, singleLine: Boolean = true, modifier: Modifier = Modifier, hint: String? = null, onChange: (String) -> Unit) {
    var focused by remember { mutableStateOf(false) }
    BasicTextField(value, onChange, modifier.fillMaxWidth().onFocusChanged { focused = it.isFocused }, textStyle = fieldStyle, singleLine = singleLine, minLines = if (singleLine) 1 else 3,
        keyboardOptions = KeyboardOptions(keyboardType = keyboard), cursorBrush = SolidColor(Accent)) { FormRow(label, hint, value.isEmpty(), focused, tall = !singleLine, it) }
}

/** Hidden until the eye is tapped. */
@Composable
private fun SecretField(label: String, value: String, more: @Composable () -> Unit, onChange: (String) -> Unit) {
    var shown by remember { mutableStateOf(false) }; var focused by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        BasicTextField(value, onChange, Modifier.weight(1f).onFocusChanged { focused = it.isFocused }, textStyle = fieldStyle, singleLine = true, cursorBrush = SolidColor(Accent),
            visualTransformation = if (shown) VisualTransformation.None else PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password)) { FormRow(label, null, value.isEmpty(), focused, field = it) }
        IconButton(onClick = { shown = !shown }) { Icon(if (shown) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility, if (shown) "Hide password" else "Show password", tint = Accent) }
        more()
    }
}

/** Digits that get spaces or a slash while they are typed. The cursor stays behind the digit it was behind, so the next one lands in the right place. */
@Composable
private fun DigitsField(label: String, value: String, hint: String?, format: (String) -> String, onChange: (String) -> Unit) {
    var field by remember { mutableStateOf(TextFieldValue(value, TextRange(value.length))) }; var focused by remember { mutableStateOf(false) }
    if (field.text != value) field = TextFieldValue(value, TextRange(value.length))   // a scan filled it in
    BasicTextField(field, { typed ->
        val text = format(typed.text); val before = CardLogic.digits(typed.text.take(typed.selection.start)).length
        var at = 0; var passed = 0
        while (at < text.length && passed < before) { if (text[at].isDigit()) passed++; at++ }
        field = TextFieldValue(text, TextRange(at)); onChange(text)
    }, Modifier.fillMaxWidth().onFocusChanged { focused = it.isFocused }, textStyle = fieldStyle, singleLine = true, cursorBrush = SolidColor(Accent),
        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number)) { FormRow(label, hint, field.text.isEmpty(), focused, field = it) }
}

@Composable
fun StrengthBar(password: String) {
    val s = PasswordGenerator.strength(password)
    val p = LocalPalette.current; val color = listOf(p.danger, p.danger, p.warning, p.good, p.good)[s]
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        repeat(4) { i -> Box(Modifier.weight(1f).height(6.dp).clip(CircleShape).background(if (i < s) color else White.copy(alpha = 0.15f))) }
        Text(listOf("Very weak", "Weak", "Fair", "Strong", "Very strong")[s], fontSize = 12.sp, color = Dim, modifier = Modifier.widthIn(min = 80.dp), softWrap = false)
    }
}

@Composable
fun EditorScreen(initial: VaultItem, isNew: Boolean, onCancel: () -> Unit, onSave: (VaultItem) -> Unit) {
    var item by remember { mutableStateOf(initial) }
    var gen by remember { mutableStateOf(false) }
    var nameless by remember { mutableStateOf(false) }; val nameField = remember { FocusRequester() }   // Save was tapped without a name
    val validation = when {
        item.kind != ItemKind.BANK_CARD -> null
        item.number.isNotEmpty() && !CardLogic.luhnValid(item.number) -> "Card number looks invalid (checksum failed)"
        CardLogic.expiryStatus(item.expiry) == ExpiryStatus.EXPIRED -> "This card has already expired"
        else -> null
    }
    val p = LocalPalette.current
    AppBackground {
        Scaffold(containerColor = Color.Transparent, topBar = { TextThatFits(1.3f) {
            CenterAlignedTopAppBar(title = { Text(if (isNew) "New ${item.kind.title}" else "Edit ${item.kind.title}", fontSize = 17.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = { SmallButton("Cancel", Modifier.padding(start = 12.dp), onClick = onCancel) },
                actions = { SmallButton("Save", Modifier.padding(end = 12.dp).testTag("saveButton"), filled = true) { if (item.title.isBlank()) { nameless = true; nameField.requestFocus() } else onSave(item) } },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent, titleContentColor = White))
        } }) { pad ->
            Column(Modifier.padding(pad).imePadding().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp).padding(bottom = 24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (item.kind == ItemKind.BANK_CARD || item.kind == ItemKind.DISCOUNT_CARD) {
                    CardFace(item, Modifier.align(Alignment.CenterHorizontally).widthIn(max = 420.dp), preview = true)
                    Row(Modifier.horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically) {
                        CardGradients.indices.forEach { i ->
                            val on = item.colorIndex == i
                            // 48 to tap, 37 to look at
                            Box(Modifier.size(48.dp).clip(RoundedCornerShape(14.dp)).clickable { item = item.copy(colorIndex = i) }.semantics { contentDescription = CardColorNames[i] + " card"; selected = on; role = Role.RadioButton }) {
                                Box(Modifier.align(Alignment.Center).size(37.dp).border(2.dp, if (on) p.link else Color.Transparent, RoundedCornerShape(12.dp)).padding(4.dp).clip(RoundedCornerShape(8.dp)).background(cardBrush(i)))
                            }
                        }
                    }
                    LocalPlatform.current.ScanControls(item) { item = it }
                }
                val (label, example) = when (item.kind) {
                    ItemKind.BANK_CARD -> "Card name" to "Everyday Visa"
                    ItemKind.DISCOUNT_CARD -> "Card name" to "Coffee Club"
                    ItemKind.PASSWORD -> "Service name" to "GitHub"
                    ItemKind.NOTE -> "Title" to "Home Wi-Fi"
                }
                Column(Modifier.fillMaxWidth().glass()) {
                    @Composable fun Line() = HorizontalDivider(color = p.hairline)
                    F(label, item.title, modifier = Modifier.focusRequester(nameField).testTag("field.title"), hint = "For example $example") { item = item.copy(title = it) }
                    if (nameless && item.title.isBlank()) Text("Fill this in to save, for example \"$example\"", Modifier.padding(start = 16.dp, end = 16.dp, bottom = 10.dp), p.danger, fontSize = 13.sp)
                    Line()
                    when (item.kind) {
                        ItemKind.BANK_CARD -> {
                            DigitsField("Card number", item.number, null, { CardLogic.formatted(CardLogic.digits(it).take(19)) }) { item = item.copy(number = it) }; Line()
                            DigitsField("Expiry (MM/YY)", item.expiry, null, CardLogic::formatExpiry) { item = item.copy(expiry = it) }; Line()
                            F("CVV/CVC", item.cvv, KeyboardType.NumberPassword, hint = "3 or 4 digits") { item = item.copy(cvv = CardLogic.digits(it).take(4)) }; Line()
                            F("Cardholder", item.holder) { item = item.copy(holder = it) }; Line()
                            // Not only digits: some banks have letters in it.
                            F("Account number", item.account, hint = "Optional") { item = item.copy(account = it.take(40)) }; Line()
                            F("PIN", item.pin, KeyboardType.NumberPassword, hint = "Optional") { item = item.copy(pin = CardLogic.digits(it).take(8)) }; Line()
                        }
                        ItemKind.DISCOUNT_CARD -> {
                            F("Card / barcode number", item.number) { item = item.copy(number = it) }; Line()
                            F("Member name", item.holder) { item = item.copy(holder = it) }; Line()
                        }
                        ItemKind.PASSWORD -> {
                            F("Login / email", item.login, KeyboardType.Email) { item = item.copy(login = it) }; Line()
                            SecretField("Password", item.secret, { IconButton(onClick = { gen = true }) { Icon(Icons.Rounded.AutoAwesome, "Generate password", tint = Accent) } }) { item = item.copy(secret = it) }
                            if (item.secret.isNotEmpty()) Box(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 12.dp)) { StrengthBar(item.secret) }
                            Line(); F("Website", item.website, KeyboardType.Uri) { item = item.copy(website = it) }; Line()
                        }
                        ItemKind.NOTE -> {}
                    }
                    F(if (item.kind == ItemKind.NOTE) "Note" else "Notes", item.notes, singleLine = false, hint = if (item.kind == ItemKind.NOTE) null else "Optional") { item = item.copy(notes = it) }; Line()
                    Row(Modifier.padding(start = 16.dp, end = 12.dp), verticalAlignment = Alignment.CenterVertically) { Text("Favorite", Modifier.weight(1f)); NamedSwitch("Favorite", item.favorite) { item = item.copy(favorite = it) } }
                }
                validation?.let { Text("⚠ $it", color = p.warning) }
            }
        }
    }
    if (gen) GeneratorDialog(onDismiss = { gen = false }, onUse = { item = item.copy(secret = it); gen = false })
}

@Composable
fun GeneratorDialog(onDismiss: () -> Unit, onUse: (String) -> Unit) {
    var length by remember { mutableFloatStateOf(16f) }
    var upper by remember { mutableStateOf(true) }
    var digits by remember { mutableStateOf(true) }
    var symbols by remember { mutableStateOf(true) }
    var pw by remember { mutableStateOf(PasswordGenerator.generate()) }
    fun regen() { pw = PasswordGenerator.generate(length.toInt(), upper, digits, symbols) }
    AlertDialog(onDismissRequest = onDismiss, title = { Text("Password Generator") }, text = {
        Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(pw, fontFamily = FontFamily.Monospace, fontSize = 18.sp, modifier = Modifier.weight(1f))
                IconButton(onClick = { regen() }) { Icon(Icons.Rounded.Refresh, "Regenerate") }
            }
            StrengthBar(pw)
            Text("Length ${length.toInt()}")
            Slider(length, { length = it; regen() }, valueRange = 8f..40f, steps = 31)
            listOf(Triple("Uppercase (A-Z)", upper) { v: Boolean -> upper = v }, Triple("Digits (0-9)", digits) { v: Boolean -> digits = v },
                Triple("Symbols (!@#)", symbols) { v: Boolean -> symbols = v }).forEach { (label, value, set) ->
                Row(verticalAlignment = Alignment.CenterVertically) { Text(label, Modifier.weight(1f)); NamedSwitch(label, value) { set(it); regen() } }
            }
        }
    }, confirmButton = { TextButton(onClick = { onUse(pw) }) { Text("Use") } }, dismissButton = { TextButton(onClick = onDismiss) { Text("Cancel") } })
}

@Composable
fun ListScreen(store: VaultStore, kind: ItemKind, note: String?, search: Search, onOpen: (VaultItem) -> Unit, onAdd: () -> Unit) {
    val list = store.itemsOf(kind); val password = kind == ItemKind.PASSWORD; val place = rememberLazyGridState()
    Column(Modifier.fillMaxSize()) {
        ListHeader(if (password) "Passwords" else "Notes", search, if (password) "Add password" else "Add note", onAdd)
        if (search.on) { SearchResults(store, search, note, onOpen); return@Column }
        LazyVerticalGrid(if (search.wide) GridCells.Adaptive(340.dp) else GridCells.Fixed(1), Modifier.fillMaxSize(), state = place, contentPadding = PaddingValues(if (search.wide) 24.dp else 16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            if (note != null) item(span = { GridItemSpan(maxLineSpan) }) { SyncNote(note) }
            else if (list.isEmpty()) item(span = { GridItemSpan(maxLineSpan) }) { Empty(if (password) "No passwords" else "No notes", "Everything you add is encrypted on this device.", if (password) "Add your first password" else "Add your first note", onAdd) }
            items(list, key = { it.id }) { ItemRow(it) { onOpen(it) } }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun SettingsScreen(store: VaultStore, lock: LockManager, account: AccountStore, backup: BackupManager, google: GoogleAuthorizer, sync: SyncManager, shares: ShareCenter, onExpiring: () -> Unit) {
    var confirmErase by remember { mutableStateOf(false) }
    @Composable fun Section(title: String, content: @Composable ColumnScope.() -> Unit) {
        Text(title, Modifier.padding(start = 12.dp, top = 8.dp).semantics { heading() }, Dim, fontSize = 13.sp)
        Column(Modifier.fillMaxWidth().glass().padding(horizontal = 14.dp), content = content)
    }
    @Composable fun RowItem(icon: ImageVector, label: String, tint: Color = White, trailing: @Composable () -> Unit = {}, onClick: (() -> Unit)? = null) {
        // The line above the first row falls on the edge of the panel.
        val line = LocalPalette.current.hairline
        Row(Modifier.fillMaxWidth().drawBehind { drawLine(line, Offset(44.dp.toPx(), 0f), Offset(size.width, 0f), 1.dp.toPx()) }.then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .heightIn(min = 52.dp).padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            IconTile(icon); Spacer(Modifier.width(14.dp))
            if (largeText) FlowRow(Modifier.weight(1f), Arrangement.SpaceBetween) { Text(label, Modifier.padding(end = 8.dp), tint); trailing() }   // what doesn't fit beside the label goes below it
            else { Text(label, color = tint, modifier = Modifier.weight(1f)); trailing() }
        }
    }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Header("Settings")
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth().glass().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                ShieldTile(52.dp)
                Spacer(Modifier.width(14.dp))
                Column { Text("Secure Card Wallet", fontWeight = FontWeight.SemiBold); Text("${store.items.size} items · encrypted on this device", color = Dim, fontSize = 13.sp) }
            }
            Section("Security") {
                if (LocalPlatform.current.hasBiometrics) RowItem(Icons.Rounded.Fingerprint, "Sign in with fingerprint / face", trailing = { NamedSwitch("Sign in with fingerprint / face", lock.biometricEnabled) { lock.setBiometric(it) } })
                RowItem(Icons.Rounded.Pin, "Change PIN") { lock.changingPin = true }
                RowItem(Icons.Rounded.Lock, "Lock now") { lock.lock() }
            }
            BackupSettings(account, backup, store, google, sync, row = { i, l, t, tr, c -> RowItem(i, l, t, tr, c) }, section = { t, c -> Section(t, c) })
            AppearanceSettings(row = { i, l, t, tr, c -> RowItem(i, l, t, tr, c) }, section = { t, c -> Section(t, c) })
            Section("Vault") {
                ItemKind.entries.forEach { k -> RowItem(Icons.Rounded.Folder, k.title + "s", trailing = { Text("${store.itemsOf(k).size}") }) }
                val soon = store.expiring.size
                RowItem(Icons.Rounded.EventBusy, "Expiring / expired cards", trailing = {
                    Text("$soon", color = if (soon > 0) LocalPalette.current.warning else White)
                    if (soon > 0) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Dim)
                }, onClick = if (soon > 0) onExpiring else null)
                if (LocalPlatform.current.canRemind) {
                    var refused by remember { mutableStateOf(false) }
                    val ask = LocalPlatform.current.reminderPermission { allowed -> refused = !allowed; if (allowed) store.reminders.turn(true) }
                    RowItem(Icons.Rounded.Notifications, "Remind me before a card expires", trailing = {
                        NamedSwitch("Remind me before a card expires", store.reminders.on) { on -> if (on) ask() else store.reminders.turn(false) } })
                    if (refused) Text("Notifications are off for this app. Turn them on in your phone's settings, then try again.", fontSize = 13.sp, color = LocalPalette.current.warning, modifier = Modifier.padding(bottom = 10.dp))
                }
            }
            SharingSettings(shares, account, store, row = { i, l, t, tr, c -> RowItem(i, l, t, tr, c) }, section = { t, c -> Section(t, c) })
            SyncSettings(sync, store, account, row = { i, l, t, tr, c -> RowItem(i, l, t, tr, c) }, section = { t, c -> Section(t, c) })
            SignInMethods(account, google, row = { i, l, t, tr, c -> RowItem(i, l, t, tr, c) }, section = { t, c -> Section(t, c) })
            val platform = LocalPlatform.current
            if (platform.canReportCrashes) Section("Privacy") {
                var crashReports by remember { mutableStateOf(platform.crashReportsOn()) }
                RowItem(Icons.Rounded.BugReport, "Send crash reports", trailing = { NamedSwitch("Send crash reports", crashReports) { on -> crashReports = on; platform.setCrashReports(on) } })
                Text("Only the crash type, where in the code it happened, the app version and the device model. Never your cards, passwords, notes, email or screen.",
                    fontSize = 13.sp, color = Dim, modifier = Modifier.padding(bottom = 10.dp))
            }
            Section("About security") {
                Text("Everything is encrypted on this device with AES-256-GCM using a key ${LocalPlatform.current.keyStorage}. Backups are encrypted on your device with a key derived from your recovery code before they reach Google Drive, so nobody else — including us — can read them. Your PIN is salted and hashed, screenshots are blocked, and copied secrets clear from the clipboard after 60 seconds.",
                    fontSize = 13.sp, color = Dim, modifier = Modifier.padding(vertical = 10.dp))
            }
            Section("Danger zone") { RowItem(Icons.Rounded.DeleteForever, "Erase all data", LocalPalette.current.danger) { confirmErase = true } }
            AccountSettings(account, backup, store, google, lock, sync, shares, row = { i, l, t, tr, c -> RowItem(i, l, t, tr, c) }, section = { t, c -> Section(t, c) })
            Text("Version ${LocalPlatform.current.appVersion}", fontSize = 12.sp, color = Dim, modifier = Modifier.padding(8.dp))
        }
    }
    if (confirmErase) AlertDialog(onDismissRequest = { confirmErase = false }, title = { Text("Erase every card, password and note?") },
        text = { DialogText("They're also removed from your other devices and your encrypted backup. This can't be undone.") },
        confirmButton = { TextButton(onClick = { store.deleteAll(); confirmErase = false }) { Text("Erase everything", color = LocalPalette.current.danger) } },
        dismissButton = { TextButton(onClick = { confirmErase = false }) { Text("Cancel") } })
}
