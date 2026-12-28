package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Test

class SyncTest {
    private fun p(id: String, t: Long, title: String = id) = PortableItem(id = id, kind = "note", title = title, updated = t)
    private fun rec(item: PortableItem?, t: Long, deleted: Boolean = false) = RemoteRecord(t, deleted, item?.let { PortableItem.encode(it) } ?: "")
    private val dec: (RemoteRecord) -> PortableItem? = { if (it.box.isEmpty()) null else PortableItem.decode(it.box) }

    @Test fun portableRoundTripAndIosJson() {
        val v = VaultItem(kind = ItemKind.BANK_CARD, title = "Visa", number = "4111", updated = 1234)
        val pi = PortableItem.of(v); assertEquals("bankCard", pi.kind)
        assertEquals(v.copy(id = v.id.lowercase()), PortableItem.decode(PortableItem.encode(pi))!!.toVaultItem())
        val ios = """{"id":"a1b2c3d4-0000-0000-0000-000000000000","kind":"discountCard","title":"Club","colorIndex":3,"favorite":true,"updated":99,"extra":1}"""
        val d = PortableItem.decode(ios)!!.toVaultItem()!!
        assertEquals(ItemKind.DISCOUNT_CARD, d.kind); assertEquals(3, d.colorIndex); assertTrue(d.favorite); assertEquals("", d.number)
        assertNull(PortableItem(id = "x", kind = "weird").toVaultItem())
    }
    @Test fun accountNumberSurvivesAnEditInAnOlderVersion() {
        val mine = PortableItem.of(VaultItem(id = "a", kind = ItemKind.BANK_CARD, title = "Visa", account = "7730 0001", updated = 5))
        // What an older version sends: the same JSON without the field.
        val old = """{"id":"a","kind":"bankCard","title":"Renamed","updated":9}"""
        val plan = SyncPlanner.plan(listOf(mine), emptyMap(), mapOf("a" to RemoteRecord(9, false, old)), dec)
        assertEquals("Renamed", plan.applyLocal.single().title); assertEquals("7730 0001", plan.applyLocal.single().account)
        assertEquals(plan.applyLocal, plan.push); assertEquals(10L, plan.push.single().updated)
        // Nothing more to do afterwards.
        val after = SyncPlanner.plan(plan.applyLocal, emptyMap(), mapOf("a" to rec(plan.push.single(), 10)), dec)
        assertTrue(after.applyLocal.isEmpty() && after.push.isEmpty())
        // Emptied on purpose in this version: it stays empty.
        val emptied = SyncPlanner.plan(listOf(mine), emptyMap(), mapOf("a" to rec(mine.copy(account = "", updated = 9), 9)), dec)
        assertEquals("", emptied.applyLocal.single().account); assertTrue(emptied.push.isEmpty())
    }
    @Test fun accountNumberIsSavedSharedAndRestored() {
        val v = VaultItem(kind = ItemKind.BANK_CARD, title = "Visa", account = "7730 0001", updated = 5)
        assertEquals("7730 0001", PortableItem.decode(PortableItem.encode(PortableItem.of(v)))!!.toVaultItem()!!.account)
        assertEquals("7730 0001", SharePayload.decode(SharePayload.encode(SharePayload.of(v)))!!.toVaultItem()!!.account)
        assertEquals("", SharePayload.decode("""{"v":1,"kind":"bankCard","title":"Old"}""")!!.toVaultItem()!!.account)
        val code = RecoveryCode.generate(); assertEquals(listOf(v), BackupCrypto.open(BackupCrypto.seal(listOf(v), code, "u"), code).items)
        val store = VaultStore(null, null); store.applySync(listOf(v), emptySet())
        store.merge(listOf(v.copy(title = "Newer", account = "", updated = 9)))
        assertEquals("Newer" to "7730 0001", store.items.single().let { it.title to it.account })
        assertTrue(v.matches("77300001")); assertTrue(v.matches("7730 0001"))
    }
    @Test fun newestWins() {
        val plan = SyncPlanner.plan(listOf(p("a", 5), p("b", 1), p("c", 3)), emptyMap(),
            mapOf("a" to rec(p("a", 2), 2), "b" to rec(p("b", 4, "remote"), 4), "d" to rec(p("d", 1), 1)), dec)
        assertEquals(listOf("b", "d"), plan.applyLocal.map { it.id }); assertEquals("remote", plan.applyLocal[0].title)
        assertEquals(listOf("a", "c"), plan.push.map { it.id })
    }
    @Test fun whatChangedHereMeanwhileStays() {
        fun v(id: String, title: String) = VaultItem(id = id, kind = ItemKind.NOTE, title = title, updated = 1)
        val before = listOf(v("same", "a"), v("edited", "a"), v("deleted", "a"))
        assertEquals(setOf("edited", "deleted", "added"), SyncPlanner.changedMeanwhile(before, listOf(v("same", "a"), v("edited", "b"), v("added", "a"))))
    }
    @Test fun deletions() {
        val plan = SyncPlanner.plan(listOf(p("a", 1), p("b", 9)), mapOf("t" to 5L, "u" to 5L, "n" to 7L),
            mapOf("a" to rec(null, 2, true), "b" to rec(null, 3, true), "t" to rec(p("t", 3), 3), "u" to rec(p("u", 8), 8)), dec)
        assertEquals(listOf("a"), plan.removeLocal); assertEquals(listOf("b"), plan.push.map { it.id })
        assertEquals(listOf("u"), plan.applyLocal.map { it.id }); assertEquals(mapOf("t" to 5L, "n" to 7L), plan.pushDeletes)
    }
    @Test fun undecryptableNeverApplied() {
        val plan = SyncPlanner.plan(emptyList(), emptyMap(), mapOf("x" to RemoteRecord(5, false, "garbage")), dec)
        assertTrue(plan.applyLocal.isEmpty()); assertTrue(plan.push.isEmpty())
    }
    @Test fun cryptoAndCheck() {
        val code = RecoveryCode.generate(); val salt = SyncCrypto.randomSalt()
        val meta = SyncManager.Meta(salt, SyncCrypto.seal(SyncCrypto.CHECK.toByteArray(), SyncCrypto.key(code, salt)))
        assertTrue(SyncManager.verify(code.lowercase().replace("-", ""), meta)); assertFalse(SyncManager.verify(RecoveryCode.generate(), meta))
    }
    @Test fun eraseEverythingReachesTheOtherDevices() {
        val s = VaultStore(null, null); s.upsert(VaultItem(id = "a", kind = ItemKind.NOTE)); s.deleteAll()
        val plan = SyncPlanner.plan(s.items.map(PortableItem::of), s.tombstones, mapOf("a" to rec(p("a", 1), 1)), dec)
        assertEquals(setOf("a"), plan.pushDeletes.keys); assertTrue(plan.applyLocal.isEmpty())
    }
    @Test fun restoredItemsWinOverAnEarlierDeletion() {
        val old = VaultItem(id = "a", kind = ItemKind.NOTE, updated = 1)
        val s = VaultStore(null, null); s.merge(listOf(old)); s.delete(old); s.merge(listOf(old))
        assertTrue(s.tombstones.isEmpty()); assertEquals(setOf("a"), s.restored)
        val remote = mapOf("a" to rec(null, 9, true)); val local = s.items.map(PortableItem::of)
        SyncPlanner.plan(local, s.tombstones, remote, dec, s.restored).let { assertEquals(listOf("a" to 10L), it.push.map { i -> i.id to i.updated }); assertTrue(it.removeLocal.isEmpty())
            s.clearRestored(setOf("a"), it.push) }
        assertEquals(10L, s.items.single().updated); assertTrue(s.restored.isEmpty())
        assertEquals(listOf("a"), SyncPlanner.plan(local, s.tombstones, remote, dec, s.restored).removeLocal)
    }
    @Test fun storeTombstones() {
        val s = VaultStore(null, null); val i = VaultItem(kind = ItemKind.NOTE, title = "n"); s.upsert(i); s.delete(i)
        assertTrue(i.id in s.tombstones); s.applySync(listOf(i.copy(title = "back")), emptySet()); assertEquals("back", s.items.single().title)
        s.clearTombstones(setOf(i.id)); assertTrue(s.tombstones.isEmpty())
    }
}
