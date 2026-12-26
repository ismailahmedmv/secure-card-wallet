package com.picad.securecardwallet

import kotlinx.serialization.json.Json
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.util.Base64

class ShareTest {
    private val d = Base64.getDecoder()
    @Test fun roundTripAndWrongRecipient() {
        val bob = ShareCrypto.generate(); val eve = ShareCrypto.generate()
        assertEquals(65, bob.pub.size); assertEquals(32, bob.priv.size)
        val item = VaultItem(kind = ItemKind.BANK_CARD, title = "Visa", number = "4111111111111111", cvv = "123", colorIndex = 2)
        val s = ShareCrypto.seal(SharePayload.encode(SharePayload.of(item)).toByteArray(), bob.pub)
        val out = SharePayload.decode(ShareCrypto.open(s.epk, s.salt, s.box, bob)!!.decodeToString())!!
        assertEquals("4111111111111111", out.number); assertEquals("bankCard", out.kind)
        val v = out.toVaultItem()!!; assertEquals(ItemKind.BANK_CARD, v.kind); assertNotEquals(item.id, v.id)
        assertNull(ShareCrypto.open(s.epk, s.salt, s.box, eve))
    }
    @Test fun opensIosVector() {
        val me = ShareKey(d.decode("ZVXAZmQpPrh4vdEBL36+gG/F7YZ4V/fybp5M7ALmiao="), d.decode("BFwh7AwB5xPwNG46d66gnUjYNhEUsb27r8NLTxpGiSUdRffnc0eZl3F3N54IaRaJal7uiqJfFtslFuxiCIxEbJM="))
        val plain = ShareCrypto.open(d.decode("BC7Fhg/qrPBx+rFpr3HImdRkwRtnMySUAjePiaLtOsOwzIvjpepP7znO4eDSnL5DhjAxUVxB2Vjz8o//0oaiPaw="), d.decode("AAECAwQFBgcICQoLDA0ODw=="), "rNLLy3Kt9i2Fh3H0tV1qkMOS2HdhNjNwckWeZdcQkzy5xtoHYvh3JyB5p5v2Zq8FYaNLCUHVdUjQOmsIoBU9y+4oheC6uaXs0npFMs3INbECEG8+HaCCLfMeDF1t5/v4czyk0y52n+EELwyeJl3uBCEWQmTzli4KKaoCEd+AeGhtQhi4+QvVvph9ZVMxIZKMogn5MRnGHV/F+FP4gwH4j/07HNDYV27059EOv9JU7HZBFaff4ttjhjCH46/8l0/VNS0OR8ch5Uj2xzdmaQz3hg==", me)!!
        val p = SharePayload.decode(plain.decodeToString())!!
        assertEquals("Visa", p.title); assertEquals("123", p.cvv); assertEquals(2, p.colorIndex)
    }
    @Test fun emailHashAndKeyBox() {
        assertEquals("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", ShareCrypto.emailHash(" ABC "))
        val k = ShareCrypto.generate(); val code = RecoveryCode.generate(); val salt = SyncCrypto.randomSalt()
        assertArrayEquals(k.priv, SyncCrypto.open(SyncCrypto.seal(k.priv, ShareCrypto.keyBoxKey(code, salt)), ShareCrypto.keyBoxKey(code.lowercase(), salt)))
    }
    @Test fun onlyTheAccountsOwnCodeMayReplaceTheKeyPair() {
        val code = RecoveryCode.generate(); val salt = SyncCrypto.randomSalt()
        val vault = SyncManager.Meta(salt, SyncCrypto.seal(SyncCrypto.CHECK.toByteArray(), SyncCrypto.key(code, salt)))
        assertTrue(ShareCenter.mayCreateKey(code, null)); assertTrue(ShareCenter.mayCreateKey(code, vault))
        assertFalse(ShareCenter.mayCreateKey(RecoveryCode.generate(), vault))
    }
    /** The same two queries as on iPhone. The second one fails until its index exists on the server, so it must stay off until then. */
    @Test fun inboxQueries() {
        fun same(expected: String, query: JSONObject) = assertEquals(Json.parseToJsonElement(expected), Json.parseToJsonElement(query.toString()))
        val mine = """{"fieldFilter":{"field":{"fieldPath":"to"},"op":"EQUAL","value":{"stringValue":"me"}}}"""
        val unexpired = """{"fieldFilter":{"field":{"fieldPath":"expiresAt"},"op":"GREATER_THAN","value":{"integerValue":"1700000300000"}}}"""
        same("""{"structuredQuery":{"from":[{"collectionId":"shares"}],"where":$mine}}""", Firestore.queryBody("shares", "to", "me"))
        same("""{"structuredQuery":{"from":[{"collectionId":"shares"}],"where":{"compositeFilter":{"op":"AND","filters":[$mine,$unexpired]}}}}""",
            Firestore.queryBody("shares", "to", "me", Share.unexpired(1_700_000_000_000)))
        assertFalse(Share.ASKS_ONLY_FOR_UNEXPIRED)
    }
}
