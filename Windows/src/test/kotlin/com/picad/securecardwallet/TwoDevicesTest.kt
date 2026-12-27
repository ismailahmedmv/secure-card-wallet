package com.picad.securecardwallet

import kotlinx.coroutines.runBlocking
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Assume.assumeNotNull
import org.junit.Before
import org.junit.Test
import java.net.URI
import java.net.http.HttpClient
import java.net.http.HttpRequest
import java.net.http.HttpResponse
import java.util.UUID

/**
 * Two devices of one person, and two people, with the server's real rules (firebase/firestore.rules) on Google's
 * emulator on this computer. The app's own code runs unchanged; only the addresses are swapped. It never reaches the
 * live project. Run: scripts/full-test.sh server
 */
class TwoDevicesTest {
    private val firestore: String? = System.getenv("FIRESTORE_EMULATOR_HOST"); private val auth: String? = System.getenv("FIREBASE_AUTH_EMULATOR_HOST")
    private val project = "demo-scw"; private val http = HttpClient.newHttpClient()
    private var offline = false

    @Before fun swapTheServer() {
        assumeNotNull(firestore, auth); TestCloud.install(); RemoteSwitches.init(MemoryPrefs())
        TestCloud.answer = { r ->
            if (offline) throw java.io.IOException("offline")
            val u = URI(r.url).toURL(); val rest = u.file
            when (u.host) {
                "firestore.googleapis.com" -> send(r, "http://$firestore" + rest.replace("projects/card-wallet-c992e/", "projects/$project/"))
                "identitytoolkit.googleapis.com", "securetoken.googleapis.com" -> send(r, "http://$auth/${u.host}$rest")
                else -> Http.Resp(404, "{}")
            }
        }
    }
    private fun send(r: CloudRequest, to: String): Http.Resp {
        val b = HttpRequest.newBuilder(URI(to.replace("(default)", "%28default%29"))).method(r.method, if (r.body.isEmpty()) HttpRequest.BodyPublishers.noBody() else HttpRequest.BodyPublishers.ofString(r.body))
        r.headers.filterKeys { it != "X-HTTP-Method-Override" }.forEach { (k, v) -> b.header(k, v) }
        return http.send(b.build(), HttpResponse.BodyHandlers.ofString()).let { Http.Resp(it.statusCode(), it.body()) }
    }
    private fun email(name: String) = "$name-${UUID.randomUUID().toString().take(8)}@example.com"
    /** Opens the link in the confirmation email. */
    private fun confirm(d: OtherDevice) = runBlocking {
        d.account.sendConfirmation()
        val codes = JSONObject(send(CloudRequest("GET", "", emptyMap(), ""), "http://$auth/emulator/v1/projects/$project/oobCodes").body).getJSONArray("oobCodes")
        val link = (0 until codes.length()).map { codes.getJSONObject(it) }.last { it.getString("email") == d.account.session!!.email }.getString("oobLink")
        send(CloudRequest("GET", "", emptyMap(), ""), link); d.account.freshToken(renew = true); d.shares.refresh(d.account)
    }
    private fun person(name: String): Pair<OtherDevice, String> { val d = OtherDevice(); d.signUp(email(name)); return d to d.newWallet() }
    private fun second(first: OtherDevice, code: String) = OtherDevice().apply { signIn(first.account.session!!.email); assertNull(join(code)) }
    private fun titles(d: OtherDevice) = d.store.items.map { it.title }.sorted()

