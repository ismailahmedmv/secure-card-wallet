package com.picad.securecardwallet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class BarcodeTest {
    @Test fun knownCodes() {
        assertEquals(listOf(104, 48, 42, 42, 17, 18, 19, 35, 55, 106), Code128.values("PJJ123C"))   // the example in the standard's usual explanation, in set B
        assertEquals(listOf(105, 29, 38, 47, 10, 29), Code128.values("2938471029")!!.take(6))   // digits go in pairs
    }
    @Test fun lettersAndDigitsTogether() {
        assertEquals(listOf(104, 39, 57, 45, 13), Code128.values("GYM-004512")!!.take(5)); assertEquals(99, Code128.values("GYM-004512")!![5])
        assertEquals(100, Code128.values("123456A")!![4])
    }
    @Test fun everySymbolIsElevenWideAndTheEndThirteen() {
        for (text in listOf("0", "12", "123", "12345", "A1", "AB123456CD", " ~", "0123456789".repeat(3))) {
            val v = Code128.values(text)!!; assertEquals(text, v.size * 11 + 2, Code128.widths(text)!!.sum()); assertTrue(v.dropLast(1).all { it in 0..105 })
        }
    }
    @Test fun whatDoesntFitHasNoBarcode() { assertNull(Code128.widths("")); assertNull(Code128.widths("ރާއްޖެ")); assertNull(Code128.widths("٤١١")) }
    @Test fun spacesBetweenGroupsAreLeftOut() { assertEquals("12345678", Code128.clean(" 1234 5678 ")); assertEquals("AB 12", Code128.clean("AB 12")) }
}
