package com.track4race.location4race

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PedalPowerTest {
    @Test fun sideFromName() {
        assertEquals(PedalPower.Side.LEFT, PedalPower.side("ASSIOMA12345L"))
        assertEquals(PedalPower.Side.RIGHT, PedalPower.side("Assioma 12346r"))
        assertNull(PedalPower.side("GARMIN POWER"))
    }

    @Test fun partner() {
        val nearby = listOf("HRM-Pro", "ASSIOMA55555L", "ASSIOMA12346R")
        assertEquals(2, PedalPower.partnerIndex("ASSIOMA12345L", nearby))
        assertNull(PedalPower.partnerIndex("Stages 123", nearby))
    }

    @Test fun total() {
        assertEquals(250, PedalPower.total(listOf(120, 130)))
        assertEquals(240, PedalPower.total(listOf(120, null)))
        assertEquals(250, PedalPower.total(listOf(250)))
        assertNull(PedalPower.total(listOf(null, null)))
    }

    @Test fun balance() {
        assertEquals(48, PedalPower.leftBalance(120, 130))
        assertNull(PedalPower.leftBalance(0, 0))
    }
}
