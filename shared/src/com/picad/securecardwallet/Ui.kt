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
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalDensity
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

val Accent: Color @Composable @ReadOnlyComposable get() = LocalPalette.current.accent
private val White: Color @Composable @ReadOnlyComposable get() = LocalContentColor.current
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
    MaterialTheme(colorScheme = palette.scheme) {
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
                Box(Modifier.size(96.dp).glass(CircleShape), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Shield, null, Modifier.size(44.dp)) }
                Spacer(Modifier.height(24.dp))
            }
            Text(title, fontSize = 24.sp, lineHeight = 1.2.em, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Spacer(Modifier.height(8.dp))
            Text(msg.ifEmpty { hint }, if (msg.isEmpty() && hint.isBlank()) Modifier.clearAndSetSemantics { } else Modifier, color = White.copy(alpha = 0.7f), fontSize = 13.sp, lineHeight = 1.4.em, textAlign = TextAlign.Center)
            Spacer(Modifier.height(20.dp))
            Row(Modifier.semantics { contentDescription = "${entry.length} of $length digits entered" }, horizontalArrangement = Arrangement.spacedBy(18.dp)) {
                repeat(length) { i -> Box(Modifier.size(14.dp).clip(CircleShape).background(if (i < entry.length) White else White.copy(alpha = 0.2f))) }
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
    Box(Modifier.size(LocalPlatform.current.pinKeySize).glass(CircleShape).clickable(onClick = onClick).testTag("key.$label"), contentAlignment = Alignment.Center) {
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
    val note = sync.pausedNote(account)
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
                        Box(Modifier.padding(pad).fillMaxSize()) { kept.SaveableStateProvider(tab) {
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
            navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") } },
            colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent, titleContentColor = White, navigationIconContentColor = White))
    } }) { pad -> Box(Modifier.padding(pad)) {
        CardGrid(cards, wide, onOpen, rememberLazyGridState(), hasTop = cards.isEmpty()) { Empty("Nothing expires soon", "Cards show up here two months before they expire.") }
    } }
}

private val Tabs = listOf("Cards" to Icons.Rounded.CreditCard, "Passwords" to Icons.Rounded.Key, "Notes" to Icons.AutoMirrored.Rounded.Notes, "Settings" to Icons.Rounded.Settings)

@Composable
private fun BottomBar(tab: Int, onSelect: (Int) -> Unit) {
    val ink = LocalPalette.current.ink   // the bar has no text colour of its own
    NavigationBar(containerColor = LocalPalette.current.bar, contentColor = ink) {
        Tabs.forEachIndexed { i, (label, icon) ->
            NavigationBarItem(selected = tab == i, onClick = { onSelect(i) }, icon = { Icon(icon, null) }, label = { TextThatFits(1.15f) { Text(label, maxLines = 1, softWrap = false) } },
                colors = NavigationBarItemDefaults.colors(selectedIconColor = Accent, selectedTextColor = Accent, indicatorColor = ink.copy(alpha = 0.1f),
                    unselectedIconColor = ink.copy(alpha = 0.6f), unselectedTextColor = ink.copy(alpha = 0.6f)))
        }
    }
}

/** The tabs of a wide window. */
@Composable
private fun SideMenu(tab: Int, onSelect: (Int) -> Unit, onLock: () -> Unit) {
    val p = LocalPalette.current
    @Composable fun Entry(label: String, icon: ImageVector, on: Boolean, role: Role, onClick: () -> Unit) {
        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(if (on) p.accent.copy(alpha = 0.18f) else Color.Transparent)
            .clickable(role = role, onClick = onClick).semantics { if (role == Role.Tab) selected = on }.padding(horizontal = 14.dp, vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, tint = if (on) p.accent else p.ink.copy(alpha = 0.7f)); Spacer(Modifier.width(14.dp)); Text(label, color = if (on) p.accent else p.ink)
        }
    }
    Column(Modifier.width(210.dp).fillMaxHeight().background(p.base.first()).background(p.bar).padding(14.dp)) {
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
        Button(onAdd, Modifier.height(48.dp).testTag("addButton"), colors = ButtonDefaults.buttonColors(containerColor = Accent, contentColor = Color.White)) {
            Icon(Icons.Rounded.Add, null); Spacer(Modifier.width(6.dp)); Text(add, fontWeight = FontWeight.SemiBold)
        }
    } else {
        Header(title) { Box(Modifier.size(44.dp).glass(CircleShape).clickable(role = Role.Button, onClick = onAdd).testTag("addButton"), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Add, add) } }
        SearchField(search, "Search everything", Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp))
    }
}

