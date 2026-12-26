package com.picad.securecardwallet

import org.junit.Assert.*
import org.junit.Test

class CardScanTest {
    private fun h(s: String) = Emv.hex(s)

    @Test fun parsesTypicalCard() {
        val r = CardTextParser.parse(listOf("BANK OF MALDIVES", "VISA", "4111 1111 1111 1111", "VALID FROM 01/22", "VALID THRU 08/29", "ISMAIL AHMED", "DEBIT"))
        assertEquals("4111111111111111", r.number); assertEquals("08/29", r.expiry); assertEquals("ISMAIL AHMED", r.holder)
    }
    @Test fun ocrConfusionsAndSplit() {
        val r = CardTextParser.parse(listOf("5555 5555", "5555 4444", "GOOD THRU O9/2O3O"))
        assertEquals("5555555555554444", r.number); assertEquals("09/30", r.expiry)
        assertEquals("378282246310005", CardTextParser.parse(listOf("3782 822463 10005", "AMERICAN EXPRESS")).number)
    }
    @Test fun rejectsNonCards() {
        assertEquals("", CardTextParser.parse(listOf("Call 1800 123 4567 8901", "13/40")).number)
        assertEquals("", CardTextParser.parse(listOf("13/40")).expiry)
    }
    @Test fun pdolAndGpo() {
        val d = Emv.pdolData(h("9F66049F02069F37045F2A02"))
        assertEquals(16, d.size); assertArrayEquals(byteArrayOf(0x36, 0x20, 0x40, 0x00), d.copyOf(4))
        assertEquals("80A80000028300" + "00", Emv.hex(Emv.gpo(null)))
    }
    @Test fun afl() {
        assertEquals(listOf(Emv.Afl(1, 1, 1), Emv.Afl(2, 1, 2)), Emv.afl(h("770E82021980940808010100100102" + "00")))
        assertEquals(2, Emv.afl(h("800A1980080101001001020000")).size)
    }
    @Test fun track2AndName() {
        val r = Emv.extract(h("703057114111111111111111D2908201123456789F5F201A41484D45442F49534D41494C2020202020202020202020202020"), CardScanResult())
        assertEquals("4111111111111111", r.number); assertEquals("08/29", r.expiry); assertEquals("ISMAIL AHMED", r.holder)
    }
    @Test fun mockVisaCard() {
        val log = mutableListOf<String>()
        val r = EmvReader { apdu ->
            val x = Emv.hex(apdu); log += x
            when {
                x.startsWith("00A404000E") -> h("6F23840E325041592E5359532E4444463031A511BF0C0E610C4F07A00000000310108701019000")
                x.startsWith("00A4040007A0000000031010") -> h("6F208407A0000000031010A515500A564953412044454249549F38069F66049F37049000")
                x.startsWith("80A8") -> h("770A820220009404080101009000")
                x == "00B2010C00" -> h("70155A0841111111111111115F24032908315F2002202F9000")
                else -> h("6A82")
            }
        }.read()
        assertEquals("4111111111111111", r.number); assertEquals("08/29", r.expiry); assertEquals("VISA DEBIT", r.label); assertEquals("", r.holder)
        assertTrue("00B2010C00" in log)
    }
    @Test fun handles6Cand61() {
        val r = EmvReader { apdu ->
            val x = Emv.hex(apdu)
            when {
                x.startsWith("00A404000E") -> h("6A82")
                x.startsWith("00A4040007A0000000041010") -> h("6105")
                x == "00C0000005" -> h("6F035001009000")
                x.startsWith("00A404") -> h("6A82")
                x.startsWith("80A8") -> h("6985")
                x == "00B2010C00" -> h("6C15")
                x == "00B2010C15" -> h("70139F6B105555555555554444D30122010000000F9000")
                else -> h("6A83")
            }
        }.read()
        assertEquals("5555555555554444", r.number); assertEquals("12/30", r.expiry)
    }
    @Test fun applyKeepsUserText() {
        val i = VaultItem(kind = ItemKind.BANK_CARD, holder = "MY NAME").applyScan(CardScanResult("4111111111111111", "01/30", "OTHER"))
        assertEquals("4111 1111 1111 1111", i.number); assertEquals("MY NAME", i.holder); assertEquals("Visa", i.title)
    }
}