    @Test fun changesGoBothWays() {
        val (phone, code) = person("anna")
        phone.add(ItemKind.BANK_CARD, "Visa", "4111 1111 1111 1111"); phone.add(ItemKind.NOTE, "Wi-Fi"); assertTrue(phone.sync())
        val tablet = second(phone, code); assertEquals(listOf("Visa", "Wi-Fi"), titles(tablet)); assertEquals(phone.item("Visa"), tablet.item("Visa"))
        tablet.store.upsert(tablet.item("Visa")!!.copy(title = "Main card")); tablet.store.delete(tablet.item("Wi-Fi")!!); tablet.add(ItemKind.PASSWORD, "Shop"); assertTrue(tablet.sync())
        assertTrue(phone.sync()); assertEquals(listOf("Main card", "Shop"), titles(phone))
    }
    @Test fun theNewestChangeWinsAfterWorkingOffline() {
        val (phone, code) = person("ben"); phone.add(ItemKind.NOTE, "First"); phone.sync(); val tablet = second(phone, code)
        offline = true
        phone.store.upsert(phone.item("First")!!.copy(title = "From the phone")); assertFalse(phone.sync()); Thread.sleep(5)
        tablet.store.upsert(tablet.item("First")!!.copy(title = "From the tablet")); tablet.add(ItemKind.NOTE, "Written offline"); assertFalse(tablet.sync())
        assertEquals(listOf("From the tablet", "Written offline"), titles(tablet))
        offline = false
        assertTrue(tablet.sync()); assertTrue(phone.sync()); assertTrue(tablet.sync())
        assertEquals(listOf("From the tablet", "Written offline"), titles(phone)); assertEquals(titles(phone), titles(tablet))
    }
    @Test fun eraseReachesTheOtherDevice() {
        val (phone, code) = person("cleo"); repeat(5) { phone.add(ItemKind.NOTE, "Note $it") }; phone.sync(); val tablet = second(phone, code)
        phone.store.deleteAll(); assertTrue(phone.sync()); assertTrue(tablet.sync()); assertTrue(tablet.store.items.isEmpty())
    }
    @Test fun manyItemsSync() {
        val (phone, code) = person("dora"); repeat(320) { phone.add(ItemKind.NOTE, "Note $it") }   // more than one page of answers
        assertTrue(phone.sync()); assertEquals(320, second(phone, code).store.items.size)
    }
    @Test fun aWrongCodeOpensNothing() {
        val (phone, _) = person("emil"); phone.add(ItemKind.NOTE, "Private"); phone.sync()
        val thief = OtherDevice(); thief.signIn(phone.account.session!!.email)
        assertEquals("That code doesn't match your account.", thief.join(RecoveryCode.generate())); assertTrue(thief.store.items.isEmpty())
    }
    @Test fun nobodySeesAnotherPersonsWallet() {
        val (anna, code) = person("fay"); val (eve, _) = person("eve"); anna.add(ItemKind.BANK_CARD, "Visa", "4111 1111 1111 1111"); anna.sync(); eve.add(ItemKind.NOTE, "Eve's"); eve.sync()
        val uid = anna.account.session!!.uid; val asEve = Firestore(eve.account.session!!.idToken); val id = anna.item("Visa")!!.id
        fun refused(what: String, work: () -> Unit) = assertTrue(what, runCatching(work).exceptionOrNull() is SyncException)
        refused("read the vault") { asEve.get("vaults/$uid") }; refused("list the items") { asEve.list("vaults/$uid/items") }; refused("read an item") { asEve.get("vaults/$uid/items/$id") }
        refused("change an item") { asEve.set("vaults/$uid/items/$id", JSONObject().put("box", Firestore.str("x"))) }; refused("delete an item") { asEve.delete("vaults/$uid/items/$id") }
        refused("read the keys") { asEve.get("keys/$uid") }; refused("signed out") { Firestore("").list("vaults/$uid/items") }
        assertEquals("even with the right code", "That code doesn't match your account.", eve.join(code)); assertEquals(listOf("Eve's"), titles(eve))
        val stored = Firestore(anna.account.session!!.idToken).list("vaults/$uid/items").toString(); assertFalse("the server can't read it", "4111" in stored || "Visa" in stored)
    }
    @Test fun sharingReachesOnlyTheOtherPerson() = runBlocking {
        val (anna, code) = person("gina"); val (ben, _) = person("hugo"); val (eve, _) = person("ivy")
        val card = anna.add(ItemKind.BANK_CARD, "Visa", "4111 1111 1111 1111"); val to = ben.account.session!!.email
        assertFalse("needs a confirmed email", anna.shares.send(card, to, false, anna.account)); listOf(anna, ben, eve).forEach(::confirm); anna.sync()
        assertTrue(anna.shares.message, anna.shares.send(card, to, false, anna.account)); assertTrue(anna.shares.message, anna.shares.send(card, to, true, anna.account))
        ben.shares.refresh(ben.account); eve.shares.refresh(eve.account); assertEquals(2, ben.shares.inbox.size); assertTrue(eve.shares.inbox.isEmpty())
        val asEve = Firestore(eve.account.session!!.idToken); assertTrue(runCatching { asEve.get("shares/${ben.shares.inbox[0].id}") }.isFailure)
        assertTrue("even with the text of it", runCatching { eve.shares.open(ben.shares.inbox[0], eve.account) }.isFailure)
        val opened = ben.shares.open(ben.shares.inbox[0], ben.account); assertEquals("4111 1111 1111 1111", opened.number); assertNotEquals(card.id, opened.toVaultItem()!!.id)
        ben.shares.remove(ben.shares.inbox.first { it.once }, ben.account); ben.shares.refresh(ben.account); assertEquals(1, ben.shares.inbox.size)
        // her other device can take back the rest
        val tablet = second(anna, code); tablet.shares.refresh(tablet.account); tablet.shares.remove(tablet.shares.sent.single(), tablet.account)
        ben.shares.refresh(ben.account); assertTrue(ben.shares.inbox.isEmpty())
    }
    @Test fun backupComesBackOnANewDevice() = runBlocking {
        val drive = object : BackupProvider { override val name = "Drive"; val files = mutableMapOf<String, ByteArray>()
            override suspend fun upload(uid: String, data: ByteArray) { files[uid] = data }; override suspend fun download(uid: String) = files[uid]; override suspend fun delete(uid: String) { files -= uid } }
        val (phone, code) = person("jon"); DemoData.items.forEach(phone.store::upsert)
        assertTrue(BackupManager(MemoryPrefs(), drive).run { setDrive(true); backupNow(phone.store, phone.account) }); assertFalse("4111" in drive.files.values.single().decodeToString())
        val fresh = OtherDevice(); fresh.signIn(phone.account.session!!.email); val backup = BackupManager(MemoryPrefs(), drive)
        assertTrue(runCatching { backup.restore(fresh.store, fresh.account, RecoveryCode.generate()) }.isFailure); assertTrue(fresh.store.items.isEmpty())
        assertEquals("Restored 10 items (10 new).", backup.restore(fresh.store, fresh.account, code)); assertEquals(phone.store.items.toSet(), fresh.store.items.toSet())
    }
    @Test fun deletingTheAccountLeavesNothing() = runBlocking {
        val (anna, _) = person("kim"); val (ben, _) = person("leo"); listOf(anna, ben).forEach(::confirm)
        val note = anna.add(ItemKind.NOTE, "Gone"); anna.sync(); assertTrue(anna.shares.send(note, ben.account.session!!.email, false, anna.account)); val uid = anna.account.session!!.uid
        val done = AccountDeletion.run({ anna.account.deletionAccess() }, { a -> anna.shares.deleteAll(a.uid, a.email, a.token); anna.sync.deleteRemote(a.uid, a.token) }, { anna.account.deleteAuthAccount(it) }, { anna.store.eraseAll() })
        assertEquals(AccountDeletion.Outcome.Done, done); ben.shares.refresh(ben.account); assertTrue(ben.shares.inbox.isEmpty())
        val all = send(CloudRequest("GET", "", mapOf("Authorization" to "Bearer owner"), ""), "http://$firestore/v1/projects/$project/databases/(default)/documents/vaults/$uid/items").body   // the emulator's own look past the rules
        assertFalse(all, "documents" in JSONObject(all).keySet()); assertTrue(runCatching { OtherDevice().signIn(anna.account.session?.email ?: "gone@example.com") }.isFailure)
    }
}