@Composable
private fun SearchField(search: Search, hint: String, modifier: Modifier) {
    OutlinedTextField(search.query, search.onChange, modifier.testTag("searchField"), placeholder = { TextThatFits(1.3f) { Text(hint, maxLines = 1, overflow = TextOverflow.Ellipsis) } },
        leadingIcon = { Icon(Icons.Rounded.Search, null) }, singleLine = true, shape = RoundedCornerShape(16.dp),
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
            item(kind.name) { Text(kind.title + "s", Modifier.padding(start = 4.dp, top = 6.dp).semantics { heading() }, White.copy(alpha = 0.6f), fontSize = 13.sp, fontWeight = FontWeight.SemiBold) }
            items(list, key = { it.id }) { ItemRow(it) { onOpen(it) } }
        }
    }
}

@Composable
private fun ItemRow(item: VaultItem, onClick: () -> Unit) {
    Row(Modifier.fillMaxWidth().glass(RoundedCornerShape(18.dp)).clickable(onClick = onClick).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(42.dp).clip(RoundedCornerShape(12.dp)).background(cardBrush(item.colorIndex)), contentAlignment = Alignment.Center) {
            TextThatFits(1.3f) { Text(item.title.take(1).uppercase(), color = Color.White, fontWeight = FontWeight.Bold) }
        }
        Spacer(Modifier.width(14.dp))
        Column {
            Text(item.title, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(when (item.kind) {
                ItemKind.BANK_CARD -> CardLogic.ending(item.number)
                ItemKind.DISCOUNT_CARD -> item.number
                ItemKind.PASSWORD -> item.login.ifEmpty { item.website }
                ItemKind.NOTE -> item.notes.lineSequence().firstOrNull().orEmpty()
            }, color = White.copy(alpha = 0.6f), maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
    }
}

/** Explains why a wallet that was just joined is still missing its items. */
@Composable
private fun SyncNote(text: String) {
    Row(Modifier.fillMaxWidth().glass(RoundedCornerShape(18.dp)).padding(14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.CloudOff, null, tint = Color(0xFFFF9500)); Spacer(Modifier.width(12.dp))
        Text(text, modifier = Modifier.testTag("syncNote"))
    }
}

@Composable
private fun Empty(title: String, sub: String, add: String? = null, onAdd: () -> Unit = {}) {
    Column(Modifier.fillMaxWidth().padding(top = 60.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(title, fontSize = 20.sp, lineHeight = 1.2.em, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center); Text(sub, color = White.copy(alpha = 0.6f), textAlign = TextAlign.Center)
        if (add != null) PrimaryButton(add, Modifier.padding(top = 24.dp).widthIn(max = 360.dp).testTag("addFirst"), light = true, icon = Icons.Rounded.Add, onClick = onAdd)
    }
}

@OptIn(ExperimentalLayoutApi::class)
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
        FlowRow(Modifier.padding(horizontal = edge), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf(ItemKind.BANK_CARD to "Bank cards", ItemKind.DISCOUNT_CARD to "Discount cards").forEach { (k, l) ->
                FilterChip(selected = kind == k, onClick = { kind = k }, label = { Text(l) })
            }
        }
        CardGrid(list, search.wide, onOpen, place, hasTop = note != null || list.isEmpty() || due != null) {
            if (note != null) SyncNote(note) else if (due != null) ExpiryNote(due, onExpiring) { store.reminders.close(dueKey) }
            else Empty("No cards yet", "Everything you add is encrypted on this device.", "Add your first card") { onAdd(kind) }
        }
    }
}

@Composable
private fun ExpiryNote(count: Int, onOpen: () -> Unit, onClose: () -> Unit) {
    Row(Modifier.fillMaxWidth().glass(RoundedCornerShape(18.dp)).clickable(onClick = onOpen).padding(start = 14.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Rounded.EventBusy, null, tint = Color(0xFFFF9500)); Spacer(Modifier.width(12.dp))
        Text(if (count == 1) "A card expires at the end of this month" else "$count cards expire at the end of this month", Modifier.weight(1f).padding(vertical = 14.dp))
        IconButton(onClick = onClose) { Icon(Icons.Rounded.Close, "Close") }
    }
}

/** One card below the other, or in rows in a wide window. [top] goes above them. */
@Composable
private fun CardGrid(cards: List<VaultItem>, wide: Boolean, onOpen: (VaultItem) -> Unit, place: LazyGridState, hasTop: Boolean, top: @Composable () -> Unit) {
    LazyVerticalGrid(if (wide) GridCells.Adaptive(300.dp) else GridCells.Fixed(1), Modifier.fillMaxSize(), state = place, contentPadding = PaddingValues(if (wide) 24.dp else 16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
        if (hasTop) item(span = { GridItemSpan(maxLineSpan) }) { top() }
        items(cards, key = { it.id }) { CardFace(it, Modifier.clickable { onOpen(it) }) }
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

/** Two or three choices in one row, or as chips when large text doesn't fit in a row. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun Choice(options: List<String>, selected: Int, onSelect: (Int) -> Unit) {
    if (LocalDensity.current.fontScale > 1.1f) FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        options.forEachIndexed { i, o -> FilterChip(i == selected, { onSelect(i) }, { Text(o) }) }
    } else SingleChoiceSegmentedButtonRow(Modifier.fillMaxWidth()) {
        options.forEachIndexed { i, o -> SegmentedButton(i == selected, { onSelect(i) }, SegmentedButtonDefaults.itemShape(i, options.size), icon = {}) { Text(o, fontSize = 12.sp, maxLines = 1) } }
    }
}

/** For places with a fixed size, such as the picture of a card and the tabs: text grows with the phone's setting, but only as far as it fits. */
@Composable
fun TextThatFits(most: Float, content: @Composable () -> Unit) {
    val d = LocalDensity.current
    CompositionLocalProvider(LocalDensity provides Density(d.density, minOf(d.fontScale, most)), content = content)
}

@Composable
fun CardFace(item: VaultItem, modifier: Modifier = Modifier, reveal: Boolean = false, flipped: Boolean = false) {
    val rotation by animateFloatAsState(if (flipped) 180f else 0f, tween(500), label = "flip")
    val shape = RoundedCornerShape(22.dp)
    val bank = item.kind == ItemKind.BANK_CARD
    val status = if (bank) CardLogic.expiryStatus(item.expiry) else ExpiryStatus.UNKNOWN
    Box(
        modifier.fillMaxWidth().aspectRatio(1.586f)
            .graphicsLayer { rotationY = rotation; cameraDistance = 12 * density }
            .shadow(LocalPlatform.current.cardShadow, shape).clip(shape).background(cardBrush(item.colorIndex))
            .background(Brush.linearGradient(listOf(Color.White.copy(alpha = 0.28f), Color.Transparent, Color.White.copy(alpha = 0.06f))))
            .border(1.dp, Brush.linearGradient(listOf(Color.White.copy(alpha = 0.7f), Color.White.copy(alpha = 0.05f), Color.White.copy(alpha = 0.35f))), shape)
    ) { TextThatFits(1.15f) { CompositionLocalProvider(LocalContentColor provides Color.White) {
        if (rotation <= 90f) {
            Column(Modifier.fillMaxSize().padding(20.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(item.title.ifEmpty { "New card" }, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f).padding(end = 8.dp))
                    Text(if (bank) CardLogic.brand(item.number) else "MEMBER", fontWeight = FontWeight.ExtraBold, fontStyle = FontStyle.Italic)
                }
                Spacer(Modifier.weight(1f))
                if (bank) Row(Modifier.fillMaxWidth(), Arrangement.SpaceBetween, Alignment.CenterVertically) {
                    Box(Modifier.size(44.dp, 32.dp).clip(RoundedCornerShape(6.dp)).background(Brush.linearGradient(listOf(Color(0xFFF5D37A), Color(0xFFBF9532)))))
                    if (status == ExpiryStatus.SOON || status == ExpiryStatus.EXPIRED)   // not beside the name, which needs the room
                        Text(if (status == ExpiryStatus.EXPIRED) "EXPIRED" else "EXPIRES SOON", fontSize = 10.sp, lineHeight = 1.4.em, fontWeight = FontWeight.Bold,
                            modifier = Modifier.clip(CircleShape).background(Color(0xE6FF9500)).padding(horizontal = 8.dp, vertical = 3.dp))
                }
                else Icon(Icons.Rounded.QrCode2, null, Modifier.size(34.dp))
                Spacer(Modifier.weight(1f))
                BasicText(if (bank && !reveal) CardLogic.masked(item.number) else if (bank) CardLogic.formatted(item.number) else item.number, maxLines = 1, softWrap = false,
                    style = TextStyle(Color.White, fontFamily = FontFamily.Monospace, fontWeight = FontWeight.SemiBold), autoSize = TextAutoSize.StepBased(minFontSize = 9.sp, maxFontSize = 19.sp))   // the last digits matter most
                Row(Modifier.padding(top = 10.dp)) {
                    Column(Modifier.weight(1f)) {
                        Text(if (bank) "CARDHOLDER" else "MEMBER", fontSize = 10.sp, lineHeight = 1.4.em, color = Color.White.copy(alpha = 0.7f))
                        Text(item.holder.ifEmpty { "—" }.uppercase(), fontSize = 13.sp, lineHeight = 1.3.em, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    if (bank) Column(horizontalAlignment = Alignment.End) {
                        Text("EXPIRES", fontSize = 10.sp, lineHeight = 1.4.em, color = Color.White.copy(alpha = 0.7f))
                        Text(item.expiry.ifEmpty { "—" }, fontSize = 13.sp, lineHeight = 1.3.em, fontWeight = FontWeight.SemiBold)
                    }
                }
            }
        } else {
            Column(Modifier.fillMaxSize().graphicsLayer { rotationY = 180f }.padding(top = 24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                Box(Modifier.fillMaxWidth().height(44.dp).background(Color.Black.copy(alpha = 0.75f)))
                Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp), horizontalArrangement = Arrangement.End) {
                    Text("CVV  " + (if (reveal) item.cvv.ifEmpty { "—" } else "•••"), color = Color.Black, fontFamily = FontFamily.Monospace,
                        fontWeight = FontWeight.SemiBold, modifier = Modifier.clip(RoundedCornerShape(6.dp)).background(Color.White.copy(alpha = 0.9f)).padding(horizontal = 12.dp, vertical = 6.dp))
                }
                if (item.pin.isNotEmpty()) Text("PIN  " + (if (reveal) item.pin else "••••"), fontFamily = FontFamily.Monospace, modifier = Modifier.padding(horizontal = 20.dp))
            }
        }
    } }
}}

@Composable
private fun GlassButton(text: String, icon: ImageVector, tint: Color = White, onClick: () -> Unit) {
    Row(Modifier.glass(CircleShape).clickable(role = Role.Button, onClick = onClick).padding(horizontal = 18.dp, vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Icon(icon, null, tint = tint, modifier = Modifier.size(18.dp)); Spacer(Modifier.width(8.dp)); Text(text, color = tint, fontWeight = FontWeight.Medium)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun DetailScreen(item: VaultItem, onShare: () -> Unit = {}, onBack: () -> Unit, onEdit: () -> Unit, onDelete: () -> Unit) {
    var reveal by remember(LocalTimesLeft.current) { mutableStateOf(false) }
    var flipped by remember { mutableStateOf(false) }
    var confirm by remember { mutableStateOf(false) }
    val platform = LocalPlatform.current
    val snack = remember { SnackbarHostState() }
    val scope = rememberCoroutineScope()
    val fields = fieldsOf(item)
    val isCard = item.kind == ItemKind.BANK_CARD || item.kind == ItemKind.DISCOUNT_CARD
    AppBackground {
        Scaffold(containerColor = Color.Transparent, snackbarHost = { SnackbarHost(snack) }, topBar = { TextThatFits(1.3f) {
            TopAppBar(title = { Text(item.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = { IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Rounded.ArrowBack, "Back") } },
                actions = { IconButton(onClick = onShare, modifier = Modifier.testTag("shareButton")) { Icon(Icons.Rounded.IosShare, "Share") }; TextButton(onClick = onEdit) { Text("Edit") } },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent, titleContentColor = White, navigationIconContentColor = White))
        } }) { pad ->
            Column(Modifier.padding(pad).verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                if (isCard) {
                    CardFace(item, if (item.kind == ItemKind.BANK_CARD) Modifier.clickable { flipped = !flipped } else Modifier, reveal, flipped)   // only bank cards have a CVV on the back
                    if (item.kind == ItemKind.BANK_CARD) Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {   // a discount card hides nothing
                        GlassButton("Flip", Icons.Rounded.SwapHoriz) { flipped = !flipped }
                        GlassButton(if (reveal) "Hide" else "Reveal", if (reveal) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility) { reveal = !reveal }
                    }
                    if (item.kind == ItemKind.DISCOUNT_CARD && item.number.isNotBlank()) BarcodePanel(item.number)
                } else {
                    val page = if (item.kind == ItemKind.PASSWORD) webAddress(item.website) else null; val browser = LocalUriHandler.current
                    FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        GlassButton(if (reveal) "Hide" else "Reveal", if (reveal) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility) { reveal = !reveal }
                        if (page != null) GlassButton("Open website", Icons.Rounded.OpenInBrowser) {
                            runCatching { browser.openUri(page) }.onFailure { scope.launch { snack.showSnackbar("No browser could open this website") } }
                        }
                    }
                }
                val st = CardLogic.expiryStatus(item.expiry)
                if (item.kind == ItemKind.BANK_CARD && (st == ExpiryStatus.SOON || st == ExpiryStatus.EXPIRED)) {
                    Row(Modifier.fillMaxWidth().glass().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Warning, null, tint = Color(0xFFFF9500)); Spacer(Modifier.width(10.dp))
                        Text(if (st == ExpiryStatus.EXPIRED) "This card has expired" else "This card expires soon", color = Color(0xFFFF9500))
                    }
                }
                Column(Modifier.fillMaxWidth().glass().padding(horizontal = 18.dp)) {
                    fields.forEachIndexed { i, f ->
                        Row(Modifier.fillMaxWidth().padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text(f.label, fontSize = 12.sp, color = White.copy(alpha = 0.6f))
                                Text(if (f.secret && !reveal) "•".repeat(f.value.length.coerceIn(4, 16)) else f.value, fontFamily = FontFamily.Monospace)
                            }
                            IconButton(onClick = { platform.copySecret(f.label, f.value, 60_000); scope.launch { snack.currentSnackbarData?.dismiss(); snack.showSnackbar("${f.label} copied · clears in 60s") } }) {
                                Icon(Icons.Rounded.ContentCopy, "Copy ${f.label}", tint = Accent)
                            }
                        }
                        if (i < fields.lastIndex) HorizontalDivider(color = White.copy(alpha = 0.15f))
                    }
                }
                GlassButton("Delete", Icons.Rounded.Delete, Color(0xFFFF6B6B)) { confirm = true }
            }
        }
    }
    if (confirm) AlertDialog(onDismissRequest = { confirm = false }, title = { Text("Delete \"${item.title}\"?") },
        confirmButton = { TextButton(onClick = { confirm = false; onDelete() }) { Text("Delete", color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton(onClick = { confirm = false }) { Text("Cancel") } })
}

@Composable
private fun F(label: String, value: String, keyboard: KeyboardType = KeyboardType.Text, singleLine: Boolean = true,
              modifier: Modifier = Modifier.fillMaxWidth(), help: String? = null, wrong: Boolean = false, onChange: (String) -> Unit) {
    OutlinedTextField(value, onChange, modifier, label = { Text(label) }, singleLine = singleLine, minLines = if (singleLine) 1 else 3, isError = wrong, supportingText = help?.let { { Text(it) } },
        keyboardOptions = KeyboardOptions(keyboardType = keyboard), shape = RoundedCornerShape(14.dp))
}

/** Hidden until the eye is tapped. */
@Composable
private fun SecretField(label: String, value: String, modifier: Modifier, onChange: (String) -> Unit) {
    var shown by remember { mutableStateOf(false) }
    OutlinedTextField(value, onChange, modifier, label = { Text(label) }, singleLine = true, shape = RoundedCornerShape(14.dp),
        visualTransformation = if (shown) VisualTransformation.None else PasswordVisualTransformation(), keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password),
        trailingIcon = { IconButton(onClick = { shown = !shown }) { Icon(if (shown) Icons.Rounded.VisibilityOff else Icons.Rounded.Visibility, if (shown) "Hide password" else "Show password") } })
}

/** Digits that get spaces or a slash while they are typed. The cursor stays behind the digit it was behind, so the next one lands in the right place. */
@Composable
private fun DigitsField(label: String, value: String, format: (String) -> String, onChange: (String) -> Unit) {
    var field by remember { mutableStateOf(TextFieldValue(value, TextRange(value.length))) }
    if (field.text != value) field = TextFieldValue(value, TextRange(value.length))   // a scan filled it in
    OutlinedTextField(field, { typed ->
        val text = format(typed.text); val before = CardLogic.digits(typed.text.take(typed.selection.start)).length
        var at = 0; var passed = 0
        while (at < text.length && passed < before) { if (text[at].isDigit()) passed++; at++ }
        field = TextFieldValue(text, TextRange(at)); onChange(text)
    }, Modifier.fillMaxWidth(), label = { Text(label) }, singleLine = true, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), shape = RoundedCornerShape(14.dp))
}

/** A switch that a screen reader can name. */
@Composable
fun NamedSwitch(name: String, on: Boolean, modifier: Modifier = Modifier, onChange: (Boolean) -> Unit) =
    Switch(on, onChange, modifier.semantics { contentDescription = name })

@Composable
fun StrengthBar(password: String) {
    val s = PasswordGenerator.strength(password)
    val color = listOf(Color.Red, Color.Red, Color(0xFFFF9500), Color(0xFFFFD60A), Color(0xFF30D158))[s]
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        repeat(4) { i -> Box(Modifier.weight(1f).height(6.dp).clip(CircleShape).background(if (i < s) color else White.copy(alpha = 0.15f))) }
        Text(listOf("Very weak", "Weak", "Fair", "Strong", "Very strong")[s], fontSize = 12.sp, color = White.copy(alpha = 0.6f), modifier = Modifier.widthIn(min = 80.dp), softWrap = false)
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
    AppBackground {
        Scaffold(containerColor = Color.Transparent, topBar = { TextThatFits(1.3f) {
            TopAppBar(title = { Text(if (isNew) "New ${item.kind.title}" else "Edit ${item.kind.title}", maxLines = 1, overflow = TextOverflow.Ellipsis) },
                navigationIcon = { TextButton(onClick = onCancel) { Text("Cancel") } },
                actions = { TextButton(onClick = { if (item.title.isBlank()) { nameless = true; nameField.requestFocus() } else onSave(item) }, modifier = Modifier.testTag("saveButton")) { Text("Save") } },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent, titleContentColor = White))
        } }) { pad ->
            Column(Modifier.padding(pad).imePadding().verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (item.kind == ItemKind.BANK_CARD || item.kind == ItemKind.DISCOUNT_CARD) {
                    CardFace(item, reveal = true)
                    Row(Modifier.horizontalScroll(rememberScrollState()).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                        CardGradients.indices.forEach { i ->
                            Box(Modifier.size(34.dp).clip(CircleShape).background(cardBrush(i))
                                .border(if (item.colorIndex == i) 3.dp else 0.dp, White, CircleShape).clickable { item = item.copy(colorIndex = i) }
                                .semantics { contentDescription = CardColorNames[i] + " card"; selected = item.colorIndex == i; role = Role.RadioButton })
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
                val missing = nameless && item.title.isBlank()
                F(label, item.title, modifier = Modifier.fillMaxWidth().focusRequester(nameField).testTag("field.title"), wrong = missing,
                    help = if (missing) "Fill this in to save, for example \"$example\"" else if (item.title.isBlank()) "For example \"$example\"" else null) { item = item.copy(title = it) }
                when (item.kind) {
                    ItemKind.BANK_CARD -> {
                        DigitsField("Card number", item.number, { CardLogic.formatted(CardLogic.digits(it).take(19)) }) { item = item.copy(number = it) }
                        F("Cardholder", item.holder) { item = item.copy(holder = it) }
                        DigitsField("Expiry (MM/YY)", item.expiry, CardLogic::formatExpiry) { item = item.copy(expiry = it) }
                        F("CVV/CVC", item.cvv, KeyboardType.NumberPassword) { item = item.copy(cvv = CardLogic.digits(it).take(4)) }
                        F("PIN", item.pin, KeyboardType.NumberPassword) { item = item.copy(pin = CardLogic.digits(it).take(8)) }
                    }
                    ItemKind.DISCOUNT_CARD -> {
                        F("Card / barcode number", item.number) { item = item.copy(number = it) }
                        F("Member name", item.holder) { item = item.copy(holder = it) }
                    }
                    ItemKind.PASSWORD -> {
                        F("Login / email", item.login, KeyboardType.Email) { item = item.copy(login = it) }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            SecretField("Password", item.secret, Modifier.weight(1f)) { item = item.copy(secret = it) }
                            IconButton(onClick = { gen = true }) { Icon(Icons.Rounded.AutoAwesome, "Generate password", tint = Accent) }
                        }
                        if (item.secret.isNotEmpty()) StrengthBar(item.secret)
                        F("Website", item.website, KeyboardType.Uri) { item = item.copy(website = it) }
                    }
                    ItemKind.NOTE -> {}
                }
                F(if (item.kind == ItemKind.NOTE) "Note" else "Notes", item.notes, singleLine = false) { item = item.copy(notes = it) }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Favorite", modifier = Modifier.weight(1f)); NamedSwitch("Favorite", item.favorite) { item = item.copy(favorite = it) }
                }
                validation?.let { Text("⚠ $it", color = Color(0xFFFF9500)) }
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
        Text(title.uppercase(), fontSize = 12.sp, color = White.copy(alpha = 0.6f), modifier = Modifier.padding(start = 8.dp, top = 8.dp))
        Column(Modifier.fillMaxWidth().glass().padding(horizontal = 16.dp, vertical = 6.dp), content = content)
    }
    @Composable fun RowItem(icon: ImageVector, label: String, tint: Color = White, trailing: @Composable () -> Unit = {}, onClick: (() -> Unit)? = null) {
        Row(Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(vertical = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            IconTile(icon); Spacer(Modifier.width(14.dp))
            if (largeText) FlowRow(Modifier.weight(1f), Arrangement.SpaceBetween) { Text(label, Modifier.padding(end = 8.dp), tint); trailing() }   // what doesn't fit beside the label goes below it
            else { Text(label, color = tint, modifier = Modifier.weight(1f)); trailing() }
        }
    }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Header("Settings")
        Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(Modifier.fillMaxWidth().glass().padding(16.dp), verticalAlignment = Alignment.CenterVertically) {
                IconTile(Icons.Rounded.Shield, Accent, 58)
                Spacer(Modifier.width(14.dp))
                Column { Text("Secure Card Wallet", fontWeight = FontWeight.SemiBold); Text("${store.items.size} items · encrypted on this device", color = White.copy(alpha = 0.6f), fontSize = 13.sp) }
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
                    Text("$soon", color = if (soon > 0) Color(0xFFFF9500) else White)
                    if (soon > 0) Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = White.copy(alpha = 0.6f))
                }, onClick = if (soon > 0) onExpiring else null)
                if (LocalPlatform.current.canRemind) {
                    var refused by remember { mutableStateOf(false) }
                    val ask = LocalPlatform.current.reminderPermission { allowed -> refused = !allowed; if (allowed) store.reminders.turn(true) }
                    RowItem(Icons.Rounded.Notifications, "Remind me before a card expires", trailing = {
                        NamedSwitch("Remind me before a card expires", store.reminders.on) { on -> if (on) ask() else store.reminders.turn(false) } })
                    if (refused) Text("Notifications are off for this app. Turn them on in your phone's settings, then try again.", fontSize = 13.sp, color = Color(0xFFFF9500), modifier = Modifier.padding(bottom = 10.dp))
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
                    fontSize = 13.sp, color = White.copy(alpha = 0.7f), modifier = Modifier.padding(bottom = 10.dp))
            }
            Section("About security") {
                Text("Everything is encrypted on this device with AES-256-GCM using a key ${LocalPlatform.current.keyStorage}. Backups are encrypted on your device with a key derived from your recovery code before they reach Google Drive, so nobody else — including us — can read them. Your PIN is salted and hashed, screenshots are blocked, and copied secrets clear from the clipboard after 60 seconds.",
                    fontSize = 13.sp, color = White.copy(alpha = 0.7f), modifier = Modifier.padding(vertical = 10.dp))
            }
            Section("Danger zone") { RowItem(Icons.Rounded.DeleteForever, "Erase all data", Color(0xFFFF6B6B)) { confirmErase = true } }
            AccountSettings(account, backup, store, google, lock, sync, shares, row = { i, l, t, tr, c -> RowItem(i, l, t, tr, c) }, section = { t, c -> Section(t, c) })
            Text("Version ${LocalPlatform.current.appVersion}", fontSize = 12.sp, color = White.copy(alpha = 0.5f), modifier = Modifier.padding(8.dp))
        }
    }
    if (confirmErase) AlertDialog(onDismissRequest = { confirmErase = false }, title = { Text("Erase every card, password and note?") },
        text = { DialogText("They're also removed from your other devices and your encrypted backup. This can't be undone.") },
        confirmButton = { TextButton(onClick = { store.deleteAll(); confirmErase = false }) { Text("Erase everything", color = Color(0xFFFF6B6B)) } },
        dismissButton = { TextButton(onClick = { confirmErase = false }) { Text("Cancel") } })
}
